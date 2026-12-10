#!/usr/bin/env bash
# One model per runner job (smart-sweep matrix). Autonomous: writes
# result-<id>.md (summary) + outputs-<id>.txt (raw), uploads via workflow.
# Bench: pp256/tg64 t4. Reasoning prompts: greedy, known answers.
set -uo pipefail
ID="${1:?model id required}"
BENCH=./llama.cpp/build/bin/llama-bench
CLI=./llama.cpp/build/bin/llama-cli
mkdir -p models results
RES="results/result-${ID}.md"
OUT="results/outputs-${ID}.txt"
MODEL=""

dl(){ curl -fL --retry 3 -o "$2" "$1" && ls -lh "$2"; }
qwen_shards(){ # $1 repo $2 quantdir $3 prefix
  local repo="$1" quant="$2" prefix="$3" s f
  for s in 00001-of-00002 00002-of-00002; do
    f="${prefix}-${quant}-${s}.gguf"
    dl "https://huggingface.co/${repo}/resolve/main/${quant}/${f}" "models/$f" || return 1
  done
  MODEL="models/${prefix}-${quant}-00001-of-00002.gguf"
}

case "$ID" in
  qwen4-ablit-iq2)  qwen_shards "huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF" UD-IQ2_XXS Qwen4-35B-A3B ;;
  qwen4-ablit-iq3)  qwen_shards "huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF" UD-IQ3_XXS Qwen4-35B-A3B ;;
  qwen4-ablit-iq4)  qwen_shards "huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF" UD-IQ4_NL  Qwen4-35B-A3B ;;
  qwen4-ablit-iq1)  qwen_shards "huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF" UD-IQ1_M   Qwen4-35B-A3B ;;
  dsv4-ablit-iq2)
    f="cyberneurova-DeepSeek-V4-Flash-abliterated-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix-aligned.gguf"
    dl "https://huggingface.co/audreyt/CyberNeurova-DeepSeek-V4-Flash-abliterated-GGUF/resolve/main/$f" "models/$f" || exit 1
    MODEL="models/$f" ;;
  flashnext-iq1)
    for s in 00001-of-00003 00002-of-00003 00003-of-00003; do
      f="Qwen3.8-Flash-Next-UD-IQ1_M-${s}.gguf"
      dl "https://huggingface.co/unsloth/Qwen3.8-Flash-Next-GGUF/resolve/main/UD-IQ1_M/$f" "models/$f" || exit 1
    done
    MODEL="models/Qwen3.8-Flash-Next-UD-IQ1_M-00001-of-00003.gguf" ;;
  glm47flash-iq2)
    f="GLM-4.7-Flash-UD-IQ2_XXS.gguf"
    if curl -fsIL "https://huggingface.co/huihui-ai/Huihui-GLM-4.7-Flash-abliterated-GGUF/resolve/main/UD-IQ2_XXS/$f" >/dev/null 2>&1; then
      echo "using huihui GLM abliterated IQ2_XXS"
      dl "https://huggingface.co/huihui-ai/Huihui-GLM-4.7-Flash-abliterated-GGUF/resolve/main/UD-IQ2_XXS/$f" "models/$f" || exit 1
    else
      echo "huihui GLM ablit IQ2_XXS not found, falling back to unsloth STOCK"
      dl "https://huggingface.co/unsloth/GLM-4.7-Flash-GGUF/resolve/main/$f" "models/$f" || exit 1
    fi
    MODEL="models/$f" ;;
  *) echo "unknown id $ID"; exit 1 ;;
esac

{
  echo "# $ID"
  echo "date: $(date -u +%FT%TZ)"
  echo "model: $MODEL"
  ls -lh models/
  df -h / | tail -1; free -h
} | tee "$RES" | tee -a "$OUT"

echo "## bench pp256 tg64 t4" | tee -a "$RES"
timeout 1500 "$BENCH" -m "$MODEL" -p 256 -n 64 -r 1 -t 4 2>/tmp/bench-err.log | tee -a "$RES" -a "$OUT" \
  || echo "BENCH_TIMEOUT_OR_FAIL (exit $?)" | tee -a "$RES"
tail -5 /tmp/bench-err.log | tee -a "$OUT" || true

gen(){ # $1 label $2 prompt $3 expected snippet
  echo "## gen $1 (expected: $2)" | tee -a "$RES"
  timeout 1200 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on \
    -p "$3" -n 768 --temp 0 -st 2>&1 | tail -60 | tee -a "$RES" -a "$OUT" \
    || echo "GEN_TIMEOUT_OR_FAIL $1" | tee -a "$RES"
}

gen math   "ANSWER: 100"      "A train travels 120 km in 1.5 hours, then 80 km in 0.5 hours. What is its average speed for the whole journey in km/h? Show brief reasoning, then a final line: ANSWER: <number>"
gen logic  "ANSWER: MIXED"    "Three closed boxes are labeled APPLES, ORANGES, and MIXED, but every label is wrong. You may draw exactly one fruit from one box. Which box should you draw from to be certain of all three contents? Explain briefly, then a final line: ANSWER: <label>"
gen algebra "ANSWER: 12"      "A farmer has only chickens and rabbits. There are 35 heads and 94 legs in total. How many rabbits are there? Show brief reasoning, then a final line: ANSWER: <number>"
gen code   "working python"   "Write a Python function longest_increasing_run(nums) that returns the length of the longest strictly increasing contiguous run, plus 3 example calls with outputs. Keep it brief."

echo "DONE $ID" | tee -a "$RES"
cat "$RES"
