# Imagem única do Arremate: PostgreSQL + Redis + API + nginx (front, fotos e proxy da API).
#   docker build -t arremate .

# ---------- Front-end ----------
FROM node:24-alpine3.24 AS app
WORKDIR /build
COPY app/package.json app/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY app/ ./
# O caminho do site só é conhecido ao iniciar o container (BASE_PATH).
# O build usa um marcador, que o entrypoint troca pelo valor real.
RUN VITE_BASE_PATH=/__BASE_PATH__/ npm run build

# ---------- API ----------
FROM node:24-alpine3.24 AS api
WORKDIR /build
# O Prisma escolhe os binários dele pela versão do OpenSSL instalada.
RUN apk add --no-cache openssl
# O prisma generate (postinstall) não conecta no banco; a URL só precisa existir.
ENV DATABASE_URL=postgresql://build@localhost/build
COPY api/package.json api/package-lock.json api/prisma.config.ts ./
COPY api/src/prisma ./src/prisma
RUN npm ci --no-audit --no-fund
COPY api/ ./
RUN npm run build && npm prune --omit=dev --no-audit --no-fund

# ---------- Imagem final ----------
FROM node:24-alpine3.24
# postgresql17: trocar a versão principal exige migrar os dados (pg_dump / pg_restore).
# postgresql17-contrib: extensão unaccent, usada na busca.
RUN apk add --no-cache bash su-exec openssl nginx redis postgresql17 postgresql17-contrib

WORKDIR /app/api
COPY --from=api /build/package.json /build/prisma.config.ts ./
COPY --from=api /build/node_modules ./node_modules
COPY --from=api /build/src/prisma ./src/prisma
COPY --from=api /build/dist ./dist
COPY --from=app /build/dist /app/web-template
COPY deploy/nginx.conf /app/nginx.conf.template
COPY deploy/entrypoint.sh /usr/local/bin/arremate
COPY deploy/seed.sh /usr/local/bin/seed

# Os bancos só escutam dentro do container. Os limites do leilão (AUCTION_*, ITEM_*...) também
# podem ser passados como variáveis: os valores padrão estão em api/src/config/env.ts.
ENV NODE_ENV=production \
    BASE_PATH="" \
    PORT=3333 \
    DATABASE_URL="postgresql://leilao@127.0.0.1:5432/leilao?schema=public" \
    DATABASE_POOL_MAX=5 \
    REDIS_URL=redis://127.0.0.1:6379 \
    UPLOADS_DIR=/data/uploads \
    PRISMA_HIDE_UPDATE_MESSAGE=1 \
    CHECKPOINT_DISABLE=1

EXPOSE 80
# Tudo que precisa ser guardado: postgres/, redis/, uploads/ e jwt_secret.
VOLUME /data

STOPSIGNAL SIGTERM
# Passa pelo nginx, pela API, pelo PostgreSQL e pelo Redis de uma vez.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --start-interval=2s \
  CMD wget -q -O /dev/null "$(cat /run/arremate/health-url)"

ENTRYPOINT ["arremate"]
