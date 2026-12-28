#!/bin/sh
# Dados de demonstração, com o container rodando:
#   docker compose exec arremate seed [--sala]
cd /app/api || exit 1
# O seed não assina tokens; a variável só precisa existir para passar na validação.
export JWT_SECRET="${JWT_SECRET:-nao-usado-pelo-seed}"
exec su-exec node node dist/scripts/seed.js "$@"
