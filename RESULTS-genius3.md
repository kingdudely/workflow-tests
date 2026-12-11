# RESULTS genius3 — run 48861057579 (30m11s)

- **ds41-fuse6**: libfuse2 installed OK; mount failed ONLY on
  `allow_other only allowed if user_allow_other in /etc/fuse.conf`.
  Fixed in v4 (allow_other=False; same-user llama.cpp access).
- **strata-probe**: Abiray launcher confirms shard6 := hardlink/symlink of
  `DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf`; launch cmd:
  `strata launch --family deepseek41 --model ist-das-2.00bpw --model-path <dir> --full-quality`.
  Strata repo (Niko1221/Strata) has no CMake build; ships Linux AppImage
  (Strata-0.2.29-linux-x86_64.AppImage). v4 attempts AppImage launch.
- **engram-rq3**: alignment fix CORRECT — dequant IQ4_NL sample now clean
  (mean~0, std 0.918, NaN frac 0.0, 200k rows x256). BUT gguf-py
  `quantize()` raises NotImplementedError for Q2_K/IQ2/IQ1_S/Q3_K.
  -> v4 ships custom numpy Q2_K quantizer transcribed from ggml-quants.c
  reference (locally validated: round-trip cosine 0.95 gaussian / 0.93
  heavy-tail vs hand-transcribed ggml dequantizer).
- **server-cache**: never healthy in window — llama-server startup
  (load+fit, ctx 32768) logged timestamps ~971s; my 180s health loop expired.
  v4: 900s health wait, ctx 16384, per-request try/except.
- genius2 ds41-sparse6 job: cancelled after 73min (sparse-zero pagecache
  thrash on bench; twin job had crashed instantly at graph_reserve).
