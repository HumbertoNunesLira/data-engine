---
title: "Seu data engine por dentro: Apache Cassandra"
subtitle: "Big Data: conceitos e aplicações (GDCOC0098), UFPB"
author: "Humberto Nunes de Lira, matrícula 20230014452"
---

# 1. Introdução e ambiente

Este relatório mostra, com saídas reais, como os conceitos da aula aparecem dentro da Cassandra. O engine é uma árvore LSM distribuída, ou seja, toda escrita é acrescentada e nada é corrigido no lugar (seção 05 da aula). Por isso, as seis demonstrações acompanham o caminho de um dado: ele nasce no commitlog e na memtable, vira SSTable, ganha versões, é limpo pela compactação e, por fim, é indexado.

O cenário é o da aula: a leitura da estação A320, às 10h, com temperatura 27.9, depois corrigida para 28.4. A tabela foi desenhada para a consulta, com chave de partição formada por estação e dia e com a hora como coluna de clustering. Usou-se a Cassandra 5.0.9 (imagem oficial, versão fixada no `docker-compose.yml`), em um nó, e um segundo cluster de três nós apenas para a parte de réplicas. Cada arquivo de `outputs/` registra data, versão e o comando que gerou cada trecho. Assim, os números das medições citados aqui estão nesses arquivos, e os que vêm da aula são indicados como tal.

# 2. D1: estrutura física

**Pergunta:** como a leitura (A320, 10h, 27.9) fica armazenada? (`outputs/d1_estrutura_fisica.txt`)

Antes do flush, o diretório da tabela estava vazio, pois o dado existia apenas na memtable e no commitlog. Depois de `nodetool flush`, surgiu uma SSTable com oito componentes, entre eles `Data.db` (53 bytes), `Index.db`, `Filter.db` (o filtro de Bloom), `Summary.db` e `Statistics.db`. O `sstabledump` mostra a partição, a linha e a célula:

```
[A320:2026-11-12]@28 Row[info=[ts=1796229749194709] ]: 10 |
    [temp=27.9 ts=1796229749194709]
```

A chave de partição é (A320, 2026-11-12), o clustering é 10 e a célula `temp` carrega o próprio timestamp, que é o carimbo de hora da analogia dos post-its. Nos bytes do arquivo, `41 33 32 30` é o texto A320 e `40 3b e6 66 66 66 66 66` é o número 27.9 em ponto flutuante de 64 bits. Além disso, o `sstablemetadata` informa `Compression ratio: 1.0425531914893618`, isto é, o dado minúsculo não comprime e até cresce. A compressão só compensa com mais linhas, como se vê em D5.

# 3. D2: escrita e durabilidade

**Pergunta:** qual log protege a escrita? (`outputs/d2_escrita_durabilidade.txt`)

É o commitlog. Ele foi carregado com 300 mil linhas, e o espaço alocado passou de 12 KB para 23164 KB. Há um detalhe: os segmentos são pré-alocados com 32 MiB, de modo que o `ls` mostra sempre o mesmo tamanho, e o crescimento só aparece no espaço realmente ocupado (`ls -ls` e `du`).

Depois, três linhas da A320 foram gravadas sem flush. O `tablestats` mostrou `Memtable cell count: 3`, e o `sstabledump` confirmou zero linhas da A320 nas duas SSTables existentes. Em seguida, o processo Java recebeu `kill -9` e o contêiner terminou com `codigo_saida=137`. No início seguinte, o log registrou a recuperação:

```
CommitLog.java:206 - Replaying ... CommitLog-7-1796229668100.log, ...
CommitLogReader.java:103 - Skipping playback of empty log: ...
Flushing.java:179 - Completed flushing ... nb-3-big-Data.db (85B) ...
CommitLog.java:210 - Log replay complete, 5 replayed mutations in 3474 ms
```

O SELECT devolveu as três linhas, agora na SSTable `nb-3`, criada durante o replay. Portanto, o commitlog cumpre o papel do WAL citado na seção 01 da aula. Cabe uma ressalva: a configuração é `commitlog_sync: periodic` com período de 10000 ms, como a aula informa. O `kill -9` mata o processo, mas não o sistema operacional, e por isso o experimento não testa queda de energia, caso em que os últimos segundos poderiam se perder e a durabilidade dependeria das réplicas.

# 4. D3: concorrência e versões

**Pergunta:** o que B vê, onde fica a versão antiga e o que acontece com dois escritores? (`outputs/d3_concorrencia_versoes.txt` e `outputs/d3_cluster_consistencia.txt`)

**O que B vê.** Antes da escrita de A, B leu 27.9. Depois, leu 28.4, com carimbo maior, sem esperar e sem que A tivesse lido o valor antigo. Não há fotografia por transação, como no REPEATABLE READ do PostgreSQL (seção 2.2): vale o carimbo mais recente que já chegou.

**Onde fica o 27.9.** Após um flush em cada versão, o `sstabledump` mostrou as duas no disco:

