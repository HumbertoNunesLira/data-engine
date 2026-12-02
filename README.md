# Seu data engine por dentro: Apache Cassandra

Projeto individual da disciplina Big Data: conceitos e aplicações (GDCOC0098), UFPB, sobre a aula "Anatomia de data engines". Autor: Humberto Nunes de Lira, matrícula 20230014452. Demonstra, com saídas reais, como os conceitos da aula (`docs/aula.pdf`) aparecem dentro da Cassandra **5.0.9**.

## Pré-requisitos

- Docker com Docker Compose v2 (testado com Docker 28.5.1 e Compose v2.40.0, no Docker Desktop para Windows).
- Cerca de 5 GB de memória para o Docker (a parte de três nós usa 3 x 512 MB de heap).
- `bash` e, opcionalmente, `make`. No Windows, use o Git Bash.

Não é preciso instalar Cassandra, Java ou Python no host: `cqlsh`, `nodetool`, `sstabledump` e `sstablemetadata` rodam dentro do contêiner (as duas últimas ficam em `/opt/cassandra/tools/bin`).

## Como rodar tudo, do zero

```bash
make all            # ou: ./run_all.sh
```

O comando apaga os contêineres e volumes deste projeto, sobe a Cassandra, executa D1 a D6 e regrava `outputs/`. Tempo aproximado: 15 minutos para o nó único, mais 8 minutos para os três nós (na primeira execução, some o download da imagem). Para pular os três nós: `SEM_CLUSTER=1 ./run_all.sh`.

## Como rodar cada demonstração

Com o nó no ar (`make up`):

| Comando | Demonstração | Saída |
|---|---|---|
| `make d1` | Estrutura física (SSTable, `sstabledump`) | `outputs/d1_estrutura_fisica.txt` |
| `make d2` | Commitlog, `kill -9` e replay | `outputs/d2_escrita_durabilidade.txt` |
| `make d3` | Sessões A e B, relógio atrasado, LWT | `outputs/d3_concorrencia_versoes.txt` |
| `make d3-cluster` | Três nós: `ONE` x `QUORUM` | `outputs/d3_cluster_consistencia.txt` |
| `make d4` | Compactação e tombstones | `outputs/d4_limpeza.txt` |
| `make d5` | Amplificações (RUM) | `outputs/d5_rum.txt` |
| `make d6` | Busca vetorial com SAI | `outputs/d6_busca_vetorial_sai.txt` |

Cada script recria o keyspace e a tabela, então pode ser executado várias vezes. A demonstração `d3-cluster` para o nó único (por memória) e o religa no fim.

Para subir apenas o cluster de três nós: `docker compose --profile cluster up -d --wait`.

## Estrutura

```
docker-compose.yml   nó único (perfil padrão) e perfil "cluster" (3 nós)
run_all.sh, Makefile comando único
scripts/             lib.sh (registro das saídas), d1..d6, gerador de dados
outputs/             saídas reais, com data, versão e o comando de cada trecho
relatorio/           relatorio.md e relatorio.pdf
docs/aula.pdf        material da aula
```

## Relatório em PDF

`make pdf` gera `relatorio/relatorio.pdf` a partir do Markdown, com o Pandoc em contêiner (sem instalação no host).
