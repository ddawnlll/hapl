#!/usr/bin/env python3
"""Codegen end-to-end differential: Goose shim emit-c -> cc -> run.

Ports compiler/tests/codegen.rs expectations through the Goose compiler,
including stdlib-importing generic conformance code now that the G5
multi-module loader is available.

Run from repo root: python3 research/goose-rewrite/diff_codegen.py
Log: research/goose-rewrite/diff-codegen.log
"""
import os, pathlib, shutil, subprocess, sys, tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
LOG = ROOT / "research/goose-rewrite/diff-codegen.log"
lines = []
def log(s=""):
    print(s)
    lines.append(s)

def run(cmd, cwd=None, env=None, timeout=180):
    e = dict(os.environ)
    if env: e.update(env)
    return subprocess.run(cmd, capture_output=True, text=True, cwd=cwd, env=e, timeout=timeout)

HELLO = 'from "std/io" use println\npub abstraction main of lambda() -> Int32 {\n    println("Hello, HAPL!")\n    0\n}\n'

CASES = [
    ("hello_world", HELLO, "Hello, HAPL!\n", 0, ""),
    ("arithmetic", 'from "std/io" use println\npub abstraction main of lambda() -> Int32 {\n    bind x: Int64 = 40 + 2\n    println(x)\n    bind y: Int64 = 6 * 7\n    println(y - x)\n    0\n}\n', "42\n0\n", 0, ""),
    ("overflow_traps", 'from "std/io" use println\npub abstraction main of lambda() -> Int32 {\n    bind x: Int64 = 9223372036854775807 + 1\n    println(x)\n    0\n}\n', "", None, "overflow"),
    ("semantic_ops", 'from "std/io" use println\npub abstraction Seconds of Int64 opaque\n    operators {\n        + : (Seconds, Seconds) -> Seconds,\n    }\npub abstraction MoneyUSD of Int64 opaque\n    operators {\n        * : (MoneyUSD, TaxRate) -> MoneyUSD = lambda(price: MoneyUSD, rate: TaxRate) -> MoneyUSD: MoneyUSD.make(price.raw + price.raw * rate.raw / 10000)\n    }\npub abstraction TaxRate of Int64 opaque\npub abstraction main of lambda() -> Int32 {\n    bind a: Seconds = Seconds.make(40)\n    bind b: Seconds = Seconds.make(2)\n    println((a + b).raw)\n    bind price: MoneyUSD = MoneyUSD.make(10000)\n    bind rate: TaxRate = TaxRate.make(1000)\n    println((price * rate).raw)\n    0\n}\n', "42\n11000\n", 0, ""),
    ("enum_try", 'from "std/io" use println\npub abstraction FundsError of struct { available: Int64, }\npub abstraction withdraw of lambda(balance: Int64, amount: Int64) -> Result[Int64, FundsError] {\n    if amount > balance {\n        Err(FundsError which { available: balance })\n    } else {\n        Ok(balance - amount)\n    }\n}\npub abstraction process of lambda() -> Result[Int64, FundsError] {\n    bind after: Int64 = withdraw(10000, 3000)?\n    Ok(after)\n}\npub abstraction main of lambda() -> Int32 {\n    match process() {\n        Ok(v) => println(v),\n        Err(_) => println(0 - 1),\n    }\n    0\n}\n', "7000\n", 0, ""),
    ("loops_for", 'from "std/io" use println\npub abstraction main of lambda() -> Int32 {\n    bind mut sum: Int64 = 0\n    bind mut i: Int64 = 1\n    while i <= 100 {\n        sum += i\n        i += 1\n    }\n    println(sum)\n    bind mut total: Int64 = 0\n    for x in [10, 20, 12] {\n        total += x\n    }\n    println(total)\n    0\n}\n', "5050\n42\n", 0, ""),
    ("contracts_runtime", 'from "std/io" use println\npub abstraction divide of lambda(a: Int64, b: Int64) -> Int64\n    requires b != 0\n    ensures result == a / b\n{\n    a / b\n}\npub abstraction main of lambda() -> Int32 {\n    println(divide(84, 2))\n    0\n}\n', "42\n", 0, ""),
    ("generic_identity", 'from "std/io" use println\npub abstraction UserId of UInt64 opaque\npub abstraction identity[T] of lambda(x: T) -> T { x }\npub abstraction main of lambda() -> Int32 {\n    bind u: UserId = UserId.make(42)\n    println(identity(u).raw)\n    0\n}\n', "42\n", 0, ""),
    ("interpolation", 'from "std/io" use println\npub abstraction main of lambda() -> Int32 {\n    bind who: String = "HAPL"\n    println("n={40 + 2} {who}!")\n    0\n}\n', "n=42 HAPL!\n", 0, ""),
    ("recursive_enum", 'from "std/io" use println\npub abstraction IntList of enum {\n    Nil,\n    Cons(Int64, IntList),\n}\npub abstraction sum_list of lambda(xs: IntList) -> Int64 {\n    match xs {\n        IntList.Nil => 0,\n        IntList.Cons(h, t) => h + sum_list(t),\n    }\n}\npub abstraction main of lambda() -> Int32 {\n    println(sum_list(IntList.Cons(20, IntList.Cons(22, IntList.Nil))))\n    0\n}\n', "42\n", 0, ""),
    ("struct_with", 'from "std/io" use println\npub abstraction Account of struct { balance: Int64, }\npub abstraction main of lambda() -> Int32 {\n    bind acct: Account = Account which { balance: 100 }\n    bind acct2: Account = acct with { balance: 42 }\n    println(acct2.balance)\n    println(acct.balance)\n    0\n}\n', "42\n100\n", 0, ""),
    ("conformance_min_of_builtin_and_custom", 'from "std/io" use println\nfrom "std/core" use OrderedInt, Comparable, EmptyError\npub abstraction min_of[T: Comparable[T]] of lambda(xs: [T]) -> Result[T, EmptyError]\n    requires xs.length > 0\n{\n    bind mut best: T = xs[0]\n    bind mut i: UIntSize = 1\n    while i < xs.length {\n        if xs[i].compare(best) == Ordering.Less {\n            best = xs[i]\n        }\n        i += 1\n    }\n    Ok(best)\n}\npub abstraction main of lambda() -> Int32 {\n    match min_of([40, 2, 99]) {\n        Ok(v) => println(v),\n        Err(_) => println(0 - 1),\n    }\n    bind wrapped: [OrderedInt] = [OrderedInt which { value: 40 }, OrderedInt which { value: 2 }, OrderedInt which { value: 99 }]\n    match min_of(wrapped) {\n        Ok(v) => println(v.value),\n        Err(_) => println(0 - 2),\n    }\n    0\n}\n', "2\n2\n", 0, ""),
]

