#!/usr/bin/env python3
"""G6 bounded-memory harness: timeout + RSS-capped runs of the
Goose haplc binary over corpus/stdlib/examples plus pathological
inputs. This is the evidence that the original ~90 GB runaway
incident class is closed: every run is time-boxed, peak RSS is
sampled while the child runs, and the child is killed if it
exceeds the RSS cap. No unbounded runs.

Raw results: benchmarks/results/memory-harness.json (+ .md summary).
Binary: $HAPL_GOOSE_BIN or compiler/target/goose/haplc-goose
(built with `goose build compiler/src/main.goose` if missing).

Goose stack-reserve behavior (documented here per G6): `goose build`
reserves address space per data stack (`--stack-reserve`, default
2G, from `goose help build`). Deep recursion therefore aborts with
a Goose stack-overflow error inside the reserved region instead of
consuming unbounded machine RAM; valid inputs are additionally
depth-guarded in the parser/checker walks. Peak RSS sampled below
is resident memory, which stays far below the virtual reservation.
"""
import ctypes, json, os, pathlib, subprocess, sys, tempfile, time
try:
    import psutil  # optional; accurate RSS sampling on Windows (pip install psutil)
except Exception:
    psutil = None

ROOT = pathlib.Path(__file__).resolve().parents[1]
RESULTS = ROOT / "benchmarks" / "results"
TIMEOUT_S = 30
RSS_CAP_MB = 512
POLL_S = 0.01

def binary() -> pathlib.Path:
    env = os.environ.get("HAPL_GOOSE_BIN")
    if env:
        return pathlib.Path(env)
    out = ROOT / "compiler" / "target" / "goose" / "haplc-goose"
    if not out.exists() and not (ROOT / "compiler" / "target" / "goose" / "haplc-goose.exe").exists():
        out.parent.mkdir(parents=True, exist_ok=True)
        r = subprocess.run(["goose", "build", "compiler/src/main.goose", "-o", str(out)],
                           cwd=ROOT, capture_output=True, text=True, timeout=900)
        if r.returncode != 0:
            print(r.stdout[-2000:], r.stderr[-2000:], file=sys.stderr)
            raise SystemExit("goose build failed")
    return out

class _PMC(ctypes.Structure):
    _fields_ = [("cb", ctypes.c_ulong), ("page_faults", ctypes.c_ulong),
                ("peak_ws", ctypes.c_size_t), ("ws", ctypes.c_size_t),
                ("quota_peak_paged", ctypes.c_size_t), ("quota_paged", ctypes.c_size_t),
                ("peak_pagefile", ctypes.c_size_t), ("pagefile", ctypes.c_size_t)]

def rss_mb(pid: int) -> float:
    if psutil is not None:
        try:
            return psutil.Process(pid).memory_info().rss / 1048576.0
        except Exception:
            return 0.0
    if sys.platform.startswith("win"):
        try:
            psapi = ctypes.windll.psapi
            h = ctypes.windll.kernel32.OpenProcess(0x0410, False, pid)  # QUERY_INFORMATION | VM_READ
            if not h:
                return 0.0
            c = _PMC()
            c.cb = ctypes.sizeof(_PMC)
            ok = psapi.GetProcessMemoryInfo(h, ctypes.byref(c), ctypes.sizeof(_PMC))
            ctypes.windll.kernel32.CloseHandle(h)
            return (c.peak_ws / (1024 * 1024)) if ok else 0.0
        except Exception:
            return 0.0
    try:
        for line in pathlib.Path(f"/proc/{pid}/status").read_text().splitlines():
            if line.startswith("VmRSS:"):
                return int(line.split()[1]) / 1024.0
    except Exception:
        pass
    return 0.0

