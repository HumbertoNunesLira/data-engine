#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
espera_no
iniciar d4_limpeza.txt "D4. Limpeza (compactação)" \
  "Quem remove o que ficou velho? Antes e depois com números."

mede() { # fotografia numérica; $1 = gc_grace_seconds usado pelo sstablemetadata
  run "nodetool tablestats $KS.leituras | grep -E 'SSTable count|Space used \(live\)|Number of partitions|Droppable tombstone ratio|Memtable cell count'"
  run "du -sb $D | cut -f1; ls -l $D | grep -E 'Data.db'"
  run "for f in $D/*-Data.db; do echo \$(basename \$f): linhas=\$(sstabledump -d \$f | grep -c 'Row\[') tombstones=\$(sstabledump \$f | grep -c '\"deletion_info\"') \$(sstablemetadata -g $1 \$f | grep -i droppable); done"
}

passo "1. Preparação: compactação automática desligada, 4 cargas de atualização e 1 rodada de DELETE, com flush a cada uma"
recria_esquema
run "nodetool disableautocompaction $KS leituras"
for k in 0 1 2 3; do
  carrega 100 10 "$k" 42
  run "nodetool flush $KS leituras"
done
nota "DELETE de linhas: 20 estações x 10 dias x 24 h = 4800 tombstones de linha"
run "python3 -c \"
import datetime
for e in range(1,21):
  for d in range(10):
    for h in range(24):
      print(f\\\"DELETE FROM $KS.leituras WHERE estacao='S{e:04d}' AND dia='{datetime.date(2026,1,1)+datetime.timedelta(days=d)}' AND hora={h};\\\")
\" > /tmp/del.cql && wc -l < /tmp/del.cql && cqlsh -f /tmp/del.cql"
run "nodetool flush $KS leituras"
D=$(dir_tabela leituras)

passo "2. ANTES da compactação"
mede 864000

passo "3. Compactação com gc_grace_seconds padrão (864000 s = 10 dias): as versões velhas somem, as tombstones ficam"
run "nodetool compact $KS leituras"
run "nodetool compactionhistory | grep -E 'leituras|compacted_at' | head -5"
mede 864000

passo "4. gc_grace_seconds reduzido para 5 s: as tombstones passam a ser descartáveis (droppable)"
cql "ALTER TABLE $KS.leituras WITH gc_grace_seconds = 5;"
run "sleep 10"
mede 5

passo "5. Nova compactação: as tombstones somem de fato"
run "nodetool compact $KS leituras"
mede 5

passo "6. Contagem lógica final: S0001 apagada, S0021 intacta"
cql "SELECT COUNT(*) FROM $KS.leituras WHERE estacao='S0001' AND dia='2026-01-01';
SELECT COUNT(*) FROM $KS.leituras WHERE estacao='S0021' AND dia='2026-01-01';"