DROP_GLUE = 'from "std/io" use println\npub abstraction Box of struct { label: String, values: Vec[String], }\npub abstraction make_box of lambda(tag: String, n: Int64) -> Box {\n    bind mut b: Box = Box which { label: tag + "-x", values: vec_new() }\n    bind mut i: Int64 = 0\n    while i < n {\n        b.values.push(tag + i.to_string())\n        i += 1\n    }\n    b\n}\npub abstraction main of lambda() -> Int32 {\n    bind mut i: Int64 = 0\n    while i < 500 {\n        bind s: String = "iter-" + i.to_string()\n        bind mut v: Vec[String] = vec_new()\n        v.push(s)\n        v.push("second")\n        bind boxed: Box = make_box(s, 2)\n        if i == 499 {\n            println(boxed.values.length)\n            println(v.length)\n        }\n        i += 1\n    }\n    bind early: String = "early-local"\n    println(early)\n    0\n}\n'

def build_shim(tmp):
    env_bin = os.environ.get("HAPL_GOOSE_BIN")
    if env_bin:
        return pathlib.Path(env_bin)
    exe = tmp / "haplc-goose"
    r = subprocess.run(["goose", "build", "compiler/src/main.goose", "-o", str(exe)],
                       cwd=ROOT, capture_output=True, text=True, timeout=600)
    if r.returncode != 0:
        print(r.stdout[-2000:], r.stderr[-2000:], file=sys.stderr)
        raise SystemExit("goose build failed")
    return exe

CC = shutil.which("cc") or shutil.which("gcc") or shutil.which("clang")
EXTRA_LIBS = ["-lws2_32"] if sys.platform.startswith("win") else []

