#!/usr/bin/env bash
# genius-stack: one experiment per parallel job. All stages guarded;
# failures log and continue. Results -> results/result-<id>.md (+outputs).
set -uo pipefail
ID="${1:?job id required}"
BENCH=./llama.cpp/build/bin/llama-bench
CLI=./llama.cpp/build/bin/llama-cli
QUANT=./llama.cpp/build/bin/llama-quantize
mkdir -p models results
RES="results/result-${ID}.md"; OUT="results/outputs-${ID}.txt"
MODEL=""

dl(){ curl -fL --retry 3 -o "$2" "$1" && ls -lh "$2"; }
hdr(){ { echo "# $ID"; echo "date: $(date -u +%FT%TZ)"; df -h / | tail -1; free -h; } | tee "$RES" | tee -a "$OUT"; }
bench(){ local label="$1"; shift
  echo "## bench $label" | tee -a "$RES"
  timeout 1200 "$BENCH" -m "$MODEL" "$@" 2>/tmp/bench-err.log | tee -a "$RES" -a "$OUT" || echo "BENCH_TIMEOUT_OR_FAIL $label ($?)" | tee -a "$RES"
  tail -3 /tmp/bench-err.log | tee -a "$OUT" || true; }
gen(){ local label="$1" expect="$2" prompt="$3" n="${4:-768}"
  echo "## gen $label (expected: $expect)" | tee -a "$RES"
  timeout 1500 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on -p "$prompt" -n "$n" --temp 0 -st 2>&1 | tail -40 | tee -a "$RES" -a "$OUT" || echo "GEN_TIMEOUT_OR_FAIL $label" | tee -a "$RES"; }
coder_shards(){
  local s f
  for s in 00001-of-00006 00002-of-00006 00003-of-00006 00004-of-00006 00005-of-00006; do
    f="DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-${s}.gguf"
    dl "https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF/resolve/main/IQ2_XXS/$f" "models/$f" || return 1
  done
  MODEL="models/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-00001-of-00006.gguf"
}
MATH192="Sara had 240 stickers. She gave one third of them to her brother, then bought 5 packs of 12 stickers each. After that she lost 28 stickers. How many stickers does she have now? Show brief reasoning, then a final line: ANSWER: <number>"

hdr
case "$ID" in
ds41-coder)
  coder_shards || { echo DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  bench "coder-iq2-tiny" -p 128 -n 32 -r 1 -t 4
  gen math192 "ANSWER: 192" "$MATH192" 768
  gen code "correct merge" "Write a Python function merge_intervals(intervals) that merges overlapping [start,end] intervals and returns the sorted merged list. Show 2 examples." 768
  ;;
ds41-iq1-dspark)
  coder_shards || { echo DOWNLOAD_FAILED | tee -a "$RES"; exit 3; }
  echo "## quantize IQ2 -> IQ1_S" | tee -a "$RES"
  if timeout 1800 "$QUANT" "$MODEL" models/coder-IQ1_S.gguf IQ1_S 2>&1 | tail -5 | tee -a "$RES"; then
    if [ -s models/coder-IQ1_S.gguf ]; then
      ls -lh models/coder-IQ1_S.gguf | tee -a "$RES"
      rm -f models/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-IQ2_XXS-*.gguf
      MODEL="models/coder-IQ1_S.gguf"
    fi
  else echo "QUANTIZE_FAILED_OR_TIMEOUT" | tee -a "$RES"; fi
  bench "coder-iq1-tiny" -p 128 -n 32 -r 1 -t 4
  gen iq1-math192-none "ANSWER: 192" "$MATH192" 768
  echo "## DSpark drafter attempt" | tee -a "$RES"
  dl "https://huggingface.co/unsloth/DeepSeek-V4.1-Flash-1017-GGUF/resolve/main/dspark/dspark-DeepSeek-V4.1-Flash-1017-BF16.gguf" models/dspark.gguf \
    && timeout 1500 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on \
         --spec-type draft-dspark --spec-draft-model models/dspark.gguf \
         -p "$MATH192" -n 768 --temp 0 -st 2>&1 | tail -40 | tee -a "$RES" -a "$OUT" \
       || echo "DSPARK_ATTEMPT_FAILED" | tee -a "$RES"
  ;;
engram-rq)
  python3 engram_rq.py results 2>&1 | tee -a "$RES" -a "$OUT"
  ;;
