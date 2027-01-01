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
# The frozen Rust 0.1 oracle overflows its stack on this pathological
# program (reproduced from commit d074c51; proof in oracle-datastructures-crash.log).
# There is no oracle emit-c tree to compare. Still require the Goose loader/backend
# to emit a non-empty C tree rather than silently treating it as an ordinary skip.
KNOWN_ORACLE_CRASHES = {"examples/datastructures.hapl"}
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
        known_oracle_crashes = 0
        oracle_rejects = 0
        for case in cases:
            rel = case.relative_to(GOLDENS).as_posix()
            src = ROOT / rel
            golden_out = case / "emit-c-out"
            if not src.exists():
                log(f"[SKIP] {rel}: missing source")
                continue
            source_text = src.read_text(encoding="utf-8")
            std_imports = sorted(set(re.findall(r'^\s*from\s+"(std/[^"]+)"', source_text, re.MULTILINE)))
            imports_label = ",".join(std_imports) if std_imports else "none"
            if not golden_out.is_dir() and rel in KNOWN_ORACLE_CRASHES:
                out_dir = td / "known-oracle-crash" / "datastructures"
                r = subprocess.run([str(shim), "emit-c", str(src), "--out", str(out_dir)],
                                   cwd=ROOT, capture_output=True, text=True, timeout=300)
                generated = sorted(p.name for p in out_dir.iterdir() if p.is_file()) if out_dir.exists() else []
                if r.returncode == 0 and generated:
                    known_oracle_crashes += 1
                    log(f"[KNOWN-ORACLE-CRASH] {rel}: Rust oracle commit d074c51 stack-overflowed (proof: oracle-datastructures-crash.log); Goose emit-c succeeded with {len(generated)} output files {generated}; no oracle bytes exist to compare")
                else:
                    failures.append(f"{rel}: Goose emit-c failed despite oracle crash (exit={r.returncode})")
                    log(f"[FAIL] {rel}: Goose emit-c exit={r.returncode}; stderr={r.stderr[:400]!r}")
                continue
            if not golden_out.is_dir():
                exit_file = case / "emit-c.exit"
                stderr_file = case / "emit-c.stderr"
                oracle_exit = exit_file.read_text(encoding="utf-8").strip() if exit_file.exists() else "unknown"
                oracle_stderr = stderr_file.read_text(encoding="utf-8", errors="replace") if stderr_file.exists() else ""
                match = re.search(r"error\[(HAPL_[A-Z_]+)\]", oracle_stderr)
                if oracle_exit not in ("0", "unknown"):
                    oracle_rejects += 1
                    diagnostic = match.group(1) if match else "unavailable"
                    log(f"[NO-ORACLE-EMIT] {rel}: std-imports=[{imports_label}] oracle exit={oracle_exit}, diagnostic={diagnostic}; no C bytes exist to compare")
                else:
                    log(f"[SKIP] {rel}: no golden tree and no recorded oracle failure")
                continue
            total += 1
            out_dir = td / ("out" + str(total))
            r = subprocess.run([str(shim), "emit-c", str(src), "--out", str(out_dir)],
                               cwd=ROOT, capture_output=True, text=True, timeout=300)
            golden_files = sorted(p.name for p in golden_out.iterdir() if p.is_file())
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
        log(f"== diff_goldens: {identical}/{total} identical, {len(failures)} failures, {known_oracle_crashes} documented oracle-crash divergence(s), {oracle_rejects} oracle-rejected cases with no C bytes ==")
        LOG.write_text("\n".join(lines) + "\n")
        return 1 if failures else 0

if __name__ == "__main__":
    raise SystemExit(main())
