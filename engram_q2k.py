#!/usr/bin/env python3
"""Custom Q2_K requantizer for DeepSeek V4.1 engram rows (format-compatible
with ggml Q2_K; algorithm transcribed from ggml-quants.c reference quantizer,
simplified min/max per 16-subblock). Validates by gguf-py round-trip cosine.
Streams engram rows from HF via range GETs (never stores the 110GB original).
"""
import math, os, subprocess, sys, time
import numpy as np

URL = ("https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF"
       "/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf")
OUTDIR = sys.argv[1] if len(sys.argv) > 1 else "results"
os.makedirs(OUTDIR, exist_ok=True)
lines = []
def log(*a):
    s = " ".join(str(x) for x in a); print(s, flush=True); lines.append(s)

def range_get(start, end, dest):
    r = subprocess.run(["curl", "-sL", "-f", "-r", f"{start}-{end}", "-o", dest, URL],
                       capture_output=True, text=True, timeout=900)
    if r.returncode != 0: raise RuntimeError(f"range rc={r.returncode} {r.stderr[:120]}")
    return os.path.getsize(dest)

def quantize_q2k_rows(x: np.ndarray) -> bytes:
    """x: (n,256) float32 -> Q2_K blocks (84B each): d f16, dmin f16, scales[16], qs[64]."""
    n = x.shape[0]
    sb = x.reshape(n, 16, 16)  # 16 subblocks of 16
    mins = sb.min(axis=2)      # (n,16)
    maxs = sb.max(axis=2)
    # following make_qkx2 semantics: min<=0 else 0; scale=(max-min)/3
    mins_c = np.where(mins > 0, 0.0, mins)
    scales = np.where(maxs > mins_c, (maxs - mins_c) / 3.0, 0.0).astype(np.float32)
    minabs = (-mins_c).astype(np.float32)
    max_scale = scales.max(axis=1, keepdims=True)   # (n,1)
    max_min = minabs.max(axis=1, keepdims=True)
    d = np.where(max_scale > 0, (max_scale / 15.0), 0.0).astype(np.float32)
    dmin = np.where(max_min > 0, (max_min / 15.0), 0.0).astype(np.float32)
    # fp16 rounding exactly like ggml storage
    d16 = d.astype(np.float16).astype(np.float32)
    dmin16 = dmin.astype(np.float16).astype(np.float32)
    sc_nib = np.where(max_scale > 0, np.floor(15.0 * scales / np.where(max_scale==0,1,max_scale) + 0.5), 0).clip(0,15).astype(np.uint8)
    mn_nib = np.where(max_min > 0, np.floor(15.0 * minabs / np.where(max_min==0,1,max_min) + 0.5), 0).clip(0,15).astype(np.uint8)
    scale_byte = (sc_nib | (mn_nib << 4)).astype(np.uint8)  # (n,16)
    # second pass values with quantized scales (reference quantizer behavior)
    dsec = d16 * sc_nib.astype(np.float32)      # (n,16)
    dmsec = dmin16 * mn_nib.astype(np.float32)  # (n,16)
    with np.errstate(divide="ignore", invalid="ignore"):
        L = np.floor((sb + dmsec[:, :, None]) / np.where(dsec[:, :, None] == 0, 1, dsec[:, :, None]) + 0.5)
    L = np.where(dsec[:, :, None] == 0, 0, L).clip(0, 3).astype(np.uint8).reshape(n, 256)
    # pack qs: for j128 in {0,128}: 32 bytes: L[j+l] | L[j+l+32]<<2 | L[j+l+64]<<4 | L[j+l+96]<<6
    qs = np.empty((n, 64), dtype=np.uint8)
    for half in range(2):
        b = L[:, half*128:(half+1)*128].reshape(n, 4, 32)
        qs[:, half*32:(half+1)*32] = (b[:,0,:] | (b[:,1,:] << 2) | (b[:,2,:] << 4) | (b[:,3,:] << 6)).astype(np.uint8)
    out = np.empty((n, 84), dtype=np.uint8)
    # write f16 d/dmin explicitly (little-endian fp16 bits)
    # serialized ggml Q2_K layout (per gguf-py dequantize_blocks): scales|qs|d|dmin
    out[:, 0:16] = scale_byte
    out[:, 16:80] = qs
    out[:, 80:82] = d16.astype(np.float16).view(np.uint8).reshape(n, 2)
    out[:, 82:84] = dmin16.astype(np.float16).view(np.uint8).reshape(n, 2)
    return out.tobytes()

def main():
    sys.path.insert(0, os.path.join(os.getcwd(), "llama.cpp", "gguf-py"))
    import gguf
    from gguf import quants as GQ
    DATA_START = 416  # proven: header_end=401, alignment=32
    ROW_BYTES = 144   # 256 weights IQ4_NL
    SAMPLE_ROWS = 200000
    t0 = time.time()
    buf = os.path.join(OUTDIR, "q2k-sample.bin")
    need = ROW_BYTES * SAMPLE_ROWS
    ts = time.time(); got = range_get(DATA_START, DATA_START + need - 1, buf)
    log(f"streamed {got/1e6:.1f}MB/{SAMPLE_ROWS} rows in {time.time()-ts:.1f}s")
    raw = np.fromfile(buf, dtype=np.uint8)[: (got//18)*18].reshape(-1, 18)
    deq = GQ.dequantize(raw, 20).astype(np.float32)  # IQ4_NL
    rows = deq.reshape(-1, 256)
    log("rows", rows.shape, "std", float(rows.std()))
    tq = time.time()
    qbytes = quantize_q2k_rows(rows)
    log(f"custom Q2_K quantize {rows.shape[0]} rows in {time.time()-tq:.1f}s -> {len(qbytes)/1e6:.1f}MB")
    qarr = np.frombuffer(qbytes, dtype=np.uint8).reshape(-1, 84)
    qt_id = int(gguf.GGMLQuantizationType.Q2_K)
    back = np.asarray(GQ.dequantize(qarr, qt_id), dtype=np.float64).reshape(-1, 256)
    a = rows.ravel().astype(np.float64); b = back.ravel()
    m = min(len(a), len(b)); a, b = a[:m], b[:m]
    cos = float(a @ b / (math.sqrt(a @ a) * math.sqrt(b @ b) + 1e-12))
    rmse = float(np.sqrt(np.mean((a-b)**2)))
    log(f"roundtrip cosine={cos:.4f} rmse={rmse:.4f} signal_std={float(rows.std()):.4f}")
    log(f"projected full engram Q2_K = {768022850*84/1e9:.1f} GB (vs 110.6GB IQ4_NL); transformer IQ1 37GB + this = ~102GB total if 2-bit both")
    with open(os.path.join(OUTDIR, "q2k-sample-out.bin"), "wb") as f: f.write(qbytes)
    log(f"elapsed {time.time()-t0:.0f}s")
    open(os.path.join(OUTDIR, "engram-q2k-report.txt"), "w").write("\n".join(lines))

if __name__ == "__main__":
    try: main()
    except Exception as e:
        log("FATAL", repr(e)); open(os.path.join(OUTDIR, "engram-q2k-report.txt"), "w").write("\n".join(lines))
