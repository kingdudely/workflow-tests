#!/usr/bin/env python3
"""Stream-requantize probe for DeepSeek V4.1 engram (IQ4_NL -> low-bit).

Range-reads the remote GGUF header + first tensor sample from HF,
dequantizes with gguf-py (authoritative), requantizes to the first
supported low-bit type, reports cosine similarity, throughput, and
projected full-file time/size. Deliberately defensive: every stage
logs and the script exits 0 with a report unless HTTP totally fails.
"""
import json, math, os, struct, subprocess, sys, time

URL = ("https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF"
       "/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf")
OUTDIR = sys.argv[1] if len(sys.argv) > 1 else "results"
os.makedirs(OUTDIR, exist_ok=True)
REPORT = os.path.join(OUTDIR, "engram-rq-report.txt")
log_lines = []

def log(*a):
    s = " ".join(str(x) for x in a)
    print(s, flush=True); log_lines.append(s)

def range_get(start, end, dest):
    """Inclusive range GET via curl (follows HF redirect). Returns bytes written."""
    r = subprocess.run(["curl", "-sL", "-f", "-r", f"{start}-{end}", "-o", dest, URL],
                       capture_output=True, text=True, timeout=600)
    if r.returncode != 0:
        raise RuntimeError(f"range GET {start}-{end} failed rc={r.returncode}: {r.stderr[:200]}")
    return os.path.getsize(dest)

def parse_gguf_header(data: bytes):
    off = 0
    def u32():
        nonlocal off; v = struct.unpack_from("<I", data, off)[0]; off += 4; return v
    def u64():
        nonlocal off; v = struct.unpack_from("<Q", data, off)[0]; off += 8; return v
    def string():
        nonlocal off; n = u64(); s = data[off:off+n].decode("utf-8", "replace"); off += n; return s
    def skip_value(t):
        nonlocal off
        sizes = {0:1,1:1,2:2,3:2,4:4,5:4,6:4,7:1,10:8,11:8,12:8}
        if t in sizes: off += sizes[t]
        elif t == 8: n = u64(); off += n
        elif t == 9:
            sub = u32(); n = u64()
            if sub == 8:
                for _ in range(n): ln = u64(); off += ln
            else: off += sizes.get(sub, 4) * n
        else: raise ValueError(f"unknown gguf kv type {t}")
    magic = data[:4]; off = 4
    version = u32()
    if version == 1: raise ValueError("gguf v1 unsupported")
    ntensors = u64(); nkv = u64()
    log(f"gguf magic={magic} version={version} tensors={ntensors} kv={nkv}")
    for _ in range(nkv):
        _k = string(); _t = u32(); skip_value(_t)
    tensors = []
    for _ in range(ntensors):
        name = string(); nd = u32()
        dims = [u64() for _ in range(nd)]
        typ = u32(); toff = u64()
        tensors.append(dict(name=name, dims=dims, type=typ, offset=toff))
    log(f"header parsed OK ({len(tensors)} tensors), header bytes consumed={off}")
    return tensors

def main():
    t0 = time.time()
    # gguf-py from the llama.cpp clone in the job workspace
    sys.path.insert(0, os.path.join(os.getcwd(), "llama.cpp", "gguf-py"))
    try:
        import gguf
        from gguf import quants as GQ
        log("gguf-py import OK", getattr(gguf, "__version__", "?"))
    except Exception as e:
        log("gguf-py import FAILED:", repr(e)); return

    hdr_path = os.path.join(OUTDIR, "engram-head.bin")
    range_get(0, 32*1024*1024 - 1, hdr_path)
    with open(hdr_path, "rb") as f: head = f.read()
    tensors = parse_gguf_header(head)
    for t in tensors:
        log("tensor", t["name"], "dims", t["dims"], "type", t["type"], "offset", t["offset"])

    # ggml type id for IQ4_NL is 20 (GGML_TYPE_IQ4_NL); block size 18 bytes / 32 weights
    import numpy as np
    t = tensors[0]
    # elements in first tensor: stream a bounded sample (~256 MiB of tensor data)
    sample_bytes_target = 256 * 1024 * 1024
    # GGUF data offsets are absolute from file start (after header alignment in file;
    # gguf-py readers treat offset relative to data section start which for v3 files
    # written by llama.cpp convert is aligned absolute - we log both raw offset).
    start = t["offset"]
    chunk = os.path.join(OUTDIR, "chunk.bin")
    got = 0; first_chunk = None
    t_stream = time.time()
    while got < sample_bytes_target:
        n = min(8*1024*1024, sample_bytes_target - got)
        range_get(start + got, start + got + n - 1, chunk)
        with open(chunk, "rb") as f: data = f.read()
        if first_chunk is None: first_chunk = data
        got += len(data)
    stream_secs = time.time() - t_stream
    log(f"streamed {got/1e6:.0f} MB in {stream_secs:.1f}s = {got/stream_secs/1e6:.1f} MB/s")
    os.remove(chunk)

    # dequantize sample (IQ4_NL type id 20)
    try:
        arr = np.frombuffer(first_chunk[: 1024*1024], dtype=np.uint8)
        arr = arr[: (len(arr)//18)*18].reshape(-1, 18)
        deq = GQ.dequantize(arr, 20)
        log("dequantize IQ4_NL OK, shape", deq.shape, "sample mean/std", float(deq.mean()), float(deq.std()))
    except Exception as e:
        log("dequantize FAILED:", repr(e)); deq = None

    if deq is not None:
        import gguf
        for qt_name in ["Q2_K", "IQ2_XXS", "IQ1_S", "Q3_K", "Q4_K"]:
            qt = getattr(gguf.GGMLQuantizationType, qt_name, None)
            if qt is None: continue
            try:
                q = GQ.quantize(deq.astype(np.float32), qt)
                # round-trip cosine on first row block
                back = GQ.dequantize(q, qt)
                a = deq.ravel()[:100000].astype(np.float64); b = np.asarray(back).ravel()[:100000].astype(np.float64)
                cos = float(a @ b / (math.sqrt(a @ a) * math.sqrt(b @ b) + 1e-12))
                bpw = {"Q2_K":2.625,"IQ2_XXS":2.0625,"IQ1_S":1.0625,"Q3_K":3.4375,"Q4_K":4.5}[qt_name]
                proj_gb = 110.6 * bpw / 4.5
                log(f"requant {qt_name}: OK cos={cos:.4f} bytes/param={bpw/8:.3f} projected full engram={proj_gb:.1f} GB")
                with open(os.path.join(OUTDIR, f"rq-sample-{qt_name}.bin"), "wb") as f: f.write(q.tobytes() if hasattr(q,'tobytes') else bytes(q))
                break
            except Exception as e:
                log(f"requant {qt_name} FAILED:", repr(e)[:200])
    log(f"total elapsed {time.time()-t0:.0f}s")
    with open(REPORT, "w") as f: f.write("\n".join(log_lines))

if __name__ == "__main__":
    try: main()
    except Exception as e:
        log("FATAL", repr(e))
        with open(REPORT, "w") as f: f.write("\n".join(log_lines))
