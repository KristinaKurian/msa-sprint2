import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import grpc from '@grpc/grpc-js';
import protoLoader from '@grpc/proto-loader';
import { startBooking } from '../booking-subgraph/index.js';
import { startHotel } from '../hotel-subgraph/index.js';
import { startPromo } from '../promocode-subgraph/index.js';
import { startGateway } from '../apollo-gateway/index.js';

const protoPath = fileURLToPath(new URL('../../task2/booking.proto', import.meta.url));
const query = `query($id: ID!) {
  bookingsByUser(userId: $id) {
    id userId hotelId promoCode discountPercent
    hotel { id name city description rating }
    discountInfo { isValid originalDiscount finalDiscount description expiresAt }
  }
}`;

async function graph(url, query, variables = {}, userId) {
  const response = await fetch(url, {
    method: 'POST',
    headers: { 'content-type': 'application/json', ...(userId ? { userid: userId } : {}) },
    body: JSON.stringify({ query, variables })
  });
  return response.json();
}

// The GraphQL servers and HTTP/gRPC transports are real. Only the upstream
// Hotelio services are test doubles so this can run without Docker.
test('Federation, ACL, override, external gRPC/REST and request-scoped batching', async t => {
  const calls = { booking: [], hotel: [], validation: [] };
  const promos = {
    SUMMER: { code: 'SUMMER', discount: 25, description: 'Updated promotion', validUntil: '2099-12-31' },
    OLD: { code: 'OLD', discount: 5, description: 'Expired promotion', validUntil: '2000-01-01' }
  };
  const hotels = {
    h1: { id: 'h1', city: 'Seoul', description: 'Hotel 1', rating: 4.7 },
    h2: { id: 'h2', city: 'Busan', description: 'Hotel 2', rating: 4.5 }
  };
  const rows = [
    { id: '1', user_id: 'user1', hotel_id: 'h1', promo_code: 'SUMMER', discount_percent: 10 },
    { id: '2', user_id: 'user1', hotel_id: 'h2', promo_code: 'OLD', discount_percent: 5 },
    { id: '3', user_id: 'user1', hotel_id: 'h1', promo_code: 'SUMMER', discount_percent: 10 },
    { id: '4', user_id: 'user1', hotel_id: 'h1', discount_percent: 0 },
    { id: '5', user_id: 'user2', hotel_id: 'h2', discount_percent: 0 }
  ];
  const rest = createServer((req, res) => {
    const url = new URL(req.url, 'http://localhost');
    const send = (status, data) => {
      res.writeHead(status, { 'content-type': 'application/json' });
      res.end(JSON.stringify(data));
    };
    if (url.pathname === '/api/hotels/by-ids') {
      const ids = url.searchParams.getAll('ids');
      calls.hotel.push(ids);
      return send(200, ids.filter(id => hotels[id]).map(id => hotels[id]).reverse());
    }
    if (url.pathname === '/api/promos/validate' && req.method === 'POST') {
      const code = url.searchParams.get('code');
      calls.validation.push([code, url.searchParams.get('userId')]);
      return code === 'SUMMER' ? send(200, promos.SUMMER) : send(400, {});
    }
    if (url.pathname.startsWith('/api/promos/')) {
      const promo = promos[decodeURIComponent(url.pathname.split('/').at(-1))];
      return promo ? send(200, promo) : send(404, {});
    }
    send(404, {});
  });
  rest.listen(0, '127.0.0.1');
  await once(rest, 'listening');
  const restUrl = `http://127.0.0.1:${rest.address().port}`;
  t.after(() => { rest.closeAllConnections(); return new Promise(r => rest.close(r)); });

  const definition = protoLoader.loadSync(protoPath, { keepCase: true, defaults: true });
  const { BookingService } = grpc.loadPackageDefinition(definition).booking;
  const grpcServer = new grpc.Server();
  grpcServer.addService(BookingService.service, {
    ListBookings(call, callback) {
      calls.booking.push(call.request.user_id);
      callback(null, { bookings: rows.filter(row => row.user_id === call.request.user_id) });
    }
  });
  const grpcPort = await new Promise((resolve, reject) => grpcServer.bindAsync(
    '127.0.0.1:0', grpc.ServerCredentials.createInsecure(), (err, port) => err ? reject(err) : resolve(port)
  ));
  t.after(() => grpcServer.forceShutdown());

  const apps = [];
  t.after(async () => { for (const app of apps.reverse()) await app.stop(); });
  const booking = await startBooking({ port: 0, grpcAddress: `127.0.0.1:${grpcPort}`, protoPath });
  apps.push(booking);
  const hotel = await startHotel({ port: 0, monolithUrl: restUrl });
  apps.push(hotel);
  const promo = await startPromo({ port: 0, monolithUrl: restUrl });
  apps.push(promo);
  const local = url => url.replace("0.0.0.0", "127.0.0.1");
  const gateway = await startGateway({ port: 0, bookingUrl: local(booking.url), hotelUrl: local(hotel.url), promoUrl: local(promo.url) });
  apps.push(gateway);

  const allowed = await graph(local(gateway.url), query, { id: 'user1' }, 'user1');
  assert.equal(allowed.errors, undefined, JSON.stringify(allowed.errors));
  const bookings = allowed.data.bookingsByUser;
  assert.deepEqual(bookings.map(b => b.id), ['1', '2', '3', '4']);
  assert.equal(bookings[0].hotel.city, 'Seoul');
  assert.equal(bookings[1].hotel.city, 'Busan');
  assert.equal(bookings[2].hotel.id, 'h1');
  assert.equal(bookings[0].discountInfo.originalDiscount, 10);
  assert.equal(bookings[0].discountPercent, 25);
  assert.equal(bookings[0].discountInfo.finalDiscount, 25);
  assert.equal(bookings[1].discountInfo.originalDiscount, 5);
  assert.equal(bookings[1].discountPercent, 0);
  assert.equal(bookings[1].discountInfo.isValid, false);
  assert.equal(bookings[3].discountPercent, 0);
  assert.deepEqual(calls.booking, ['user1']);
  assert.equal(calls.hotel.length, 1, 'one batch request for 4 bookings / 2 distinct hotels');
  assert.deepEqual([...calls.hotel[0]].sort(), ['h1', 'h2']);
  assert.deepEqual(calls.validation.sort(), [['OLD', 'user1'], ['SUMMER', 'user1']]);

  const deny = await graph(local(gateway.url), query, { id: 'user2' }, 'user1');
  assert.equal(deny.data, null);
  assert.equal(deny.errors[0].extensions.code, 'FORBIDDEN');
  const missing = await graph(local(gateway.url), query, { id: 'user1' });
  assert.equal(missing.data, null);
  assert.equal(missing.errors[0].extensions.code, 'UNAUTHENTICATED');
  assert.equal(calls.booking.length, 1, 'denied requests never reach gRPC');

  const byId = await graph(local(gateway.url), '{ booking(id:"5") { id } }', {}, 'user1');
  assert.deepEqual(byId.data, { booking: null });

  const own = await graph(local(gateway.url), '{ booking(id:"1") { id discountPercent hotel { id } } }', {}, 'user1');
  assert.deepEqual(own.data, { booking: { id: '1', discountPercent: 25, hotel: { id: 'h1' } } });

  const batchesBefore = calls.hotel.length;
  const batch = await graph(local(gateway.url), '{ hotelsByIds(ids:["h2","h1","h2","missing"]) { id city } }');
  assert.equal(batch.errors, undefined, JSON.stringify(batch.errors));
  assert.deepEqual(batch.data.hotelsByIds, [{ id: 'h2', city: 'Busan' }, { id: 'h1', city: 'Seoul' }, { id: 'h2', city: 'Busan' }, null]);
  assert.equal(calls.hotel.length, batchesBefore + 1);
  assert.deepEqual(calls.hotel.at(-1), ['h2', 'h1', 'missing']);

  const alias = await graph(local(gateway.url), '{ userBookings(userId:"user2") { id } }', {}, 'user2');
  assert.deepEqual(alias.data, { userBookings: [{ id: '5' }] });

  const hidden = await graph(local(gateway.url), '{ bookingsByUser(userId:"user1") { originalDiscount } }', {}, 'user1');
  assert.ok(hidden.errors?.length, 'internal base field is not exposed');
  const directPromo = await graph(local(gateway.url), '{ validatePromoCode(code:"SUMMER") { isValid finalDiscount } }', {}, 'user1');
  assert.deepEqual(directPromo.data.validatePromoCode, { isValid: true, finalDiscount: 25 });

  console.log('PASS actual Federation composition and query plan');
  console.log('PASS override: originalDiscount=10, current discountPercent=25; expired promo=0');
  console.log('PASS ACL allow/deny/missing header and foreign booking(id)');
  console.log('PASS DataLoader: 4 bookings / 2 hotels -> 1 upstream batch; duplicates cached per request');
});
