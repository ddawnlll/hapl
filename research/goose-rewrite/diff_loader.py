#!/usr/bin/env python3
"""Verify that the G5 full driver closes pre-loader frontend divergences.

The frozen Rust oracle is intentionally not shipped in CI. The expected
frontend diagnostic outcomes below are captured in diff-frontend.log from
oracle-vs-single-file-frontend-check; the Goose side here deliberately uses
the real multi-module `check` command, not the `frontend-check` dev shim.
"""
import json
import os
import pathlib
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
LOG = ROOT / "research" / "goose-rewrite" / "diff-loader.log"

# Expected outcomes observed from the frozen Rust oracle in diff-frontend.log.
CASES = [
    ("spec/corpus/a2-contracts-generics.hapl", "HAPL_RESOLVE_MODULE_PRIVATE", "EmptyError"),
    ("spec/corpus/a3-resource-memory.hapl", "HAPL_RESOLVE_IMPORT_NOT_FOUND", "IoError"),
    ("examples/resources.hapl", None, ""),
    ("examples/kernel-freestanding.hapl", None, ""),
]


def main() -> int:
    log = []
    failures = 0
    exe_env = os.environ.get("HAPL_GOOSE_BIN")
    if exe_env:
        exe = pathlib.Path(exe_env)
    else:
        with tempfile.TemporaryDirectory() as td:
            exe = pathlib.Path(td) / "haplc-goose"
            built = subprocess.run(
                ["goose", "build", "compiler/src/main.goose", "-o", str(exe)],
                cwd=ROOT, capture_output=True, text=True, timeout=600)
            if built.returncode:
                raise SystemExit(f"goose build failed: {built.stderr[-1500:]}")
            return run_cases(exe, log)
    return run_cases(exe, log)


def run_cases(exe: pathlib.Path, log: list[str]) -> int:
    failures = 0
    for rel, expected_code, message_fragment in CASES:
        result = subprocess.run(
            [str(exe), "check", str(ROOT / rel), "--json"],
            cwd=ROOT, capture_output=True, text=True, timeout=180)
        try:
            diagnostics = json.loads(result.stdout)["diagnostics"]
        except Exception as exc:
            log.append(f"[FAIL] {rel}: JSON parse failed: {exc}; stderr={result.stderr[:300]!r}")
            failures += 1
            continue
        frontend = [d for d in diagnostics if d["code"].startswith(("HAPL_LEX_", "HAPL_PARSE_", "HAPL_RESOLVE_"))]
        if expected_code is None:
            ok = result.returncode == 0 and not frontend
            expected = "no frontend diagnostics (oracle baseline)"
        else:
            ok = (result.returncode == 1 and len(frontend) == 1
                  and frontend[0]["code"] == expected_code
                  and message_fragment in frontend[0]["message"])
            expected = f"{expected_code} mentioning {message_fragment!r} (oracle baseline)"
        if ok:
            log.append(f"[PASS] {rel}: real-loader check matches {expected}")
        else:
            log.append(f"[FAIL] {rel}: expected {expected}; exit={result.returncode}; actual={frontend!r}")
            failures += 1
    log.append(f"== diff_loader: {'ALL PASS' if failures == 0 else f'{failures} FAILURES'} ==")
    LOG.write_text("\n".join(log) + "\n", encoding="utf-8")
    for line in log:
        print(line)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
