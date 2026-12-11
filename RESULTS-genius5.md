# RESULTS genius5 — run 48872146397 (30m2s)

- **ds41-fuse6: FUSE MOUNT SUCCEEDED** (103G shard6 visible, real engram
  streamed by range-fetch daemon). llama.cpp STILL crashes identically:
  GGML_ASSERT backend_id=-1 at graph_reserve/sched_reserve; bench exit 134.
  Same crash as sparse-zero engram -> conclusion: stock llama.cpp cannot
  graph the ISTA GSQ-RCO-Coder layout at all (Strata-format build).
  v6: one last fit-off/f16kv attempt + Strata AppImage launch w/ xvfb+libGL.
- **engram-q2k2: PROVEN.** Custom numpy Q2_K quantizer (scales|qs|d|dmin
  layout) round-trips through gguf-py dequantize at cosine 0.9512 on real
  engram rows; quantize speed 200k rows/0.5s. Full requant -> 64.5GB file
  is an engineering exercise, not research risk (v6 runs it).
- **strata2**: AppImage = strata-desktop GUI binary (needs libGL.so.1);
  strata-control tarball = python pack/convert tools only (no engine
  binary found there; launch attempts permission-denied on .py files).
  Engine hunt continues v6 (release assets dsv41 grep + xvfb desktop).
- **server-cache3**: server healthy in 36s at ctx8192 (vs 636s fit at
  ctx16384 in v4 — fit/reserve cost scales hard with ctx). All 5 requests
  HTTP 400: 400x system prefix ~7200 tok + generation > ctx 8192.
  v6 uses x200 prefix and prints error bodies.
