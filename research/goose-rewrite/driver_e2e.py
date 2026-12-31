#!/usr/bin/env python3
"""Driver end-to-end harness (Goose era): exercises the real haplc
commands (new/run/test/build/fmt/query/fix/doc/lint/clean/lsp) plus
stdlib programs, validation examples, and hardening inputs.

Ports the scenarios of tests/toolchain.rs, tests/stdlib.rs,
tests/validation.rs and tests/hardening.rs that are driver-level;
in-process unit suites live in compiler/tests-goose/ (168 checks).
Per-file justifications for anything not covered here are in PLAN.md.

Run from repo root: python3 research/goose-rewrite/driver_e2e.py
Log: research/goose-rewrite/driver-e2e.log
Env: HAPL_GOOSE_BIN overrides the haplc binary (default: build to
compiler/target/goose/haplc-goose so exe-relative std/runtime lookup
works from temp project dirs).
"""
import json, os, pathlib, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
LOG = ROOT / "research" / "goose-rewrite" / "driver-e2e.log"
lines = []
def log(s=""):
    print(s)
    lines.append(s)

FAILURES = 0
def check(name, cond, detail=""):
    global FAILURES
    if cond:
        log(f"[PASS] {name}")
    else:
        FAILURES += 1
        log(f"[FAIL] {name} {detail[:400]}")

def run(cmd, cwd=None, env=None, timeout=300, inp=None):
    e = dict(os.environ)
    if env: e.update(env)
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", cwd=cwd, env=e,
                          timeout=timeout, input=inp)

CC = shutil.which("cc") or shutil.which("gcc") or shutil.which("clang")
LIBS = ["-lws2_32"] if sys.platform.startswith("win") else []

def build_shim():
    env_bin = os.environ.get("HAPL_GOOSE_BIN")
    if env_bin:
        return pathlib.Path(env_bin)
    out = ROOT / "compiler" / "target" / "goose" / "haplc-goose"
    out.parent.mkdir(parents=True, exist_ok=True)
    r = subprocess.run(["goose", "build", "compiler/src/main.goose", "-o", str(out)],
                       cwd=ROOT, capture_output=True, text=True, timeout=900)
    if r.returncode != 0:
        print(r.stdout[-2000:], r.stderr[-2000:], file=sys.stderr)
        raise SystemExit("goose build failed")
    return out

