#!/usr/bin/env bash
# genius6: strata engine hunt+launch, full engram requant, server-cache4,
# ds41 llama.cpp fit-off last chance
set -uo pipefail
ID="${1:?job id required}"
BIN=./llama.cpp/build/bin
BENCH=$BIN/llama-bench; CLI=$BIN/llama-cli
mkdir -p models results
RES="results/result-${ID}.md"; OUT="results/outputs-${ID}.txt"
MODEL=""
CODER1="models/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00001-of-00006.gguf"
CODER6="models/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf"
ENGRAM_URL="https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf"
ENGRAM_SIZE=110595290816
dl(){ curl -fL --retry 3 -o "$2" "$1" && ls -lh "$2"; }
hdr(){ { echo "# $ID"; echo "date: $(date -u +%FT%TZ)"; df -h / | tail -1; free -h; } | tee "$RES" | tee -a "$OUT"; }
coder_shards(){
  local s f
  for s in 00001-of-00006 00002-of-00006 00003-of-00006 00004-of-00006 00005-of-00006; do
    f="DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-${s}.gguf"
    dl "https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF/resolve/main/IQ2_XXS/$f" "models/$f" || return 1
  done
  MODEL="$CODER1"
}
make_sparse6(){
  curl -sL -f -r 0-67108863 -o models/engram-head64.bin "$ENGRAM_URL" || return 1
  rm -f "$CODER6"; truncate -s "$ENGRAM_SIZE" "$CODER6"
  dd if=models/engram-head64.bin of="$CODER6" conv=notrunc status=none
  rm -f models/engram-head64.bin
}
MATH192="Sara had 240 stickers. She gave one third of them to her brother, then bought 5 packs of 12 stickers each. After that she lost 28 stickers. How many stickers does she have now? Show brief reasoning, then a final line: ANSWER: <number>"

hdr
case "$ID" in
ds41-fitoff)
  coder_shards || { echo DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  make_sparse6 || { echo SPARSE6_FAILED | tee -a "$RES"; exit 3; }
  echo "## bench fit-off f16kv pp32 tg16" | tee -a "$RES"
  timeout 1200 "$BENCH" -m "$MODEL" -p 32 -n 16 -r 1 -t 4 -ctk f16 -ctv f16 2>/tmp/bench-err.log | tee -a "$RES" -a "$OUT" || echo "BENCH_FITO completing ($?)" | tee -a "$RES"
  tail -5 /tmp/bench-err.log | tee -a "$RES"
  echo "## gen fit-off" | tee -a "$RES"
  timeout 1200 "$CLI" -m "$MODEL" -t 4 -c 4096 -ctk f16 -ctv f16 -fa off --fit off -p "$MATH192" -n 384 --temp 0 -st 2>&1 | tail -30 | tee -a "$RES" -a "$OUT" || echo "GEN_FITO_FAILED" | tee -a "$RES"
  ;;
strata-hunt)
  sudo apt-get update -qq >/dev/null 2>&1; sudo apt-get install -y -qq libgl1 xvfb >/dev/null 2>&1; echo "apt libgl rc=$?" | tee -a "$RES"
  dl "https://github.com/Niko1221/Strata/releases/download/v0.2.29/Strata-0.2.29-linux-x86_64.AppImage" ./Strata.AppImage && chmod +x ./Strata.AppImage
  ./Strata.AppImage --appimage-extract >/tmp/appimage.log 2>&1
  echo "## AppImage usr/bin:" | tee -a "$RES"; find squashfs-root/usr/bin -type f 2>/dev/null | tee -a "$RES"
  DESK=$(find squashfs-root -name "strata-desktop" -type f | head -1)
  echo "## desktop --help under xvfb" | tee -a "$RES"
  timeout 60 xvfb-run -a "./$DESK" --help 2>&1 | head -40 | tee -a "$RES" -a "$OUT" || echo "DESKTOP_HELP_EXITED" | tee -a "$RES"
  echo "## search all release assets for dsv41/engine binaries" | tee -a "$RES"
  curl -s https://api.github.com/repos/Niko1221/Strata/releases/latest | python3 -c "import sys,json; d=json.load(sys.stdin); [print(a['name']) for a in d.get('assets',[]) if any(k in a['name'].lower() for k in ['dsv41','deepseek','engine','linux'])]" | tee -a "$RES"
  pip install -q fusepy 2>&1 | tail -1
  sudo apt-get install -y -qq libfuse2 >/dev/null 2>&1
  coder_shards || { echo CODER_DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  mkdir -p models/fuse6
  python3 fuse_shard6.py "$(pwd)/models/fuse6" > /tmp/fuse.log 2>&1 &
  OK=0; for i in $(seq 1 30); do [ -e "models/fuse6/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf" ] && OK=1 && break; sleep 2; done
  echo "FUSE_OK=$OK" | tee -a "$RES"; cat /tmp/fuse.log | tee -a "$RES"
  [ "$OK" = 1 ] && ln -sf "$(pwd)/models/fuse6/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf" "$CODER6" && ln -sf "$ENGRAM_URL" /dev/null 2>/dev/null; ls -lh models/ | tee -a "$RES"
  echo "## desktop launch deepseek41 (xvfb, 10m cap)" | tee -a "$RES"
  echo "hello" | timeout 600 xvfb-run -a "./$DESK" launch --family deepseek41 --model ist-das-2.00bpw --model-path "$(pwd)/models" 2>&1 | head -100 | tee -a "$RES" -a "$OUT" || echo "DESKTOP_LAUNCH_EXITED" | tee -a "$RES"
  fusermount -u models/fuse6 2>/dev/null || true
  ;;
engram-full-rq)
  pip install -q numpy 2>&1 | tail -1
  timeout 15000 python3 engram_full.py results 2>&1 | tee -a "$RES" -a "$OUT"
  ls -lh results/ | tee -a "$RES"; df -h / | tail -1 | tee -a "$RES"
  ;;
