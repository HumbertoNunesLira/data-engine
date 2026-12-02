#!/usr/bin/env bash
# D3, parte 2: réplicas e níveis de consistência (perfil "cluster", 3 nós).
NO=cass1
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

docker compose --profile single stop cassandra >/dev/null 2>&1 || true   # libera memória
docker compose --profile cluster up -d --wait cass1 cass2 cass3 2>&1 | tail -3
espera_no
iniciar d3_cluster_consistencia.txt "D3 (cluster). Réplicas e níveis de consistência" \
  "Com RF=3, o que muda entre ler com ONE e com QUORUM quando uma réplica perdeu a escrita?"

# cqlsh em um nó específico (usa o próprio nó como coordenador)
em() { local velho=$NO; NO=$1; cql "$2"; NO=$velho; }
espera() { local velho=$NO; NO=$1; espera_no; NO=$velho; }
estado() { # estado <nó> <UN|DN> <quantos>: espera o nodetool status de cass1 mostrar
  local i; for i in $(seq 1 60); do
    [ "$(dentro "nodetool status" | grep -c "^$1 ")" = "$2" ] && return 0; sleep 2
  done; echo "ERRO: estado $1=$2 não atingido" >&2; return 1; }

SEL="SELECT temp, WRITETIME(temp) AS carimbo FROM $KS.leituras WHERE estacao='A320' AND dia='2026-11-12' AND hora=10;"

passo "1. Três nós e keyspace com RF=3 (sem hints e sem read repair, para isolar o efeito)"
estado UN 3
run "nodetool status"
for n in cass1 cass2 cass3; do NO=$n; run "nodetool disablehandoff && nodetool statushandoff"; done; NO=cass1
cql "DROP KEYSPACE IF EXISTS $KS;"
cql "CREATE KEYSPACE $KS WITH replication = {'class':'SimpleStrategy','replication_factor':3};
CREATE TABLE $KS.leituras (
  estacao text, dia date, hora int, temp double,
  PRIMARY KEY ((estacao, dia), hora)
) WITH read_repair = 'NONE' AND speculative_retry = 'NONE';"
cql "CONSISTENCY ALL;
INSERT INTO $KS.leituras (estacao, dia, hora, temp) VALUES ('A320', '2026-11-12', 10, 27.9);"
run "nodetool getendpoints $KS leituras A320:2026-11-12"

passo "2. cass3 sai do ar e a escrita de 28.4 acontece em QUORUM (2 de 3 réplicas)"
emite ""; emite "[host] \$ docker compose stop cass3"
docker compose --profile cluster stop cass3 2>&1 | tr -d '\r' | tee -a "$SAIDA"
estado DN 1
run "nodetool status"
cql "CONSISTENCY QUORUM;
UPDATE $KS.leituras SET temp = 28.4 WHERE estacao='A320' AND dia='2026-11-12' AND hora=10;"

passo "3. Com um nó fora do ar: ONE e QUORUM respondem; ALL não"
cql "CONSISTENCY ONE;
$SEL"
cql "CONSISTENCY QUORUM;
$SEL"
cql "CONSISTENCY ALL;
$SEL"

passo "4. cass3 volta sem a escrita: ONE depende da réplica que o coordenador escolhe"
emite ""; emite "[host] \$ docker compose start cass3"
docker compose --profile cluster start cass3 2>&1 | tr -d '\r' | tee -a "$SAIDA"
espera cass3; estado UN 3
nota "20 leituras com ONE e 20 com QUORUM por coordenador (contagem por valor lido):"
amostra() { # amostra <nó> <nível>
  local velho=$NO; NO=$1
  run "{ echo 'CONSISTENCY $2;'; for i in \$(seq 20); do echo \"$SEL\"; done; } | cqlsh | awk '\$1 ~ /^2[78]\./ {print \$1}' | sort | uniq -c"
  NO=$velho; }
for n in cass1 cass2 cass3; do amostra $n ONE; done
for n in cass1 cass2 cass3; do amostra $n QUORUM; done
nota "Uma leitura ONE com TRACING, para ver qual réplica respondeu:"
em cass3 "CONSISTENCY ONE;
TRACING ON;
$SEL"

passo "5. Só a réplica desatualizada no ar: ONE responde o valor velho, QUORUM se recusa"
emite ""; emite "[host] \$ docker compose stop cass1 cass2"
docker compose --profile cluster stop cass1 cass2 2>&1 | tr -d '\r' | tee -a "$SAIDA"
NO=cass3; for i in $(seq 1 60); do [ "$(dentro "nodetool status" | grep -c '^DN ')" = 2 ] && break; sleep 2; done
em cass3 "CONSISTENCY ONE;
$SEL"
em cass3 "CONSISTENCY QUORUM;
$SEL"

passo "6. cass1 e cass2 voltam: QUORUM enxerga 28.4"
emite ""; emite "[host] \$ docker compose start cass1 cass2"
docker compose --profile cluster start cass1 cass2 2>&1 | tr -d '\r' | tee -a "$SAIDA"
espera cass1; espera cass2; NO=cass1; estado UN 3
em cass3 "CONSISTENCY QUORUM;
$SEL"

passo "7. Reparo: nodetool repair alinha as réplicas e ONE passa a ler 28.4 em todas"
run "nodetool repair -full $KS leituras | tail -3"
for n in cass1 cass2 cass3; do amostra $n ONE; done

docker compose --profile cluster stop >/dev/null 2>&1
docker compose --profile single start cassandra >/dev/null 2>&1
NO=cassandra; espera_no
