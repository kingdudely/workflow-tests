# Bake-off results

Fill this in from the uploaded `summary/` artifacts (see README.md
§How to read the results). Every number needs its workflow run ID.
Copy measured values verbatim from `Elapsed`, `Maximum resident`,
`RESULT`, `ARTIFACT`, and `stat` lines — do not round-trip them
through memory.

Module (all runs): `version-aef21dbbee1e453e-RobloxWebClient`,
104,059,139 B, sha256 `89741c54…d3c9451e017d2`.
Runner: `ubuntu-24.04` (4 vCPU / 16 GiB). Wasmer opt: `aggressive`, 4 threads.

## Run 1 — 2026-12-09 (branch wasm2llvm-bakeoff, first push)

- Workflow run ID: _pending_
- wasm-opt version (apt): _pending_
- Wasmer: 7.6 (probe Cargo.toml pins)

### wasm-opt variants

| variant | wall (Elapsed) | peak RSS | output bytes | output sha256 (short) | validates | notes |
|---|---|---|---|---|---|---|
| targeted | | | | | | |
| O2 | | | | | | |
| O3 | | | | | | |

Input feature list (`--print-features`): _pending_

### Wasmer LLVM compile (native artifact, aggressive)

| input variant | wall_s (probe) | peak RSS MiB | artifact bytes | undef count | result |
|---|---|---|---|---|---|
| stock | | | | | |
| targeted | | | | | |
| O2 | | | | | |

### Wasmer cross-target (stock input)

| triple | result | wall_s | artifact bytes | object format | failure stage if err |
|---|---|---|---|---|---|
| aarch64-unknown-linux-gnu | | | | | |
| x86_64-pc-windows-msvc | | | | | |
| aarch64-pc-windows-msvc | | | | | |
| x86_64-apple-darwin | | | | | |
| aarch64-apple-darwin | | | | | |

### WasmEdge 0.18.1 (`compile --dump --optimize 3`)

| result | wall | peak RSS | wasm.ll bytes/lines | wasm-opt.ll bytes/lines | out.so bytes | undef count |
|---|---|---|---|---|---|---|
| | | | | | | |

### Wasker v0.2.5 (build from source, LLVM 22)

| result | wall | peak RSS | first failure (opcode/site) | outputs produced |
|---|---|---|---|---|
| | | | | |

## Decisions taken from Run 1

- wasm-opt in the fork pipeline: _pending verdict (adopt = faster/smaller
  downstream + validates; see README §Decision criteria)_
- Cross-compile route for the fork: _pending_
- Follow-ups queued (WAMR job, WAVM job, O3-wasm-opt feeding Wasmer,
  turn-cost shim): _pending_