```
nb-1: [temp=27.9 ts=1796229965907971]
nb-2: [temp=28.4 ts=1796229973379140]
```

Assim, a versão antiga fica em uma SSTable anterior até a compactação, como na Figura 13 da aula.

**Dois escritores.** B gravou 28.4 com carimbo maior e A, que chegou depois, gravou 27.9 com carimbo menor. A leitura devolveu 28.4, sem erro. Na armadilha do relógio atrasado (Figura 14), A escreveu 28.4 depois, com carimbo 100 s menor, e o banco continuou respondendo 27.9. Nenhuma mensagem avisou que a escrita foi perdida. Além disso, depois do flush só existia uma SSTable, com o 27.9, o que mostra que as duas versões conviveram na memtable e a perdedora nem chegou ao disco.

**O remédio.** Com a escrita condicional (LWT), a resposta passa a informar o resultado. A condição `IF temp = 27.9` de A devolveu `[applied] True`, enquanto a de B devolveu `[applied] False | 28.4`. Também não é possível informar o carimbo no LWT: o erro foi `Cannot provide custom timestamp for conditional updates`.

**Três nós e níveis de consistência.** Com fator de replicação 3 e os mecanismos de hint e de read repair desligados para isolar o efeito, o nó cass3 foi parado e a correção para 28.4 foi gravada em QUORUM. Com um nó fora, as leituras em ONE e em QUORUM responderam 28.4, enquanto ALL falhou com `Unavailable`. Quando cass3 voltou, sem ter recebido a escrita, foram feitas 20 leituras por coordenador:

| Coordenador | ONE: leu 27.9 | ONE: leu 28.4 | QUORUM: leu 28.4 |
|---|---|---|---|
| cass1 | 6 | 14 | 20 |
| cass2 | 2 | 18 | 20 |
| cass3 | 0 | 20 | 20 |

Assim, ONE pode devolver o valor velho, e quem decide é a réplica escolhida pelo coordenador, que não é necessariamente a local: em um rastreamento feito em cass3, a leitura foi enviada a outro nó (`reading data from /172.24.0.3:7000`). No caso extremo, com apenas a réplica desatualizada no ar, ONE respondeu 27.9 sem aviso, e QUORUM se recusou (`required_replicas: 2, alive_replicas: 1`). Depois de `nodetool repair`, as 20 leituras em ONE de cada nó devolveram 28.4.

# 5. D4: limpeza

**Pergunta:** quem remove o que ficou velho? (`outputs/d4_limpeza.txt`)

Quem limpa é a compactação, que não é o VACUUM do PostgreSQL, mas cumpre a função equivalente. Foram feitas quatro cargas de 24 mil linhas sobre as mesmas chaves, com flush em cada uma, e depois a remoção de 4800 linhas. A compactação automática foi desligada para que o acúmulo ficasse visível.

| Etapa | SSTables | Espaço (bytes) | Linhas nas SSTables | Tombstones |
|---|---|---|---|---|
| Antes | 5 | 1139042 | 4 x 24000 + 4800 | 4800 |
| Depois, com gc_grace de 10 dias | 1 | 275201 | 24000 | 4800 |
| Depois, com gc_grace de 5 s | 1 | 212456 | 19200 | 0 |

A primeira compactação eliminou as versões velhas (a entrada tinha 1006311 bytes e a saída 244547), porém manteve as 4800 tombstones. Isso ocorre porque o `gc_grace_seconds` padrão é 864000 s, ou seja, 10 dias. O prazo existe para que uma réplica que estava fora do ar no momento do DELETE receba a tombstone pelo reparo. Se a lápide fosse descartada antes, essa réplica ainda teria o dado e poderia devolvê-lo às outras, ressuscitando o que foi apagado. Como aqui só há uma réplica, reduzir o prazo para 5 s é seguro, e o `sstablemetadata` passou a indicar `Estimated droppable tombstones: 0.24` (o valor é uma estimativa da ferramenta). A segunda compactação levou as tombstones a zero e reduziu a quantidade estimada de partições de 1000 para 800. Logo, apagar também é escrever, e o espaço só volta depois do prazo e da compactação.

# 6. D5: posição RUM

**Pergunta:** quanto custam escrita, leitura e espaço? (`outputs/d5_rum.txt`)

Foram 96 mil linhas por rodada, cada uma com 21 B lógicos (estação 5, dia 4, hora 4 e temperatura 8). O `write_bytes` de `/proc/<pid>/io` do processo Java mede os bytes físicos. O ruído de fundo, com o nó ocioso por 30 s, foi de 12288 B, portanto desprezível.

**Escrita (U).** Cada rodada de atualização gravou cerca de 79,6 a 80,0 B por linha no commitlog e 11,8 a 11,9 B no flush da SSTable. Em quatro rodadas, o total foi de 91,6 B por linha, o que dá 4,36x os 21 B lógicos. Somando a compactação das cinco SSTables, chega-se a 94,7 B por linha (4,51x). Medido apenas sobre os 8 B da temperatura alterada, o resultado é 11,84x. É um custo baixo quando comparado ao exemplo da aula, em que alterar 8 B reescreve uma página inteira. Esse número ignora as compactações repetidas que o STCS faria em carga contínua, que aumentariam U.

