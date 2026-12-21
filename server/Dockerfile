# Site Capture server image. Build from the REPOSITORY ROOT (the server reads contracts/ and shared/ at run time):
#
#   docker build -f server/Dockerfile -t site-capture-server:$(git rev-parse --short HEAD) .
#
# Multi-stage: build (TypeScript -> dist/), production dependencies only, then a small runtime image that runs as the
# non-root "node" user. No settings or secrets are baked in: everything comes from the environment at run time
# (docs/DEPLOY.md). Pin the base image by digest when the hosting decision is made.

ARG NODE_IMAGE=node:22-bookworm-slim

# ---- 1. build: compile TypeScript
FROM ${NODE_IMAGE} AS build
WORKDIR /app/server
COPY server/package.json server/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY server/tsconfig.json ./
COPY server/src ./src
COPY server/scripts ./scripts
RUN npx tsc -p tsconfig.json

# ---- 2. deps: production dependencies only
FROM ${NODE_IMAGE} AS deps
WORKDIR /app/server
COPY server/package.json server/package-lock.json ./
RUN npm ci --omit=dev --no-audit --no-fund && npm cache clean --force

# ---- 3. runtime
FROM ${NODE_IMAGE}
ENV NODE_ENV=production \
    HOST=0.0.0.0 \
    PORT=8080 \
    DATA_DIR=/data
WORKDIR /app
# python3 runs the plan generator export after each finalize (tools/plangen_export/export.py, standard library only;
# docs/PLANGEN_HANDOFF.md, D-PG-1). No pip packages.
RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 \
 && rm -rf /var/lib/apt/lists/*
# Read at run time: contracts (errors, log events, stand-ins, schemas), the standard checklist, the Fable prompt, and
# the sample question file (used only by the question_source stand-in, which production refuses).
COPY contracts ./contracts
COPY shared/checklists/standard-v0.1.json ./shared/checklists/standard-v0.1.json
COPY samples/site_questions_SAMPLE_v2.json ./samples/site_questions_SAMPLE_v2.json
COPY tools/plangen_export/export.py ./tools/plangen_export/export.py
COPY server/package.json ./server/package.json
COPY server/src/checklist/prompt.md ./server/src/checklist/prompt.md
COPY --from=deps /app/server/node_modules ./server/node_modules
COPY --from=build /app/server/dist ./server/dist
# Server state (state.json: visits, sessions, alert history) lives in /data: mount a persistent volume there.
RUN mkdir -p /data && chown node:node /data
COPY --chmod=755 server/docker-entrypoint.sh /usr/local/bin/site-capture-entrypoint
# The container starts as root only so the entrypoint can make a host-mounted /data writable; the server itself always
# runs as "node" (the entrypoint drops root before starting it). Hosts that start containers as another user skip that.
WORKDIR /app/server
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD ["node", "-e", "fetch('http://127.0.0.1:'+(process.env.PORT||8080)+'/health').then(r=>process.exit(r.ok?0:1),()=>process.exit(1))"]
ENTRYPOINT ["site-capture-entrypoint"]
CMD ["node", "dist/src/index.js"]
