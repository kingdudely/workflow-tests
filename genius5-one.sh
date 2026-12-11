#!/usr/bin/env bash
# genius5: fuse6 v5 (no threaded opt), strata desktop/control deep probe,
# engram-q2k2 (layout fixed), server-cache3 (curl -sf, stderr captured)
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
ds41-fuse6)
  coder_shards || { echo DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  sudo apt-get update -qq >/dev/null 2>&1; sudo apt-get install -y -qq libfuse2 >/dev/null 2>&1; echo "libfuse2 rc=$?" | tee -a "$RES"
  pip install -q fusepy 2>&1 | tail -1
  mkdir -p models/fuse6
  python3 fuse_shard6.py "$(pwd)/models/fuse6" > /tmp/fuse.log 2>&1 &
  OK=0
  for i in $(seq 1 30); do [ -e "models/fuse6/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf" ] && OK=1 && break; sleep 2; done
  echo "FUSEMOUNT_OK=$OK" | tee -a "$RES"; cat /tmp/fuse.log | tee -a "$RES"; ls -lh models/fuse6/ | tee -a "$RES"
  if [ "$OK" = 1 ]; then
    ln -sf "$(pwd)/models/fuse6/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf" "$CODER6"
    echo "## bench fuse6 tiny pp64 tg16" | tee -a "$RES"
    timeout 2400 "$BENCH" -m "$MODEL" -p 64 -n 16 -r 1 -t 4 2>/tmp/bench-err.log | tee -a "$RES" -a "$OUT" || echo "BENCH_FUSE6_TIMEOUT_OR_FAIL ($?)" | tee -a "$RES"
    tail -5 /tmp/bench-err.log | tee -a "$RES"
    echo "## gen fuse math192" | tee -a "$RES"
    timeout 2400 "$CLI" -m "$MODEL" -t 4 -c 4096 -ctk q8_0 -ctv q8_0 -fa on -p "$MATH192" -n 384 --temp 0 -st 2>&1 | tail -40 | tee -a "$RES" -a "$OUT" || echo "GEN_FUSE6_TIMEOUT_OR_FAIL" | tee -a "$RES"
    fusermount -u models/fuse6 2>/dev/null || true
  else echo FUSE_MOUNT_FAILED | tee -a "$RES"; fi
  ;;
strata2)
  APPURL="https://github.com/Niko1221/Strata/releases/download/v0.2.29/Strata-0.2.29-linux-x86_64.AppImage"
  dl "$APPURL" ./Strata.AppImage && chmod +x ./Strata.AppImage
  ./Strata.AppImage --appimage-extract >/tmp/appimage.log 2>&1; echo "extract rc=$?" | tee -a "$RES"
  find squashfs-root -type f | head -40 | tee -a "$RES"
  DESK=$(find squashfs-root -name "strata-desktop" -type f | head -1)
  echo "DESKTOP=$DESK" | tee -a "$RES"
  [ -n "$DESK" ] && timeout 30 "./$DESK" --help 2>&1 | head -40 | tee -a "$RES" -a "$OUT"
  echo "## strata-control tarball" | tee -a "$RES"
  dl "https://github.com/Niko1221/Strata/releases/download/v0.2.29/strata-control-0.1.77-linux-x86_64.tar.gz" ./control.tar.gz && tar tzf ./control.tar.gz | head -40 | tee -a "$RES"
  mkdir -p control && tar xzf ./control.tar.gz -C control 2>&1 | tail -2
  find control -type f | head -40 | tee -a "$RES"
  CBIN=$(find control -type f -name "*strata*" | head -5)
  echo "CONTROL_BINS: $CBIN" | tee -a "$RES"
  for b in $CBIN; do echo "--- $b --help"; timeout 30 "./$b" --help 2>&1 | head -25 | tee -a "$RES"; done
  coder_shards || { echo CODER_DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  make_sparse6 || { echo SPARSE6_FAILED | tee -a "$RES"; exit 3; }
  for b in $CBIN; do
    echo "## launch attempt via $b (sparse6, 8m cap)" | tee -a "$RES"
    echo "hello" | timeout 480 "./$b" launch --family deepseek41 --model ist-das-2.00bpw --model-path "$(pwd)/models" 2>&1 | head -60 | tee -a "$RES" -a "$OUT" || echo "LAUNCH_EXITED rc=$?" | tee -a "$RES"
  done
  if [ -n "$DESK" ]; then
    echo "## desktop launch attempt (sparse6, 8m cap)" | tee -a "$RES"
    echo "hello" | timeout 480 "./$DESK" launch --family deepseek41 --model ist-das-2.00bpw --model-path "$(pwd)/models" 2>&1 | head -60 | tee -a "$RES" -a "$OUT" || echo "DESKTOP_LAUNCH_EXITED rc=$?" | tee -a "$RES"
  fi
  ;;
engram-q2k2)
  pip install -q numpy 2>&1 | tail -1
  python3 engram_q2k.py results 2>&1 | tee -a "$RES" -a "$OUT"
  ;;
server-cache3)
  Q1="models/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf"; Q2="models/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf"
  dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" "$Q1" && dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf" "$Q2"
  MODEL="$Q1"
  ./llama.cpp/build/bin/llama-server --help 2>&1 | grep -iE "^\s+.*fit|--fit" | head -5 | tee -a "$RES"
  T0=$(date +%s)
  ./llama.cpp/build/bin/llama-server -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on --port 18080 --host 127.0.0.1 > /tmp/server.log 2>&1 &
  SRVPID=$!
  UP=0
  for i in $(seq 1 300); do curl -sf http://127.0.0.1:18080/health >/dev/null 2>&1 && { UP=1; break; }; sleep 3; done
  echo "SERVER_UP=$UP after $(( $(date +%s) - T0 ))s" | tee -a "$RES"
  if [ "$UP" = 1 ]; then
  python3 -u - <<'PY' 2>&1 | tee -a "$RES"
import json, time, urllib.request, traceback
prefix = ("You are a precise reasoning assistant. Answer concisely with brief reasoning then a final line ANSWER: <value>. " * 400)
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
    except Exception:
        traceback.print_exc()
PY
  fi
  kill $SRVPID 2>/dev/null; tail -3 /tmp/server.log | tee -a "$RES"
  ;;
*) echo "unknown job $ID"; exit 1 ;;
esac
echo "DONE $ID" | tee -a "$RES"
