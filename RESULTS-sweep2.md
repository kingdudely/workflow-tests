# RESULTS sweep2 — run 48825134173 (2026-12-11, 44m23s, success)

Standard bench pp512/tg128 t=4, greedy gens on hard set
(math192 / liar-logic B / count-R 11 / percent 80 / code).

| Model | pp512 | tg128 | CLI gen | Hard-set score |
| --- | ---: | ---: | ---: | --- |
| **Qwen4 abliterated IQ2_XXS** | 40.99 | **6.61** | 6.5-6.7 | **4/4** |
| Qwen4 stock IQ2_XXS (control) | 40.34 | 6.44 | 6.2-6.6 | 4/4 |
| Qwen4 abliterated IQ3_XXS | 18.86 | 5.19 | 4.0-4.9 | 4/4 |
| Qwen4 abliterated IQ4_NL | 14.90 | 4.96 | 3.9-5.0 | 4/4 |
| GLM-4.7-Flash stock IQ2_XXS | 38.17 | 7.53 | 5.6-6.6 | 2/4 confirmed (logiB/countR answers lost to verbose-thinking overflow past capture tail) |
| Flash-Next IQ1_M (stock) | 13.51 | 2.20 | 1.7-2.0 | 4/4 |
| GLM-4.7-Flash Q4_K_M | — | — | — | OOM-killed (exit 134), 18.3GB > usable RAM |

## Speed variants (Qwen4 stock IQ2)
- t2: pp 35.38 / tg 5.50 → t4 is right on 2 physical cores + HT
- ub64: pp 29.92 (worse than default ub512 pp 40.34)
- --repack 0: tg 6.72 (marginal best), pp 38.83
- -fa off: pp 41.67 / tg 6.42 → FlashAttention neutral on CPU here

## Conclusions
- **Qwen4 abliterated IQ2_XXS is the current quickest-smartest proven config**:
  4/4 hard prompts, abliterated≈stock speed parity, ~41 pp / 6.6 tg.
- IQ3/IQ4 buy no accuracy on this battery at 20-45% speed/pp cost; a harder
  discriminating battery (GPQA-style) would be needed to justify them.
- Abliteration cost: zero measurable speed/quality difference vs stock.
- GLM Q4 does not fit 15GiB; GLM IQ2 tg bench is fastest but CLI gen ≈ Qwen4
  and its verbose meta-thinking wastes tokens / overflowed capture twice.
- Flash-Next: perfect score, 3x slower generation than Qwen4 IQ2.

Next: genius-stack run 48849324017 (DS V4.1-1017 stripped attempts,
DSpark, engram-RQ, FUSE probe, MoA judge, tool-verified loop).
