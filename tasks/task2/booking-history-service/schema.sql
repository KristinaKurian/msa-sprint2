CREATE TABLE IF NOT EXISTS booking_history (
    event_id UUID PRIMARY KEY,
    booking_id BIGINT NOT NULL UNIQUE,
    user_id TEXT NOT NULL,
    hotel_id TEXT NOT NULL,
    promo_code TEXT,
    discount_percent NUMERIC NOT NULL,
    price NUMERIC NOT NULL,
    created_at TIMESTAMPTZ NOT NULL,
    received_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS history_user_idx ON booking_history (user_id);
CREATE INDEX IF NOT EXISTS history_hotel_idx ON booking_history (hotel_id);
CREATE INDEX IF NOT EXISTS history_date_idx ON booking_history (created_at);
