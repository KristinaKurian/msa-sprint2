import { GraphQLError } from 'graphql';
import { ApolloServer } from '@apollo/server';
import { startStandaloneServer } from '@apollo/server/standalone';
import { buildSubgraphSchema } from '@apollo/subgraph';
import { pathToFileURL } from 'node:url';
import { resolve } from 'node:path';

export function isMain(url) {
  return process.argv[1] && pathToFileURL(resolve(process.argv[1])).href === url;
}

export function requestUser(req) {
  const value = req.headers.userid;
  return typeof value === 'string' && value.trim() !== '' ? value.trim() : null;
}

export function requireUser(userId) {
  if (!userId) throw new GraphQLError('Missing userid header', {
    extensions: { code: 'UNAUTHENTICATED' }
  });
  return userId;
}

export function requireOwner(requester, owner) {
  requireUser(requester);
  if (requester !== owner) {
    throw new GraphQLError('Access denied: booking belongs to another user', {
      extensions: { code: 'FORBIDDEN' }
    });
  }
}

export function unavailable(service) {
  return new GraphQLError(`${service} unavailable`, {
    extensions: { code: 'UPSTREAM_UNAVAILABLE' }
  });
}

export async function fetchJson(baseUrl, path, { method = 'GET', allowed = [] } = {}) {
  let response;
  try {
    response = await fetch(baseUrl.replace(/\/$/, '') + path, {
      method, signal: AbortSignal.timeout(5000)
    });
    if (allowed.includes(response.status)) return null;
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    return await response.json();
  } catch (error) {
    console.error(`UPSTREAM_ERROR ${method} ${path}: ${error.message}`);
    throw unavailable('Hotelio REST');
  }
}

export async function startSubgraph({ typeDefs, resolvers, port, context, name }) {
  const server = new ApolloServer({
    schema: buildSubgraphSchema([{ typeDefs, resolvers }])
  });
  const { url } = await startStandaloneServer(server, {
    listen: { port, host: '0.0.0.0' },
    context
  });
  console.log(`${name} ready at ${url}`);
  return { url, stop: () => server.stop() };
}
