# RESULTS genius2 — run 48853539871 (5/6 jobs done; ds41-sparse6 still running)

## moa2 — WORKED
- Qwen4 stock IQ2: 192 ✓, B ✓, 11 ✓ (gen 9.3-10.8 t/s, prompt 29-35 t/s;
  note cross-run variance vs sweep2's 6.5 gen — newer commit cc063c9 / runner noise)
- GLM IQ2: 192 ✓ (gen 45-10.8 t/s class 7.9); B/11 final lines again eaten by
  verbose-thinking capture tail (visible reasoning correct both times)
- Judge (Qwen4): 192 ✓, 11 ✓, B final line not captured (reasoning presumably ok)
- Verdict: MoA pipeline mechanically sound; hard set too easy for these models
  to discriminate ensemble benefit. Needs GPQA-grade battery.

## tool2 — WORKED (and my expected value was wrong)
- Direct: model answered 367 — CORRECT (338350 mod 997 = 367; my label said
  307, that was my arithmetic error, model was right)
- Codegen -> executed Python printed 367 ✓ (independent verification matched)
- merge_intervals: executed against 3 asserts -> ALL_PASS ✓
- Verdict: tool-verified loop is real: code correctness becomes deterministic,
  math gets an independent execution cross-check. Costs extra generation round.

## ds41-dspark2 (sparse6 build) — CRASHED deterministically
- Bench exit 134; CLI gen GGML_ASSERT backend_id=-1 at graph_reserve
  (sched_reserve). Hypothesis: GSQ-RCO Coder layout isn't runnable by stock
  llama.cpp (Strata-format build) regardless of engram source; sparse6 job
  with identical build is still grinding/queued in same run — compare on end.
- DSpark A/B never reached (model crashes before drafting).

## ds41-fuse6 — env fix needed
- fusepy: `Unable to find libfuse` (libfuse2 not installed; fusermount3 binary
  is libfuse3). v3 installs libfuse2 via apt first.

## engram-rq2 — header decoded, sample misaligned (fixed in v3)
- Engram file = ONE tensor: per_layer_token_embd.weight [256, 768022850]
  IQ4_NL (196.5B params) — row-slicing/requant is structurally simple.
- Streamed 268MB @ 29MB/s sequential ranges. Dequant gave NaN because I read
  at file offset 0 instead of data-section start align_up(401,32)=416.
  v3 engram_rq2.py fixes alignment + reshapes to 256-wide rows for Q2_K etc.

## Follow-up running: genius3 run 48861057579
fuse6 w/ libfuse2 | strata build probe | engram-rq3 | server prompt-cache
