# Copyright 2026 Benjamin Saiz
# SPDX-License-Identifier: Apache-2.0

# Static binary alone on scratch. Base image pinned by digest; bump tag and digest together. The
# build stage runs on the builder platform and cross-compiles (no emulation).
FROM --platform=$BUILDPLATFORM docker.io/library/golang:1.27.4-alpine@sha256:70bd7ddea8b6cbe5d6943cde279d6b67feb10cc924fb9100d1d8757c1575b280 AS build
WORKDIR /src
COPY go.mod go.sum ./
RUN go mod download
COPY cmd ./cmd
COPY internal ./internal
COPY LICENSE NOTICE ./
COPY scripts/collect-licenses.sh ./scripts/
# No .git in the context: version and commit come as arguments.
ARG VERSION=dev
ARG REVISION=
ARG TARGETOS TARGETARCH
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH go build -trimpath -buildvcs=false \
      -ldflags "-s -w -X main.version=${VERSION} -X main.revision=${REVISION}" -o /out/nut-exporter ./cmd/nut-exporter
# Licence and notice files of everything compiled in: this project, the Go standard library and
# each module (scripts/collect-licenses.sh fails on a module without one).
RUN mkdir -p /out/licenses/nut-exporter /out/licenses/go && cp LICENSE NOTICE /out/licenses/nut-exporter/ \
 && cp "$(go env GOROOT)/LICENSE" /out/licenses/go/ \
 && GOOS=$TARGETOS GOARCH=$TARGETARCH sh scripts/collect-licenses.sh ./cmd/nut-exporter /out/licenses

# No shell, no library, no TLS. Runs as nobody (65534): the configuration file must be readable
# by that UID.
FROM scratch
ARG VERSION=dev
ARG REVISION=
LABEL org.opencontainers.image.title="nut-exporter" \
      org.opencontainers.image.description="Prometheus exporter for Network UPS Tools (upsd)" \
      org.opencontainers.image.source="https://github.com/DisasteR/nut-exporter" \
      org.opencontainers.image.licenses="Apache-2.0" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${REVISION}"
COPY --from=build /out/nut-exporter /nut-exporter
COPY --from=build /out/licenses /licenses
USER 65534:65534
EXPOSE 9199
ENTRYPOINT ["/nut-exporter"]