def run_case(exe: pathlib.Path, label: str, args: list) -> dict:
    t0 = time.monotonic()
    p = subprocess.Popen([str(exe)] + args, cwd=ROOT,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    peak = 0.0
    timed_out = False
    over_cap = False
    while True:
        peak = max(peak, rss_mb(p.pid))
        if p.poll() is not None:
            break
        if time.monotonic() - t0 > TIMEOUT_S:
            timed_out = True
            p.kill()
            break
        if peak > RSS_CAP_MB:
            over_cap = True
            p.kill()
            break
        time.sleep(POLL_S)
    try:
        rc = p.wait(timeout=10)
    except subprocess.TimeoutExpired:
        p.kill()
        rc = p.wait()
        timed_out = True
    wall = round((time.monotonic() - t0) * 1000)
    status = "PASS"
    if timed_out:
        status = "FAIL(timeout)"
    elif over_cap:
        status = "FAIL(rss-cap)"
    elif rc not in (0, 1):
        status = f"FAIL(crash rc={rc})"
    return {"case": label, "args": args, "exit": rc, "wall_ms": wall,
            "peak_rss_mb": round(peak, 1), "status": status}

def main() -> int:
    exe = binary()
    RESULTS.mkdir(parents=True, exist_ok=True)
    cases: list[tuple[str, list]] = []
    for sub in ["spec/corpus", "compiler/std", "examples"]:
        for f in sorted((ROOT / sub).glob("*.hapl")):
            cases.append((str(f.relative_to(ROOT)), ["check", str(f)]))
    cases.append(("examples/datastructures.hapl", ["check", str(ROOT / "examples/datastructures.hapl")]))
    cases.append(("examples/datastructures.hapl (emit-c)", ["emit-c", str(ROOT / "examples/datastructures.hapl"), "--out", str(ROOT / "benchmarks/results/_ds_out")]))
    with tempfile.TemporaryDirectory() as td:
        tdp = pathlib.Path(td)
        deep = tdp / "deep.hapl"
        expr = "1"
        for _ in range(3000):
            expr = "(" + expr + " + 1)"
        deep.write_text(f"pub abstraction main of lambda() -> Int32 {{\n    bind x: Int64 = {expr}\n    0\n}}\n")
        wide = tdp / "wide.hapl"
        terms = " + ".join(["1"] * 20000)
        wide.write_text(f"pub abstraction main of lambda() -> Int32 {{\n    bind x: Int64 = {terms}\n    0\n}}\n")
        garbage = tdp / "garbage.hapl"
        garbage.write_bytes(bytes(range(256)) * 64)
        unterm = tdp / "unterm.hapl"
        unterm.write_text('pub abstraction main of lambda() -> Int32 {\n    bind s: String = "' + "a" * 200000 + '\n    0\n}\n')
        many = tdp / "many.hapl"
        many.write_text("".join(
            f"pub abstraction f{i} of lambda(x: Int64) -> Int64 {{ x + {i} }}\n" for i in range(3000)))
        for label, path in [("pathological/deep-nesting", deep), ("pathological/wide-expr", wide),
                            ("pathological/binary-garbage", garbage),
                            ("pathological/unterminated-big-string", unterm),
                            ("pathological/many-decls", many)]:
            cases.append((label, ["check", str(path)]))
        results = []
        codec = {"binary": str(exe), "timeout_s": TIMEOUT_S, "rss_cap_mb": RSS_CAP_MB,
                 "goose_stack_reserve": "goose build default --stack-reserve 2G per data stack (virtual reservation; abort inside reserve, not machine OOM)"}
        for label, args in cases:
            r = run_case(exe, label, args)
            results.append(r)
            print(f"[{r['status']}] {label}: exit={r['exit']} {r['wall_ms']}ms peak_rss={r['peak_rss_mb']}MB")
        codec["results"] = results
        failures = [r for r in results if not r["status"].startswith("PASS")]
        codec["summary"] = {"total": len(results), "failures": len(failures)}
        (RESULTS / "memory-harness.json").write_text(json.dumps(codec, indent=1) + "\n")
        md = ["# G6 bounded-memory harness results", "",
              f"Binary: `{exe}`  Timeout: {TIMEOUT_S}s  RSS cap: {RSS_CAP_MB}MB", "",
              "`goose build` reserves address space per data stack (`--stack-reserve`, default 2G):",
              "deep recursion aborts inside the reservation instead of consuming machine RAM;",
              "peak RSS below is resident memory sampled during each run.", "",
              "| case | exit | wall ms | peak RSS MB | status |",
              "|---|---|---|---|---|"]
        for r in results:
            md.append(f"| {r['case']} | {r['exit']} | {r['wall_ms']} | {r['peak_rss_mb']} | {r['status']} |")
        md.append("")
        md.append(f"Total: {len(results)} cases, {len(failures)} failures; max peak RSS "
                  f"{max((r['peak_rss_mb'] for r in results), default=0)} MB.")
        (RESULTS / "memory-harness.md").write_text("\n".join(md) + "\n")
        print(f"== memory_harness: {len(results) - len(failures)}/{len(results)} within bounds ==")
        return 1 if failures else 0

if __name__ == "__main__":
    raise SystemExit(main())
