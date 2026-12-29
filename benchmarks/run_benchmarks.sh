#!/bin/bash
# Reproducible benchmarks: HAPL (bench.hapl) vs plain C (baseline.c).
# Usage: benchmarks/run_benchmarks.sh [scale] [runs]
# Measures: compiler startup, cold compile, incremental rebuild, runtime
# per mode (default/semantic/contracts/alloc), peak RSS (alloc mode),
# binary sizes, and reported allocation bytes (definitions differ per
# implementation — see results.md notes). Raw results are preserved in
# benchmarks/results/<date>-<host>/results.md. No superiority is claimed
# beyond what the numbers show.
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

python3 - "$TMP" "$SCALE" "$RUNS" "$HAPLC" "$OUT/results.md" <<'PY'
import os, re, statistics, subprocess, sys, tempfile, time

tmp, scale, runs, haplc, out_path = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4], sys.argv[5]
hapl_exe = os.path.join(tmp, "bench_hapl")
c_exe = os.path.join(tmp, "bench_c")

def timed(fn, n):
    times = []
    for _ in range(n):
        t0 = time.perf_counter()
        fn()
        times.append((time.perf_counter() - t0) * 1000.0)
    return times

def run_out(exe, args):
    r = subprocess.run([exe] + args, check=True, stdout=subprocess.PIPE, text=True)
    return r.stdout

def median_ms(times):
    return f"{statistics.median(times):.2f}"

def peak_rss_kb(exe, args):
    # Fresh python child per measurement via wait4 rusage.
    code = (
        "import os,sys;"
        "pid=os.fork();"
        "sys.exit(0) if pid!=0 else None;"
        "os.execv(sys.argv[1],[sys.argv[1]]+sys.argv[2:])"
    )
    # Simpler robust path: measure via a dedicated runner using wait4 in-process.
    measurer = os.path.join(tmp, "measure_rss.py")
    with open(measurer, "w") as f:
        f.write(
            "import os,sys\n"
            "pid=os.fork()\n"
            "if pid==0:\n"
            "    os.execv(sys.argv[1],[sys.argv[1]]+sys.argv[2:])\n"
            "_,status,ru=os.wait4(pid,0)\n"
            "print(ru.ru_maxrss)\n"
            "sys.exit(0 if os.WIFEXITED(status) and os.WEXITSTATUS(status)==0 else 1)\n"
        )
    r = subprocess.run(["python3", measurer, exe] + args, check=True, stdout=subprocess.PIPE, text=True)
    return int(r.stdout.strip().splitlines()[-1])

# --- correctness across modes (alloc compares only vec= part) ---
modes = [
    ("default", [scale], True),
    ("semantic", ["semantic", "1"], True),
    ("contracts", ["contracts", "1"], True),
    ("alloc", ["alloc", "1"], False),
]
correctness = []
for name, args, exact in modes:
    h = run_out(hapl_exe, args)
    c = run_out(c_exe, args)
    ok = (h == c) if exact else (re.search(r"vec=\d+", h).group(0) == re.search(r"vec=\d+", c).group(0))
    correctness.append(f"- {name}: outputs {'MATCH' if ok else 'DIFFER'}")
    assert ok, f"mode {name} outputs differ:\nHAPL: {h}\nC: {c}"

