#!/usr/bin/env bash
# smart-sweep v2: one model per job. Fixes vs v1:
#  - huihui Qwen4 abliterated files live under unsloth/<quant>/... in repo
#  - hard-fail if download produced no model (v1 silently benched nothing)
#  - harder reasoning prompts (v1 set was ceiling-easy: everyone passed)
# Bench: pp512/tg128 t4.
set -uo pipefail
ID="${1:?model id required}"
BENCH=./llama.cpp/build/bin/llama-bench
CLI=./llama.cpp/build/bin/llama-cli
mkdir -p models results
RES="results/result-${ID}.md"
OUT="results/outputs-${ID}.txt"
MODEL=""

dl(){ curl -fL --retry 3 -o "$2" "$1" && ls -lh "$2"; }
qwen_shards(){ # $1 repo $2 in-repo dir $3 quant $4 prefix
  local repo="$1" dir="$2" quant="$3" prefix="$4" s f
  for s in 00001-of-00002 00002-of-00002; do
    f="${prefix}-${quant}-${s}.gguf"
    dl "https://huggingface.co/${repo}/resolve/main/${dir}/${f}" "models/$f" || return 1
  done
  MODEL="models/${prefix}-${quant}-00001-of-00002.gguf"
}
HUI="huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF"
UNS="unsloth/Qwen4-35B-A3B-GGUF"

case "$ID" in
  qwen4-ablit-iq2)  qwen_shards "$HUI" unsloth/UD-IQ2_XXS UD-IQ2_XXS Qwen4-35B-A3B ;;
  qwen4-ablit-iq3)  qwen_shards "$HUI" unsloth/UD-IQ3_XXS UD-IQ3_XXS Qwen4-35B-A3B ;;
  qwen4-ablit-iq4)  qwen_shards "$HUI" unsloth/UD-IQ4_NL  UD-IQ4_NL  Qwen4-35B-A3B ;;
  qwen4-stock-iq2)  qwen_shards "$UNS" UD-IQ2_XXS        UD-IQ2_XXS Qwen4-35B-A3B ;;
  glm47flash-iq2)   dl "https://huggingface.co/unsloth/GLM-4.7-Flash-GGUF/resolve/main/GLM-4.7-Flash-UD-IQ2_XXS.gguf" "models/GLM-4.7-Flash-UD-IQ2_XXS.gguf" && MODEL="models/GLM-4.7-Flash-UD-IQ2_XXS.gguf" ;;
  glm47flash-q4)    dl "https://huggingface.co/unsloth/GLM-4.7-Flash-GGUF/resolve/main/GLM-4.7-Flash-Q4_K_M.gguf" "models/GLM-4.7-Flash-Q4_K_M.gguf" && MODEL="models/GLM-4.7-Flash-Q4_K_M.gguf" ;;
  flashnext-iq1)
    for s in 00001-of-00003 00002-of-00003 00003-of-00003; do
      f="Qwen3.8-Flash-Next-UD-IQ1_M-${s}.gguf"
      dl "https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF/resolve/main/UD-IQ1_M/$f" "models/$f" || exit 1
    done
    MODEL="models/Qwen3.8-Flash-Next-UD-IQ1_M-00001-of-00003.gguf" ;;
  *) echo "unknown id $ID"; exit 1 ;;
esac

{
  echo "# $ID"
  echo "date: $(date -u +%FT%TZ)"
  echo "model: $MODEL"
  ls -lh models/
  df -h / | tail -1; free -h
} | tee "$RES" | tee -a "$OUT"

if [ -z "$MODEL" ] || [ ! -s "$MODEL" ]; then echo "DOWNLOAD_FAILED: no model file for $ID" | tee -a "$RES"; exit 3; fi

bench(){ # $1 label, rest bench args
  local label="$1"; shift
  echo "## bench $label" | tee -a "$RES"
  timeout 1500 "$BENCH" -m "$MODEL" "$@" 2>/tmp/bench-err.log | tee -a "$RES" -a "$OUT" \
    || echo "BENCH_TIMEOUT_OR_FAIL $label ($?)" | tee -a "$RES"
}

bench "pp512tg128-t4" -p 512 -n 128 -r 1 -t 4
if [ "$ID" = "qwen4-stock-iq2" ]; then
  bench "pp512tg128-t2"       -p 512 -n 128 -r 1 -t 2
  bench "pp512tg128-t4-ub64"  -p 512 -n 128 -r 1 -t 4 -ub 64
  bench "pp512tg128-t4-norepack" -p 512 -n 128 -r 1 -t 4 --repack 0
  bench "pp512tg128-t4-faoff" -p 512 -n 128 -r 1 -t 4 -fa off
fi

gen(){ # $1 label $2 expected $3 prompt
  echo "## gen $1 (expected: $2)" | tee -a "$RES"
  timeout 1500 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on \
    -p "$3" -n 1024 --temp 0 -st 2>&1 | tail -80 | tee -a "$RES" -a "$OUT" \
    || echo "GEN_TIMEOUT_OR_FAIL $1" | tee -a "$RES"
}

gen math192   "ANSWER: 192"  "Sara had 240 stickers. She gave one third of them to her brother, then bought 5 packs of 12 stickers each. After that she lost 28 stickers. How many stickers does she have now? Show brief reasoning, then a final line: ANSWER: <number>"
gen logiB     "ANSWER: B"    "A, B and C are each either a truth-teller (always tells the truth) or a liar (always lies). A says: B is a liar. B says: C is a liar. C says: A and B are both truth-tellers. Exactly one of the three is a truth-teller. Who is it? Show brief reasoning, then a final line: ANSWER: <letter>"
gen countR    "ANSWER: 11"   "Counting both uppercase and lowercase letters, how many times does the letter R appear in total in this sentence: 'Robert poured raspberry syrup over rare roast beef.' Count carefully word by word, then a final line: ANSWER: <number>"
gen percent80 "ANSWER: 80"   "A shop buys a jacket for 40 dollars. It sells the jacket for 64 dollars after giving a 20 percent discount off the marked price. What was the marked price in dollars? Show brief reasoning, then a final line: ANSWER: <number>"
gen code      "correct merged intervals" "Write a Python function merge_intervals(intervals) that takes a list of [start, end] intervals and returns a new sorted list with overlapping intervals merged. Then show 3 example calls with their outputs. Keep code brief."

echo "DONE $ID" | tee -a "$RES"