**Leitura (R).** A leitura da partição inteira fundiu as cinco SSTables, conforme o rastreamento:

```
Partition index found for sstable 1 ... 5
Merged data from memtables and 5 sstables
```

Após a compactação, a mesma leitura usou `Merged data from memtables and 1 sstables`. O filtro de Bloom apareceu na leitura da partição A320, que só existia em uma SSTable: cinco linhas `Bloom filter allows skipping sstable` descartaram as demais, e o `tablestats` indicou zero falsos positivos. Houve ainda uma observação importante: a leitura por chave completa não visitou as cinco SSTables, pois o rastreamento mostra apenas a número 5. A interpretação mais provável é que a Cassandra percorre as SSTables da mais nova para a mais velha e para quando já achou a coluna pedida. Por isso, o custo de leitura depende da consulta, e não só da quantidade de SSTables.

**Espaço (M).** Para 2016000 B lógicos, a tabela ocupava 5497822 B antes da compactação (2,73x) e 1103655 B depois (0,55x). O valor final fica abaixo de 1 porque o disco guarda dados comprimidos com LZ4 (`SSTable Compression Ratio: 0.47014`, medido antes da compactação), enquanto o tamanho lógico não é comprimido.

**Posição no triângulo.** Os números colocam a Cassandra perto do vértice U, como na Figura 1 da aula: a escrita é um acréscimo em log e memtable, sem ler nada antes. Em troca, ela paga em R, com cinco SSTables fundidas em vez de uma, e em M, com 2,73x até a compactação. A compactação desloca o custo: devolve leitura e espaço, mas regrava os dados. Nenhuma das três dimensões some, apenas muda de momento, que é justamente o que a conjectura RUM afirma.

# 7. D6: uma extensão, busca vetorial com SAI

**Pergunta:** onde o índice mora e ele é atualizado junto com o dado? (`outputs/d6_busca_vetorial_sai.txt`)

Cada dia da A320 virou um vetor [temperatura máxima, umidade], como na Figura 19. O índice SAI cria 14 arquivos para uma única SSTable, com o mesmo prefixo dela (`nb-1-big-SAI+aa+dias_perfil+TermsData.db`, por exemplo), e eles estão listados no `TOC.txt`. Portanto, o índice mora ao lado do dado e tem o mesmo ciclo de vida, que é o padrão B da seção 07.

Para a pergunta de hoje, [31.2, 62], a busca devolveu primeiro 02/out (distância 2.02) e depois 05/nov (3.03), coerente com os valores 2.0 e 3.0 da aula. Em seguida, o dia 12/nov foi gravado e buscado imediatamente, sem flush, e já apareceu em primeiro lugar com similaridade 1. O número de arquivos SAI continuou em 14, e o rastreamento mostrou `Memory based ANN` junto com `Disk based ANN`, pois o índice da memtable é consultado em conjunto. Um UPDATE e um DELETE também se refletiram na busca seguinte. Dessa forma, o índice fica síncrono e local, como a aula descreve.

O custo é o número de SSTables. Com seis SSTables (e 84 arquivos de índice), houve seis buscas ANN iniciais e 325 nós de grafo visitados. Depois da compactação, restou uma SSTable, com 14 arquivos de índice, e a mesma consulta fez uma busca e visitou 71 nós. Logo, o SAI herda o defeito do LSM: mais cadernos significam mais mapas para consultar, e a compactação reconstrói o mapa. Vale notar que a própria Cassandra avisa, na criação do índice, que o uso de ANN em vetores é experimental e só aceita consistência até ONE.

# 8. Observações, limitações e conclusão

Alguns comportamentos não coincidiram exatamente com a leitura ingênua da aula. A leitura por chave completa pode parar cedo e consultar uma só SSTable, embora a aula diga que as leituras precisam consultar os dois cadernos. Em D3, com ambas as versões na memtable, a perdedora nem chegou ao disco, de modo que a coexistência física de versões só vale entre SSTables diferentes. Por fim, o tamanho do arquivo do commitlog não cresce, porque ele é pré-alocado.

Quanto às limitações, os dados são sintéticos e pequenos, há um só nó na maior parte das medições, a latência não foi comparada e o `write_bytes` conta páginas sujas, com granularidade de página. A execução de D1 a D6 no nó único foi feita do zero com um comando só, em 14 min 39 s. A parte de três nós foi executada em separado, por limite de memória da máquina.

Em conclusão, as saídas confirmam a tese da aula: a estrutura de base decide o resto. Como a Cassandra nunca corrige no lugar, ela escreve barato e recupera o commitlog após uma queda, mas paga com versões em SSTables diferentes, com a limpeza adiada e com leituras que podem precisar fundir arquivos. Além disso, a extensão vetorial herda o mesmo comportamento.
