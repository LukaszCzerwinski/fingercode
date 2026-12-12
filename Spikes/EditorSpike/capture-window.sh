#!/bin/zsh
# Runs one scenario, holds the window, and saves a capture of it. Needs Screen Recording permission for the
# terminal. Usage: ./capture-window.sh A|B out.png [scenario args...]
here=${0:A:h}
candidate=$1; out=$2; shift 2
bin="$here/Candidate$candidate/.build/out/Products/Release/Candidate$candidate"
log=$(mktemp)
"$bin" "$@" --hold 5 > "$log" 2>&1 &
for i in $(seq 1 300); do grep -q "window id" "$log" 2>/dev/null && break; perl -e 'select(undef,undef,undef,0.2)'; done
perl -e 'select(undef,undef,undef,1.0)'
screencapture -x -o -l "$(grep 'window id' "$log" | awk '{print $NF}')" "$out"
wait
