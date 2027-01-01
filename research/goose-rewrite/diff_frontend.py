#!/usr/bin/env python3
"""Frontend differentials: Goose dev shim vs frozen Rust oracle.

1. fmt:        oracle `haplc fmt` (in-place on a temp copy) file bytes
               vs Goose shim `haplc-goose fmt` stdout bytes. On inputs
               the oracle rejects, both must exit nonzero.
2. frontend:   oracle `check --json` diags filtered to LEX/PARSE/RESOLVE
               codes vs Goose shim `frontend-check --json` diags (exact
               JSON object comparison, same absolute path arg).

Run from repo root: python3 research/goose-rewrite/diff_frontend.py
Log: research/goose-rewrite/diff-frontend.log

Known divergences (asserted exactly, not blanket-skipped):
- examples/datastructures.hapl: oracle `check` aborts (stack overflow,
  see spike-findings.md); Goose shim must not abort. Closes as
  verified-fixed in the memory-bounds task (G6), not here.
- The `frontend-check` development shim is intentionally single-file and
  can retain loader-only differences. G5 closure is tested separately by
  `diff_loader.py`, which runs the real multi-module `check` command on
  these same inputs and asserts the frozen oracle's diagnostic outcomes.
"""
import json, os, pathlib, shutil, subprocess, sys, tempfile
from collections import Counter

ROOT = pathlib.Path(__file__).resolve().parents[2]
ORACLE = pathlib.Path(os.environ.get("HAPL_ORACLE", pathlib.Path.home() / "hapl-oracle/rust-31fdee4/haplc"))
LOG = ROOT / "research/goose-rewrite/diff-frontend.log"

FRONTEND_SHIM_EXPECTED = {
    "spec/corpus/a2-contracts-generics.hapl": [("oracle", "HAPL_RESOLVE_MODULE_PRIVATE")],
    "spec/corpus/a3-resource-memory.hapl": [("oracle", "HAPL_RESOLVE_IMPORT_NOT_FOUND")],
    "examples/resources.hapl": [("goose", "HAPL_RESOLVE_UNDEFINED_VARIANT")],
    # frontend-check is the single-file dev shim (no loader); the real
    # `check` command resolves counter_add via std/datastack and is clean.
    "examples/kernel-freestanding.hapl": [("goose", "HAPL_RESOLVE_UNDEFINED_NAME")],
}

def norm(b):
    return b.replace(b"\r\n", b"\n")

def run(args, timeout=120):
    r = subprocess.run(args, capture_output=True, timeout=timeout)
    return r.returncode, r.stdout, r.stderr

def build_goose(tmp: pathlib.Path) -> pathlib.Path:
    exe = tmp / "haplc-goose"
    r = subprocess.run(["goose", "build", "compiler/src/main.goose", "-o", str(exe)],
                       cwd=ROOT, capture_output=True, text=True, timeout=600)
    if r.returncode != 0:
        print(r.stdout, r.stderr, file=sys.stderr)
        raise SystemExit("goose build failed")
    return exe

def files():
    out = []
    out += sorted((ROOT / "spec/corpus").glob("a*.hapl"))
    out += sorted((ROOT / "spec/corpus").glob("b*.hapl"))
    out += sorted((ROOT / "compiler/std").glob("*.hapl"))
    out += sorted((ROOT / "examples").glob("*.hapl"))
    return out

def canon(d):
    return json.dumps(d, sort_keys=True)

