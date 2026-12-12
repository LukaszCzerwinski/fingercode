#!/bin/zsh
# Builds both candidates (release) and runs every measurement. Each scenario is a fresh process.
# Windows appear on screen briefly; do not use the machine while it runs (about 8 minutes).
# Usage: ./run-measurements.sh [runs-per-scenario, default 3]
set -u
here=${0:A:h}
runs=${1:-3}
out="$here/results/raw.tsv"
: > "$out"

for candidate in A B; do
  (cd "$here/Candidate$candidate" && swift build -c release 2>&1 | tail -1) || exit 1
done
binA="$here/CandidateA/.build/out/Products/Release/CandidateA"
binB="$here/CandidateB/.build/out/Products/Release/CandidateB"
[[ -x $binA ]] || binA="$(cd "$here/CandidateA" && swift build -c release --show-bin-path)/CandidateA"
[[ -x $binB ]] || binB="$(cd "$here/CandidateB" && swift build -c release --show-bin-path)/CandidateB"

run() { # run <label> <binary> args...
  local label=$1 bin=$2; shift 2
  "$bin" "$@" 2>/dev/null | grep -E "^(RESULT|NOTE)" | sed "s/^/$label	/" >> "$out"
}

for bin in $binA $binB; do
  # Fixed cost of process start + window + first frame, to read the load numbers against.
  for i in $(seq 1 $runs); do run "run$i" $bin --scenario load --lines 100; done
  for lines in 10000 50000 200000; do
    for i in $(seq 1 $runs); do run "run$i" $bin --scenario load --lines $lines --language swift; done
  done
  for lines in 10000 50000; do
    for i in $(seq 1 $runs); do run "run$i" $bin --scenario load --lines $lines --language typescript; done
  done
  for i in $(seq 1 $runs); do run "run$i" $bin --scenario typing --lines 10000 --language swift; done
  for i in $(seq 1 $runs); do run "run$i" $bin --scenario typing --lines 10000 --language typescript; done
  if [[ $bin == $binA ]]; then
    # A's timing wrapper cannot be used above 1,000,000 UTF-16 units (see README, "A at 50k lines").
    for i in $(seq 1 $runs); do run "run$i" $bin --scenario typing --lines 50000 --language swift --no-probe; done
  else
    for i in $(seq 1 $runs); do run "run$i" $bin --scenario typing --lines 50000 --language swift; done
  fi
  run "run1" $bin --scenario features --lines 10000
  # The obvious-but-slow construction path, once each (see README "init path").
  run "init-path" $bin --scenario load --lines 10000 --load-mode init --no-highlight
  run "init-path" $bin --scenario load --lines 50000 --load-mode init --no-highlight
done
run "run1" $binB --scenario languages
run "run1" $binB --scenario swiftui --lines 2000
run "run1" $binB --scenario fullquery --lines 10000
run "run1" $binB --scenario fullquery --lines 50000

python3 -I "$here/summarize.py" "$out" | tee "$here/results/summary.txt"
