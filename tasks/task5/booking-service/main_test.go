package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestProbes(t *testing.T) {
	for _, feature := range []bool{false, true} {
		for path, want := range map[string]string{"/ping": "pong", "/health": "ok", "/ready": "ready"} {
			w := httptest.NewRecorder()
			newHandler(feature).ServeHTTP(w, httptest.NewRequest("GET", path, nil))
			if w.Code != http.StatusOK || w.Body.String() != want {
				t.Fatalf("%s: status=%d body=%s", path, w.Code, w.Body.String())
			}
		}
	}
}

func TestQuoteAndFeatureFlag(t *testing.T) {
	for _, tc := range []struct {
		enabled bool
		total, discount, featureStatus int
	}{
		{false, 20000, 0, http.StatusNotFound},
		{true, 18000, 2000, http.StatusOK},
	} {
		h := newHandler(tc.enabled)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", "/bookings/quote?check_in=2027-01-10&check_out=2027-01-12&rooms=2", nil))
		var result quote
		if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
			t.Fatal(err)
		}
		if w.Code != http.StatusOK || result.Total != tc.total || result.Discount != tc.discount ||
			result.FeatureX != tc.enabled || result.Nights != 2 || result.Rooms != 2 || result.Currency != "RUB" {
			t.Fatalf("feature=%t: status=%d result=%+v", tc.enabled, w.Code, result)
		}
		w = httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", "/feature", nil))
		if w.Code != tc.featureStatus {
			t.Fatalf("feature=%t: /feature status=%d", tc.enabled, w.Code)
		}
	}
}

func TestInvalidQuote(t *testing.T) {
	for _, path := range []string{
		"/bookings/quote",
		"/bookings/quote?check_in=2027-01-12&check_out=2027-01-10&rooms=1",
		"/bookings/quote?check_in=2027-01-10&check_out=2027-01-12&rooms=0",
		"/bookings/quote?check_in=2027-01-10&check_out=2027-03-12&rooms=1",
	} {
		w := httptest.NewRecorder()
		newHandler(false).ServeHTTP(w, httptest.NewRequest("GET", path, nil))
		if w.Code != http.StatusBadRequest {
			t.Fatalf("%s: status=%d", path, w.Code)
		}
	}
}

func TestVersionAndFailover(t *testing.T) {
	for _, tc := range []struct {
		version string
		enabled bool
		status int
	}{
		{"v1", false, http.StatusServiceUnavailable},
		{"v2", true, http.StatusOK},
	} {
		h := newVersionedHandler(tc.version, tc.enabled, true)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", "/ping", nil))
		if w.Code != http.StatusOK || w.Body.String() != "pong" ||
			w.Header().Get("X-Booking-Version") != tc.version {
			t.Fatalf("version=%s /ping: status=%d body=%s", tc.version, w.Code, w.Body.String())
		}
		w = httptest.NewRecorder()
		h.ServeHTTP(w, httptest.NewRequest("GET", "/failover", nil))
		if w.Code != tc.status || w.Header().Get("X-Booking-Version") != tc.version {
			t.Fatalf("version=%s /failover: status=%d", tc.version, w.Code)
		}
		w = httptest.NewRecorder()
		newVersionedHandler(tc.version, tc.enabled, false).ServeHTTP(w, httptest.NewRequest("GET", "/failover", nil))
		if w.Code != http.StatusNotFound {
			t.Fatalf("test endpoint exposed with ENABLE_TEST_FAILURE=false")
		}
	}
}