def sanitize_available():
    # Probe like the Rust suite's sanitize_available(): compile+link a
    # trivial ASan/UBSan program; harness cases SKIP (not FAIL) without it.
    if not CC:
        return False
    with tempfile.TemporaryDirectory() as td:
        src = pathlib.Path(td) / "probe.c"
        src.write_text("int main(void) { return 0; }\n")
        r = run([CC, "-fsanitize=address,undefined", "-fno-sanitize-recover=all",
                 "-o", str(pathlib.Path(td) / "probe"), str(src)])
        return r.returncode == 0

def emit_and_compile(shim, src, work, extra_cc=(), freestanding=False):
    work.mkdir(parents=True, exist_ok=True)
    srcf = work / "prog.hapl"
    srcf.write_text(src)
    outdir = work / "out"
    r = run([str(shim), "emit-c", str(srcf), "--out", str(outdir)], cwd=ROOT)
    if r.returncode != 0:
        return None, f"emit-c exit={r.returncode} stdout={r.stdout[:400]!r} stderr={r.stderr[:800]!r}"
    cs = sorted(outdir.glob("*.c"))
    exe = work / "prog"
    if freestanding:
        for c in cs:
            cc = run([CC, "-std=c17", "-O2", "-Wall", "-Wextra", "-Werror", "-Wpedantic",
                      "-DHAPL_FREESTANDING", "-c", str(c), "-o", str(work / (c.stem + ".o"))])
            if cc.returncode != 0:
                return None, f"cc -c {c.name} failed:\n{cc.stderr[:1200]}"
        return exe, ""  # compile-only success marker
    cc = run([CC, "-std=c17", "-O2", "-Wall", "-Wextra", "-Werror", "-Wpedantic",
              *extra_cc, "-o", str(exe), *[str(c) for c in cs], *EXTRA_LIBS])
    if cc.returncode != 0:
        return None, f"cc failed:\n{cc.stderr[:2000]}"
    return exe, ""

