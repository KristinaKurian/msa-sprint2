"""End-to-end task2 regression; user/hotel/promo/review remain REST."""
import json
import os
import time
from urllib.parse import urlencode
from urllib.request import Request, urlopen
from urllib.error import HTTPError, URLError
import grpc
import booking_pb2 as pb
import booking_pb2_grpc as rpc

BASE = os.environ["API_URL"]
HISTORY = os.environ["HISTORY_URL"]
GRPC = os.environ["BOOKING_GRPC"]


def http(path, method="GET", base=BASE):
    try:
        with urlopen(Request(base + path, method=method), timeout=15) as r:
            return r.status, json.loads(r.read())
    except HTTPError as e:
        return e.code, e.read().decode()


def get(path, base=BASE):
    code, result = http(path, base=base)
    assert code == 200, (path, code, result)
    return result


def equal(actual, expected, label):
    assert actual == expected, f"{label}: {actual!r} != {expected!r}"
    print("PASS", label)


def wait_history(ids):
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        try:
            records = get("/history", HISTORY)
            if ids <= {str(row["booking_id"]) for row in records}:
                return records
        except (URLError, TimeoutError, AssertionError):
            pass
        time.sleep(1)
    raise AssertionError(f"History not received for {ids}")


def main():
    equal(get("/api/users/test-user-1/blacklisted"), True, "blacklisted")
    equal(get("/api/users/test-user-0/active"), False, "inactive")
    equal(get("/api/users/test-user-3/vip"), True, "VIP")
    equal(get("/api/users/test-user-2/authorized"), True, "authorized")
    equal(get("/api/users/test-user-1")["name"], "Alice", "user details")
    equal(get("/api/hotels/test-hotel-1")["city"], "Seoul", "hotel details")
    equal(get("/api/hotels/test-hotel-3/operational"), False, "not operational")
    equal(get("/api/hotels/test-hotel-2/fully-booked"), True, "fully booked")
    assert get("/api/hotels/by-city?city=Seoul")
    assert get("/api/hotels/top-rated?city=Seoul&limit=1")
    equal(len(get("/api/reviews/hotel/test-hotel-1")), 10, "review list")
    equal(get("/api/reviews/hotel/test-hotel-1/trusted"), True, "trusted")
    equal(get("/api/reviews/hotel/test-hotel-2/trusted"), True, "trusted but fully booked")
    equal(get("/api/reviews/hotel/test-hotel-4/trusted"), False, "untrusted but operational")
    equal(get("/api/promos/TESTCODE1/valid"), True, "normal promo")
    equal(get("/api/promos/TESTCODE-VIP/valid?isVipUser=true"), True, "VIP promo")
    equal(get("/api/promos/TESTCODE-VIP/valid?isVipUser=false"), False, "VIP promo forbidden")
    equal(get("/api/promos/TESTCODE-OLD/valid"), False, "expired promo")
    old = sorted(get("/api/bookings"), key=lambda x: x["id"])
    equal(len(old), 2, "REST legacy listing contains two fixtures")
    equal(len(get("/api/bookings?userId=test-user-2")), 1, "REST legacy filtered listing")
    with grpc.insecure_channel(GRPC) as channel:
        grpc.channel_ready_future(channel).result(timeout=30)
        stub = rpc.BookingServiceStub(channel)
        def listing():
            return list(stub.ListBookings(pb.BookingListRequest(), timeout=10).bookings)
        before = {b.id for b in listing()}
        created = {}
        for user, promo, price, discount in [
            ("test-user-3", None, 80, 0),
            ("test-user-2", "TESTCODE1", 90, 10),
            ("test-user-3", "TESTCODE-VIP", 60, 20),
            ("test-user-2", "TESTCODE-VIP", 100, 0),
            ("test-user-2", "TESTCODE-OLD", 100, 0),
        ]:
            params = {"userId": user, "hotelId": "test-hotel-1"}
            if promo is not None:
                params["promoCode"] = promo
            code, value = http("/api/bookings?" + urlencode(params), "POST")
            equal(code, 200, f"REST POST {user} {promo}")
            equal(value["price"], price, "price")
            equal(value["discountPercent"], discount, "discount")
            created[str(value["id"])] = (user, price, discount)
        direct = stub.CreateBooking(pb.BookingRequest(user_id="test-user-2", hotel_id="test-hotel-1"),
                                    timeout=15)
        equal(direct.price, 100, "direct gRPC create")
        created[direct.id] = ("test-user-2", 100, 0)
        for user, hotel, detail in [
            ("test-user-0", "test-hotel-1", "inactive"),
            ("test-user-1", "test-hotel-1", "blacklisted"),
            ("test-user-2", "test-hotel-3", "not operational"),
            ("test-user-2", "test-hotel-4", "not trusted"),
            ("test-user-2", "test-hotel-2", "fully booked"),
        ]:
            try:
                stub.CreateBooking(pb.BookingRequest(user_id=user, hotel_id=hotel), timeout=15)
                raise AssertionError(f"Invalid booking accepted: {detail}")
            except grpc.RpcError as e:
                equal(e.code(), grpc.StatusCode.FAILED_PRECONDITION, detail)
                assert detail in e.details()
            code, _ = http("/api/bookings?" + urlencode({"userId": user, "hotelId": hotel}), "POST")
            # The provided Java proxy does not translate gRPC business errors into 4xx.
            equal(code, 500, f"legacy REST rejects {detail}")
        after = {b.id: b for b in listing()}
        equal(set(after) - before, set(created), "only successful new bookings persisted")
        for id_, (user, price, discount) in created.items():
            row = after[id_]
            equal((row.user_id, row.price, row.discount_percent), (user, price, discount), f"gRPC row {id_}")
        filtered = stub.ListBookings(pb.BookingListRequest(user_id="test-user-2"), timeout=10)
        assert all(b.user_id == "test-user-2" for b in filtered.bookings)
        equal(sorted(get("/api/bookings"), key=lambda x: x["id"]), old, "legacy REST listing unchanged")
    history = wait_history(set(created))
    for id_, (user, price, discount) in created.items():
        matching = [row for row in history if str(row["booking_id"]) == id_]
        equal(len(matching), 1, f"exactly one history row {id_}")
        row = matching[0]
        equal((row["user_id"], row["hotel_id"], float(row["price"]), float(row["discount_percent"])),
              (user, "test-hotel-1", price, discount), "history payload")
    for group in ("user", "hotel", "day"):
        stats = get(f"/statistics?group_by={group}", HISTORY)
        equal(sum(int(row["bookings"]) for row in stats), len(history), f"statistics by {group}")
    print("PASS all task2 integration checks")


if __name__ == "__main__":
    main()