def main() -> int:
    if not CC:
        log("SKIP all (no C compiler)")
        LOG.write_text("\n".join(lines) + "\n")
        return 0
    shim = build_shim()
    S = str(shim)
    with tempfile.TemporaryDirectory() as td_s:
        td = pathlib.Path(td_s)

        # --- toolchain: new -> run -> test -> build -> fmt -> query ---
        proj = td / "demo"
        r = run([S, "new", str(proj)], cwd=td)
        check("new_scaffold", r.returncode == 0 and (proj / "src/main.hapl").exists()
              and (proj / "tests/smoke_test.hapl").exists() and (proj / "hapl.toml").exists(), r.stderr)
        r = run([S, "run"], cwd=proj, timeout=300)
        check("run_hello", r.returncode == 0 and r.stdout.strip() == "Hello from HAPL!", f"out={r.stdout!r} err={r.stderr[:200]!r}")
        r = run([S, "run", "--", "arg1"], cwd=proj, timeout=300)
        check("run_with_args", r.returncode == 0 and r.stdout.strip() == "Hello from HAPL!", r.stderr[:200])
        r = run([S, "test"], cwd=proj, timeout=300)
        check("test_smoke", r.returncode == 0 and "1/1 passed" in r.stdout, r.stdout + r.stderr[:200])
        r = run([S, "test", "--json"], cwd=proj, timeout=300)
        ok_json = False
        try:
            doc = json.loads(r.stdout)
            ok_json = doc["schema"] == 1 and doc["tests"][0]["status"] == "pass"
        except Exception:
            pass
        check("test_json", ok_json, r.stdout[:200])
        r = run([S, "build"], cwd=proj, timeout=300)
        exe = proj / "target" / "main"
        if not exe.exists() and (proj / "target" / "main.exe").exists():
            exe = proj / "target" / "main.exe"
        check("build_exe", r.returncode == 0 and exe.exists(), r.stderr[:300])
        if exe.exists():
            rr = run([str(exe)])
            check("built_exe_runs", rr.returncode == 0 and rr.stdout.strip() == "Hello from HAPL!", rr.stdout[:100])
        r = run([S, "fmt", "--check", "src/main.hapl"], cwd=proj)
        check("fmt_check_clean", r.returncode == 0, r.stdout + r.stderr[:200])
        r = run([S, "query", "symbols", "src/main.hapl"], cwd=proj)
        check("query_symbols", r.returncode == 0 and '"name":"main"' in r.stdout, r.stdout[:200])
        r = run([S, "check", "src/main.hapl", "--json"], cwd=proj)
        ok_note = False
        try:
            doc = json.loads(r.stdout)
            ok_note = any(d["code"] == "HAPL_NOTE_CODEGEN_AVAILABLE" for d in doc["diagnostics"])
        except Exception:
            pass
        check("check_json_note", ok_note, r.stdout[:200])
        r = run([S, "lint", "src/main.hapl"], cwd=proj)
        check("lint_clean", r.returncode == 0 and "no issues" in r.stdout, r.stdout + r.stderr[:200])
        r = run([S, "doc", "src/main.hapl", "--out", "apidocs"], cwd=proj)
        check("doc_gen", r.returncode == 0 and (proj / "apidocs/index.html").exists()
              and "main" in (proj / "apidocs/index.html").read_text(), r.stderr[:200])
        r = run([S, "explain", "HAPL_TYPE_MISMATCH"])
        check("explain", r.returncode == 0 and "nominal" in r.stdout, r.stdout[:200])
        r = run([S, "clean"], cwd=proj)
        check("clean", r.returncode == 0 and not (proj / "target").exists(), r.stdout + r.stderr[:200])

        # --- fix: typo suggestion applied ---
        typo = td / "typo.hapl"
        typo.write_text('from "std/io" use println\npub abstraction main of lambda() -> Int32 {\n    prinln("hi")\n    0\n}\n')
        r = run([S, "fix", str(typo), "--dry-run"], cwd=ROOT)
        check("fix_dry_run", r.returncode == 0 and '"dry_run":true' in r.stdout and "println" in r.stdout, r.stdout[:300])
        r = run([S, "fix", str(typo)], cwd=ROOT)
        check("fix_applies", r.returncode == 0 and "println" in typo.read_text(), r.stdout[:200] + r.stderr[:200])

        # --- stdlib program: fs roundtrip + collections + env args ---
        stdproj = td / "stdprog"
        (stdproj / "src").mkdir(parents=True)
        (stdproj / "hapl.toml").write_text('[project]\nname = "stdprog"\nversion = "0.1.0"\nentry = "src/main.hapl"\n\n[profile.dev]\nopt = "0"\n\n[profile.release]\nopt = "2"\n')
        (stdproj / "src/main.hapl").write_text(
            'from "std/io" use println\n'
            'from "std/fs" use write_file, read_file\n'
            'from "std/collections" use slice_sum_i64\n'
            'from "std/env" use args\n'
            'pub abstraction main of lambda() -> Int32 {\n'
            '    match write_file("data.txt", "hello-stdlib") {\n'
            '        Ok(_) => println(true),\n'
            '        Err(_) => println(false),\n'
            '    }\n'
            '    match read_file("data.txt") {\n'
            '        Ok(s) => println(s),\n'
            '        Err(_) => println("err"),\n'
            '    }\n'
            '    println(slice_sum_i64([1, 2, 3, 4]))\n'
            '    println(args().length)\n'
            '    0\n'
            '}\n')
        r = run([S, "run", "--", "a", "b"], cwd=stdproj, timeout=300)
        check("stdlib_fs_collections_env", r.returncode == 0
              and r.stdout.strip().splitlines() == ["true", "hello-stdlib", "10", "3"],
              f"out={r.stdout!r} err={r.stderr[:300]!r}")

        # --- validation: freestanding compile-only, datastructures no-crash,
        #     multi-module same-name helpers coexist ---
        fsout = td / "fsout"
        r = run([S, "emit-c", str(ROOT / "examples/freestanding.hapl"), "--out", str(fsout)], cwd=ROOT, timeout=300)
        cc_ok = False
        if r.returncode == 0:
            cc_ok = True
            for c in sorted(fsout.glob("*.c")):
                cc = run([CC, "-std=c17", "-O2", "-Wall", "-Wextra", "-Werror", "-Wpedantic",
                          "-DHAPL_FREESTANDING", "-c", str(c), "-o", str(td / (c.stem + ".o"))])
                if cc.returncode != 0:
                    cc_ok = False
                    break
        check("freestanding_compiles", cc_ok, r.stderr[:300])
        r = run([S, "check", str(ROOT / "examples/datastructures.hapl")], cwd=ROOT, timeout=300)
        check("datastructures_no_crash", r.returncode in (0, 1) and "stack overflow" not in (r.stdout + r.stderr),
              f"exit={r.returncode} {(r.stdout + r.stderr)[:200]!r}")

        mm = td / "mm"
        (mm / "src").mkdir(parents=True)
        (mm / "hapl.toml").write_text('[project]\nname = "mm"\nversion = "0.1.0"\nentry = "src/main.hapl"\n')
        (mm / "src/a.hapl").write_text('pub abstraction helper of lambda() -> Int64 { 40 }\npub abstraction from_a of lambda() -> Int64 { helper() }\n')
        (mm / "src/b.hapl").write_text('pub abstraction helper of lambda() -> Int64 { 2 }\npub abstraction from_b of lambda() -> Int64 { helper() }\n')
        (mm / "src/main.hapl").write_text(
            'from "std/io" use println\n'
            'from "a" use from_a\n'
            'from "b" use from_b\n'
            'pub abstraction main of lambda() -> Int32 {\n'
            '    println(from_a() + from_b())\n'
            '    0\n'
            '}\n')
        r = run([S, "run"], cwd=mm, timeout=300)
        check("multi_module_same_name", r.returncode == 0 and r.stdout.strip() == "42",
              f"out={r.stdout!r} err={r.stderr[:300]!r}")

        # --- hardening: deep nesting + garbage input must not crash ---
        deep = td / "deep.hapl"
        expr = "1"
        for _ in range(400):
            expr = "(" + expr + " + 1)"
        deep.write_text(f'pub abstraction main of lambda() -> Int32 {{\n    bind x: Int64 = {expr}\n    0\n}}\n')
        try:
            r = run([S, "check", str(deep)], cwd=ROOT, timeout=120)
            check("deep_nesting_no_crash", r.returncode in (0, 1) and "stack overflow" not in (r.stdout + r.stderr),
                  f"exit={r.returncode}")
        except subprocess.TimeoutExpired:
            check("deep_nesting_no_crash", False, "timeout")
        garbage = td / "garbage.hapl"
        garbage.write_bytes(bytes(range(256)) * 20)
        try:
            r = run([S, "check", str(garbage)], cwd=ROOT, timeout=120)
            check("garbage_no_crash", r.returncode in (0, 1) and "stack overflow" not in (r.stdout + r.stderr),
                  f"exit={r.returncode}")
        except subprocess.TimeoutExpired:
            check("garbage_no_crash", False, "timeout")

        # --- lsp smoke over the wire ---
        try:
            p = subprocess.Popen([S, "lsp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
            def send(o):
                b = json.dumps(o).encode()
                p.stdin.write(b"Content-Length: %d\r\n\r\n" % len(b) + b); p.stdin.flush()
            def readmsg():
                hdrs = {}
                while True:
                    line = p.stdout.readline()
                    if not line: return None
                    line = line.strip()
                    if not line: break
                    k, v = line.decode().split(":", 1); hdrs[k.strip()] = v.strip()
                return json.loads(p.stdout.read(int(hdrs["Content-Length"])))
            send({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}})
            init = readmsg()
            send({"jsonrpc": "2.0", "id": 2, "method": "shutdown", "params": None})
            shut = readmsg()
            send({"jsonrpc": "2.0", "method": "exit"})
            code = p.wait(timeout=15)
            check("lsp_smoke", init is not None and init.get("id") == 1
                  and shut is not None and shut.get("id") == 2 and code == 0,
                  f"init={init} shut={shut} code={code}")
        except Exception as e:
            check("lsp_smoke", False, repr(e))

    log(f"== driver_e2e: {'ALL PASS' if FAILURES == 0 else f'{FAILURES} FAILURES'} ==")
    LOG.write_text("\n".join(lines) + "\n")
    return 1 if FAILURES else 0

if __name__ == "__main__":
    raise SystemExit(main())
