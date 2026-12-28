#!/usr/bin/env bash
# Prepara a pasta /data e inicia PostgreSQL, Redis, API e nginx.
# Se um dos processos cair, o container para e o Docker reinicia tudo.
set -euo pipefail

DATA=/data
PGDATA="$DATA/postgres"
RUN=/run/arremate
log() { echo "==> $*"; }
die() { echo "ERRO: $*" >&2; exit 1; }

# ---------- Caminho do site ----------
# Aceita "arremate", "/arremate" e "/arremate/"; "" ou "/" é a raiz do domínio.
BASE_PATH="${BASE_PATH#/}"
BASE_PATH="${BASE_PATH%/}"
if [[ -n "$BASE_PATH" ]]; then
  [[ "$BASE_PATH" =~ ^[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*$ ]] \
    || die "BASE_PATH inválido: use só letras, números, '-', '_' e '/'"
  BASE_PATH="/$BASE_PATH"
fi
export BASE_PATH
export API_PUBLIC_PATH="$BASE_PATH/api"
export UPLOADS_PUBLIC_URL="$BASE_PATH/uploads"

log "Preparando o site em ${BASE_PATH:-/}"
rm -rf "$RUN"
mkdir -p "$RUN/web$BASE_PATH"
cp -r /app/web-template/. "$RUN/web$BASE_PATH/"
find "$RUN/web" -type f \( -name '*.html' -o -name '*.js' -o -name '*.css' \) \
  -exec sed -i "s|/__BASE_PATH__|$BASE_PATH|g" {} +
sed "s|/__BASE_PATH__|$BASE_PATH|g" /app/nginx.conf.template > "$RUN/nginx.conf"
echo "http://127.0.0.1$BASE_PATH/api/health" > "$RUN/health-url"

# ---------- Pasta de dados ----------
# Cada serviço roda com o próprio usuário. O find corrige arquivos copiados de um backup.
mkdir -p "$PGDATA" "$DATA/redis" "$DATA/uploads" /run/postgresql
chmod a+x "$DATA"
chown postgres:postgres /run/postgresql
find "$PGDATA" ! -user postgres -exec chown postgres:postgres {} +
find "$DATA/redis" ! -user redis -exec chown redis:redis {} +
find "$DATA/uploads" ! -user node -exec chown node:node {} +
chmod 700 "$PGDATA" "$DATA/redis"

# O segredo do JWT é gerado na primeira execução e guardado junto dos dados.
if [[ -z "${JWT_SECRET:-}" ]]; then
  if [[ ! -s "$DATA/jwt_secret" ]]; then
    log "Gerando o segredo do JWT"
    (umask 077 && openssl rand -hex 48 > "$DATA/jwt_secret")
  fi
  JWT_SECRET="$(cat "$DATA/jwt_secret")"
fi
export JWT_SECRET

if [[ ! -s "$PGDATA/PG_VERSION" ]]; then
  log "Criando o banco de dados"
  # Cria ao lado e renomeia: se for interrompido no meio, a próxima execução recomeça do zero.
  rm -rf "$PGDATA.new"
  install -d -o postgres -g postgres -m 700 "$PGDATA.new"
  # Sem senha ("trust") porque o PostgreSQL só escuta dentro do container.
  su-exec postgres initdb -D "$PGDATA.new" -U leilao --auth=trust \
    --encoding=UTF8 --locale=C.UTF-8 --no-instructions > /dev/null
  rmdir "$PGDATA" || die "$PGDATA tem arquivos, mas não é um banco do PostgreSQL"
  mv "$PGDATA.new" "$PGDATA"
fi

# ---------- Processos ----------
pg='' redis='' api='' nginx=''

stop() { # <sinal> <pid>
  [[ -n "$2" ]] || return 0
  kill "-$1" "$2" 2>/dev/null || true
  wait "$2" 2>/dev/null || true
}
shutdown() {
  trap '' TERM INT
  # A API sai antes dos bancos. SIGINT é o desligamento rápido e seguro do PostgreSQL.
  stop TERM "$nginx"
  stop TERM "$api"
  stop TERM "$redis"
  stop INT "$pg"
}
trap 'log "Encerrando"; exit 0' TERM INT
trap shutdown EXIT

wait_for() { # <nome> <pid> <comando...>
  local name="$1" pid="$2"
  shift 2
  until "$@" > /dev/null 2>&1; do
    kill -0 "$pid" 2>/dev/null || die "$name não iniciou, veja os logs acima"
    sleep 0.3
  done
}

log "Iniciando o PostgreSQL"
# Ajustado para um servidor pequeno (1 vCPU / 1 GB). A API usa um pool de 5 conexões.
su-exec postgres postgres -D "$PGDATA" \
  -c listen_addresses=127.0.0.1 \
  -c timezone=UTC \
  -c shared_buffers=64MB \
  -c effective_cache_size=192MB \
  -c work_mem=2MB \
  -c maintenance_work_mem=32MB \
  -c max_connections=20 \
  -c wal_buffers=4MB \
  -c max_wal_size=256MB &
pg=$!

log "Iniciando o Redis"
# Durante a disputa os lances vivem SÓ no Redis: AOF com fsync a cada segundo, sem snapshot RDB.
# noeviction: melhor recusar escrita do que apagar uma sala.
su-exec redis redis-server --bind 127.0.0.1 --dir "$DATA/redis" --save "" \
  --appendonly yes --appendfsync everysec \
  --maxmemory 48mb --maxmemory-policy noeviction &
redis=$!

wait_for PostgreSQL "$pg" pg_isready -q -h 127.0.0.1 -U leilao -d postgres
wait_for Redis "$redis" bash -c '[[ "$(redis-cli ping)" == PONG ]]'

if [[ "$(psql -h 127.0.0.1 -U leilao -d postgres -tAc "SELECT 1 FROM pg_database WHERE datname = 'leilao'")" != 1 ]]; then
  createdb -h 127.0.0.1 -U leilao leilao
fi

log "Atualizando as tabelas do banco"
su-exec node node_modules/.bin/prisma migrate deploy

log "Iniciando a API"
su-exec node node --max-old-space-size=200 dist/server.js &
api=$!

log "Iniciando o nginx"
nginx -c "$RUN/nginx.conf" -g 'daemon off;' &
nginx=$!

status=0
wait -n "$pg" "$redis" "$api" "$nginx" || status=$?
die "um dos processos parou (código $status), encerrando o container"
