FROM node:26-trixie-slim AS build

WORKDIR /app
COPY package*.json ./
RUN npm ci

COPY tsconfig.json ./
COPY src ./src

RUN npm run build && npm prune --omit=dev


FROM gcr.io/distroless/nodejs26-debian13:nonroot AS runtime

ENV NODE_ENV=production
ENV PATH="/nodejs/bin:${PATH}"

WORKDIR /app

COPY --from=build --chown=65532:65532 /app/node_modules ./node_modules
COPY --from=build --chown=65532:65532 /app/dist ./dist
COPY --chown=65532:65532 package.json ./
COPY --chown=65532:65532 migrations ./migrations

USER 65532:65532

EXPOSE 8080

HEALTHCHECK --interval=10s --timeout=4s --start-period=10s --retries=3 CMD ["node","-e","fetch('http://127.0.0.1:8080/healthz').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"]

ENTRYPOINT []
CMD ["node","dist/server.js"]
