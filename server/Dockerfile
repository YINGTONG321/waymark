# syntax=docker/dockerfile:1

FROM golang:1.23-alpine AS builder
WORKDIR /src
COPY go.mod ./
COPY . .
RUN go mod tidy && CGO_ENABLED=0 GOOS=linux go build -trimpath -ldflags="-s -w" -o /out/waymarkd ./cmd/waymarkd

FROM alpine:3.21
RUN adduser -D -H -u 10001 waymark && mkdir -p /data && chown waymark:waymark /data
COPY --from=builder /out/waymarkd /usr/local/bin/waymarkd
USER waymark
VOLUME ["/data"]
EXPOSE 8080
ENV WAYMARK_LISTEN=":8080" \
    WAYMARK_DB_PATH="/data/waymark.db"
ENTRYPOINT ["/usr/local/bin/waymarkd"]
