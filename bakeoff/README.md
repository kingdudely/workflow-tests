# wasm2llvm bake-off — read this first

Last updated: 2026-12-09. Branch: `wasm2llvm-bakeoff` (based on `wasm2llvm-gate`).
Workflow: `.github/workflows/wasm2llvm-bakeoff.yml`. Results: `RESULTS.md` in this directory.

## Goal (decided in Weblox, 2026-12-09)

Replace the wasm2c engine build with a **direct wasm → LLVM IR → native
object** route: lowest-level, native, no VMContext, no indirect import
calls, aggressive optimization, **quickest possible build**, statically
linked with the host into one binary, cross-compiled from `ubuntu-24.04`
only (GitHub Actions; the dev laptop has ~3.4 GiB available and must not
run these compiles).

Hard requirements for the eventual fork (our own project, working name
`wasm2llvm`):

- Generated functions carry **pure wasm signatures** — no vmctx/instance
  pointer argument, no m0 hidden argument at the host boundary.
- The 348 imports (`342 env.*` + `6 wasi_snapshot_preview1`, plus the
  imported shared memory) are **direct `extern "C"` symbols** the host
  defines; the linker catches missing ones. No import table.
- Memory is a host-owned symbol (guest memory base) over a host `mmap`
  of the declared 4 GiB shared reservation with guard pages.
- Wasm globals/table/tags are statics in the engine object; data
  segments are baked `.rodata` copied at init.
- Licence questions are **parked** by the repo owner (2026-12-09):
  get it working first, decide distribution later.

Full plan and measurements so far live in the Weblox repo:
`docs/WASM2LLVM.md` (the plan), `docs/PURE-RUST-ENGINE.md` (decision
record), `docs/FINDINGS.md` (running log — **add the results of this
bake-off there when they land**, with run IDs).

## Module under test

Pinned: `version-aef21dbbee1e453e-RobloxWebClient`, 104,059,139 B,
SHA-256 `89741c54aa3b845fb9d3a229078189dac423c22fae0b5049596d3c9451e017d2`.
Downloaded fresh per job from
`https://setup.rbxcdn.com/webclient/<version>/WebClient.wasm` and
hash-verified (`.github/actions/fetch-wasm`).

Decoded facts (Weblox FINDINGS, 2026-12-09): memory32 shared
min 4096 pages / max 65536 pages (4 GiB); 348 imported functions,
0–14 params, ≤1 result, no ref types in import sigs; two EH tags;
157,548 defined dynamic symbols in the Wasmer native artifact.

## What this workflow runs (all `ubuntu-24.04`, 4 vCPU / 16 GiB)

| Job | Variants | Question it answers |
|---|---|---|
| `wasm-opt` | `targeted`, `O2`, `O3` | Time/RSS/size cost of Binaryen pre-passes; outputs still validate? Feature list the module actually needs. |
| `wasmer` | stock, targeted, O2 (each → Wasmer LLVM Aggressive, 4 threads, native artifact) | Does a wasm-opt pre-pass speed up / shrink the downstream LLVM compile, or is it pure overhead? |
| `wasmer-cross` | aarch64-linux, x86_64/aarch64-windows-msvc, x86_64/aarch64-apple-darwin (stock input) | Can Wasmer's LLVM backend emit artifacts for non-host triples from Ubuntu, or does it die at cross-link? |
| `wasmedge` | WasmEdge 0.18.1 prebuilt, `compile --dump --optimize 3` → `.so` | Does WasmEdge's LLVM AOT complete this module? How big is its dumped IR before/after opt? What stays undefined? |
| `wasker` | wasker v0.2.5 built from source (LLVM 22) | Does Wasker's inkwell lifter complete this module? (Expected: fails early — its `src/insts/` has only numeric/control/memory files, no SIMD/EH/atomics.) The failure point is the datum. |

Not in this run (documented follow-ups, § below): WAMR `wamrc`, WAVM.

