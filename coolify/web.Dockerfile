# Caddy edge for Coolify with the UI build and in-app docs baked in. Replaces the upstream
# one-shot `ui` container + ui_dist volume + bind-mounted Caddyfile, none of which suit Coolify
# (it does not ship repository files to bind mounts). Build context: repository root.
# The two build stages mirror ui/Dockerfile; keep them in step when merging upstream.
FROM oven/bun:1-alpine AS deps
WORKDIR /app
COPY package.json bun.lock ./
COPY worker-engine/package.json worker-engine/package.json
COPY ui/package.json ui/package.json
RUN bun install --frozen-lockfile --filter ui
COPY scripts/ui-dependency-graph.ts scripts/ui-dependency-graph.ts
RUN bun scripts/ui-dependency-graph.ts

FROM deps AS build
COPY ui/ ui/
WORKDIR /app/ui
ENV VITE_API_URL=/api
RUN bun run build

FROM caddy:2.11-alpine@sha256:d8542f48d34a9cf4e4c11a478865229840e87e4c96ea3f439101f31a5d35f75f
COPY Caddyfile.selfhost /etc/caddy/Caddyfile.selfhost
COPY coolify/Caddyfile /etc/caddy/Caddyfile
COPY ui/public /srv/studio-docs
COPY --from=build /app/ui/dist /projects/somic
EXPOSE 80
