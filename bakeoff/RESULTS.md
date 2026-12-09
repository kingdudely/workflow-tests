# Bake-off results

Every number below names its workflow run. Values are copied from the
uploaded `summary/` artifacts (`Elapsed`, `Maximum resident`,
`RESULT`, `ARTIFACT`, `stat` lines).

Module (all runs): `version-aef21dbbee1e453e-RobloxWebClient`,
104,059,139 B, sha256 `89741c54…d3c9451e017d2`.
Runner: `ubuntu-24.04` (4 vCPU / 16 GiB). Wasmer opt: `aggressive`, 4 threads.

## Run 1 — 48323023718 (2026-12-09) — partially invalidated

Workflow bugs, not module failures: apt Binaryen v108 parse error
(`Bad type form -1`), WasmEdge relative-path exit 127 reported green,
Wasker build missing libPolly. Valid data from run 1:

- Wasmer stock (host): RESULT ok, artifact 339,004,872 B (identical
  size to the earlier gate run 48302358201), 157,548 defined dynamic
  symbols, same 11 undefined `wasmer_vm_*` / personality symbols.
- Wasmer cross windows-msvc (both): panic in 2.3 s,
  `UnsupportedTarget("Unsupported binary format: Coff")`
  (wasmer-compiler-llvm 7.6.0 `compiler.rs:353` unwrap of
  FuncTranslator creation).
- Wasmer cross aarch64-linux: codegen 789.959 s, then Wild linker
  `Failed to parse object file`. x86_64-darwin: 621.927 s, Wild
  `Failed to identify object-0.o`. aarch64-darwin: 729.064 s, Wild
  `Failed copying from object-256.o`. I.e. LLVM codegen to non-host
  triples works; only Wasmer's shared-image link fails.
- Baseline header counts: Type[904] Import[349] Function[156294]
  Table[1] Global[15] Export[86] Elem[1] Code[156294] Data[3682].

## Run 2 — 48323527160 (2026-12-09) — the measured run

Binaryen `version_134.a` (pinned tarball, sha256 sidecar verified).
Note: the wasm-opt jobs are marked failed only at the
`wasm-validate --enable-all` step (WABT rejects the new EH type
encoding `-0x17` at offset 0x60; Binaryen itself exited 0 and is the
authoritative validator here). All measurements below are from the
green steps/artifacts.

### wasm-opt variants (standalone jobs)

| variant | wall (Elapsed) | peak RSS | output bytes | output sha256 (short) |
|---|---|---|---|---|
| targeted | 37.99 s | 1,996,928 KiB | 103,986,317 (−72,822) | `e6c0be96…` |
| O2 | 69.51 s | 3,827,116 KiB | 104,952,580 (+893,441) | `1fa8678e…` |
| O3 | 269.01 s | 3,902,488 KiB | 105,453,928 (+1,394,789) | `40bda080…` |

### Wasmer LLVM compile (native artifact, aggressive)

| input variant | wasm-opt in job | probe wall_s | peak RSS MiB (probe) | artifact bytes | result |
|---|---|---|---|---|---|
| stock | 0.03 s (cp) | 696.681 | 6001 | 339,004,872 | ok |
| targeted | 30.56 s | 527.281 | 6220 | 338,833,352 | ok |
| O2 | 78.82 s | 665.123 | 6281 | 338,880,736 | ok |

End-to-end: targeted ~558 s vs stock ~697 s (**−20%**, downstream
compile −24%). O2 ~744 s (**+7%**, rejected). O3-wasm-opt feeding
Wasmer was not run (expected worse; add only if targeted regresses).

### Wasmer cross-target (stock input; same outcomes as run 1)

| triple | result | failure stage |
|---|---|---|
| aarch64-unknown-linux-gnu | err | Wild link: parse object (codegen completed) |
| x86_64-pc-windows-msvc | panic 2.4 s | `Unsupported binary format: Coff` |
| aarch64-pc-windows-msvc | panic 2.3 s | `Unsupported binary format: Coff` |
| x86_64-apple-darwin | err | Wild link: identify object (codegen completed) |
| aarch64-apple-darwin | err | Wild link: copy object (codegen completed) |

### WasmEdge 0.18.1 (`compile --dump --optimize 3`)

Fails in 0.07 s at parse: `At AST node: limit / memory type / import
section`, `Parse Module failed. Error code: 285`, exit 1. No IR
dumped, no output. The shared-memory import limits are the suspect;
unresolved without a deeper probe.

### Wasker v0.2.5 (built from source, LLVM 22 + libPolly)

Build succeeds. Run fails in 0.05 s:
`Error: TypeSection: Type::ArrayType unimplemented`, exit 1.
(Our own census with wasmparser 0.264 shows all 904 types are func
types — Wasker's older wasmparser misreads the rec-group encoding.)

## Decisions taken

- **Adopt targeted wasm-opt passes** in the engine pipeline
  (30–38 s cost, −24% downstream compile, smaller wasm). Reject
  O2/O3 presets (bloat + slower end-to-end).
- **Build our own translator** at Weblox `tools/wasm2llvm` (milestone 0
  census landed there 2026-12-09) instead of forking Wasmer.
  Wasmer's COFF panic + Wild-link cross failures are exactly the
  steps a relocatable-object emitter removes; ELF/Mach-O codegen
  feasibility from Ubuntu is proven by the cross jobs above.
  Windows COFF support in *our* translator is an open item (WAMR/WAVM
  jobs still deferred — see README).
- **WasmEdge/Wasker are not drop-ins** for this module (parse-stage
  failures above). Keep as references only.
- Turn-time/runtime parity is **not** measured by any job here; it is
  the fork's Phase A gate (see Weblox `docs/WASM2LLVM.md`).