server-cache4)
  Q1="models/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf"; Q2="models/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf"
  dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" "$Q1" && dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf" "$Q2"
  MODEL="$Q1"
  T0=$(date +%s)
  ./llama.cpp/build/bin/llama-server -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on --port 18080 --host 127.0.0.1 > /tmp/server.log 2>&1 &
  SRVPID=$!
  UP=0
  for i in $(seq 1 300); do curl -sf http://127.0.0.1:18080/health >/dev/null 2>&1 && { UP=1; break; }; sleep 3; done
  echo "SERVER_UP=$UP after $(( $(date +%s) - T0 ))s" | tee -a "$RES"
  if [ "$UP" = 1 ]; then
  python3 -u - <<'PY' 2>&1 | tee -a "$RES"
import json, time, urllib.request, urllib.error, traceback
prefix = ("You are a precise reasoning assistant. Answer concisely with brief reasoning then a final line ANSWER: <value>. " * 200)
qs = ["What is 17*24? Final line ANSWER: <number>",
      "If a train goes 90 km in 1.5 hours what is its speed? Final line ANSWER: <number>",
      "How many days are in 7 weeks? Final line ANSWER: <number>",
      "What is 15 percent of 200? Final line ANSWER: <number>",
      "If x+9=21 what is x? Final line ANSWER: <number>"]
for i, q in enumerate(qs):
    try:
        body = json.dumps({"messages":[{"role":"system","content":prefix},{"role":"user","content":q}],
                           "max_tokens":160,"temperature":0}).encode()
        req = urllib.request.Request("http://127.0.0.1:18080/v1/chat/completions", data=body,
                                     headers={"Content-Type":"application/json"})
        t0=time.time()
        with urllib.request.urlopen(req, timeout=600) as r: d=json.load(r)
        dt=time.time()-t0; tm=d.get("timings",{})
        print(f"Q{i+1} wall={dt:.2f}s prompt_n={tm.get('prompt_n')} prompt_per_s={tm.get('prompt_per_second')} pred_per_s={tm.get('predicted_per_second')} cache_n={tm.get('cache_n')}", flush=True)
        print("  ans:", d["choices"][0]["message"]["content"][:120].replace("\n"," "), flush=True)
    except urllib.error.HTTPError as e:
        print(f"Q{i+1} HTTP {e.code}: {e.read()[:300]!r}", flush=True)
    except Exception:
        traceback.print_exc()
PY
  fi
  kill $SRVPID 2>/dev/null; tail -3 /tmp/server.log | tee -a "$RES"
  ;;
*) echo "unknown job $ID"; exit 1 ;;
esac
echo "DONE $ID" | tee -a "$RES"
