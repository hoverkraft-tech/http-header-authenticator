FROM golang:1.27-alpine@sha256:8a75a689dd0c842764e6df05ff6d8a06fd2c2824f3668352f747bef28e6b39fa AS builder
WORKDIR /go/src/app
COPY go.* .
RUN --mount=type=cache,target=/go/pkg/mod \
    go mod download && go mod verify
COPY src/ .
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    CGO_ENABLED=0 go build -mod=readonly -trimpath -o /go/bin/http-header-authenticator ./...

FROM alpine:3.25@sha256:deacde40308b959536d03736c06b3d40e090189155a25fe244ec5c606cf9dc2e
RUN addgroup -g 10001 app && adduser -D -u 10001 -G app app
COPY --from=builder /etc/ssl/certs/ca-certificates.crt /etc/ssl/certs/ca-certificates.crt
COPY --from=builder /go/bin/http-header-authenticator /usr/local/bin/http-header-authenticator
COPY --chmod=755 entrypoint.sh /entrypoint.sh
USER 10001:10001
EXPOSE 8080
ENV GIN_MODE=release
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 CMD ["wget", "-q", "--spider", "http://127.0.0.1:8080/health"]
ENTRYPOINT ["/entrypoint.sh"]
