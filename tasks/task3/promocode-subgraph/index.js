import gql from 'graphql-tag';
import { fetchJson, isMain, requestUser, requireOwner, requireUser, startSubgraph } from '../shared/common.js';

export const typeDefs = gql`
  extend schema
    @link(url: "https://specs.apollo.dev/federation/v2.3",
          import: ["@key", "@external", "@requires", "@override"])

  type Booking @key(fields: "id") {
    id: ID!
    userId: ID! @external
    promoCode: String @external
    originalDiscount: Float! @external
    discountPercent: Float! @override(from: "booking-subgraph")
      @requires(fields: "userId promoCode originalDiscount")
    discountInfo: DiscountInfo! @requires(fields: "userId promoCode originalDiscount")
  }

  type DiscountInfo {
    isValid: Boolean!
    originalDiscount: Float!
    finalDiscount: Float!
    description: String
    expiresAt: String
    applicableHotels: [ID!]!
  }

  type Query {
    validatePromoCode(code: String!, hotelId: ID): DiscountInfo!
  }
`;

async function loadPromo(monolithUrl, code, userId) {
  if (!code) return { metadata: null, valid: null };
  const metadata = await fetchJson(monolithUrl, `/api/promos/${encodeURIComponent(code)}`, {
    allowed: [404]
  });
  if (!metadata) return { metadata: null, valid: null };
  const params = new URLSearchParams({ code, userId });
  const valid = await fetchJson(monolithUrl, `/api/promos/validate?${params}`, {
    method: 'POST', allowed: [400]
  });
  return { metadata, valid };
}

function info({ metadata, valid }, originalDiscount) {
  return {
    isValid: valid !== null,
    originalDiscount,
    finalDiscount: valid?.discount ?? 0,
    description: metadata?.description ?? null,
    expiresAt: metadata?.validUntil ?? null,
    applicableHotels: []
  };
}

export async function startPromo({
  port = Number(process.env.PORT ?? 4003),
  monolithUrl = process.env.MONOLITH_URL ?? 'http://monolith:8080'
} = {}) {
  function cachedPromo(code, context) {
    const userId = requireUser(context.userId);
    if (!context.promos.has(code)) {
      context.promos.set(code, loadPromo(monolithUrl, code, userId));
    }
    return context.promos.get(code);
  }

  async function discountInfo(booking, context) {
    requireOwner(context.userId, booking.userId);
    const checked = await cachedPromo(booking.promoCode, context);
    return info(checked, booking.originalDiscount);
  }

  return startSubgraph({
    name: 'promocode-subgraph', typeDefs, port,
    context: async ({ req }) => ({ userId: requestUser(req), promos: new Map() }),
    resolvers: {
      Booking: {
        __resolveReference: (representation, context) => {
          requireOwner(context.userId, representation.userId);
          return representation;
        },
        discountPercent: async (booking, _, context) => {
          const result = await discountInfo(booking, context);
          console.log(`PROMO_OVERRIDE bookingId=${booking.id} original=${result.originalDiscount} final=${result.finalDiscount}`);
          return result.finalDiscount;
        },
        discountInfo: (booking, _, context) => discountInfo(booking, context)
      },
      Query: {
        validatePromoCode: async (_, { code }, context) => {
          const checked = await cachedPromo(code, context);
          return info(checked, checked.metadata?.discount ?? 0);
        }
      }
    }
  });
}

if (isMain(import.meta.url)) await startPromo();
