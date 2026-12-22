-- Isolate original negative cases: hotel 2 is trusted but fully booked;
-- hotel 4 is operational and not trusted.
INSERT INTO hotel (id, operational, fully_booked, city, rating, description)
VALUES ('test-hotel-4', true, false, 'Busan', 2.0, 'Operational but untrusted');
INSERT INTO review (id, user_id, hotel_id, text, rating, created_at)
SELECT 'task2-review-' || n, 'test-user-2', 'test-hotel-2', 'Trusted fixture', 5, '2024-02-01'
FROM generate_series(1, 10) n;
