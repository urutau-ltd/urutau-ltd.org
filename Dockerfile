# syntax=docker/dockerfile:1
#
# v2: Emacs publishes the Org sources, Deno builds the client with Vite, and
# the runtime image only serves public/ with server.js.  The builder is Deno's
# Debian image, which carries the same Deno version as the runtime and lets apt
# install Emacs and Guile.
#
# === BUILD STAGE ===
FROM docker.io/denoland/deno:debian-2.9.8 AS builder

ENV DEBIAN_FRONTEND=noninteractive
WORKDIR /srv

RUN apt-get update && \
    apt-get install -y --no-install-recommends emacs-nox guile-3.0 guile-json ca-certificates && \
    rm -rf /var/lib/apt/lists/*

COPY . .

RUN deno install && \
    deno task publish && \
    deno task build && \
    deno task labels && \
    deno task verify

# === RUNTIME STAGE ===
FROM docker.io/denoland/deno:alpine-2.9.8

WORKDIR /srv

ENV URUTAU_PORT=8000
ENV URUTAU_HOST=0.0.0.0

COPY --from=builder /srv/public ./public
COPY --from=builder /srv/server.js .
COPY --from=builder /srv/deno.json .

RUN chown -R deno:deno /srv

USER deno

ENV TERM=xterm-256color
ENV DENO_NO_UPDATE_CHECK=1

LABEL org.opencontainers.image.authors="Urutaú Limited"
LABEL org.opencontainers.image.title="urutau-ltd.org"
LABEL org.opencontainers.image.licenses="AGPL-v3.0+"
LABEL org.opencontainers.image.url=https://sl.urutau-ltd.org/urutau-ltd.org/
LABEL org.opencontainers.image.source=https://sl.urutau-ltd.org/urutau-ltd.org/
LABEL org.opencontainers.image.description="Main website container image"
LABEL org.opencontainers.image.vendor="Urutaú Limited."
LABEL org.opencontainers.image.version="v2.2.0-rain-dances"

CMD ["deno", "task", "serve"]
