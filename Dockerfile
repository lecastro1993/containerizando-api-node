# syntax=docker/dockerfile:1.7

FROM node:22.23.2-alpine AS dev

WORKDIR /app
ENV NODE_ENV=development
RUN chown node:node /app
USER node

COPY --chown=node:node package.json package-lock.json ./
RUN --mount=type=cache,target=/home/node/.npm,uid=1000,gid=1000,sharing=locked \
    npm ci

COPY --chown=node:node tsconfig.json ./
COPY --chown=node:node src ./src

CMD ["npm", "run", "dev"]

FROM dev AS build

RUN npm run build

FROM node:22.23.2-alpine AS production

ARG VERSION=1.0.0
LABEL org.opencontainers.image.title="flags-api" \
      org.opencontainers.image.description="API de feature flags Node.js + TypeScript" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.source="https://github.com/devfullcycle/fc4-desafio-docker-node-api"

WORKDIR /app
ENV NODE_ENV=production
RUN apk upgrade --no-cache && chown node:node /app
USER root

COPY --chown=node:node package.json package-lock.json ./
RUN --mount=type=cache,target=/home/node/.npm,uid=1000,gid=1000,sharing=locked \
    npm ci --omit=dev && \
    npm install --omit=dev --no-save --package-lock=false body-parser@2.4.0 proxy-addr@2.0.8 && \
    npm cache clean --force && \
    rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

USER node

COPY --from=build --chown=node:node /app/dist ./dist

HEALTHCHECK --interval=10s --timeout=5s --start-period=15s --retries=5 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"

CMD ["node", "dist/server.js"]
