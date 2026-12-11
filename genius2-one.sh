#!/usr/bin/env bash
# genius2: fixes vs genius-stack v1:
#  - Qwen4 split files keep ORIGINAL names (renaming broke llama.cpp loader)
#  - engram-rq gets numpy installed first
#  - DS41: shard6 built as sparse file w/ real engram header prefix (zeros),
#          or FUSE-mounted real engram (range-fetch daemon)
#  - tool-loop call2 actually embeds execution output
set -uo pipefail
ID="${1:?job id required}"
BIN=./llama.cpp/build/bin
BENCH=$BIN/llama-bench; CLI=$BIN/llama-cli; QUANT=$BIN/llama-quantize
mkdir -p models results
RES="results/result-${ID}.md"; OUT="results/outputs-${ID}.txt"
MODEL=""
CODER1="models/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00001-of-00006.gguf"
CODER6="models/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf"
ENGRAM_URL="https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf"
ENGRAM_SIZE=110595290816

dl(){ curl -fL --retry 3 -o "$2" "$1" && ls -lh "$2"; }
hdr(){ { echo "# $ID"; echo "date: $(date -u +%FT%TZ)"; df -h / | tail -1; free -h; } | tee "$RES" | tee -a "$OUT"; }
bench(){ local label="$1"; shift
  echo "## bench $label" | tee -a "$RES"
  timeout 2400 "$BENCH" -m "$MODEL" "$@" 2>/tmp/bench-err.log | tee -a "$RES" -a "$OUT" || echo "BENCH_TIMEOUT_OR_FAIL $label ($?)" | tee -a "$RES"
  tail -3 /tmp/bench-err.log | tee -a "$OUT" || true; }
gen(){ local label="$1" expect="$2" prompt="$3" n="${4:-640}"
  echo "## gen $label (expected: $expect)" | tee -a "$RES"
  timeout 2400 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on -p "$prompt" -n "$n" --temp 0 -st 2>&1 | tail -50 | tee -a "$RES" -a "$OUT" || echo "GEN_TIMEOUT_OR_FAIL $label" | tee -a "$RES"; }
coder_shards(){
  local s f
  for s in 00001-of-00006 00002-of-00006 00003-of-00006 00004-of-00006 00005-of-00006; do
    f="DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-${s}.gguf"
    dl "https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF/resolve/main/IQ2_XXS/$f" "models/$f" || return 1
  done
  MODEL="$CODER1"
}
make_sparse6(){ # real header prefix + sparse zeros to full engram size
  echo "## sparse shard6: fetching 64MiB header prefix" | tee -a "$RES"
  curl -sL -f -r 0-67108863 -o models/engram-head64.bin "$ENGRAM_URL" || return 1
  ls -lh models/engram-head64.bin | tee -a "$RES"
  rm -f "$CODER6"
  truncate -s "$ENGRAM_SIZE" "$CODER6"
  dd if=models/engram-head64.bin of="$CODER6" conv=notrunc status=none
  rm -f models/engram-head64.bin
  ls -lh "$CODER6"; du -h "$CODER6"; df -h / | tail -1
}
MATH192="Sara had 240 stickers. She gave one third of them to her brother, then bought 5 packs of 12 stickers each. After that she lost 28 stickers. How many stickers does she have now? Show brief reasoning, then a final line: ANSWER: <number>"

