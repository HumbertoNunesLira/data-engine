#!/usr/bin/env python3
"""Gera leituras horárias sintéticas em CSV (estacao,dia,hora,temp).

Uso: leituras.py ESTACOES DIAS [DESVIO] [SEMENTE]
Estações S0001, S0002, ... (não colidem com a A320 da aula).
DESVIO é somado à temperatura, para produzir uma nova versão das mesmas linhas.
"""
import datetime
import math
import random
import sys

estacoes, dias = int(sys.argv[1]), int(sys.argv[2])
desvio = float(sys.argv[3]) if len(sys.argv) > 3 else 0.0
rnd = random.Random(int(sys.argv[4]) if len(sys.argv) > 4 else 42)
inicio = datetime.date(2026, 1, 1)
out = sys.stdout
for e in range(1, estacoes + 1):
    base = 22 + (e % 7)
    for d in range(dias):
        dia = inicio + datetime.timedelta(days=d)
        for h in range(24):
            t = base + 5 * math.sin((h - 8) * math.pi / 12) + rnd.gauss(0, 0.8) + desvio
            out.write(f"S{e:04d},{dia},{h},{t:.1f}\n")
