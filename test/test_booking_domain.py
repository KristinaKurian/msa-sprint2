"""Dependency-free tests of the migrated booking rules and REST adapter."""
import sys
import unittest
from decimal import Decimal
from pathlib import Path
from unittest.mock import patch
from urllib.error import HTTPError, URLError

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tasks/task2/booking-service"))
from domain import LegacyAPI, Rejected, DependencyUnavailable


class StubAPI(LegacyAPI):
    def __init__(self):
        super().__init__("http://monolith")
        self.values = {
            "/api/users/u/active": True,
            "/api/users/u/blacklisted": False,
            "/api/users/u/vip": False,
            "/api/hotels/h/operational": True,
            "/api/hotels/h/fully-booked": False,
            "/api/reviews/hotel/h/trusted": True,
            "/api/promos/validate?code=P&userId=u": {"discount": 10},
        }

    def call(self, path, **kwargs):
        return self.values[path]


class Tests(unittest.TestCase):
    def setUp(self):
        self.api = StubAPI()

    def test_regular(self):
        self.assertEqual(self.api.calculate("u", "h", ""), (Decimal(0), Decimal(100)))

    def test_vip(self):
        self.api.values["/api/users/u/vip"] = True
        self.assertEqual(self.api.calculate("u", "h", "P"), (Decimal(10), Decimal(70)))

    def test_legacy_discount_semantics(self):
        self.api.values["/api/users/u/vip"] = True
        self.api.values["/api/promos/validate?code=P&userId=u"] = {"discount": 20}
        self.assertEqual(self.api.calculate("u", "h", "P"), (Decimal(20), Decimal(60)))

    def test_invalid_promo_not_rejected(self):
        self.api.values["/api/promos/validate?code=P&userId=u"] = None
        self.assertEqual(self.api.calculate("u", "h", "P"), (Decimal(0), Decimal(100)))

    def test_all_business_rejections(self):
        checks = [
            ("/api/users/u/active", False, "inactive"),
            ("/api/users/u/blacklisted", True, "blacklisted"),
            ("/api/hotels/h/operational", False, "not operational"),
            ("/api/reviews/hotel/h/trusted", False, "not trusted"),
            ("/api/hotels/h/fully-booked", True, "fully booked"),
        ]
        for path, value, reason in checks:
            with self.subTest(path=path):
                api = StubAPI()
                api.values[path] = value
                with self.assertRaisesRegex(Rejected, reason):
                    api.calculate("u", "h", "")

    def test_missing_ids(self):
        with self.assertRaises(Rejected):
            self.api.calculate("", "h", "")

    def test_bad_dependency_response(self):
        self.api.values["/api/users/u/active"] = "true"
        with self.assertRaises(DependencyUnavailable):
            self.api.calculate("u", "h", "")

    def test_network_failure_is_not_business_rejection(self):
        api = LegacyAPI("http://monolith")
        with patch("domain.urlopen", side_effect=URLError("offline")):
            with self.assertRaises(DependencyUnavailable):
                api.calculate("u", "h", "")

    def test_only_promo_400_is_invalid(self):
        api = LegacyAPI("http://monolith")
        with patch("domain.urlopen", side_effect=HTTPError("http://monolith", 400, "bad", {}, None)):
            self.assertIsNone(api.call("/api/promos/validate", method="POST", invalid_promo=True))
            with self.assertRaises(DependencyUnavailable):
                api.call("/api/users/u/active")
        with patch("domain.urlopen", side_effect=HTTPError("http://monolith", 500, "bad", {}, None)):
            with self.assertRaises(DependencyUnavailable):
                api.call("/api/promos/validate", method="POST", invalid_promo=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)
