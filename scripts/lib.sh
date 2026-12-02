#!/usr/bin/env bash
# Funções comuns às demonstrações. Cada comando executado é impresso com
# "$" e a sua saída real é gravada em outputs/.
set -euo pipefail
export MSYS_NO_PATHCONV=1   # Git Bash no Windows: não converter caminhos

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$RAIZ"
NO="${NO:-cassandra}"       # serviço do compose em que os comandos rodam
KS=inmet
DADOS=/var/lib/cassandra/data
SAIDA=/dev/null

# Executa no contêiner, sem eco (uso interno).
dentro() {
  docker compose exec -T -u cassandra "$NO" bash -c \
    "export PATH=\$PATH:/opt/cassandra/tools/bin HOME=/tmp; $1" 2>&1 | tr -d '\r'
}

emite() { printf '%s\n' "$*" | tee -a "$SAIDA"; }

# iniciar <arquivo> <título> <pergunta>
iniciar() {
  SAIDA="$RAIZ/outputs/$1"
  mkdir -p "$RAIZ/outputs"; : > "$SAIDA"
  emite "=============================================================="
  emite "$2"
  emite "Pergunta: $3"
  emite "Data:     $(date '+%Y-%m-%d %H:%M:%S %z')"
  emite "Versão:   Cassandra $(dentro "cassandra -v" | tail -1) (imagem $(docker compose images -q "$NO" | head -1 | cut -c1-12))"
  emite "Nó:       $NO (docker compose)"
  emite "=============================================================="
}

passo() { emite ""; emite "### $*"; }
nota()  { emite "# $*"; }

# Executa um comando no contêiner e grava comando + saída.
run() {
  emite ""; emite "[$NO] \$ $1"
  dentro "$1" | tee -a "$SAIDA" || emite "(código de saída diferente de zero)"
}

# Executa CQL no contêiner e grava o CQL + saída.
cql() {
  emite ""; emite "[$NO] cqlsh> $1"
  printf '%s\n' "$1" | docker compose exec -T -u cassandra -e HOME=/tmp "$NO" cqlsh 2>&1 \
    | tr -d '\r' | tee -a "$SAIDA" || emite "(código de saída diferente de zero)"
}

# Executa um comando no host e grava comando + saída.
host() {
  emite ""; emite "[host] \$ $1"
  bash -c "$1" 2>&1 | tr -d '\r' | tee -a "$SAIDA" || emite "(código de saída diferente de zero)"
}

espera_no() { # espera o nó responder CQL
  local i
  for i in $(seq 1 120); do
    if docker compose exec -T -u cassandra -e HOME=/tmp "$NO" cqlsh -e 'SELECT release_version FROM system.local' >/dev/null 2>&1; then return 0; fi
    sleep 2
  done
  echo "ERRO: $NO não respondeu a tempo" >&2; return 1
}

# Recria o keyspace e a tabela central da aula, sem snapshots nem arquivos antigos.
recria_esquema() {
  cql "DROP KEYSPACE IF EXISTS $KS;"
  dentro "rm -rf $DADOS/$KS"
  cql "CREATE KEYSPACE $KS WITH replication = {'class':'SimpleStrategy','replication_factor':1};
CREATE TABLE $KS.leituras (
  estacao text, dia date, hora int, temp double,
  PRIMARY KEY ((estacao, dia), hora)
) WITH CLUSTERING ORDER BY (hora ASC) AND compaction = {'class':'SizeTieredCompactionStrategy'};"
}

dir_tabela() { dentro "ls -d $DADOS/$KS/$1-*" | tail -1; }

# carrega <estações> <dias> [desvio] [semente]: carga sintética, uma mutação por linha.
carrega() {
  run "python3 /scripts/leituras.py $* > /tmp/carga.csv && wc -l < /tmp/carga.csv && cqlsh -e \"COPY $KS.leituras (estacao,dia,hora,temp) FROM '/tmp/carga.csv' WITH HEADER=false AND MINBATCHSIZE=1 AND MAXBATCHSIZE=1\" 2>&1 | tr '\r' '\n' | tail -1"
}
