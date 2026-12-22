import { ApolloServer } from '@apollo/server';
import { startStandaloneServer } from '@apollo/server/standalone';
import { ApolloServerPluginLandingPageLocalDefault } from '@apollo/server/plugin/landingPage/default';
import { ApolloGateway, IntrospectAndCompose, RemoteGraphQLDataSource } from '@apollo/gateway';
import { isMain, requestUser } from '../shared/common.js';

export async function startGateway({
  port = Number(process.env.PORT ?? 4000),
  bookingUrl = process.env.BOOKING_SUBGRAPH_URL ?? 'http://booking-subgraph:4001/',
  hotelUrl = process.env.HOTEL_SUBGRAPH_URL ?? 'http://hotel-subgraph:4002/',
  promoUrl = process.env.PROMO_SUBGRAPH_URL ?? 'http://promocode-subgraph:4003/'
} = {}) {
  const gateway = new ApolloGateway({
    supergraphSdl: new IntrospectAndCompose({
      subgraphs: [
        { name: 'booking-subgraph', url: bookingUrl },
        { name: 'hotel-subgraph', url: hotelUrl },
        { name: 'promocode-subgraph', url: promoUrl }
      ]
    }),
    buildService({ url }) {
      return new RemoteGraphQLDataSource({
        url,
        willSendRequest({ request, context }) {
          if (context?.userId) request.http.headers.set('userid', context.userId);
        }
      });
    }
  });
  const server = new ApolloServer({
    gateway,
    introspection: true,
    plugins: [ApolloServerPluginLandingPageLocalDefault({ embed: true })]
  });
  const { url } = await startStandaloneServer(server, {
    listen: { port, host: '0.0.0.0' },
    context: async ({ req }) => ({ userId: requestUser(req) })
  });
  console.log(`apollo-gateway ready at ${url}`);
  return { url, stop: () => server.stop() };
}

if (isMain(import.meta.url)) await startGateway();
