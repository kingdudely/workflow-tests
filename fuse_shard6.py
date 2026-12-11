#!/usr/bin/env python3
"""Range-fetch FUSE filesystem exposing one remote GGUF file (engram shard 6).

Reads are served from 1 MiB aligned chunks fetched via HTTP Range from HF,
cached in RAM (LRU, ~256 MiB). Stats printed on exit. Used so llama.cpp can
mmap the 110.6 GB engram as split shard 6 without storing it locally.
"""
import os, subprocess, sys, threading, time
from collections import OrderedDict

URL = ("https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF"
       "/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf")
NAME = "DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf"
SIZE = 110595290816
CHUNK = 1024 * 1024
MAXCACHE = 256

from fuse import FUSE, Operations

class RangeFS(Operations):
    def __init__(self):
        self.cache = OrderedDict()
        self.lock = threading.Lock()
        self.stats = {"fetches": 0, "bytes": 0, "hits": 0, "misses": 0}
        self.t0 = time.time()

    def _fetch(self, idx):
        start = idx * CHUNK
        end = min(start + CHUNK, SIZE) - 1
        for attempt in range(3):
            r = subprocess.run(["curl", "-sL", "-f", "--retry", "2",
                                "-r", f"{start}-{end}", URL],
                               capture_output=True, timeout=300)
            if r.returncode == 0 and len(r.stdout) == end - start + 1:
                with self.lock:
                    self.stats["fetches"] += 1; self.stats["bytes"] += len(r.stdout); self.stats["misses"] += 1
                return r.stdout
        raise IOError(f"range fetch failed chunk {idx}")

    def _chunk(self, idx):
        with self.lock:
            if idx in self.cache:
                self.cache.move_to_end(idx); self.stats["hits"] += 1
                return self.cache[idx]
        data = self._fetch(idx)
        with self.lock:
            self.cache[idx] = data
            while len(self.cache) > MAXCACHE:
                self.cache.popitem(last=False)
        return data

    def getattr(self, path, fh=None):
        if path == "/" + NAME:
            return dict(st_mode=0o100444, st_nlink=1, st_size=SIZE,
                        st_ctime=int(self.t0), st_mtime=int(self.t0), st_atime=int(self.t0))
        return dict(st_mode=0o40755, st_nlink=2, st_ctime=int(self.t0), st_mtime=int(self.t0), st_atime=int(self.t0))

    def readdir(self, path, fh=None):
        return [".", "..", NAME]

    def read(self, path, size, offset, fh=None):
        if offset + size > SIZE: size = SIZE - offset
        out = bytearray()
        while size > 0:
            idx = offset // CHUNK
            within = offset % CHUNK
            data = self._chunk(idx)
            take = min(size, len(data) - within)
            out += data[within:within+take]
            offset += take; size -= take
        return bytes(out)

    def open(self, path, flags): return 0
    def release(self, path, fh): return 0

if __name__ == "__main__":
    mountpoint = sys.argv[1]
    os.makedirs(mountpoint, exist_ok=True)
    print(f"mounting {NAME} ({SIZE} B) from HF at {mountpoint}", flush=True)
    FUSE(RangeFS(), mountpoint, foreground=False, threaded=True, allow_other=False)
    print("mounted", flush=True)
