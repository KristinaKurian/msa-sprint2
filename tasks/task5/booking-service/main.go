package main

import (
	"encoding/json"
	"fmt"
	"log"
	"net/http"
	"os"
	"strconv"
	"time"
)

type quote struct {
	Nights        int  `json:"nights"`
	Rooms         int  `json:"rooms"`
	Currency      string `json:"currency"`
	Total         int  `json:"total"`
	Discount      int  `json:"discount"`
	FeatureX      bool `json:"featureX"`
}

// Stateless booking quote: all prices are integer RUB; no local booking state
// is kept, so replicas are interchangeable.
func newHandler(feature bool) http.Handler {
	mux := http.NewServeMux()
	plain := func(body string) http.HandlerFunc {
		return func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "text/plain; charset=utf-8")
			fmt.Fprint(w, body)
		}
	}
	mux.HandleFunc("GET /ping", plain("pong"))
	mux.HandleFunc("GET /health", plain("ok"))
	mux.HandleFunc("GET /ready", plain("ready"))
	if feature {
		mux.HandleFunc("GET /feature", plain("Feature X is enabled!"))
	}

	mux.HandleFunc("GET /bookings/quote", func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		checkIn, inErr := time.Parse("2006-01-02", q.Get("check_in"))
		checkOut, outErr := time.Parse("2006-01-02", q.Get("check_out"))
		rooms, roomsErr := strconv.Atoi(q.Get("rooms"))
		nights := int(checkOut.Sub(checkIn) / (24 * time.Hour))
		if inErr != nil || outErr != nil || roomsErr != nil || nights < 1 ||
			nights > 30 || rooms < 1 || rooms > 10 {
			http.Error(w, "Provide check_in and check_out (YYYY-MM-DD), 1-30 nights, 1-10 rooms", http.StatusBadRequest)
			return
		}
		total := nights * rooms * 5000
		discount := 0
		if feature {
			discount = total / 10
		}
		w.Header().Set("Content-Type", "application/json")
		json.NewEncoder(w).Encode(quote{
			Nights: nights, Rooms: rooms, Currency: "RUB",
			Total: total - discount, Discount: discount, FeatureX: feature,
		})
	})
	return mux
}

// Task5 preserves the business handler and adds only version diagnostics and a
// lab-only fault endpoint. The same request ID is logged across mesh retries.
func newVersionedHandler(version string, feature, testFailure bool) http.Handler {
	business := newHandler(feature)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Booking-Version", version)
		if testFailure && r.Method == http.MethodGet && r.URL.Path == "/failover" {
			id := r.Header.Get("X-Task5-Test-ID")
			if version == "v1" {
				log.Printf("TEST_FAILURE id=%s version=v1 status=503", id)
				http.Error(w, "simulated upstream failure", http.StatusServiceUnavailable)
				return
			}
			log.Printf("TEST_FALLBACK id=%s version=%s status=200", id, version)
			w.Header().Set("Content-Type", "text/plain; charset=utf-8")
			fmt.Fprint(w, "pong")
			return
		}
		business.ServeHTTP(w, r)
	})
}

func main() {
	feature := os.Getenv("ENABLE_FEATURE_X") == "true"
	version := os.Getenv("APP_VERSION")
	if version == "" {
		version = "v1"
	}
	testFailure := os.Getenv("ENABLE_TEST_FAILURE") == "true"
	server := &http.Server{
		Addr: ":8080", Handler: newVersionedHandler(version, feature, testFailure),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 10 * time.Second,
		WriteTimeout: 10 * time.Second,
		IdleTimeout: 60 * time.Second,
	}
	log.Printf("booking-service :8080 version=%s ENABLE_FEATURE_X=%t ENABLE_TEST_FAILURE=%t", version, feature, testFailure)
	log.Fatal(server.ListenAndServe())
}
