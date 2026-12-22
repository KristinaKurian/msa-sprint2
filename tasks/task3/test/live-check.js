import assert from 'node:assert/strict';

const url = process.env.GRAPHQL_URL ?? 'http://127.0.0.1:4000/';
const user = process.env.OWNER_ID ?? 'test-user-2';
const other = process.env.OTHER_ID ?? 'test-user-3';
const query = `
  query UserBookings($userId: ID!) {
    bookingsByUser(userId: $userId) {
      id userId hotelId promoCode discountPercent
      hotel { id name city description rating }
      discountInfo { isValid originalDiscount finalDiscount description expiresAt }
    }
  }
`;

async function call(query, variables = {}, userId) {
  const response = await fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(userId ? { userid: userId } : {}) },
    body: JSON.stringify({ query, variables }),
    signal: AbortSignal.timeout(30000)
  });
  return response.json();
}

let ready = false;
for (let i = 0; i < 60; i++) {
  try {
    const response = await call('{ __typename }');
    if (response.data) { ready = true; break; }
  } catch (_) { /* wait for the composed gateway */ }
  await new Promise(resolve => setTimeout(resolve, 1000));
}
assert.ok(ready, 'Gateway not ready');
assert.notEqual(user, other);

console.log('=== ACL ALLOW / booking + hotel + promocode ===');
const allow = await call(query, { userId: user }, user);
assert.equal(allow.errors, undefined, JSON.stringify(allow.errors));
const bookings = allow.data.bookingsByUser;
assert.ok(bookings.length > 0, 'No bookings for fixture user. Run task2 tests first.');
for (const booking of bookings) {
  assert.equal(booking.userId, user);
  assert.equal(booking.hotel?.id, booking.hotelId);
  assert.equal(typeof booking.discountInfo.originalDiscount, 'number');
  assert.equal(booking.discountPercent, booking.discountInfo.finalDiscount);
}
console.log(JSON.stringify({ count: bookings.length, sample: bookings.slice(0, 3) }, null, 2));
console.log('PASS real bookings, hotel details and discount override');

console.log('\n=== ACL DENY / another user ===');
const deny = await call(query, { userId: other }, user);
assert.equal(deny.data, null);
assert.equal(deny.errors?.[0]?.extensions?.code, 'FORBIDDEN', JSON.stringify(deny));
console.log(JSON.stringify(deny, null, 2));
console.log('PASS another user denied');

console.log('\n=== ACL DENY / missing header ===');
const missing = await call(query, { userId: user });
assert.equal(missing.data, null);
assert.equal(missing.errors?.[0]?.extensions?.code, 'UNAUTHENTICATED', JSON.stringify(missing));
console.log(JSON.stringify(missing, null, 2));
console.log('PASS missing userid denied');

console.log('\n=== DataLoader / two hotels, duplicate, missing ===');
const hotels = await call(`{
  hotelsByIds(ids: ["test-hotel-2","test-hotel-1","test-hotel-2","task3-missing-hotel"]) {
    id city description
  }
}`);
assert.equal(hotels.errors, undefined, JSON.stringify(hotels.errors));
assert.deepEqual(hotels.data.hotelsByIds.map(hotel => hotel?.id ?? null),
  ['test-hotel-2', 'test-hotel-1', 'test-hotel-2', null]);
console.log(JSON.stringify(hotels.data, null, 2));
console.log('PASS hotelsByIds order, duplicates and missing hotel');

console.log('\n=== PromoCode validation ===');
const promo = await call('{ validatePromoCode(code: "TESTCODE1") { isValid finalDiscount description } }', {}, user);
assert.equal(promo.errors, undefined, JSON.stringify(promo.errors));
assert.equal(promo.data.validatePromoCode.isValid, true);
assert.ok(promo.data.validatePromoCode.finalDiscount > 0);
console.log(JSON.stringify(promo.data, null, 2));
console.log('PASS real promo validation');

console.log('\nPASS all Task3 live integration checks');
