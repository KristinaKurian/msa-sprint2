FROM golang:1.24-alpine AS build
WORKDIR /src
COPY go.mod main.go main_test.go ./
RUN mkdir -p /out && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /out/booking-service .

FROM alpine:3.22
COPY --from=build /out/booking-service /usr/local/bin/booking-service
USER 65532:65532
EXPOSE 8080
ARG APP_VERSION=v1
ENV APP_VERSION=${APP_VERSION} ENABLE_FEATURE_X=false ENABLE_TEST_FAILURE=false
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -q -T 2 -O /dev/null http://127.0.0.1:8080/health || exit 1
ENTRYPOINT ["/usr/local/bin/booking-service"]
