#!/usr/bin/env python3
"""Full emit-c goldens differential: Goose shim emit-c vs frozen
oracle goldens (research/goose-rewrite/oracle/goldens/<rel>.hapl/
emit-c-out/*) for every captured file. Comparison is CRLF-normalized
(goldens in-tree carry CRLF from Windows checkouts; content must be
byte-identical modulo line endings).

Run from repo root: python3 research/goose-rewrite/diff_goldens.py
(span N) numbers are normalized: goldens are LF-captured, this tree
is CRLF, which shifts byte spans equally in both compilers.
Log: research/goose-rewrite/diff-goldens.log
Env: HAPL_GOOSE_BIN overrides the shim path (default: build temp).
"""
import os, pathlib, re, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
GOLDENS = ROOT / "research" / "goose-rewrite" / "oracle" / "goldens"
LOG = ROOT / "research" / "goose-rewrite" / "diff-goldens.log"
lines = []
def log(s=""):
    print(s)
    lines.append(s)

def norm(b):
    # CRLF-normalize, and normalize contract-message span numbers:
    # goldens were captured on an LF checkout; this Windows tree is
    # CRLF (core.autocrlf=true), which inflates byte offsets in
    # (span N) contract labels equally for oracle and Goose
    # (verified: oracle emit-c on this tree emits the same numbers).
    import re
    b = b.replace(b"\r\n", b"\n")
    return re.sub(rb"\(span \d+\)", b"(span N)", b)

def main() -> int:
    shim_env = os.environ.get("HAPL_GOOSE_BIN")
    with tempfile.TemporaryDirectory() as td_s:
        td = pathlib.Path(td_s)
        if shim_env:
            shim = pathlib.Path(shim_env)
        else:
            shim = td / "haplc-goose"
            r = subprocess.run(["goose", "build", "compiler/src/main.goose", "-o", str(shim)],
                               cwd=ROOT, capture_output=True, text=True, timeout=900)
            if r.returncode != 0:
                print(r.stdout[-2000:], r.stderr[-2000:], file=sys.stderr)
                raise SystemExit("goose build failed")
        cases = sorted(p for p in GOLDENS.glob("*/*.hapl") )
        cases += sorted(p for p in GOLDENS.glob("*/*/*.hapl"))
        cases += sorted(p for p in GOLDENS.glob("*/*/*/*.hapl"))
        total = identical = 0
        failures = []
        for case in cases:
            rel = str(case.relative_to(GOLDENS))  # e.g. spec/corpus/a1...hapl
            src = ROOT / rel
            golden_out = case / "emit-c-out"
            if not golden_out.is_dir() or not src.exists():
                log(f"[SKIP] {rel}: no golden emit-c-out or missing source")
                continue
            total += 1
            out_dir = td / ("out" + str(total))
            r = subprocess.run([str(shim), "emit-c", str(src), "--out", str(out_dir)],
                               cwd=ROOT, capture_output=True, text=True, timeout=300)
            golden_files = sorted(p.name for p in golden_out.iterdir() if p.is_file())
            source_text = src.read_text(encoding="utf-8")
            std_imports = sorted(set(re.findall(r'^\s*from\s+"(std/[^"]+)"', source_text, re.MULTILINE)))
            imports_label = ",".join(std_imports) if std_imports else "none"
            if r.returncode != 0:
                # oracle emit-c may also have failed (empty golden dir
                # handled above); record but inspect golden contents
                if golden_files:
                    failures.append(f"{rel}: emit-c exit={r.returncode} stderr={r.stderr[:200]!r}")
                    log(f"[FAIL] {rel}: imports=[{imports_label}] emit-c exit={r.returncode}")
                else:
                    log(f"[FAIL] {rel}: emit-c exit={r.returncode} (golden empty)")
                    failures.append(f"{rel}: emit-c exit={r.returncode}")
                continue
            ours = {p.name for p in out_dir.iterdir() if p.is_file()} if out_dir.exists() else set()
            diffs = []
            for name in golden_files:
                mine = out_dir / name
                if not mine.exists() or norm(mine.read_bytes()) != norm((golden_out / name).read_bytes()):
                    diffs.append(name)
            extra = sorted(ours - set(golden_files))
            if diffs or extra:
                failures.append(f"{rel}: diffs={diffs} extra={extra}")
                log(f"[FAIL] {rel}: imports=[{imports_label}] diffs={diffs} extra={extra}")
            else:
                identical += 1
                log(f"[PASS] {rel}: std-imports=[{imports_label}] identical-output-files={len(golden_files)}")
        log(f"== diff_goldens: {identical}/{total} identical, {len(failures)} failures ==")
        LOG.write_text("\n".join(lines) + "\n")
        return 1 if failures else 0

if __name__ == "__main__":
    raise SystemExit(main())