### wasm-opt variants (`.github/actions/wasm-opt-variant`)

- `targeted`: `--remove-unused-module-elements --vacuum
  --optimize-instructions --simplify-locals --coalesce-locals
  --duplicate-function-elimination --directize --code-folding
  --local-cse --licm --merge-blocks --reorder-functions
  --reorder-globals --reorder-locals`, with the module's feature set
  (`--enable-sign-ext --enable-threads --enable-mutable-globals
  --enable-nontrapping-float-to-int --enable-simd
  --enable-bulk-memory --enable-exception-handling --enable-tail-call
  --enable-reference-types --enable-multivalue --enable-relaxed-simd
  --enable-extended-const`).
  Rationale: Wasmer 7.6's per-function LLVM pipeline
  (`lib/compiler-llvm/src/translator/code.rs:579-606`, read 2026-12-09)
  is a hand subset with the inliner, LICM, loop/SLP vectorization and
  memcpyopt absent/commented out — whole-module wasm-level passes are
  the gap wasm-opt could fill.
- `O2`, `O3`: Binaryen presets with the same feature set.
- Deliberately excluded: `--flatten`, `--ssa` (LLVM builds its own
  SSA/CFG).
- `stock` = byte copy (control; used in the `wasmer` job).

### Wasmer probe changes on this branch

