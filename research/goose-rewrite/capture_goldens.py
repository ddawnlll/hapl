#!/usr/bin/env python3
"""Capture pre-rewrite Rust oracle goldens: check --json + emit-c for corpus/stdlib/examples.

Run from repo root: python3 research/goose-rewrite/capture_goldens.py
Oracle: ~/hapl-oracle/rust-31fdee4/haplc (override with $HAPL_ORACLE).
Output: research/goose-rewrite/oracle/goldens/<relpath>/{check.stdout,check.stderr,check.exit,emit-c...}
        research/goose-rewrite/oracle/manifest.json (sha256 of every artifact)
"""
import hashlib, json, os, pathlib, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
ORACLE = pathlib.Path(os.environ.get("HAPL_ORACLE", pathlib.Path.home() / "hapl-oracle/rust-31fdee4/haplc"))
OUT = ROOT / "research/goose-rewrite/oracle/goldens"
MANIFEST = ROOT / "research/goose-rewrite/oracle/manifest.json"

def sha(p: pathlib.Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

def collect() -> list[pathlib.Path]:
    files = []
    files += sorted((ROOT / "spec/corpus").glob("*.hapl"))
    files += sorted((ROOT / "compiler/std").glob("*.hapl"))
    files += sorted((ROOT / "examples").glob("*.hapl"))
    files += sorted((ROOT / "examples/multi/src").glob("*.hapl"))
    return files

def run(args, cwd):
    r = subprocess.run(args, cwd=cwd, capture_output=True, text=True, timeout=120)
    return r.returncode, r.stdout, r.stderr

def main() -> int:
    if not ORACLE.exists():
        print(f"oracle missing: {ORACLE}", file=sys.stderr); return 1
    if OUT.exists():
        shutil.rmtree(OUT)
    artifacts = {}   # relpath -> sha256
    entries = []
    for f in collect():
        rel = f.relative_to(ROOT).as_posix()
        dest = OUT / rel
        dest.mkdir(parents=True, exist_ok=True)
        entry = {"file": rel}
        # check --json
        code, so, se = run([str(ORACLE), "check", str(f), "--json"], ROOT)
        (dest / "check.stdout").write_text(so); (dest / "check.stderr").write_text(se)
        (dest / "check.exit").write_text(f"{code}\n")
        entry["check_exit"] = code
        for n in ("check.stdout", "check.stderr", "check.exit"):
            artifacts[f"{rel}/{n}"] = sha(dest / n)
        # emit-c into temp dir, copy generated files
        with tempfile.TemporaryDirectory() as td:
            code, so, se = run([str(ORACLE), "emit-c", str(f), "--out", td], ROOT)
            (dest / "emit-c.stdout").write_text(so); (dest / "emit-c.stderr").write_text(se)
            (dest / "emit-c.exit").write_text(f"{code}\n")
            entry["emit_c_exit"] = code
            gen = {}
            for g in sorted(pathlib.Path(td).rglob("*")):
                if g.is_file():
                    grel = g.relative_to(td).as_posix()
                    target = dest / "emit-c-out" / grel
                    target.parent.mkdir(parents=True, exist_ok=True)
                    shutil.copyfile(g, target)
                    gen[grel] = sha(target)
            entry["emit_c_files"] = gen
            for n in ("emit-c.stdout", "emit-c.stderr", "emit-c.exit"):
                artifacts[f"{rel}/{n}"] = sha(dest / n)
            for grel, h in gen.items():
                artifacts[f"{rel}/emit-c-out/{grel}"] = h
        entries.append(entry)
        print(f"{rel}: check={entry['check_exit']} emit-c={entry['emit_c_exit']} files={sorted(entry['emit_c_files'])}")
    git_head = subprocess.run(["git", "rev-parse", "HEAD"], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    _, ver_out, _ = run([str(ORACLE), "--version"], ROOT)
    manifest = {
        "oracle_path": str(ORACLE),
        "oracle_sha256": sha(ORACLE),
        "oracle_git_head": git_head,
        "oracle_version_output": ver_out.strip(),
        "files": entries,
        "artifacts_sha256": artifacts,
    }
    MANIFEST.write_text(json.dumps(manifest, indent=1, sort_keys=True) + "\n")
    print(f"manifest: {MANIFEST} ({len(artifacts)} artifacts, {len(entries)} files)")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
