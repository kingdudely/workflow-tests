# RESULTS genius-stack v1 — run 48849324017 (21m37s)

Valid findings:
- **DS41 Coder (ISTA GSQ-RCO) does not load in llama.cpp without shard 6.**
  Upstream shard `...-00006-of-00006.gguf` returns HTTP 404; the expected
  shard 6 is the separately-named 110.6GB engram file renamed into place.
  Loader error: `failed to load GGUF split ...00006-of-00006.gguf`.
  -> v2: sparse shard6 (real 64MiB engram header + sparse zeros = engramless
     but loadable, 0 extra disk) and FUSE range-fetch shard6 (real engram).
- **FUSE probe PASSED**: /dev/fuse present, fusermount3 available.
  HF range reads on engram file: 256KiB random = 0.15-0.28s (~1.0-1.8MB/s
  per request, latency-bound); sequential 64MiB = 41.6MB/s.
  Engram needs only ~24 rows/token (~6KiB) -> internet engram viable with
  parallel prefetch + chunk cache.
- engram-rq died instantly: `No module named 'numpy'` (gguf-py needs it).
  Fixed in v2 (pip install numpy).

Bugs (mine, fixed in v2):
- MoA/tool jobs renamed Qwen4 shards to q4-1.gguf -> llama.cpp rejects
  non-split filenames (`invalid split file name`). GLM single-file gens ran:
  prompts 27-35 t/s, gen 7.9 t/s (verbose thinking; B/11 final lines were
  cut by tail -25 capture, B reasoning itself correct in visible text).
- tool-loop never executed (same naming bug).
