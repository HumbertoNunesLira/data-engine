#!/usr/bin/env bash
# Executa D1 a D6 do zero: apaga contêineres e volumes do projeto e gera outputs/.
# SEM_CLUSTER=1 pula a parte de três nós.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
export MSYS_NO_PATHCONV=1
INICIO=$(date +%s)
docker compose --profile '*' down -v --remove-orphans
rm -f outputs/*.txt
docker compose up -d --wait
for d in d1 d2 d3; do bash "scripts/$d.sh"; done
if [ "${SEM_CLUSTER:-0}" != 1 ]; then bash scripts/d3_cluster.sh; fi
for d in d4 d5 d6; do bash "scripts/$d.sh"; done
FIM=$(date +%s)
echo
echo "Concluído em $(( (FIM - INICIO) / 60 )) min $(( (FIM - INICIO) % 60 )) s" | tee outputs/tempo_total.txt
