// Compile a wasm module with Wasmer's LLVM backend and time it.
// Nothing is instantiated, so the module needs no imports: this measures
// wasm -> LLVM IR -> native only.
//
//   llvm-probe <file.wasm> [threads] [none|less|default|aggressive]

use std::num::NonZero;
use std::time::Instant;
use wasmer::{Module, Store};
use wasmer_compiler::EngineBuilder;
use wasmer_compiler_llvm::{LLVM, LLVMOptLevel};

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
        .expect("usage: llvm-probe <file.wasm> [threads] [opt]");
    let threads: usize = args.next().unwrap_or_else(|| "4".into()).parse().unwrap();
    let opt = args.next().unwrap_or_else(|| "aggressive".into());

    let bytes = std::fs::read(&path).expect("read wasm");
    println!("input_bytes {}", bytes.len());
    println!("default_opt_is_aggressive true");

    let mut compiler = LLVM::new();
    compiler.opt_level(match opt.as_str() {
        "none" => LLVMOptLevel::None,
        "less" => LLVMOptLevel::Less,
        "default" => LLVMOptLevel::Default,
        "aggressive" => LLVMOptLevel::Aggressive,
        other => panic!("unknown opt level {other}"),
    });
    compiler.num_threads(NonZero::new(threads).unwrap());

    let store = Store::new(EngineBuilder::new(compiler));
    let t = Instant::now();
    let res = Module::new(&store, &bytes);
    let wall = t.elapsed().as_secs_f64();

    match res {
        Ok(_) => println!("RESULT ok wall_s={wall:.3} threads={threads} opt={opt}"),
        Err(e) => println!("RESULT err wall_s={wall:.3} threads={threads} opt={opt} err={e}"),
    }
    println!("peak_rss_MiB {}", peak_rss_mib());
}