`probe/llvm-probe` gained an optional 6th argument, target triple,
e.g. `llvm-probe in.wasm 4 aggressive out.bin "" aarch64-apple-darwin`.
Implementation: `EngineBuilder::set_target(Some(Target::new(triple,
EnumSet::empty())))` (`wasmer-types = "7.6"` + `enumset = "1"` added
to the probe's Cargo.toml). Empty CPU features on purpose: host x86
features must not leak into aarch64 `TargetMachine`s. All older
invocations (gate/probe workflows) are unaffected.

## How to run / re-run

Pushing to `wasm2llvm-bakeoff` triggers it. Manual:

```sh
cd workflow-tests
gh workflow run wasm2llvm-bakeoff.yml --ref wasm2llvm-bakeoff
gh run watch <id>          # or: gh run list --branch wasm2llvm-bakeoff
```

Each job uploads a **summary-only** artifact (logs, sizes, symbol lists;
never the 100–340 MB wasm/native outputs). Download with
`gh run download <id> -n wasmer-targeted` etc.

## How to read the results

Per job, look in the uploaded `summary/`:

- `wasm-opt-*`: `baseline.txt` (version, `--print-features` of input,
  section counts), `<out>.time.log` (Elapsed / Maximum resident),
  `<out>.wasm-opt.log` (tail), plus validate exit + output counts.
  Note: `wasm-validate` (WABT) may reject EH proposals — a validate
  failure there with a successful wasm-opt exit usually means WABT's
  feature coverage, not a bad module. Binaryen validates by default.
- `wasmer-*`: `probe.log` (`RESULT ok/err wall_s=...`, `ARTIFACT
  bytes=...`), `inspect-*.txt` (file type, `llvm-readelf`
  Type/Machine, undefined-symbol count/list, NEEDED).
- `wasmer-cross-*`: same, per triple. `MISSING artifact` + a `RESULT
  err` line = cross codegen or cross-link failed there; the wall time
  in `probe-cross.log` still tells you where it died.
- `wasmedge`: `inspect-wasmedge.txt` (IR `.ll` bytes/lines before and
  after opt, undefined count).
- `wasker`: `inspect-wasker.txt` + tail of `wasker.log` (first
  unsupported opcode / panic site).

Then fill in `RESULTS.md` (this directory) and add a FINDINGS entry in
Weblox with run IDs. **Do not edit numbers into Weblox docs without the
run ID next to them** (repo rule: every versioned fact names its build).

## Decision criteria (what "wins")

1. **wasm-opt adoption**: a variant is adopted only if it (a) validates,
   (b) makes the downstream Wasmer compile faster or the artifact
   smaller in the `wasmer` job, and (c) doesn't slow either. `O3`
   wasm-opt feeding Wasmer is **not** in this run — add it only if
   `targeted`/`O2` show promise (it was the most likely to bloat).
2. **Native runtime speed**: none of these jobs measure turn time —
   stock Wasmer artifacts can't instantiate without a vmctx shim.
   Turn-cost (`engine_us_median` vs wasm2c's measured 70–72 µs) is the
   fork's Phase A gate, not this bake-off's. See Weblox
   `docs/WASM2LLVM.md` Work order step 0.
3. **Cross-compile**: a triple counts as supported by the *fork plan*
   only if the artifact is the right object format for it. A Wasmer
   cross-link failure via the host `cc` driver does **not** kill the
   fork — the fork emits relocatable objects and lets the host's
   per-target linker (cargo-xwin / osxcross / cross-gcc) do the final
   link, which is the same split the current Rust cross-compile uses
   (`docs/CROSS-COMPILE.md` in Weblox).

## Known pitfalls / gotchas

- apt `binaryen` on ubuntu-24.04 is v108 and **cannot parse this
  module** (`[parse exception: Bad type form -1]` on the EH tag types,
  measured run 48323023718). The bake-off therefore installs a pinned
  Binaryen release tarball (`version_134.a`, sha256 sidecar verified)
  via `.github/actions/install-binaryen`. Do not "simplify" that back
  to apt.
- LLVM 23 comes from apt.llvm.org with `[trusted=yes]` because
  `llvm-svn.asc` is 404 (measured 2026-12-08). Keep that.
- WasmEdge asset layout is discovered with `find` in the workflow —
  if upstream repackages, `summary/wasmedge-bin.txt` + the `find`
  output in the log show what was actually extracted.
- Wasker has **no release assets** (checked 2026-12-09: v0.2.1–v0.2.5
  all asset-less despite the README's `releases/latest/download`
  instructions), hence build-from-source with LLVM 22 apt packages.
- Wasmer cross artifacts: `experimental_artifact(true)` forces PIC +
  a final shared-object link through Wasmer's artifact builder. A
  Mach-O/COFF failure there is about *that link step*, not LLVM
  codegen. The fork emits `.o`s and sidesteps it.
- The `wasmer`/`wasmer-cross` jobs each rebuild the probe from
  crates.io (no cache). Slow but simple; add `rust-cache` only if
  queue times become the bottleneck.

## Deferred: WAMR and WAVM jobs

- **WAMR `wamrc`**: upstream can already emit what we want to measure
  (`--format=llvmir-unopt|llvmir-opt|object`, plus optimized `.bc`
  handed to an external `llc`/`clang -O3` via `WAMRC_LLC_COMPILER`).
  But its supported build path (`wamr-compiler/build_llvm.sh`) compiles
  LLVM **from source** (~30 min+ on 4 vCPU) — too slow for the first
  run. Add as a separate workflow/job once the fast results are in;
  expect the SIMD-on-aarch64 question (docs disagree: Weblox prior-art
  recorded x86-only on 2026-11-30; current upstream code checks
  `+neon`) to be settled by simply running it.
- **WAVM**: emits object + optimized/unoptimized LLVM IR and has guard
  pages built in, but needs LLVM 20+ (WAVM-LLVM 21 recommended) and a
  from-source WAVM build. Same treatment: follow-up job.

## After this bake-off (fork Phase A, in Weblox terms)

1. Native artifact from the winning emitter instantiates and runs
   turns; `engine_us_median` vs 70–72 µs decides go/no-go.
2. Fork the winner into our own `wasm2llvm` project: direct-call
   imports, pure signatures, static state, guard-page memory,
   relocatable output per triple. Ubuntu matrix built the same way
   this workflow builds (`docs/CROSS-COMPILE.md` pattern).
3. Runtime turn-cost and EH correctness through the shim remain the
   two named risks (`docs/WASM2LLVM.md` §What is still unknown).
