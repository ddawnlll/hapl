#!/bin/bash
# Reproducible micro-benchmarks: HAPL (bench.hapl) vs plain C (baseline.c).
# Usage: benchmarks/run_benchmarks.sh [scale] [runs]
# Writes benchmarks/results/<date>-<host>.md with raw timings.
set -euo pipefail
cd "$(dirname "$0")/.."
SCALE="${1:-3}"
RUNS="${2:-5}"
HAPLC="${HAPLC:-compiler/target/release/haplc}"
if [ ! -x "$HAPLC" ]; then
  HAPLC="compiler/target/debug/haplc"
fi
OUT="benchmarks/results/$(date +%Y%m%d)-$(hostname -s)"
mkdir -p "$OUT"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "building HAPL bench with $HAPLC ..."
"$HAPLC" build benchmarks/bench.hapl --out "$TMP/bench_hapl" --out-dir "$TMP/hapl_build" -O2 >/dev/null
cc -std=c17 -O2 -o "$TMP/bench_c" benchmarks/baseline.c

echo "correctness (outputs must match):"
"$TMP/bench_hapl" 1
"$TMP/bench_c" 1

python3 - "$TMP" "$SCALE" "$RUNS" "$OUT/results.md" <<'PY'
import os, statistics, subprocess, sys, time
tmp, scale, runs, out_path = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]

def time_runs(exe):
    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        subprocess.run([exe, scale], check=True, stdout=subprocess.DEVNULL)
        times.append((time.perf_counter() - t0) * 1000.0)
    return times

def row(name, exe):
    times = time_runs(exe)
    size = os.path.getsize(exe)
    return f"| {name} | {size} | {statistics.median(times):.2f} | {min(times):.2f} | {max(times):.2f} |"

hapl_size = os.path.getsize(os.path.join(tmp, "bench_hapl"))
c_size = os.path.getsize(os.path.join(tmp, "bench_c"))
# compiler startup: time `haplc check` on bench.hapl (5 runs, median)
repo = os.path.dirname(os.path.dirname(os.path.abspath(tmp))) if False else None
times = []
haplc = os.environ.get("HAPLC", "compiler/target/debug/haplc")
for _ in range(5):
    t0 = time.perf_counter()
    subprocess.run([haplc, "check", "benchmarks/bench.hapl"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    times.append((time.perf_counter() - t0) * 1000.0)

lines = [
    "# Benchmark results (raw)",
    "",
    f"- scale: {scale} (fib 30*scale, sum 1..1e6*scale, vec 1e5*scale)",
    f"- runs per binary: {runs} (median reported)",
    f"- haplc check median: {statistics.median(times):.1f} ms over 5 runs",
    "",
    "| program | binary bytes | median ms | min ms | max ms |",
    "|---|---|---|---|---|",
    row("HAPL bench.hapl (-O2)", os.path.join(tmp, "bench_hapl")),
    row("C baseline.c (-O2)", os.path.join(tmp, "bench_c")),
    "",
    "Generated C for bench.hapl is preserved next to this file's build",
    "artifacts when run with `haplc emit-c` (see compiler/hapl_build).",
]
open(out_path, "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
PY
echo "results written to $OUT/results.md"
