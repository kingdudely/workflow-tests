#!/usr/bin/env python3
"""Full engram stream-requant: IQ4_NL (110.6GB remote) -> Q2_K GGUF (64.5GB local).

Pipeline per segment (5M rows): 8 parallel curl range workers download raw
segment parts -> gguf-py dequantize IQ4_NL -> custom numpy Q2_K quantizer
(layout scales|qs|d|dmin, validated) -> append to output GGUF whose header
is the original header with tensor type patched to Q2_K.
Peak disk ~= output size + one segment. Reports throughput + spot cosine.
"""
import math, os, re, struct, subprocess, sys, time
import numpy as np

URL = ("https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF"
       "/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf")
OUTDIR = sys.argv[1] if len(sys.argv) > 1 else "results"
OUTFILE = os.path.join(OUTDIR, "engram-Q2_K.gguf")
SEG_ROWS = 5_000_000
ROW_BYTES = 144
TOTAL_ROWS = 768_022_850
DATA_START = 416
lines = []
def log(*a):
    s = " ".join(str(x) for x in a); print(s, flush=True); lines.append(s)

def quantize_q2k_rows(x: np.ndarray) -> bytes:
    n = x.shape[0]
    sb = x.reshape(n, 16, 16)
    mins = sb.min(axis=2); maxs = sb.max(axis=2)
    mins_c = np.where(mins > 0, 0.0, mins)
    scales = np.where(maxs > mins_c, (maxs - mins_c) / 3.0, 0.0).astype(np.float32)
    minabs = (-mins_c).astype(np.float32)
    max_scale = scales.max(axis=1, keepdims=True); max_min = minabs.max(axis=1, keepdims=True)
    d = np.where(max_scale > 0, (max_scale / 15.0), 0.0).astype(np.float32)
    dmin = np.where(max_min > 0, (max_min / 15.0), 0.0).astype(np.float32)
    d16 = d.astype(np.float16).astype(np.float32); dmin16 = dmin.astype(np.float16).astype(np.float32)
    sc_nib = np.where(max_scale > 0, np.floor(15.0 * scales / np.where(max_scale==0,1,max_scale) + 0.5), 0).clip(0,15).astype(np.uint8)
    mn_nib = np.where(max_min > 0, np.floor(15.0 * minabs / np.where(max_min==0,1,max_min) + 0.5), 0).clip(0,15).astype(np.uint8)
    scale_byte = (sc_nib | (mn_nib << 4)).astype(np.uint8)
    dsec = d16 * sc_nib.astype(np.float32); dmsec = dmin16 * mn_nib.astype(np.float32)
    with np.errstate(divide="ignore", invalid="ignore"):
        L = np.floor((sb + dmsec[:, :, None]) / np.where(dsec[:, :, None] == 0, 1, dsec[:, :, None]) + 0.5)
    L = np.where(dsec[:, :, None] == 0, 0, L).clip(0, 3).astype(np.uint8).reshape(n, 256)
    qs = np.empty((n, 64), dtype=np.uint8)
    for half in range(2):
        b = L[:, half*128:(half+1)*128].reshape(n, 4, 32)
        qs[:, half*32:(half+1)*32] = (b[:,0,:] | (b[:,1,:] << 2) | (b[:,2,:] << 4) | (b[:,3,:] << 6)).astype(np.uint8)
    out = np.empty((n, 84), dtype=np.uint8)
    out[:, 0:16] = scale_byte; out[:, 16:80] = qs
    out[:, 80:82] = d16.astype(np.float16).view(np.uint8).reshape(n, 2)
    out[:, 82:84] = dmin16.astype(np.float16).view(np.uint8).reshape(n, 2)
    return out.tobytes()

def find_type_field_offset(header: bytes) -> int:
    """Walk GGUF header, return byte offset of first tensor's type u32."""
    off = 4
    def u32():
        nonlocal off; v = struct.unpack_from("<I", header, off)[0]; off += 4; return v
    def u64():
        nonlocal off; v = struct.unpack_from("<Q", header, off)[0]; off += 8; return v
    def string():
        nonlocal off; n = u64(); off += n
    def skip(t):
        nonlocal off
        sizes = {0:1,1:1,2:2,3:2,4:4,5:4,6:4,7:1,10:8,11:8,12:8}
        if t == 8: n = u64(); off += n
        elif t == 9:
            sub = u32(); n = u64()
            if sub == 8:
                for _ in range(n): ln = u64(); off += ln
            else: off += sizes.get(sub,4)*n
        else: off += sizes[t]
    u32(); nt = u64(); nkv = u64()
    for _ in range(nkv):
        string(); t = u32(); skip(t)
    string(); nd = u32()
    for _ in range(nd): u64()
    return off  # type field position