fuse-probe)
  {
    echo "## fuse availability"; ls -l /dev/fuse 2>&1; which fusermount fusermount3 2>&1; python3 -c "import fuse; print('fusepy OK')" 2>&1
    echo "## HF range latency on engram (20x 256KiB random)"
    ENURL="https://huggingface.co/ISTA-DASLab/DeepSeek-V4.1-Flash-1017-GSQ-RCO-Coder-GGUF/resolve/main/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf"
    for i in $(seq 1 20); do off=$((RANDOM*1000000 + RANDOM*100000 + i*7777777)); curl -sL -o /dev/null -r ${off}-$((off+262143)) -w "range256KiB time=%{time_total}s speed=%{speed_download}B/s\n" "$ENURL"; done
    echo "## sequential 64MiB range"
    curl -sL -o /dev/null -r 1073741824-1140850687 -w "seq64MiB time=%{time_total}s speed=%{speed_download}B/s\n" "$ENURL"
  } 2>&1 | tee -a "$RES" -a "$OUT"
  ;;
moa-judge)
  run_q(){ timeout 900 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on -p "$1" -n 640 --temp 0 -st 2>&1 | tail -25; }
  P192="$MATH192"
  PB="A, B and C are each either a truth-teller (always tells the truth) or a liar (always lies). A says: B is a liar. B says: C is a liar. C says: A and B are both truth-tellers. Exactly one of the three is a truth-teller. Who is it? Show brief reasoning, then a final line: ANSWER: <letter>"
  PR="Counting both uppercase and lowercase letters, how many times does the letter R appear in total in this sentence: 'Robert poured raspberry syrup over rare roast beef.' Count carefully word by word, then a final line: ANSWER: <number>"
  dl "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" models/q4-1.gguf && dl "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf" models/q4-2.gguf
  MODEL="models/q4-1.gguf"
  A192=$(run_q "$P192"); echo "## qwen4-192" | tee -a "$RES"; echo "$A192" | tee -a "$RES" -a "$OUT"
  AB=$(run_q "$PB");    echo "## qwen4-B" | tee -a "$RES";   echo "$AB" | tee -a "$RES" -a "$OUT"
  AR=$(run_q "$PR");    echo "## qwen4-11" | tee -a "$RES";  echo "$AR" | tee -a "$RES" -a "$OUT"
  dl "https://huggingface.co/unsloth/GLM-4.7-Flash-GGUF/resolve/main/GLM-4.7-Flash-UD-IQ2_XXS.gguf" models/glm.gguf
  MODEL="models/glm.gguf"
  G192=$(run_q "$P192"); echo "## glm-192" | tee -a "$RES"; echo "$G192" | tee -a "$RES" -a "$OUT"
  GB=$(run_q "$PB");    echo "## glm-B" | tee -a "$RES";   echo "$GB" | tee -a "$RES" -a "$OUT"
  GR=$(run_q "$PR");    echo "## glm-11" | tee -a "$RES";  echo "$GR" | tee -a "$RES" -a "$OUT"
  rm -f models/glm.gguf; MODEL="models/q4-1.gguf"
  echo "## judge: Qwen4 adjudicates both answers per question" | tee -a "$RES"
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
tool-loop)
  dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" models/q4-1.gguf && dl "https://huggingface.co/huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF/resolve/main/unsloth/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00002-of-00002.gguf" models/q4-2.gguf
  MODEL="models/q4-1.gguf"
  echo "## task1 direct (expect ANSWER: 307)" | tee -a "$RES"
  gen direct "ANSWER: 307" "Compute the sum of squares 1^2+2^2+...+100^2, then take that total modulo 997. Show brief reasoning, then a final line: ANSWER: <number>" 640
  echo "## task1 tool loop" | tee -a "$RES"
  timeout 900 "$CLI" -m "$MODEL" -t 4 -c 8192 -fa on -p "Write Python code (only a fenced python block, no explanation) that computes the sum of squares 1^2+...+100^2 modulo 997 and prints the result." -n 512 --temp 0 -st 2>&1 | tail -60 | tee -a "$RES" -a "$OUT"
  python3 - <<'PY'
import re
txt = open("results/outputs-tool-loop.txt", errors="replace").read()
m = re.findall(r"```python(.*?)```", txt, re.S)
code = m[-1] if m else ""
open("task1.py","w").write(code)
print("EXTRACTED_CODE:\n", code)
PY
  timeout 30 python3 task1.py 2>&1 | tee -a "$RES" || echo "TASK1_EXEC_FAILED" | tee -a "$RES"
  gen tool2 "ANSWER: 307" "A Python program computed this problem and printed: (see execution above in conversation if present). Independently compute: sum of squares 1^2+...+100^2 modulo 997. Final line ANSWER: <number>" 256
  echo "## task2 code+exec test" | tee -a "$RES"
  timeout 900 "$CLI" -m "$MODEL" -t 4 -c 8192 -fa on -p "Write a Python function merge_intervals(intervals) merging overlapping [start,end] intervals, returning sorted merged list. Output only a fenced python block with the function." -n 640 --temp 0 -st 2>&1 | tail -60 | tee -a "$RES" -a "$OUT"
  python3 - <<'PY'
import re
txt = open("results/outputs-tool-loop.txt", errors="replace").read()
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
