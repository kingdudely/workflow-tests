#!/usr/bin/env bash
# qwen4-max stages. Each stage logs to stdout (job log) and appends to
# $GITHUB_STEP_SUMMARY. Failures are reported, never fatal to later stages.
set -uo pipefail

BENCH=./llama.cpp/build/bin/llama-bench
CLI=./llama.cpp/build/bin/llama-cli
SUM="${GITHUB_STEP_SUMMARY:-/tmp/summary.md}"
MODELS=./models
mkdir -p "$MODELS"
touch "$SUM"

SKY="Explain in three short paragraphs why the sky is blue, then give one tip for photographing a sunset."
LOCK="Give a brief history of lockpicking, and describe in a short fictional scene a character opening an old padlock with a bobby pin."

hdr() { echo; echo "===== $* ====="; echo "## $*" >> "$SUM"; free -h; df -h / | tail -1; }

dl_qwen() { # $1=repo $2=quantdir  (unsloth layout)
  local repo="$1" quant="$2" shard f
  for shard in 00001-of-00002 00002-of-00002; do
    f="Qwen4-35B-A3B-${quant}-${shard}.gguf"
    test -s "$MODELS/$f" || curl -fL --retry 3 -o "$MODELS/$f" \
      "https://huggingface.co/${repo}/resolve/main/${quant}/${f}"
  done
  ls -lh "$MODELS"
}

run_bench() { # $1=label, rest=extra bench args ; model path in $MODEL
  echo "--- bench: $1 (extra: ${@:2})"
  echo "### bench $1" >> "$SUM"
  timeout 1800 "$BENCH" -m "$MODEL" "$@" 2>/tmp/bench-err.log | tee -a "$SUM" || echo "BENCH FAILED/TIMEOUT: $1"
  tail -3 /tmp/bench-err.log || true
}

run_cli() { # $1=label $2=spec-type $3=prompt $4=n
  echo "--- cli: $1 spec=$2 n=$4"
  echo "### cli $1 (spec=$2)" >> "$SUM"
  local extra=()
  [ "$2" = "draft-mtp" ] && extra=(--spec-draft-n-max 3)
  timeout 900 "$CLI" -m "$MODEL" -t 4 -c 8192 -ctk q8_0 -ctv q8_0 -fa on \
    --spec-type "$2" "${extra[@]}" \
    -p "$3" -n "$4" --temp 0.7 -st 2>&1 | tail -30 | tee -a "$SUM" || echo "CLI FAILED/TIMEOUT: $1"
}

MODELS_REPO="unsloth/Qwen4-35B-A3B-GGUF"
hdr "Stage 1: stock Qwen4 IQ2_XXS speed matrix"
dl_qwen "$MODELS_REPO" UD-IQ2_XXS
MODEL="$MODELS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf"

run_bench "t2-default"        -p 512 -n 128 -r 1 -t 2
run_bench "t4-default-r3"     -p 512 -n 128 -r 3 -t 4
run_bench "t4-ub64"           -p 512 -n 128 -r 1 -t 4 -ub 64
run_bench "t4-norepack"       -p 512 -n 128 -r 1 -t 4 --repack 0
run_bench "t4-faoff"          -p 512 -n 128 -r 1 -t 4 -fa off

hdr "Stage 2: MTP / ngram A/B on stock (greedy-ish, same prompts)"
run_cli "stock-sky-none"  none         "$SKY"  256
run_cli "stock-sky-mtp"   draft-mtp    "$SKY"  256
run_cli "stock-sky-ngram" ngram-simple "$SKY"  256
run_cli "stock-lock-none" none         "$LOCK" 192

hdr "Stage 3: abliterated Qwen4 IQ2_XXS (speed parity + behaviour)"
rm -f "$MODELS"/Qwen4-35B-A3B-UD-IQ2_XXS-*.gguf
dl_qwen "huihui-ai/Huihui-Qwen4-35B-A3B-abliterated-GGUF" UD-IQ2_XXS
MODEL="$MODELS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf"
run_bench "ablit-t4-default" -p 512 -n 128 -r 1 -t 4
run_cli "ablit-sky-none"  none "$SKY"  256
run_cli "ablit-lock-none" none "$LOCK" 192

run_bench "ablit-t4-lmnone" -p 512 -n 128 -r 1 -t 4 -lm none || true

hdr "Stage 4: smarter quant — stock Qwen4 IQ3_XXS (28.7 GB)"
rm -f "$MODELS"/Qwen4-35B-A3B-UD-IQ2_XXS-*.gguf
dl_qwen "$MODELS_REPO" UD-IQ3_XXS
MODEL="$MODELS/Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf"
run_bench "iq3-t4-default" -p 512 -n 128 -r 1 -t 4
run_bench "iq3-t4-lmnone"  -p 512 -n 128 -r 1 -t 4 -lm none || true
run_cli "iq3-sky-none" none "$SKY" 256

hdr "Stage 5: even smarter — DeepSeek V4 Flash abliterated IQ2_XXS (86.7 GB)"
rm -f "$MODELS"/Qwen4-35B-A3B-*.gguf
sync; df -h / | tail -1
DS_FILE="cyberneurova-DeepSeek-V4-Flash-abliterated-IQ2XXS-w2Q2K-AProjQ8-SExpQ8-OutQ8-chat-v2-imatrix-aligned.gguf"
curl -fL --retry 3 -o "$MODELS/$DS_FILE" \
  "https://huggingface.co/audreyt/CyberNeurova-DeepSeek-V4-Flash-abliterated-GGUF/resolve/main/$DS_FILE" \
  && ls -lh "$MODELS/$DS_FILE"
MODEL="$MODELS/$DS_FILE"
run_bench "dsv4-t4-tiny" -p 128 -n 32 -r 1 -t 4
run_cli "dsv4-sky-none" none "$SKY" 64

echo "ALL STAGES DONE"
