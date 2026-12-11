# RESULTS genius4 — run 48866788945 (28m32s, all jobs "success" workflow-level)

- **ds41-fuse6**: libfuse2 OK, mount died on `fuse: unknown option 'threaded'`
  (fusepy+libfuse2 rejects threaded kwarg). Removed in v5.
- **strata-appimage**: AppImage extracts; only binary found was
  `squashfs-root/usr/bin/strata-desktop` (GUI). Coder shards + sparse6 staged
  fine (72G + 103G sparse apparent). v5 probes strata-desktop --help,
  strata-control tarball binaries, and launch attempts.
- **engram-q2k**: dequant stream perfect (200k rows, 0.4s stream, cosine
  pipeline ran) BUT custom Q2_K packing order wrong vs gguf-py authority:
  serialized layout is scales|qs|d|dmin, I wrote d|dmin|scales|qs ->
  gguf-py round-trip NaN. Fixed + locally re-validated vs exact gguf-py
  dequantize_blocks logic: cosine 0.9514 gaussian / 0.9275 heavy-tail. v5 reruns.
- **server-cache2**: SERVER_UP=1 after 3s was a lie (curl without -f accepts
  HTTP 503 while server still loading; server warnings timestamped 636s =
  ~10.6min load/fit at ctx16384). Python traceback went to stderr (not
  captured). v5: curl -sf, 2>&1 capture, ctx 8192.
