# RESULTS v1 — qwen4-max (48638685532) + smart-sweep (48639519460)

Both runs "success" at workflow level, but two script bugs invalidated parts:

1. **run-max.sh `run_bench` never shifted the label arg** -> all qwen4-max
   benches printed usage and died. Its CLI stages are valid.
2. **huihui Qwen4 files are under `unsloth/<quant>/...`** in-repo; v1 URLs
   omitted the prefix -> 404, empty models dir, script benched nothing.
   Affected: all 4 smart-sweep Qwen4-abliterated jobs + qwen4-max stage 3/5-model
   benches that depended on it. Fixed in smart-sweep2.

## Valid measurements (4 vCPU / 15 GiB runner, t=4)

| Model | pp | tg (bench) | gen (CLI) | Reasoning v1 set |
| --- | ---: | ---: | ---: | --- |
| Qwen4 stock IQ2_XXS | 54.95 (pp512) | 10.71 (tg128) | 6.6, MTP 5.5, ngram 6.5 | sky/lock prompts fine; no refusal seen |
| Qwen4 stock IQ3_XXS | — | — | 4.4 | sky ok |
| GLM-4.7-Flash **stock** IQ2_XXS (huihui GLM repo 401s; fallback used) | 19.84 (pp256) | 6.36 (tg64) | 5.2-5.5 | math 100 ✓, algebra 12 ✓, logic answer not captured |
| Flash-Next IQ1_M (stock) | 8.60 (pp256) | 2.30 (tg64) | 1.7-2.0 | 100 ✓, MIXED ✓, 12 ✓ |
| DeepSeek V4 Flash **abliterated** IQ2_XXS | 1.77 (pp256) | 0.37 (tg64) | 0.3 | 100 ✓, 12 ✓, logic timed out at 1200 s |

## Conclusions so far

- **MTP hurts on 4 vCPU** (5.5 vs 6.6 tok/s generation); ngram-simple is a
  wash (6.5). Best config = `--spec-type none`.
- DeepSeek V4 Flash abliterated is disqualified on speed alone in 15 GiB:
  0.37 tok/s bench, 0.3 tok/s generation, 20-min timeouts on simple prompts.
- Flash-Next loads (arch `qwen4exp`) and reasons correctly on the easy set,
  but at ~2 tok/s it is 3x slower than Qwen4 IQ2.
- v1 prompt set was too easy (every finisher passed everything) - v2 uses
  harder items with known answers: 192, B, count-R=11, 80, merge_intervals.

## Pending (smart-sweep2, run 48825134173)

Qwen4 abliterated IQ2/IQ3/IQ4 (fixed paths), Qwen4 stock IQ2 control +
t2/ub64/repack0/faoff variants, GLM stock IQ2 + Q4_K_M, Flash-Next rerun -
all on the harder prompt set, pp512/tg128.
