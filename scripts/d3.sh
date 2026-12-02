#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
espera_no
iniciar d3_concorrencia_versoes.txt "D3. Concorrência e versões" \
  "Sessões A e B (27.9 -> 28.4): o que B vê, onde fica a versão antiga, o que acontece com dois escritores?"

SEL="SELECT estacao, hora, temp, WRITETIME(temp) AS carimbo FROM $KS.leituras WHERE estacao='A320' AND dia='2026-11-12' AND hora=10;"
agora_us() { dentro "date +%s%6N" | tail -1; }

passo "1. Estado inicial e primeira SSTable"
recria_esquema
run "nodetool disableautocompaction $KS leituras"
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9);"
run "nodetool flush $KS leituras"

passo "2. B lê antes da escrita de A"
nota "Sessão B:"
cql "$SEL"

passo "3. A escreve 28.4 (sem ler o valor antigo) e B lê de novo"
nota "Sessão A:"
cql "UPDATE $KS.leituras SET temp = 28.4 WHERE estacao='A320' AND dia='2026-11-12' AND hora=10;"
nota "Sessão B:"
cql "$SEL"

passo "4. Onde ficou o 27.9? Flush da nova versão e sstabledump das duas SSTables"
run "nodetool flush $KS leituras"
D=$(dir_tabela leituras)
run "for f in $D/*-Data.db; do echo \$(basename \$f); sstabledump -d \$f; done"
nota "As duas versões coexistem no disco, em SSTables diferentes; a leitura as funde e fica com o maior carimbo."

passo "5. Dois escritores: o maior carimbo vence, sem erro, seja qual for a ordem de chegada"
cql "TRUNCATE $KS.leituras;"
T=$(agora_us)
nota "Carimbos: A = $T, B = $((T + 1000000)). B chega primeiro; A chega depois, com carimbo menor."
nota "Sessão B:"
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 28.4) USING TIMESTAMP $((T + 1000000));"
nota "Sessão A:"
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9) USING TIMESTAMP $T;"
cql "$SEL"

passo "6. Armadilha do relógio atrasado (Figura 14): relógio de A 100 s atrasado"
cql "TRUNCATE $KS.leituras;"
T=$(agora_us)
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9) USING TIMESTAMP $T;"
nota "A escreve DEPOIS, mas com carimbo $((T - 100000000)) (100 s menor):"
cql "UPDATE $KS.leituras USING TIMESTAMP $((T - 100000000)) SET temp = 28.4 WHERE estacao='A320' AND dia='2026-11-12' AND hora=10;"
cql "$SEL"
nota "Nenhum erro e nenhum aviso: a escrita de A foi perdida."
run "nodetool flush $KS leituras"
D=$(dir_tabela leituras)
run "for f in $D/*-Data.db; do echo \$(basename \$f); sstabledump -d \$f; done"

passo "7. Remédio: escrita condicional (LWT)"
cql "TRUNCATE $KS.leituras;"
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9);"
nota "Sessão A (a condição vale):"
cql "UPDATE $KS.leituras SET temp = 28.4 WHERE estacao='A320' AND dia='2026-11-12' AND hora=10 IF temp = 27.9;"
nota "Sessão B (a condição não vale mais; a resposta traz o valor atual):"
cql "UPDATE $KS.leituras SET temp = 29.0 WHERE estacao='A320' AND dia='2026-11-12' AND hora=10 IF temp = 27.9;"
cql "$SEL"
nota "LWT não aceita carimbo escolhido pelo cliente (o carimbo vem da rodada de Paxos):"
cql "UPDATE $KS.leituras USING TIMESTAMP $((T - 100000000)) SET temp = 29.0 WHERE estacao='A320' AND dia='2026-11-12' AND hora=10 IF temp = 28.4;"
