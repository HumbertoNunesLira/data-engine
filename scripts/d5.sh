#!/usr/bin/env bash
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
espera_no
iniciar d5_rum.txt "D5. Posição RUM" \
  "Quanto custam escrita (U), leitura (R) e espaço (M), em números?"

E=400; DIAS=10
N=$((E * DIAS * 24))       # linhas por rodada
L=21                       # bytes lógicos por linha: estacao(5) + dia(4) + hora(4) + temp(8)

wb() { dentro "awk '/^write_bytes/{print \$2}' /proc/\$(pgrep -x java)/io" | tail -1; }
# fase <rótulo> <N linhas> <wb antes> <wb depois>: bytes gravados pelo processo Java
fase() {
  emite "$(awk -v r="$1" -v n="$2" -v a="$3" -v b="$4" -v l=$L 'BEGIN{
    d=b-a; printf "RESULTADO %-28s write_bytes=%d", r, d;
    if(n>0) printf "  por linha=%.1f B  /%d B lógicos=%.2fx  /8 B (só temp)=%.2fx", d/n, l, d/n/l, d/n/8;
    print ""}')"
}
emite ""; emite "Linhas por rodada: $N. Tamanho lógico: $L B por linha (estacao 5 + dia 4 + hora 4 + temp 8)."
emite "write_bytes vem de /proc/<pid do java>/io (tudo que o processo mandou ao disco, inclusive ruído de fundo)."

passo "1. Ruído de fundo: nó ocioso por 30 s"
A=$(wb); sleep 30; B=$(wb)
fase "ocioso 30 s" 0 "$A" "$B"

passo "2. Carga base (versão 0) e flush"
recria_esquema
run "nodetool disableautocompaction $KS leituras"
carrega $E $DIAS 0
run "nodetool flush $KS leituras"
D=$(dir_tabela leituras)

passo "3. Amplificação de escrita: 4 rodadas de UPDATE (INSERT das mesmas chaves) + flush"
TOTAL_A=$(wb)
for k in 1 2 3 4; do
  A=$(wb); carrega $E $DIAS "$k"; B=$(wb)
  fase "update $k (commitlog)" "$N" "$A" "$B"
  run "nodetool flush $KS leituras"; C=$(wb)
  fase "flush $k (SSTable)" "$N" "$B" "$C"
done
TOTAL_B=$(wb)
fase "4 updates + 4 flushes" $((4 * N)) "$TOTAL_A" "$TOTAL_B"

passo "4. Espaço antes da compactação"
run "ls -l $D | grep Data.db"
run "nodetool tablestats $KS.leituras | grep -E 'SSTable count|Space used \(live\)|Number of partitions|Bloom filter (false|space)|Compression'"
ANT=$(dentro "du -sb $D | cut -f1" | tail -1)

passo "5. Amplificação de leitura ANTES: TRACING de uma leitura e filtro de Bloom"
TRACE='sstable|SSTable|Bloom|Key cache|memtable|Merged|Read [0-9]+ live|Partition index'
trace() { run "printf 'TRACING ON;\n%s\n' \"$1\" | cqlsh | grep -E '$TRACE|^ +[0-9]' | cut -c1-170"; }
nota "Leitura da partição inteira (dia inteiro da S0001): não pode parar cedo, funde as 5 SSTables"
trace "SELECT hora, temp FROM $KS.leituras WHERE estacao='S0001' AND dia='2026-01-01';"
nota "Leitura por chave completa: as SSTables são lidas da mais nova para a mais velha e a busca para quando a coluna já foi achada"
trace "SELECT temp FROM $KS.leituras WHERE estacao='S0001' AND dia='2026-01-01' AND hora=10;"
nota "Partição que só existe em uma SSTable (A320 gravada e descarregada agora):"
cql "INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9);"
run "nodetool flush $KS leituras"
trace "SELECT temp FROM $KS.leituras WHERE estacao='A320' AND dia='2026-11-12' AND hora=10;"
nota "A mesma partição A320 lida por inteiro: o filtro de Bloom descarta as 5 SSTables que não a contêm"
trace "SELECT hora, temp FROM $KS.leituras WHERE estacao='A320' AND dia='2026-11-12';"
nota "Partição inexistente: o filtro de Bloom descarta as SSTables."
trace "SELECT temp FROM $KS.leituras WHERE estacao='X999' AND dia='2026-11-12' AND hora=10;"
run "nodetool tablehistograms $KS leituras | head -12"

passo "6. Amplificação de escrita da compactação"
A=$(wb); run "nodetool compact $KS leituras"; B=$(wb)
fase "compactação" "$N" "$A" "$B"
fase "4 updates+flushes+compactação" $((4 * N)) 0 $((TOTAL_B - TOTAL_A + B - A))
run "nodetool compactionhistory | grep -E 'leituras|compacted_at' | head -3"

passo "7. DEPOIS: espaço e leitura"
run "ls -l $D | grep Data.db"
DEP=$(dentro "du -sb $D | cut -f1" | tail -1)
trace "SELECT hora, temp FROM $KS.leituras WHERE estacao='S0001' AND dia='2026-01-01';"
trace "SELECT temp FROM $KS.leituras WHERE estacao='S0001' AND dia='2026-01-01' AND hora=10;"
run "nodetool tablestats $KS.leituras | grep -E 'SSTable count|Space used \(live\)'"

emite ""
emite "$(awk -v n=$N -v l=$L -v a="$ANT" -v d="$DEP" 'BEGIN{lo=n*l;
  printf "RESULTADO espaço: lógico=%d B  antes=%d B (%.2fx)  depois=%d B (%.2fx)\n", lo, a, a/lo, d, d/lo}')"