hdr
case "$ID" in
ds41-sparse6)
  coder_shards || { echo DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  make_sparse6 || { echo SPARSE6_FAILED | tee -a "$RES"; exit 3; }
  bench "coder-sparse6-tiny" -p 128 -n 32 -r 1 -t 4
  gen math192 "ANSWER: 192" "$MATH192" 768
  gen factOceania "ANSWER: Pacific" "Which ocean is the largest on Earth? Brief reasoning, then a final line: ANSWER: <name>"
  gen factAuthor "ANSWER: Jane Austen" "Who wrote the novel Pride and Prejudice? Brief reasoning, then a final line: ANSWER: <name>"
  gen code "correct merge" "Write a Python function merge_intervals(intervals) that merges overlapping [start,end] intervals and returns the sorted merged list. Show 2 examples." 768
  ;;
ds41-dspark2)
  coder_shards || { echo DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  make_sparse6 || { echo SPARSE6_FAILED | tee -a "$RES"; exit 3; }
  bench "dspark-pre-tiny" -p 128 -n 32 -r 1 -t 4
  gen plain-code "correct merge" "Write a Python function merge_intervals(intervals) that merges overlapping [start,end] intervals and returns the sorted merged list. Show 2 examples." 768
  dl "https://huggingface.co/unsloth/DeepSeek-V4.1-Flash-1017-GGUF/resolve/main/dspark/dspark-DeepSeek-V4.1-Flash-1017-BF16.gguf" models/dspark.gguf \
    && timeout 2400 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on \
         --spec-type draft-dspark --spec-draft-model models/dspark.gguf \
         -p "Write a Python function merge_intervals(intervals) that merges overlapping [start,end] intervals and returns the sorted merged list. Show 2 examples." \
         -n 768 --temp 0 -st 2>&1 | tail -50 | tee -a "$RES" -a "$OUT" \
       || echo "DSPARK_ATTEMPT_FAILED" | tee -a "$RES"
  ;;
ds41-fuse6)
  coder_shards || { echo DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  pip install -q fusepy 2>&1 | tail -1
  mkdir -p models/fuse6
  FUSEMOUNT_OK=0
  if python3 fuse_shard6.py "$(pwd)/models/fuse6" > /tmp/fuse.log 2>&1 & then
    for i in $(seq 1 30); do [ -e "models/fuse6/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf" ] && FUSEMOUNT_OK=1 && break; sleep 2; done
  fi
  echo "FUSEMOUNT_OK=$FUSEMOUNT_OK" | tee -a "$RES"; cat /tmp/fuse.log | tee -a "$RES"
  ls -lh models/fuse6/ 2>&1 | tee -a "$RES"
  if [ "$FUSEMOUNT_OK" = 1 ]; then
    ln -sf "$(pwd)/models/fuse6/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00006-of-00006.gguf" "$CODER6"
    bench "coder-fuse6-tiny" -p 64 -n 16 -r 1 -t 4
    gen fuse-math192 "ANSWER: 192" "$MATH192" 384
    fusermount -u models/fuse6 2>/dev/null || fusermount3 -u models/fuse6 2>/dev/null || true
  else echo "FUSE_MOUNT_FAILED" | tee -a "$RES"; fi
  ;;
engram-rq2)
  pip install -q numpy 2>&1 | tail -1
  python3 engram_rq.py results 2>&1 | tee -a "$RES" -a "$OUT"
  ;;
moa2)
  run_q(){ timeout 900 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on -p "$1" -n 640 --temp 0 -st 2>&1 | tail -60; }
  PB="A, B and C are each either a truth-teller (always tells the truth) or a liar (always lies). A says: B is a liar. B says: C is a liar. C says: A and B are both truth-tellers. Exactly one of the three is a truth-teller. Who is it? Show brief reasoning, then a final line: ANSWER: <letter>"
  PR="Counting both uppercase and lowercase letters, how many times does the letter R appear in total in this sentence: 'Robert poured raspberry syrup over rare roast beef.' Count carefully word by word, then a final line: ANSWER: <number>"
  Q1="models/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf"; Q2="models/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf"
  dl "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" "$Q1" && dl "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf" "$Q2"
  MODEL="$Q1"
  A192=$(run_q "$MATH192"); echo "## qwen4-192" | tee -a "$RES"; echo "$A192" | tee -a "$RES" -a "$OUT"
  AB=$(run_q "$PB");    echo "## qwen4-B" | tee -a "$RES";   echo "$AB" | tee -a "$RES" -a "$OUT"
  AR=$(run_q "$PR");    echo "## qwen4-11" | tee -a "$RES";  echo "$AR" | tee -a "$RES" -a "$OUT"
  dl "https://huggingface.co/unsloth/GLM-4.7-Flash-GGUF/resolve/main/GLM-4.7-Flash-UD-IQ2_XXS.gguf" models/GLM-4.7-Flash-UD-IQ2_XXS.gguf
  MODEL="models/GLM-4.7-Flash-UD-IQ2_XXS.gguf"
  G192=$(run_q "$MATH192"); echo "## glm-192" | tee -a "$RES"; echo "$G192" | tee -a "$RES" -a "$OUT"
  GB=$(run_q "$PB");    echo "## glm-B" | tee -a "$RES";   echo "$GB" | tee -a "$RES" -a "$OUT"
  GR=$(run_q "$PR");    echo "## glm-11" | tee -a "$RES";  echo "$GR" | tee -a "$RES" -a "$OUT"
  rm -f models/GLM-4.7-Flash-UD-IQ2_XXS.gguf; MODEL="$Q1"
  echo "## judge adjudication" | tee -a "$RES"
  run_q "Question: $MATH192
