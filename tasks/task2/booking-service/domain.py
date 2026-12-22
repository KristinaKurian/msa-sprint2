"""Business behavior of the original Java BookingService, without shared DB access."""
import json
from urllib.parse import quote, urlencode
from urllib.request import urlopen, Request
from urllib.error import HTTPError, URLError
from decimal import Decimal, InvalidOperation


class Rejected(Exception):
    pass


class DependencyUnavailable(Exception):
    pass


class LegacyAPI:
    def __init__(self, base_url, timeout=3):
        self.base = base_url.rstrip("/")
        self.timeout = timeout

    def call(self, path, method="GET", invalid_promo=False):
        try:
            with urlopen(Request(self.base + path, method=method), timeout=self.timeout) as result:
                return json.loads(result.read())
        except HTTPError as e:
            if invalid_promo and e.code == 400:
                return None
            raise DependencyUnavailable(f"Legacy API returned HTTP {e.code}: {path}") from e
        except (URLError, TimeoutError, ValueError, OSError) as e:
            raise DependencyUnavailable(f"Legacy API unavailable: {path}") from e

    def boolean(self, path):
        value = self.call(path)
        if type(value) is not bool:
            raise DependencyUnavailable(f"Invalid boolean response: {path}")
        return value

    def calculate(self, user_id, hotel_id, promo_code):
        if not user_id or not hotel_id:
            raise Rejected("user_id and hotel_id are required")
        user = quote(user_id, safe="")
        hotel = quote(hotel_id, safe="")
        if not self.boolean(f"/api/users/{user}/active"):
            raise Rejected("User is inactive")
        if self.boolean(f"/api/users/{user}/blacklisted"):
            raise Rejected("User is blacklisted")
        if not self.boolean(f"/api/hotels/{hotel}/operational"):
            raise Rejected("Hotel is not operational")
        if not self.boolean(f"/api/reviews/hotel/{hotel}/trusted"):
            raise Rejected("Hotel is not trusted based on reviews")
        if self.boolean(f"/api/hotels/{hotel}/fully-booked"):
            raise Rejected("Hotel is fully booked")
        base = Decimal(80 if self.boolean(f"/api/users/{user}/vip") else 100)
        discount = Decimal(0)
        if promo_code:
            params = urlencode({"code": promo_code, "userId": user_id})
            promo = self.call(f"/api/promos/validate?{params}", method="POST", invalid_promo=True)
            if promo is not None:
                try:
                    discount = Decimal(str(promo["discount"]))
                    if not discount.is_finite():
                        raise ValueError("non-finite discount")
                except (KeyError, TypeError, InvalidOperation, ValueError) as e:
                    raise DependencyUnavailable("Invalid promo discount response") from e
        # Preserve the legacy semantics: the field is called discountPercent,
        # but the original Java code subtracts this amount directly.
        return discount, base - discount
