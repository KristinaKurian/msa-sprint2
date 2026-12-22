import gql from 'graphql-tag';
import DataLoader from 'dataloader';
import { fetchJson, isMain, startSubgraph } from '../shared/common.js';

export const typeDefs = gql`
  extend schema @link(url: "https://specs.apollo.dev/federation/v2.3", import: ["@key"])

  type Hotel @key(fields: "id") {
    id: ID!
    name: String!
    city: String
    description: String
    rating: Float
    stars: Int
    address: String
  }

  type Query {
    hotelsByIds(ids: [ID!]!): [Hotel]!
  }
`;

export function createHotelLoader(monolithUrl) {
  return new DataLoader(async ids => {
    // One REST call for the whole batch, one IN query in the current monolith.
    const params = new URLSearchParams();
    ids.forEach(id => params.append('ids', id));
    console.log(`HOTEL_BATCH count=${ids.length} ids=${ids.join(',')}`);
    const hotels = await fetchJson(monolithUrl, `/api/hotels/by-ids?${params}`);
    if (!Array.isArray(hotels)) throw new Error('Invalid hotel response');
    const byId = new Map(hotels.map(hotel => [String(hotel.id), {
      id: String(hotel.id),
      name: hotel.name || String(hotel.id),
      city: hotel.city ?? null,
      description: hotel.description ?? null,
      rating: hotel.rating ?? null,
      stars: hotel.stars ?? null,
      address: hotel.address ?? null
    }]));
    // DataLoader requires the response in the exact same order as the keys.
    return ids.map(id => byId.get(id) ?? null);
  }, { maxBatchSize: 100 });
}

export async function startHotel({
  port = Number(process.env.PORT ?? 4002),
  monolithUrl = process.env.MONOLITH_URL ?? 'http://monolith:8080'
} = {}) {
  return startSubgraph({
    name: 'hotel-subgraph', typeDefs, port,
    context: async () => ({ hotels: createHotelLoader(monolithUrl) }),
    resolvers: {
      Hotel: { __resolveReference: ({ id }, { hotels }) => hotels.load(id) },
      Query: { hotelsByIds: (_, { ids }, { hotels }) => Promise.all(ids.map(id => hotels.load(id))) }
    }
  });
}

if (isMain(import.meta.url)) await startHotel();
