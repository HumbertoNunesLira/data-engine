#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
espera_no
iniciar d2_escrita_durabilidade.txt "D2. Escrita e durabilidade" \
  "Qual log protege a escrita? O que sobrevive a um kill -9?"

CL=/var/lib/cassandra/commitlog
passo "1. Configuração do commitlog"
run "grep -E '^(commitlog_sync|commitlog_sync_period|commitlog_segment_size|commitlog_disk_access_mode|commitlog_total_space):' /etc/cassandra/cassandra.yaml"

passo "2. Commitlog antes da carga"
recria_esquema
run "nodetool flush"
run "ls -ls $CL; du -sk $CL"
nota "Os segmentos nascem com 32 MiB pré-alocados (arquivo esparso): o tamanho do ls não muda."
nota "O crescimento aparece no espaço realmente alocado (1a coluna do ls -ls e du)."

passo "3. Carga de 300 mil linhas (500 estações x 25 dias x 24 h), uma mutação por linha"
carrega 500 25
run "ls -ls $CL; du -sk $CL"

passo "4. Flush da carga, para que só as próximas linhas dependam do commitlog"
run "nodetool flush $KS"
D=$(dir_tabela leituras)
run "ls $D | grep Data.db"
run "ls -ls $CL; du -sk $CL"

passo "5. Três linhas da A320 gravadas SEM flush"
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9);
INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 11, 28.6);
INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 12, 29.3);"
run "ls $D | grep Data.db"
run "nodetool tablestats $KS.leituras | grep -E 'SSTable count|Memtable cell count|Memtable switch count'"
nota "As SSTables são as mesmas do passo 4: as três linhas só existem na memtable e no commitlog."
run "for f in $D/*-Data.db; do echo \$(basename \$f): \$(sstabledump -d \$f | grep -c '^\[A320'); done"

passo "6. kill -9 no processo Java, de dentro do contêiner"
run "ps -eo pid,comm"
CID=$(docker compose ps -aq "$NO")
emite ""; emite "[$NO] \$ date '+%F %T'; kill -9 \$(pgrep -x java)"
docker compose exec -T "$NO" bash -c 'date "+%F %T"; kill -9 $(pgrep -x java)' 2>&1 | tr -d '\r' | tee -a "$SAIDA" || true
for i in $(seq 1 30); do [ "$(docker inspect -f '{{.State.Running}}' "$CID")" = false ] && break; sleep 1; done
host "docker inspect -f 'estado={{.State.Status}} codigo_saida={{.State.ExitCode}} OOM={{.State.OOMKilled}}' $CID"
nota "Código 137 = 128 + 9 (SIGKILL). O volume com o commitlog permanece."

passo "7. Novo início e replay do commitlog"
MARCO=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
emite ""; emite "[host] \$ docker compose start $NO"
docker compose start "$NO" 2>&1 | tr -d '\r' | tee -a "$SAIDA"
espera_no
host "docker logs --since $MARCO $CID 2>&1 | grep -E 'CommitLog(Reader)?.java|Flushing.java.*/$KS/' | head -20"

passo "8. Prova: os dados sobreviveram"
cql "SELECT estacao, dia, hora, temp, WRITETIME(temp) AS carimbo FROM $KS.leituras WHERE estacao='A320' AND dia='2026-11-12';"
run "ls $D | grep Data.db"
run "for f in $D/*-Data.db; do echo \$(basename \$f); sstabledump -d \$f | grep '^\[A320' || true; done"
cql "SELECT COUNT(*) FROM $KS.leituras WHERE estacao='S0001' AND dia='2026-01-01';"