def main() -> int:
    lines = []
    def log(s=""):
        print(s)
        lines.append(s)
    failures = 0
    with tempfile.TemporaryDirectory() as td_s:
        td = pathlib.Path(td_s)
        goose = build_goose(td)
        for f in files():
            rel = f.relative_to(ROOT).as_posix()
            known_crash = (rel == "examples/datastructures.hapl")
            # --- fmt differential ---
            with tempfile.TemporaryDirectory() as cd:
                copy = pathlib.Path(cd) / f.name
                shutil.copyfile(f, copy)
                oc, oso, ose = run([str(ORACLE), "fmt", str(copy)])
                # Goose fmt is in-place too (real driver): format a temp
                # copy and compare file bytes, CRLF-normalized (this
                # Windows tree is CRLF; oracle goldens are LF).
                copy2 = pathlib.Path(cd) / ("g_" + f.name)
                shutil.copyfile(f, copy2)
                gc, gso, gse = run([str(goose), "fmt", str(copy2)])
                if oc != 0:
                    if gc != 0:
                        log(f"[fmt] PASS-ERROR {rel}: both reject (oracle={oc} goose={gc})")
                    else:
                        log(f"[fmt] FAIL {rel}: oracle rejects ({oc}) but goose accepts")
                        failures += 1
                else:
                    oracle_bytes = norm(copy.read_bytes())
                    goose_bytes = norm(copy2.read_bytes()) if copy2.exists() else b""
                    if gc != 0:
                        log(f"[fmt] FAIL {rel}: goose fmt exit={gc} stderr={gse[:200]!r}")
                        failures += 1
                    elif goose_bytes != oracle_bytes:
                        log(f"[fmt] FAIL {rel}: bytes differ (oracle {len(oracle_bytes)}B vs goose {len(goose_bytes)}B)")
                        for i in range(min(len(oracle_bytes), len(goose_bytes))):
                            if oracle_bytes[i] != goose_bytes[i]:
                                lo = max(0, i - 60)
                                log(f"  first diff at byte {i}: oracle={oracle_bytes[lo:i+60]!r}")
                                log(f"                     goose ={goose_bytes[lo:i+60]!r}")
                                break
                        failures += 1
                    else:
                        log(f"[fmt] PASS {rel} ({len(oracle_bytes)}B)")
            # --- frontend-check differential ---
            oc, oso, ose = run([str(ORACLE), "check", str(f), "--json"])
            gc, gso, gse = run([str(goose), "frontend-check", str(f), "--json"])
            if oc not in (0, 1):
                if known_crash and gc in (0, 1):
                    log(f"[check] KNOWN-DIVERGENCE {rel}: oracle exit={oc} (crash) goose exit={gc}")
                else:
                    log(f"[check] FAIL {rel}: oracle exit={oc} goose exit={gc}")
                    failures += 1
                continue
            if gc not in (0, 1):
                log(f"[check] FAIL {rel}: goose exit={gc} stderr={gse[:200]!r}")
                failures += 1
                continue
            try:
                odiags = [d for d in json.loads(oso)["diagnostics"]
                          if d["code"].startswith(("HAPL_LEX_", "HAPL_PARSE_", "HAPL_RESOLVE_"))]
                gdiags = json.loads(gso)["diagnostics"]
            except Exception as e:
                log(f"[check] FAIL {rel}: JSON unparsable: {e}")
                failures += 1
                continue
            if odiags == gdiags:
                log(f"[check] PASS {rel} ({len(gdiags)} frontend diags)")
                continue
            # The single-file dev shim deliberately does not load imports;
            # full-driver loader parity is independently checked by diff_loader.py.
            ocnt = Counter(canon(d) for d in odiags)
            gcnt = Counter(canon(d) for d in gdiags)
            only_o = [json.loads(k) for k in (ocnt - gcnt).elements()]
            only_g = [json.loads(k) for k in (gcnt - ocnt).elements()]
            got = sorted([("oracle", d["code"]) for d in only_o] + [("goose", d["code"]) for d in only_g])
            want = sorted(FRONTEND_SHIM_EXPECTED.get(rel, []))
            if rel in FRONTEND_SHIM_EXPECTED and got == want:
                log(f"[check] EXPECTED-SHIM-ONLY {rel}: single-file frontend-check difference {got}; full-loader parity is covered by diff_loader.py")
                for d in only_o + only_g:
                    log(f"    {d['code']}: {d['message']}")
            else:
                log(f"[check] FAIL {rel}: diag lists differ: oracle={len(odiags)} goose={len(gdiags)}")
                for d in only_o:
                    log(f"  oracle-only: {canon(d)[:300]}")
                for d in only_g:
                    log(f"  goose-only:  {canon(d)[:300]}")
                failures += 1
    log(f"== diff_frontend: {'ALL PASS' if failures == 0 else f'{failures} FAILURES'} ==")
    LOG.write_text("\n".join(lines) + "\n")
    return 1 if failures else 0

if __name__ == "__main__":
    raise SystemExit(main())