# --- compiler startup ---
startup_times = timed(lambda: subprocess.run([haplc, "check", "benchmarks/bench.hapl"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL), 5)

# --- cold compile throughput ---
def hapl_cold():
    d = tempfile.mkdtemp(dir=tmp)
    subprocess.run([haplc, "build", "benchmarks/bench.hapl", "--out", os.path.join(d, "b"), "--out-dir", os.path.join(d, "out"), "-O2"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def c_cold():
    d = tempfile.mkdtemp(dir=tmp)
    subprocess.run(["cc", "-std=c17", "-O2", "-o", os.path.join(d, "b"), "benchmarks/baseline.c"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

hapl_cold_times = timed(hapl_cold, 3)
c_cold_times = timed(c_cold, 3)

# --- incremental rebuild (same out dir; no incremental C caching in either) ---
incr_dir = tempfile.mkdtemp(dir=tmp)
subprocess.run([haplc, "build", "benchmarks/bench.hapl", "--out", os.path.join(incr_dir, "b"), "--out-dir", os.path.join(incr_dir, "out"), "-O2"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
def hapl_incr():
    subprocess.run([haplc, "build", "benchmarks/bench.hapl", "--out", os.path.join(incr_dir, "b"), "--out-dir", os.path.join(incr_dir, "out"), "-O2"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
def c_incr():
    subprocess.run(["cc", "-std=c17", "-O2", "-o", os.path.join(incr_dir, "bc"), "benchmarks/baseline.c"], check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
hapl_incr_times = timed(hapl_incr, 3)
c_incr_times = timed(c_incr, 3)

# --- runtime per mode ---
mode_rows = []
for name, args, _exact in modes:
    ht = timed(lambda a=args: run_out(hapl_exe, a), runs)
    ct = timed(lambda a=args: run_out(c_exe, a), runs)
    hm, cm = statistics.median(ht), statistics.median(ct)
    mode_rows.append(f"| {name} | {hm:.2f} | {cm:.2f} | {hm/cm:.2f}x |")

# --- peak RSS in alloc mode (KiB on Linux; KB on macOS ru_maxrss units differ — reported raw) ---
rss_h = peak_rss_kb(hapl_exe, ["alloc", "1"])
rss_c = peak_rss_kb(c_exe, ["alloc", "1"])

# --- allocation bytes reported by each implementation (different definitions: HAPL counts
# arena+malloc bytes via hapl_alloc_total_bytes; C counts realloc growth bytes in bench grow path) ---
alloc_h = re.search(r"alloc=(\d+)", run_out(hapl_exe, ["alloc", "1"])).group(1)
alloc_c = re.search(r"alloc=(\d+)", run_out(c_exe, ["alloc", "1"])).group(1)

lines = [
    "# Benchmark results (raw)",
    "",
    f"- scale: {scale} (default mode: fib 30*scale, sum 1..1e6*scale, vec 1e5*scale; semantic/contracts/alloc modes use scale 1 here)",
    f"- runs per runtime measurement: {runs} (median reported); compile/startup: 3-5 runs",
    f"- haplc check (startup) median: {median_ms(startup_times)} ms over {len(startup_times)} runs",
    "",
    "## Correctness",
    *correctness,
    "",
    "## Compile times (median ms)",
    "",
    "| measurement | HAPL (haplc -O2) | C (cc -O2) |",
    "|---|---|---|",
    f"| cold build | {median_ms(hapl_cold_times)} | {median_ms(c_cold_times)} |",
    f"| incremental rebuild (same out dir) | {median_ms(hapl_incr_times)} | {median_ms(c_incr_times)} |",
    "",
    "## Runtime per mode (median ms; ratio = HAPL/C, >1 means HAPL slower)",
    "",
    "| mode | HAPL | C | ratio |",
    "|---|---|---|---|",
    *mode_rows,
    "",
    "## Memory / allocation (alloc mode, scale 1)",
    "",
    f"- peak RSS raw ru_maxrss: HAPL {rss_h}, C {rss_c} (units are OS rusage units: KiB on Linux, bytes on macOS)",
    f"- reported allocation bytes: HAPL {alloc_h} (hapl_alloc_total_bytes: arena+malloc accounting), C {alloc_c} (bench-local realloc growth counter) — definitions differ; compare only as order-of-magnitude",
    f"- binary sizes: HAPL {os.path.getsize(hapl_exe)} bytes, C {os.path.getsize(c_exe)} bytes",
    "",
    "Notes: semantic mode = opaque Seconds make/add loop (abstraction overhead vs plain int64 in C).",
    "contracts mode = divide loop with a runtime contract check (HAPL) vs an explicit branch (C),",
    "plus the same loop unchecked printed as nocontracts= for the check overhead within HAPL.",
]
open(out_path, "w").write("\n".join(lines) + "\n")
print("\n".join(lines))
PY
echo "results written to $OUT/results.md"
