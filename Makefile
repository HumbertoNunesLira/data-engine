SHELL := bash
PANDOC := pandoc/typst@sha256:a4638042e306ab37439a44428383b687c9bc9f4f21fc68f8006e0d9bf9dc624a

.PHONY: all up down clean d1 d2 d3 d3-cluster d4 d5 d6 pdf

all:            ## do zero: apaga volumes e executa D1 a D6
	bash run_all.sh
up:
	docker compose up -d --wait
d1 d2 d3 d4 d5 d6:
	bash scripts/$@.sh
d3-cluster:
	bash scripts/d3_cluster.sh
pdf:            ## gera relatorio/relatorio.pdf a partir do .md (Pandoc em contêiner)
	MSYS_NO_PATHCONV=1 docker run --rm -v "$$(pwd -W 2>/dev/null || pwd)/relatorio:/data" $(PANDOC) relatorio.md -o relatorio.pdf 	  --pdf-engine=typst -V papersize=a4 -V margin.x=2.2cm -V margin.y=2cm -V fontsize=10pt -V lang=pt
down:
	docker compose --profile '*' down
clean:          ## remove também os volumes
	docker compose --profile '*' down -v --remove-orphans
