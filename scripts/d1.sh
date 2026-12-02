#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
espera_no
iniciar d1_estrutura_fisica.txt "D1. Estrutura física" \
  "Como a leitura (A320, 10h, temp = 27.9) fica armazenada?"

passo "1. Esquema: partição = estação + dia, clustering = hora"
recria_esquema
cql "DESCRIBE TABLE $KS.leituras;"

passo "2. Inserção da leitura central da aula (ainda na memtable e no commitlog)"
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9);"
D=$(dir_tabela leituras)
run "ls -l $D"
nota "Antes do flush ainda não existe SSTable no diretório da tabela."

passo "3. Flush: a memtable vira uma SSTable imutável"
run "nodetool flush $KS leituras"
run "ls -l $D"
run "cat $D/*-big-TOC.txt"

passo "4. Conteúdo da SSTable com sstabledump (partição, célula e timestamp)"
DATA=$(dentro "ls $D/*-Data.db" | tail -1)
run "sstabledump $DATA"
run "sstabledump -d $DATA"

passo "5. Metadados da SSTable"
run "sstablemetadata $DATA"

passo "6. Bytes do arquivo de dados (comprimido em chunks) e token da partição"
run "python3 -c \"d=open('$DATA','rb').read(); print(len(d),'bytes'); print(' '.join('%02x'%b for b in d)); print(''.join(chr(b) if 32<=b<127 else '.' for b in d))\""
cql "SELECT token(estacao, dia) AS token_particao, estacao, dia, hora, temp, WRITETIME(temp) AS carimbo FROM $KS.leituras;"