Model A answered: $A192
Model B answered: $G192
Which final ANSWER:<number> is correct? Verify the arithmetic yourself. Final line: ANSWER: <number>" | tee -a "$RES" -a "$OUT"
  run_q "Question: $PB
Model A answered: $AB
Model B answered: $GB
Which is correct? Verify the logic yourself case by case. Final line: ANSWER: <letter>" | tee -a "$RES" -a "$OUT"
  run_q "Question: $PR
Model A answered: $AR
Model B answered: $GR
Which count is correct? Recount word by word yourself. Final line: ANSWER: <number>" | tee -a "$RES" -a "$OUT"
  ;;
tool2)
  Q1="models/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf"; Q2="models/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf"
  dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" "$Q1" && dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf" "$Q2"
  MODEL="$Q1"
  gen direct "ANSWER: 307" "Compute the sum of squares 1^2+2^2+...+100^2, then take that total modulo 997. Show brief reasoning, then a final line: ANSWER: <number>" 640
  echo "## task1 codegen" | tee -a "$RES"
  timeout 900 "$CLI" -m "$MODEL" -t 4 -c 8192 -fa on -p "Write Python code (only a fenced python block, no explanation) that computes the sum of squares 1^2+...+100^2 modulo 997 and prints the result." -n 512 --temp 0 -st > /tmp/task1out.txt 2>&1; tail -40 /tmp/task1out.txt | tee -a "$RES" -a "$OUT"; cat /tmp/task1out.txt >> "$OUT"
  python3 - <<'PY'
import re
txt = open("/tmp/task1out.txt", errors="replace").read()
m = re.findall(r"```python(.*?)```", txt, re.S)
code = m[-1] if m else ""
open("task1.py","w").write(code)
print("EXTRACTED_CODE:\n", code)
PY
  EXEC_OUT=$(timeout 30 python3 task1.py 2>&1); echo "EXEC_OUTPUT: $EXEC_OUT" | tee -a "$RES"
  gen tool2 "ANSWER: 307" "Python code was executed to solve: sum of squares 1^2+...+100^2 modulo 997. The program printed: $EXEC_OUT
Give brief reasoning confirming the computation, then a final line: ANSWER: <number>" 320
  echo "## task2 codegen + tests" | tee -a "$RES"
  timeout 900 "$CLI" -m "$MODEL" -t 4 -c 8192 -fa on -p "Write a Python function merge_intervals(intervals) merging overlapping [start,end] intervals, returning sorted merged list. Output only a fenced python block with the function." -n 640 --temp 0 -st > /tmp/task2out.txt 2>&1; tail -40 /tmp/task2out.txt | tee -a "$RES" -a "$OUT"; cat /tmp/task2out.txt >> "$OUT"
  python3 - <<'PY'
import re
txt = open("/tmp/task2out.txt", errors="replace").read()
m = re.findall(r"```python(.*?)```", txt, re.S)
code = m[-1] if m else ""
tests = '\nassert merge_intervals([[1,3],[2,6],[8,10],[9,12]]) == [[1,6],[8,12]]\nassert merge_intervals([[5,7],[1,2]]) == [[1,2],[5,7]]\nassert merge_intervals([]) == []\nprint("ALL_PASS")\n'
open("task2.py","w").write(code + tests)
print("EXTRACTED:\n", code)
PY
  timeout 30 python3 task2.py 2>&1 | tee -a "$RES" || echo "TASK2_TESTS_FAILED_OR_ERROR" | tee -a "$RES"
  ;;
*) echo "unknown job $ID"; exit 1 ;;
esac
echo "DONE $ID" | tee -a "$RES"
