import json
import logging
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit, parse_qs

import psycopg
from psycopg.rows import dict_row
from confluent_kafka import Consumer, KafkaException

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
LOG = logging.getLogger("history")
DSN = os.environ["HISTORY_DSN"]
TOPIC = os.getenv("KAFKA_TOPIC", "booking.created")


def connect():
    return psycopg.connect(DSN, row_factory=dict_row, connect_timeout=5)


def store(event):
    if event["event_type"] != "BookingCreated" or event["schema_version"] != 1:
        raise ValueError("Unsupported event contract")
    with connect() as db:
        db.execute(
            """INSERT INTO booking_history
               (event_id, booking_id, user_id, hotel_id, promo_code, discount_percent, price, created_at)
               VALUES (%s,%s,%s,%s,%s,%s,%s,%s)
               ON CONFLICT DO NOTHING""",
            (event["event_id"], int(event["booking_id"]), event["user_id"], event["hotel_id"],
             event["promo_code"], event["discount_percent"], event["price"], event["created_at"]),
        )


def consume():
    while True:
        consumer = Consumer({
            "bootstrap.servers": os.environ["KAFKA_BOOTSTRAP_SERVERS"],
            "group.id": "booking-history-v1", "auto.offset.reset": "earliest",
            "enable.auto.commit": False, "enable.auto.offset.store": False,
        })
        try:
            consumer.subscribe([TOPIC])
            while True:
                msg = consumer.poll(1.0)
                if msg is None:
                    continue
                if msg.error():
                    raise KafkaException(msg.error())
                event = json.loads(msg.value())
                store(event)  # PostgreSQL commit before offset commit
                consumer.commit(message=msg, asynchronous=False)
                LOG.info("Processed BookingCreated booking_id=%s event_id=%s",
                         event["booking_id"], event["event_id"])
        except Exception:
            # Rejoin the group; uncommitted records are retried, no later offsets skipped.
            LOG.exception("Consumer failed; retrying uncommitted offset")
            time.sleep(2)
        finally:
            consumer.close()


GROUPS = {"user": "user_id", "hotel": "hotel_id", "day": "(created_at AT TIME ZONE 'UTC')::date"}


class API(BaseHTTPRequestHandler):
    def send_json(self, status, payload):
        body = json.dumps(payload, default=str, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parsed = urlsplit(self.path)
        try:
            with connect() as db:
                if parsed.path == "/health":
                    db.execute("SELECT 1")
                    self.send_json(200, {"status": "ok"})
                elif parsed.path == "/history":
                    rows = db.execute("SELECT * FROM booking_history ORDER BY booking_id").fetchall()
                    self.send_json(200, rows)
                elif parsed.path == "/statistics":
                    group = parse_qs(parsed.query).get("group_by", ["day"])[0]
                    if group not in GROUPS:
                        self.send_json(400, {"error": "group_by must be user, hotel or day"})
                        return
                    # SQL fragments are from a fixed whitelist, never raw query input.
                    expr = GROUPS[group]
                    rows = db.execute(
                        f"SELECT {expr} AS key, count(*) AS bookings, sum(price) AS revenue "
                        f"FROM booking_history GROUP BY {expr} ORDER BY key"
                    ).fetchall()
                    self.send_json(200, rows)
                else:
                    self.send_json(404, {"error": "not found"})
        except psycopg.Error:
            LOG.exception("History database unavailable")
            self.send_json(503, {"error": "history database unavailable"})


if __name__ == "__main__":
    threading.Thread(target=consume, daemon=True, name="kafka-consumer").start()
    ThreadingHTTPServer(("0.0.0.0", 8080), API).serve_forever()
