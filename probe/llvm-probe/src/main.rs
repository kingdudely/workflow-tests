// Compile a wasm module with Wasmer's LLVM backend and report what it emits.
//
//   llvm-probe <file.wasm> [threads] [opt] [out-artifact] [debug-dir] [target-triple]
//
// `experimental_artifact` is what produces a native ELF image instead of
// Wasmer's rkyv `.wasmu`: it also forces PIC and the small code model.
// `module.serialize()` returns those ELF bytes for a native artifact.
//
// With a debug dir, LLVM callbacks also write `<kind>.o` (one relocatable
// object per wasm function), the `.preopt.ll` / `.postopt.ll` IR, and the
// linked `wasmer-image.so` under `<debug-dir>/<module-hash>/`.

use std::num::NonZero;
use std::path::PathBuf;
use std::time::Instant;
use wasmer::{Module, Store};
use wasmer_compiler::EngineBuilder;
use wasmer_compiler_llvm::{LLVM, LLVMCallbacks, LLVMOptLevel};
use wasmer_types::target::{Target, Triple};

fn peak_rss_mib() -> u64 {
    std::fs::read_to_string("/proc/self/status")
        .ok()
        .and_then(|s| {
            s.lines()
                .find(|l| l.starts_with("VmHWM:"))
                .and_then(|l| l.split_whitespace().nth(1).map(|v| v.to_string()))
        })
        .and_then(|v| v.parse::<u64>().ok())
        .unwrap_or(0)
        / 1024
}

fn main() {
    let mut args = std::env::args().skip(1);
    let path = args
        .next()
        .expect("usage: llvm-probe <file.wasm> [threads] [opt] [out] [debug_dir]");
    let threads: usize = args.next().unwrap_or_else(|| "4".into()).parse().unwrap();
    let opt = args.next().unwrap_or_else(|| "aggressive".into());
    let out = args.next();
    // Empty string means "no debug dir" (shell placeholder when only a
    // target triple follows).
    let debug_dir = args.next().filter(|s| !s.is_empty());
    let target_triple = args.next().filter(|s| !s.is_empty());

    let bytes = std::fs::read(&path).expect("read wasm");
    println!("input_bytes {}", bytes.len());

    let mut compiler = LLVM::new();
    compiler.opt_level(match opt.as_str() {
        "none" => LLVMOptLevel::None,
        "less" => LLVMOptLevel::Less,
        "default" => LLVMOptLevel::Default,
        "aggressive" => LLVMOptLevel::Aggressive,
        other => panic!("unknown opt level {other}"),
    });
    compiler.num_threads(NonZero::new(threads).unwrap());
    compiler.experimental_artifact(true);
    if let Some(dir) = debug_dir.as_deref() {
        compiler.callbacks(Some(
            LLVMCallbacks::new(PathBuf::from(dir)).expect("create debug dir"),
        ));
    }
    println!("experimental_artifact true (pic + native elf)");

    let mut builder = EngineBuilder::new(compiler);
    if let Some(t) = target_triple.as_deref() {
        let triple: Triple = t.parse().expect("parse target triple");
        // Empty cpu-feature set: the host's x86 features must not leak
        // into e.g. an aarch64 TargetMachine.
        builder = builder.set_target(Some(Target::new(triple, enumset::EnumSet::empty())));
        println!("target_triple {t}");
    }
    let store = Store::new(builder);
    let t = Instant::now();
    let res = Module::new(&store, &bytes);
    let wall = t.elapsed().as_secs_f64();

    match res {
        Ok(module) => {
            println!("RESULT ok wall_s={wall:.3} threads={threads} opt={opt}");
            if let Some(out) = out {
                let t = Instant::now();
                match module.serialize() {
                    Ok(data) => {
                        let n = data.len();
                        std::fs::write(&out, &data).expect("write artifact");
                        println!(
                            "ARTIFACT {out} bytes={n} wall_s={:.3}",
                            t.elapsed().as_secs_f64()
                        );
                    }
                    Err(e) => println!("ARTIFACT err {e}"),
                }
            }
        }
        Err(e) => println!("RESULT err wall_s={wall:.3} threads={threads} opt={opt} err={e}"),
    }
    println!("peak_rss_MiB {}", peak_rss_mib());
}