def segment_download(start_row, nrows, destdir):
    start = DATA_START + start_row * ROW_BYTES
    total = nrows * ROW_BYTES
    nworkers = 8
    chunk = (total + nworkers - 1) // nworkers
    procs = []; parts = []
    for w in range(nworkers):
        s = start + w*chunk; e = min(s+chunk, start+total) - 1
        if s > e: continue
        p = os.path.join(destdir, f"part{w}.bin"); parts.append(p)
        procs.append(subprocess.Popen(["curl", "-sL", "-f", "-r", f"{s}-{e}", "-o", p, URL],
                                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL))
    for p in procs: p.wait()
    raw = bytearray()
    for p in parts:
        raw += open(p, "rb").read(); os.remove(p)
    return bytes(raw)

def main():
    sys.path.insert(0, os.path.join(os.getcwd(), "llama.cpp", "gguf-py"))
    import gguf
    from gguf import quants as GQ
    # Q2_K enum id straight from ggml-common.h in the clone (authoritative)
    hdr_txt = open("llama.cpp/ggml/include/ggml-common.h").read()
    m = re.search(r"GGML_TYPE_Q2_K\s*=\s*(\d+)", hdr_txt)
    q2k_id = int(m.group(1)) if m else 10
    log(f"GGML_TYPE_Q2_K = {q2k_id}")
    # header: first 416 bytes (header_end 401 + padding), patch type field
    head_path = os.path.join(OUTDIR, "head416.bin")
    subprocess.run(["curl", "-sL", "-f", "-r", f"0-{DATA_START-1}", "-o", head_path, URL], check=True, timeout=300)
    header = bytearray(open(head_path, "rb").read())
    toff = find_type_field_offset(bytes(header))
    old = struct.unpack_from("<I", header, toff)[0]
    struct.pack_into("<I", header, toff, q2k_id)
    log(f"patched tensor type at header byte {toff}: {old} (IQ4_NL) -> {q2k_id} (Q2_K)")
    tmpdir = os.path.join(OUTDIR, "segtmp"); os.makedirs(tmpdir, exist_ok=True)
    os.makedirs(OUTDIR, exist_ok=True)
    t0 = time.time(); done_rows = 0; first_deq = None
    with open(OUTFILE, "wb") as out:
        out.write(bytes(header))
        while done_rows < TOTAL_ROWS:
            nrows = min(SEG_ROWS, TOTAL_ROWS - done_rows)
            raw = segment_download(done_rows, nrows, tmpdir)
            arr = np.frombuffer(raw, dtype=np.uint8)
            arr = arr[: (len(arr)//18)*18].reshape(-1, 18)
            deq = GQ.dequantize(arr, 20).astype(np.float32)
            rows = deq.reshape(-1, 256)
            if first_deq is None: first_deq = rows[:1000].copy()
            out.write(quantize_q2k_rows(rows))
            done_rows += len(rows)
            if (done_rows // SEG_ROWS) % 10 == 0 or done_rows >= TOTAL_ROWS:
                el = time.time() - t0
                log(f"progress rows={done_rows}/{TOTAL_ROWS} elapsed={el:.0f}s rate={done_rows/max(el,1):.0f} rows/s eta={(TOTAL_ROWS-done_rows)/max(done_rows/max(el,1),1)/60:.0f}min")
    log(f"DONE rows={done_rows} total_time={time.time()-t0:.0f}s size={os.path.getsize(OUTFILE)/1e9:.2f}GB")
    # spot verify: read back first 1000 rows from written file and cosine vs deq sample
    with open(OUTFILE, "rb") as f:
        f.seek(DATA_START); blk = np.frombuffer(f.read(1000*84), dtype=np.uint8).reshape(-1, 84)
    back = np.asarray(GQ.dequantize(blk, gguf.GGMLQuantizationType.Q2_K), dtype=np.float64).reshape(-1, 256)
    a = first_deq.ravel().astype(np.float64); b = back.ravel()
    mm = min(len(a), len(b))
    cos = float(a[:mm] @ b[:mm] / (math.sqrt(a[:mm]@a[:mm]) * math.sqrt(b[:mm]@b[:mm]) + 1e-12))
    log(f"written-file spot cosine (first 1000 rows) = {cos:.4f}")
    open(os.path.join(OUTDIR, "engram-full-report.txt"), "w").write("\n".join(lines))

if __name__ == "__main__":
    try: main()
    except Exception as e:
        log("FATAL", repr(e)); open(os.path.join(OUTDIR, "engram-full-report.txt"), "w").write("\n".join(lines))
