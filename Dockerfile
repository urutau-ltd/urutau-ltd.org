# syntax=docker/dockerfile:1
#
# v2: Emacs publishes the Org sources, Deno builds the client with Vite, and
# the runtime image only serves public/ with server.ts.  The builder is Debian
# because Emacs is not available in the Deno Alpine image.
#
# === BUILD STAGE ===
FROM docker.io/library/debian:stable-slim AS builder

ENV DEBIAN_FRONTEND=noninteractive
ENV DENO_INSTALL=/deno-dir
ENV PATH=/deno-dir/bin:$PATH
WORKDIR /srv

RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        ca-certificates curl unzip make emacs-nox libstdc++6 && \
    rm -rf /var/lib/apt/lists/* && \
    curl -fsSL https://deno.land/install.sh | sh -s -- -y

COPY . .

RUN deno install --allow-scripts && \
    deno task publish && \
    deno task build

# === RUNTIME STAGE ===
FROM docker.io/denoland/deno:alpine-2.9.8

WORKDIR /srv

ENV DENO_DIR=/deno-dir
ENV URUTAU_PORT=8000

COPY --from=builder /srv/public ./public
COPY --from=builder /srv/server.ts .
COPY --from=builder /srv/deno.json .
COPY --from=builder /deno-dir /deno-dir

RUN chown -R deno:deno /srv /deno-dir

USER deno

ENV TERM=xterm-256color
ENV DENO_NO_UPDATE_CHECK=disable

LABEL org.opencontainers.image.authors="Urutaú Limited"
LABEL org.opencontainers.image.title="urutau-ltd.org"
LABEL org.opencontainers.image.licenses="AGPL-v3.0+"
LABEL org.opencontainers.image.url=https://sl.urutau-ltd.org/urutau-ltd.org/
LABEL org.opencontainers.image.source=https://sl.urutau-ltd.org/urutau-ltd.org/
LABEL org.opencontainers.image.description="Main website container image"
LABEL org.opencontainers.image.vendor="Urutaú Limited."
LABEL org.opencontainers.image.version="v2.0.0-rain-dances"

CMD ["deno", "task", "serve"]
