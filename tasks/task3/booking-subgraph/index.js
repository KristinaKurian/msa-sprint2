import gql from 'graphql-tag';
import grpc from '@grpc/grpc-js';
import protoLoader from '@grpc/proto-loader';
import { fileURLToPath } from 'node:url';
import { isMain, requestUser, requireOwner, requireUser, startSubgraph, unavailable } from '../shared/common.js';

export const typeDefs = gql`
  extend schema
    @link(url: "https://specs.apollo.dev/federation/v2.3",
          import: ["@key", "@inaccessible"])

  type Booking @key(fields: "id") {
    id: ID!
    userId: ID!
    hotelId: ID!
    promoCode: String
    discountPercent: Float!
    originalDiscount: Float! @inaccessible
    hotel: Hotel
  }

  type Hotel @key(fields: "id", resolvable: false) {
    id: ID!
  }

  type Query {
    bookingsByUser(userId: ID!): [Booking!]!
    userBookings(userId: ID!): [Booking!]!
    booking(id: ID!): Booking
  }
`;

function createClient(address, protoPath) {
  const definition = protoLoader.loadSync(protoPath, {
    keepCase: true, longs: String, enums: String, defaults: true
  });
  const { BookingService } = grpc.loadPackageDefinition(definition).booking;
  return new BookingService(address, grpc.credentials.createInsecure());
}

function fetchBookings(client, userId) {
  return new Promise((resolve, reject) => {
    client.listBookings({ user_id: userId }, { deadline: Date.now() + 5000 }, (error, result) => {
      if (error) {
        console.error(`BOOKING_GRPC_ERROR userId=${userId}: ${error.message}`);
        return reject(unavailable('Booking gRPC'));
      }
      const rows = result.bookings ?? [];
      if (rows.some(row => row.user_id !== userId)) return reject(unavailable('Booking gRPC'));
      resolve(rows.map(row => ({
        id: String(row.id),
        userId: row.user_id,
        hotelId: row.hotel_id,
        promoCode: row.promo_code || null,
        discountPercent: row.discount_percent,
        originalDiscount: row.discount_percent
      })));
    });
  });
}

export async function startBooking({
  port = Number(process.env.PORT ?? 4001),
  grpcAddress = process.env.BOOKING_GRPC ?? 'booking-service:9090',
  protoPath = process.env.BOOKING_PROTO ?? fileURLToPath(new URL('../../task2/booking.proto', import.meta.url))
} = {}) {
  const client = createClient(grpcAddress, protoPath);

  function ownBookings(context) {
    const userId = requireUser(context.userId);
    if (!context.bookings) context.bookings = fetchBookings(client, userId);
    return context.bookings;
  }

  function list(_, { userId }, context) {
    try {
      requireOwner(context.userId, userId);
      console.log(`ACL_ALLOW userId=${context.userId} requested=${userId}`);
    } catch (error) {
      console.log(`ACL_DENY userId=${context.userId ?? '<missing>'} requested=${userId}`);
      throw error;
    }
    return ownBookings(context);
  }

  async function bookingById(id, context) {
    return (await ownBookings(context)).find(booking => booking.id === id) ?? null;
  }

  const resolvers = {
    Query: {
      bookingsByUser: list,
      userBookings: list,
      booking: (_, { id }, context) => bookingById(id, context)
    },
    Booking: {
      __resolveReference: ({ id }, context) => bookingById(id, context),
      hotel: ({ hotelId }) => ({ __typename: 'Hotel', id: hotelId })
    }
  };

  try {
    const app = await startSubgraph({
      name: 'booking-subgraph', typeDefs, resolvers, port,
      context: async ({ req }) => ({ userId: requestUser(req), bookings: null })
    });
    return { ...app, stop: async () => { await app.stop(); client.close(); } };
  } catch (error) {
    client.close();
    throw error;
  }
}

if (isMain(import.meta.url)) await startBooking();
