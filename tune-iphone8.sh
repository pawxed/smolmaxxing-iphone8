#!/bin/sh
# Sweep one smolchat setting at a time on the iPhone, several runs each,
# and print the median generation speed. Run it from the model directory.
#
# usage: sh tune-iphone8.sh [model.gguf] [runs]
#   DIM=threads|pool|bias|experts   which setting to sweep (default threads)
#   VALUES="2 3 4"                 override the values
#   PROMPT="..."                   the fixed prompt
#
# Keep the phone on power with the screen on, and let it cool between
# sweeps: the A11 throttles quickly and a hot phone hides every difference.

MODEL="${1:-models/lm2-q2-h60-lut.gguf}"
RUNS="${2:-3}"
DIM="${DIM:-threads}"
PROMPT="${PROMPT:-List five uses of a paperclip, one per line.}"

case "$DIM" in
  threads) VALUES="${VALUES:-2 3 4 5}";;
  pool)    VALUES="${VALUES:-16 24 32 48}";;
  bias)    VALUES="${VALUES:-0 0.05 0.1 0.2}";;
  experts) VALUES="${VALUES:-8 7 6}";;
  *) echo "DIM must be threads, pool, bias or experts" >&2; exit 1;;
esac

median() {
  sort -n | awk '{ v[NR] = $1 } END {
    if (NR == 0) { print "n/a"; exit }
    print (NR % 2) ? v[(NR + 1) / 2] : (v[NR / 2] + v[NR / 2 + 1]) / 2
  }'
}

run_once() {
  T="" P="" B="" X=""
  case "$DIM" in
    threads) T="$1";;
    pool)    P="$1";;
    bias)    B="$1";;
    experts) X="--experts $1";;
  esac
  printf '%s\n/quit\n' "$PROMPT" |
    env GGML_MOE_PAGER=1 GGML_MOE_PREFETCH=1 GGML_MOE_LFU=0.95 \
        GGML_MOE_POOL="${P:-32}" GGML_MOE_BIAS="${B:-0.05}" \
    ./smolchat -m "$MODEL" -c 1024 -b 128 -t "${T:-2}" -tb 4 -n 128 $X 2>/dev/null |
    grep -o '[0-9.]* tok/s' | head -1 | cut -d' ' -f1
}

echo "model: $MODEL  dim: $DIM  runs: $RUNS"
for v in $VALUES; do
  nums=""
  i=1
  while [ "$i" -le "$RUNS" ]; do
    n=$(run_once "$v")
    echo "  $DIM=$v run $i: ${n:-failed} tok/s"
    if [ -n "$n" ]; then nums="$nums$n
"; fi
    i=$((i + 1))
  done
  echo "$DIM=$v median: $(printf '%s' "$nums" | median) tok/s"
done
