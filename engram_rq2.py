#!/usr/bin/env python3
"""Engram stream-requant v2: correct GGUF data-section alignment + row reshape.

v1 bug: read tensor data from file offset 0 (header bytes) instead of
align_up(header_end, alignment). Fixed: parse general.alignment,
data_start = align_up(consumed, alignment); tensor file offset =
data_start + tensor.offset. IQ4_NL: 18B blocks / 32 weights; engram row
= 256 weights = 8 blocks. Requant targets checked on shape (-1,256).
"""
import math, os, struct, subprocess, sys, time

URL = ("https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF"
       "/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf")
OUTDIR = sys.argv[1] if len(sys.argv) > 1 else "results"
os.makedirs(OUTDIR, exist_ok=True)
REPORT = os.path.join(OUTDIR, "engram-rq-report.txt")
lines = []
def log(*a):
    s = " ".join(str(x) for x in a); print(s, flush=True); lines.append(s)

def range_get(start, end, dest):
    r = subprocess.run(["curl", "-sL", "-f", "-r", f"{start}-{end}", "-o", dest, URL],
                       capture_output=True, text=True, timeout=900)
    if r.returncode != 0: raise RuntimeError(f"range {start}-{end} rc={r.returncode} {r.stderr[:150]}")
    return os.path.getsize(dest)

def parse_header(data):
    off = 0; alignment = 32
    def u32():
        nonlocal off; v = struct.unpack_from("<I", data, off)[0]; off += 4; return v
    def u64():
        nonlocal off; v = struct.unpack_from("<Q", data, off)[0]; off += 8; return v
    def i64():
        nonlocal off; v = struct.unpack_from("<q", data, off)[0]; off += 8; return v
    def string():
        nonlocal off; n = u64(); s = data[off:off+n].decode("utf-8", "replace"); off += n; return s
    def read_value(t):
        nonlocal off, alignment
        sizes = {0:1,1:1,2:2,3:2,4:4,5:4,6:4,7:1,10:8,11:8,12:8}
        if t == 8: n = u64(); s = data[off:off+n].decode("utf-8","replace"); off += n; return s
        if t == 9:
            sub = u32(); n = u64()
            if sub == 8:
                for _ in range(n): ln = u64(); off += ln
            else: off += sizes.get(sub,4)*n
            return None
        fmt = {0:"<B",1:"<b",2:"<H",3:"<h",4:"<I",5:"<i",6:"<f",7:"<B",10:"<Q",11:"<q",12:"<d"}[t]
        v = struct.unpack_from(fmt, data, off)[0]; off += sizes[t]; return v
    assert data[:4] == b"GGUF"; off = 4
    version = u32(); nt = u64(); nkv = u64()
    log(f"version={version} tensors={nt} kv={nkv}")
    for _ in range(nkv):
        k = string(); t = u32(); v = read_value(t)
        if k == "general.alignment": alignment = int(v)
    tensors = []
    for _ in range(nt):
        name = string(); nd = u32(); dims = [u64() for _ in range(nd)]; typ = u32(); toff = u64()
        tensors.append(dict(name=name, dims=dims, type=typ, offset=toff))
    data_start = (off + alignment - 1) // alignment * alignment
    log(f"header_end={off} alignment={alignment} data_start={data_start}")
    for t in tensors: log("tensor", t["name"], t["dims"], "type", t["type"], "rel_off", t["offset"], "abs_off", data_start + t["offset"])
    return tensors, data_start

def main():
    t0 = time.time()
    sys.path.insert(0, os.path.join(os.getcwd(), "llama.cpp", "gguf-py"))
    import gguf
    from gguf import quants as GQ
    import numpy as np
    log("gguf-py/numpy OK")
    hdr = os.path.join(OUTDIR, "head.bin")
    range_get(0, 8*1024*1024 - 1, hdr)
    tensors, data_start = parse_header(open(hdr, "rb").read())
    t = tensors[0]
    ROW_BYTES = 144  # 256 weights IQ4_NL = 8 blocks * 18B
    SAMPLE_ROWS = 200000
    need = ROW_BYTES * SAMPLE_ROWS
    start = data_start + t["offset"]
    buf_path = os.path.join(OUTDIR, "sample.bin")
    ts = time.time(); got = range_get(start, start + need - 1, buf_path)
    log(f"streamed {got/1e6:.1f} MB in {time.time()-ts:.1f}s = {got/(time.time()-ts)/1e6:.1f} MB/s from abs_off={start}")
    raw = np.fromfile(buf_path, dtype=np.uint8)
    raw = raw[: (len(raw)//18)*18].reshape(-1, 18)
    deq = GQ.dequantize(raw, 20)  # IQ4_NL
    log("dequant shape", deq.shape, "mean", float(np.nanmean(deq)), "std", float(np.nanstd(deq)),
        "nanfrac", float(np.isnan(deq).mean()))
    rows = np.asarray(deq, dtype=np.float32).reshape(-1, 256)
    log("rows shape", rows.shape)
    for qt_name in ["Q2_K", "IQ2_XXS", "IQ1_S", "Q3_K"]:
        qt = getattr(gguf.GGMLQuantizationType, qt_name, None)
        if qt is None: continue
        try:
            q = GQ.quantize(rows, qt)
            qarr = np.asarray(q)
            back = np.asarray(GQ.dequantize(qarr.reshape(-1, qarr.shape[-1]) if qarr.ndim > 1 else qarr, qt), dtype=np.float64).ravel()
            a = rows.ravel().astype(np.float64)[:200000]; m = min(len(a), len(back)); a, b = a[:m], back[:m]
            cos = float(a @ b / (math.sqrt(a @ a) * math.sqrt(b @ b) + 1e-12))
            bpw = {"Q2_K":2.625,"IQ2_XXS":2.0625,"IQ1_S":1.0625,"Q3_K":3.4375}[qt_name]
            log(f"requant {qt_name}: cos={cos:.4f} projected_engram_GB={110.6*bpw/4.5:.1f}")
            with open(os.path.join(OUTDIR, f"rq2-sample-{qt_name}.bin"), "wb") as f:
                f.write(qarr.tobytes())
        except Exception as e:
            log(f"requant {qt_name} FAILED:", repr(e)[:250])
    log(f"elapsed {time.time()-t0:.0f}s")
    open(REPORT, "w").write("\n".join(lines))

if __name__ == "__main__":
    try: main()
    except Exception as e:
        log("FATAL", repr(e)); open(REPORT, "w").write("\n".join(lines))
