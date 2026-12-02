#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
espera_no
iniciar d6_busca_vetorial_sai.txt "D6. Extensão: busca vetorial com SAI" \
  "Onde o índice mora? Ele é atualizado junto com o dado? (grave e busque imediatamente)"

BUSCA="SELECT estacao, dia, perfil, similarity_euclidean(perfil, [31.2, 62]) AS similaridade FROM $KS.dias ORDER BY perfil ANN OF [31.2, 62] LIMIT 4;"
TRACE='sstable|SSTable|SAI|index|Index|ANN|vector|memtable|Merged|live rows'
trace() { # trace da consulta + soma dos nós de grafo visitados
  local antes; antes=$(wc -l < "$SAIDA")
  run "printf 'TRACING ON;\n%s\n' \"$1\" | cqlsh | grep -iE '$TRACE|^ +[A-Z][0-9]+ ' | cut -c1-190"
  emite "RESULTADO $(tail -n +$((antes + 1)) "$SAIDA" | grep -oE '(Disk|Memory) based ANN initial.*visited [0-9]+' | awk '{n++; s+=$NF} END{printf "buscas ANN=%d (uma por índice: SSTable ou memtable), nós visitados=%d", n, s}')"
}
lista() { run "ls -l $D | awk '{print \$5, \$9}'"; }

passo "1. Tabela de perfis diários (Figura 19: [temperatura máxima, umidade]) e índice SAI"
cql "DROP KEYSPACE IF EXISTS $KS;"
dentro "rm -rf $DADOS/$KS"
cql "CREATE KEYSPACE $KS WITH replication = {'class':'SimpleStrategy','replication_factor':1};
CREATE TABLE $KS.dias (
  estacao text, dia date, perfil vector<float, 2>,
  PRIMARY KEY (estacao, dia)
);
CREATE INDEX dias_perfil ON $KS.dias (perfil) USING 'sai' WITH OPTIONS = {'similarity_function':'euclidean'};"
run "nodetool disableautocompaction $KS dias"
cql "INSERT INTO $KS.dias (estacao, dia, perfil) VALUES ('A320', '2026-11-05', [30.8, 65]);
INSERT INTO $KS.dias (estacao, dia, perfil) VALUES ('A320', '2026-10-02', [31.5, 60]);
INSERT INTO $KS.dias (estacao, dia, perfil) VALUES ('A320', '2026-10-20', [27.1, 84]);
INSERT INTO $KS.dias (estacao, dia, perfil) VALUES ('A320', '2026-08-15', [26.4, 88]);"
run "nodetool flush $KS dias"
D=$(dir_tabela dias)

passo "2. Onde o índice mora: componentes SAI ao lado da SSTable, com o mesmo prefixo"
lista
run "cat $D/*-TOC.txt"
cql "SELECT index_name, table_name, column_name, is_queryable FROM system_views.sai_column_indexes WHERE keyspace_name='$KS';"
nota "Busca com a pergunta de hoje, 12/nov = [31.2, 62], como na aula:"
cql "$BUSCA"
nota "similarity_euclidean = 1 / (1 + d^2), logo d = sqrt(1/s - 1). A aula dá 2.0 para 02/out e 3.0 para 05/nov:"
run "cqlsh -e \"$BUSCA\" | awk '\$1==\"A320\" {printf \"%s distancia=%.2f\n\", \$3, sqrt(1/\$NF - 1)}'"

passo "3. Grave e busque imediatamente (sem flush): o índice vem junto com o dado"
run "ls $D | grep -c SAI"
cql "INSERT INTO $KS.dias (estacao, dia, perfil) VALUES ('A320', '2026-11-12', [31.2, 62]);
$BUSCA"
run "ls $D | grep -c SAI"
nota "Nenhum arquivo novo: o dado e o vetor estão na memtable (e o índice em memória junto)."
trace "$BUSCA"

passo "4. Atualização e remoção também são refletidas na busca seguinte"
cql "UPDATE $KS.dias SET perfil = [31.2, 61.9] WHERE estacao='A320' AND dia='2026-10-20';
$BUSCA"
cql "DELETE FROM $KS.dias WHERE estacao='A320' AND dia='2026-10-20';
$BUSCA"
run "nodetool flush $KS dias"
lista

passo "5. Cada SSTable tem seu próprio índice: mais 4 cargas de 200 vetores, um flush por carga"
for k in 1 2 3 4; do
  run "python3 -c \"
import random
r=random.Random($k)
for i in range(200):
  print('INSERT INTO $KS.dias (estacao, dia, perfil) VALUES (\'S%04d\', \'2026-0%d-%02d\', [%.1f, %.1f]);' % (i, $k, 1+i%28, r.uniform(18,36), r.uniform(30,95)))
\" > /tmp/v.cql && cqlsh -f /tmp/v.cql && wc -l < /tmp/v.cql && nodetool flush $KS dias"
done
run "ls $D | grep -c -- '-big-Data.db'; ls $D | grep -c SAI"
trace "$BUSCA"

passo "6. Após a compactação: um índice só"
run "nodetool compact $KS dias"
run "ls $D | grep -c -- '-big-Data.db'; ls $D | grep -c SAI"
lista
trace "$BUSCA"
