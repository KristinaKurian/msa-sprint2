FROM node:22-alpine

WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund
COPY shared ./shared
COPY booking-subgraph ./booking-subgraph
COPY hotel-subgraph ./hotel-subgraph
COPY promocode-subgraph ./promocode-subgraph
COPY apollo-gateway ./apollo-gateway
COPY test/live-check.js ./test/live-check.js