def main() -> int:
    failures = 0
    cc_ok = CC is not None and run([CC, "--version"]).returncode == 0
    log(f"cc available: {cc_ok} ({CC})")
    if not cc_ok:
        log("SKIP all (no cc)")
        LOG.write_text("\n".join(lines) + "\n")
        return 0
    with tempfile.TemporaryDirectory() as td_s:
        td = pathlib.Path(td_s)
        shim = build_shim(td)
        for name, src, expected_out, expected_exit, err_contains in CASES:
            work = td / name
            exe, err = emit_and_compile(shim, src, work)
            if exe is None:
                log(f"[FAIL] {name}: {err}")
                failures += 1
                continue
            r = run([str(exe)])
            if expected_exit is None:
                ok = r.returncode != 0 and err_contains in r.stderr
                log(f"[{'PASS' if ok else 'FAIL'}] {name}: exit={r.returncode} stderr_has={err_contains!r} out={r.stdout[:80]!r} err={r.stderr[:160]!r}")
                if not ok: failures += 1
            else:
                ok = r.returncode == expected_exit and r.stdout == expected_out
                log(f"[{'PASS' if ok else 'FAIL'}] {name}: exit={r.returncode} stdout={r.stdout[:120]!r} expected={expected_out[:120]!r} stderr={r.stderr[:200]!r}")
                if not ok: failures += 1
        have_sanitize = sanitize_available()
        log(f"sanitize available: {have_sanitize}")
        # sanitizers_clean (hello with ASan/UBSan)
        if not have_sanitize:
            log("[SKIP] sanitizers_clean (no ASan/UBSan on this host)")
        else:
            exe, err = emit_and_compile(shim, HELLO, td / "sanitizers",
                                         extra_cc=["-fsanitize=address,undefined", "-fno-sanitize-recover=all"])
            if exe is None:
                log(f"[FAIL] sanitizers_clean: {err}")
                failures += 1
            else:
                r = run([str(exe)])
                ok = r.returncode == 0 and r.stdout == "Hello, HAPL!\n"
                log(f"[{'PASS' if ok else 'FAIL'}] sanitizers_clean: exit={r.returncode} out={r.stdout[:80]!r} err={r.stderr[:200]!r}")
                if not ok: failures += 1
        # freestanding_runtime_compiles (compile_only)
        exe, err = emit_and_compile(shim, HELLO, td / "freestanding", freestanding=True)
        ok = exe is not None
        log(f"[{'PASS' if ok else 'FAIL'}] freestanding_runtime_compiles: {err[:300]}")
        if not ok: failures += 1
        # drop_glue under sanitizers (leak-safe by design: leaks off)
        if not have_sanitize:
            # still compile+run without sanitizers so the \n bug stays covered
            exe, err = emit_and_compile(shim, DROP_GLUE, td / "drop_glue_plain")
            if exe is None:
                log(f"[FAIL] drop_glue (plain): {err}")
                failures += 1
            else:
                r = run([str(exe)])
                ok = r.returncode == 0 and r.stdout == "2\n2\nearly-local\n" and r.stderr == ""
                log(f"[{'PASS' if ok else 'FAIL'}] drop_glue (plain): exit={r.returncode} out={r.stdout[:120]!r} err={r.stderr[:300]!r}")
                if not ok: failures += 1
            log("[SKIP] drop_glue sanitizers (no ASan/UBSan on this host)")
        else:
            exe, err = emit_and_compile(shim, DROP_GLUE, td / "drop_glue",
                                         extra_cc=["-fsanitize=address,undefined", "-fno-sanitize-recover=all"])
            if exe is None:
                log(f"[FAIL] drop_glue: {err}")
                failures += 1
            else:
                r = run([str(exe)], env={"ASAN_OPTIONS": "detect_leaks=0"})
                ok = r.returncode == 0 and r.stdout == "2\n2\nearly-local\n" and r.stderr == ""
                log(f"[{'PASS' if ok else 'FAIL'}] drop_glue: exit={r.returncode} out={r.stdout[:120]!r} err={r.stderr[:300]!r}")
                if not ok: failures += 1
        # determinism: emit hello twice, compare trees; checked helper present
        outs = []
        for tag in ("det1", "det2"):
            work = td / tag
            work.mkdir(parents=True, exist_ok=True)
            (work / "prog.hapl").write_text(HELLO)
            r = run([str(shim), "emit-c", str(work / "prog.hapl"), "--out", str(work / "out")], cwd=ROOT)
            tree = {p.name: p.read_bytes() for p in sorted((work / "out").glob("*"))}
            outs.append(tree)
        det_ok = outs[0] == outs[1] and any("#include \"prog_prog.h\"" in v.decode(errors="ignore") for v in outs[0].values())
        log(f"[{'PASS' if det_ok else 'FAIL'}] emission_deterministic")
        if not det_ok: failures += 1
        arith_src = "pub abstraction f of lambda(a: Int64, b: Int64) -> Int64 { a + b }\n"
        work = td / "checked"
        # compile-only (cc -c): the program has no main, like the Rust test
        work.mkdir(parents=True, exist_ok=True)
        (work / "prog.hapl").write_text(arith_src)
        r_emit = run([str(shim), "emit-c", str(work / "prog.hapl"), "--out", str(work / "out")], cwd=ROOT)
        has_helper = False
        err = ""
        if r_emit.returncode != 0:
            err = f"emit-c exit={r_emit.returncode} {r_emit.stderr[:200]}"
        else:
            has_helper = any("hapl_add_i64" in p.read_text(errors="ignore") for p in (work / "out").glob("*.c"))
            for c in sorted((work / "out").glob("*.c")):
                cc_r = run([CC, "-std=c17", "-O2", "-Wall", "-Wextra", "-Werror", "-Wpedantic",
                            "-c", str(c), "-o", str(work / (c.stem + ".o"))])
                if cc_r.returncode != 0:
                    err = f"cc -c {c.name} failed: {cc_r.stderr[:300]}"
                    has_helper = False
                    break
        log(f"[{'PASS' if has_helper else 'FAIL'}] checked_helper_present: {err[:200]}")
        if not has_helper: failures += 1
    log(f"== diff_codegen: {'ALL PASS' if failures == 0 else f'{failures} FAILURES'} ==")
    LOG.write_text("\n".join(lines) + "\n")
    return 1 if failures else 0

if __name__ == "__main__":
    raise SystemExit(main())
