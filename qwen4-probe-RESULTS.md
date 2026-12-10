# qwen4-probe RESULTS — run 48634464420 (2026-12-10)

Workflow: `.github/workflows/qwen4-probe.yml` · Job: 13m12s, success
llama.cpp: 1.1.1-dev commit 39e0748, `GGML_NATIVE=ON`, CPU-only build
Model: unsloth/Qwen4-35B-A3B-GGUF `UD-IQ2_XXS` (11.88 GB + 11.52 GB PLE)

## Runner (ubuntu-24.04 standard)

- AMD EPYC 9V45 96-Core (Zen 5), **4 vCPU = 2 physical cores × 2 threads**
- AVX2 + AVX-512 (vnni, bf16, vbmi2, bitalg, vp2intersect)
- RAM 15 GiB, no swap
- Disk 145 GB total; `jlumbroso/free-disk-space` saved 28 GiB → **112 GB free**
- Model download: 4m45s for 23.4 GB ≈ 82 MB/s from Hugging Face

## Measured

| Test | GitHub runner (t=4) | Laptop i5-8250U (t=4) |
| --- | ---: | ---: |
| llama-bench pp | 54.95 t/s (pp512) | 5.91 t/s (pp128) |
| llama-bench tg | **10.71 t/s** (tg128) | 2.44 t/s (tg64) |
| llama-cli prompt | 20.8 t/s | 2.8 t/s |
| llama-cli generation (MTP on) | 7.0 t/s | 2.1 t/s (MTP off) |

After download the page cache held 14 GiB, so the main shard was effectively
resident in the runner's 15 GiB — no SSD streaming, no swap, no throttling
(88 °C on the laptop). Faster CPU (Zen 5 + AVX-512 vs 2017 AVX2) and no
single-channel RAM starvation do the rest.

## Caveats

- Runner vCPU count/allocation is shared and noisy; single repetition here.
  Treat tok/s as ±20% class, not a precise constant.
- t=4 on 2 physical cores + HT worked fine *because* the model was resident.
  On the laptop t=8 (HT) collapsed to 0.15 t/s from page-fault thrashing.
- MTP result is inconclusive: 7.0 t/s generation with `--spec-type draft-mtp`
  vs 10.71 t/s plain bench tg. Needs an A/B on identical prompts with draft
  acceptance stats before claiming MTP helps or hurts on 4 vCPU.
- Actions is a benchmark farm, not a host: jobs cap at 360 min, no inbound
  server access — batch prompts and read logs/artifacts.

## Next probe candidates

1. Threads 2 vs 4, repetitions 3 (variance + HT effect on resident model)
2. `-lm none` / `mmap+mlock` RAM-locked vs default mmap
3. MTP on/off A/B, same prompt set, verbose draft stats
4. Quant sweep: IQ1_S · IQ2_XS · IQ3_XXS · Q4_K_M (disk fits one at a time)
5. Context scaling: 32k/128k, KV q8_0 vs q4_0, tg decay with depth
6. Long prefill: 8k-token prompt via prompt cache (`--cache-prompt`)
