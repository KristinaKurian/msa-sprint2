import logging
import os
import threading
import time
import uuid
from concurrent import futures
from datetime import timezone

import grpc
import psycopg
from psycopg.rows import dict_row
from psycopg.types.json import Jsonb
from confluent_kafka import Producer
import booking_pb2 as pb
import booking_pb2_grpc as rpc
from domain import LegacyAPI, Rejected, DependencyUnavailable

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
LOG = logging.getLogger("booking")
DSN = os.environ["BOOKING_DSN"]
BROKER = os.environ["KAFKA_BOOTSTRAP_SERVERS"]
TOPIC = os.getenv("KAFKA_TOPIC", "booking.created")
LEGACY = LegacyAPI(os.environ["MONOLITH_URL"])


def connect():
    return psycopg.connect(DSN, row_factory=dict_row, connect_timeout=5)


def iso(value):
    return value.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def response(row):
    # The bundled Java proxy parses id with Long.parseLong and created_at with Instant.parse.
    return pb.BookingResponse(
        id=str(row["id"]), user_id=row["user_id"], hotel_id=row["hotel_id"],
        promo_code=row["promo_code"] or "", discount_percent=float(row["discount_percent"]),
        price=float(row["price"]), created_at=iso(row["created_at"]),
    )


def save(user_id, hotel_id, promo_code, discount, price):
    event_id = str(uuid.uuid4())
    with connect() as db:
        row = db.execute(
            """INSERT INTO bookings (user_id, hotel_id, promo_code, discount_percent, price)
               VALUES (%s,%s,%s,%s,%s) RETURNING *""",
            (user_id, hotel_id, promo_code or None, discount, price),
        ).fetchone()
        event = {
            "event_id": event_id, "event_type": "BookingCreated", "schema_version": 1,
            "booking_id": str(row["id"]), "user_id": user_id, "hotel_id": hotel_id,
            "promo_code": promo_code or None, "discount_percent": float(discount),
            "price": float(price), "created_at": iso(row["created_at"]),
        }
        db.execute("INSERT INTO booking_outbox(event_id, booking_id, payload) VALUES (%s,%s,%s)",
                   (event_id, row["id"], Jsonb(event)))
    # Booking and event are committed in the same transaction.
    return row


def publish_forever():
    import json
    producer = Producer({
        "bootstrap.servers": BROKER, "enable.idempotence": True,
        "acks": "all", "message.timeout.ms": 10000,
    })
    while True:
        try:
            with connect() as db:
                row = db.execute(
                    """SELECT event_id, booking_id, payload FROM booking_outbox
                       WHERE published_at IS NULL ORDER BY created_at, event_id
                       LIMIT 1 FOR UPDATE SKIP LOCKED"""
                ).fetchone()
                if row:
                    ack = []
                    producer.produce(TOPIC, key=str(row["booking_id"]),
                                     value=json.dumps(row["payload"], ensure_ascii=False),
                                     on_delivery=lambda error, msg: ack.append(error))
                    if producer.flush(12) != 0 or ack != [None]:
                        raise RuntimeError(f"Kafka delivery not acknowledged: {ack}")
                    db.execute("UPDATE booking_outbox SET published_at=now() WHERE event_id=%s",
                               (row["event_id"],))
                    LOG.info("Published BookingCreated: %s", row["event_id"])
            if not row:
                time.sleep(0.4)
        except Exception:
            LOG.exception("Outbox delivery failed; event remains pending")
            time.sleep(2)


class Bookings(rpc.BookingServiceServicer):
    def CreateBooking(self, request, context):
        try:
            discount, price = LEGACY.calculate(request.user_id, request.hotel_id, request.promo_code)
            row = save(request.user_id, request.hotel_id, request.promo_code, discount, price)
            LOG.info("Created booking %s", row["id"])
            return response(row)
        except Rejected as e:
            context.abort(grpc.StatusCode.FAILED_PRECONDITION, str(e))
        except DependencyUnavailable as e:
            context.abort(grpc.StatusCode.UNAVAILABLE, str(e))
        except psycopg.Error:
            LOG.exception("Booking DB error")
            context.abort(grpc.StatusCode.UNAVAILABLE, "Booking DB unavailable")

    def ListBookings(self, request, context):
        try:
            with connect() as db:
                if request.user_id:
                    rows = db.execute("SELECT * FROM bookings WHERE user_id=%s ORDER BY id",
                                      (request.user_id,)).fetchall()
                else:
                    rows = db.execute("SELECT * FROM bookings ORDER BY id").fetchall()
            return pb.BookingListResponse(bookings=[response(row) for row in rows])
        except psycopg.Error:
            LOG.exception("Booking DB error")
            context.abort(grpc.StatusCode.UNAVAILABLE, "Booking DB unavailable")


if __name__ == "__main__":
    threading.Thread(target=publish_forever, daemon=True, name="outbox").start()
    server = grpc.server(futures.ThreadPoolExecutor(max_workers=12))
    rpc.add_BookingServiceServicer_to_server(Bookings(), server)
    server.add_insecure_port("[::]:9090")
    server.start()
    LOG.info("BookingService gRPC listening on :9090")
    server.wait_for_termination()
