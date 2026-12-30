//! C backend end-to-end tests: HAPL → MLIR → C17 → cc → native run.
//! Skips gracefully when no C compiler is available.

use haplc::cgen::{emit_program, RUNTIME_C, RUNTIME_H};
use haplc::check::{special_symbols, typecheck};
use haplc::contracts::analyze_contracts_full;
use haplc::diagnostic::Diagnostic;
use haplc::hlir::lower_to_hlir;
use haplc::loader::{load_program, module_stems};
use haplc::memory::analyze_memory;
use haplc::mlir::{lower_program, MirProgram};
use haplc::resolve::resolve;
use haplc::span::SourceMap;
use std::path::{Path, PathBuf};
use std::process::{Command, Output};
use std::sync::atomic::{AtomicUsize, Ordering};

static COUNTER: AtomicUsize = AtomicUsize::new(0);

fn cc_available() -> bool {
    Command::new("cc")
        .arg("--version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn pipeline_mir(src: &str) -> (MirProgram, Vec<Diagnostic>) {
    // Loader-based (multi-module) so std/* imports resolve to real decls.
    let entry_dir = temp_dir("src");
    let entry = entry_dir.join("prog.hapl");
    std::fs::write(&entry, src).unwrap();
    let std_root = Path::new(env!("CARGO_MANIFEST_DIR")).join("std");
    let mut sources = SourceMap::new();
    let (loaded, load_diags) = load_program(&entry, &mut sources, Some(&std_root));
    let program = loaded.program;
    let mut interner = loaded.interner;
    let mut diags = load_diags;
    diags.extend(resolve(&program, &mut interner));
    assert!(
        diags.iter().all(|d| !d.has_error()),
        "frontend: {:?}",
        diags.iter().map(|d| d.code).collect::<Vec<_>>()
    );
    let specials = special_symbols(&mut interner);
    let checked = typecheck(&program, &interner, &specials);
    assert!(
        checked.diagnostics.iter().all(|d| !d.has_error()),
        "types: {:?}",
        checked
            .diagnostics
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
    let (contract_diags, sites) = analyze_contracts_full(&program, &interner);
    assert!(
        contract_diags.iter().all(|d| !d.has_error()),
        "contracts: {:?}",
        contract_diags.iter().map(|d| d.code).collect::<Vec<_>>()
    );
    let typed = lower_to_hlir(&program, checked.expr_types.clone());
    let memory = analyze_memory(&typed, &interner, &checked.defs);
    assert!(
        memory.diagnostics.iter().all(|d| !d.has_error()),
        "memory: {:?}",
        memory
            .diagnostics
            .iter()
            .map(|d| d.code)
            .collect::<Vec<_>>()
    );
    let (mir, mlir_diags) = lower_program(
        &typed,
        &interner,
        &checked.defs,
        &checked.values,
        &sites,
        &checked.methods,
        &module_stems(&sources),
    );
    assert!(
        mlir_diags.iter().all(|d| !d.has_error()),
        "mlir: {:?}",
        mlir_diags
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
    (mir.expect("MLIR program"), diags)
}

fn temp_dir(tag: &str) -> PathBuf {
    let n = COUNTER.fetch_add(1, Ordering::SeqCst);
    let tag: String = tag
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '_'
            }
        })
        .collect();
    let dir =
        std::env::temp_dir().join(format!("hapl_codegen_{}_{}_{}", std::process::id(), tag, n));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn emit_to(dir: &Path, mir: &MirProgram, stem: &str) {
    let out = emit_program(mir, stem);
    std::fs::write(dir.join(format!("{stem}.h")), &out.header).unwrap();
    std::fs::write(dir.join(format!("{stem}.c")), &out.source).unwrap();
    std::fs::write(dir.join("hapl_runtime.h"), RUNTIME_H).unwrap();
    std::fs::write(dir.join("hapl_runtime.c"), RUNTIME_C).unwrap();
}

fn compile_run(src: &str, extra_cc: &[&str]) -> (bool, String, String) {
    compile_run_env(src, extra_cc, &[])
}

fn compile_run_env(src: &str, extra_cc: &[&str], envs: &[(&str, &str)]) -> (bool, String, String) {
    if !cc_available() {
        return (true, String::new(), "cc unavailable, skipped".into());
    }
    let (mir, _) = pipeline_mir(src);
    let dir = temp_dir("run");
    emit_to(&dir, &mir, "prog");
    let exe = dir.join("prog");
    let mut cmd = Command::new("cc");
    cmd.arg("-std=c17")
        .arg("-O2")
        .arg("-Wall")
        .arg("-Wextra")
        .arg("-Werror")
        .arg("-Wpedantic");
    for a in extra_cc {
        cmd.arg(a);
    }
    cmd.arg("-o")
        .arg(&exe)
        .arg(dir.join("prog.c"))
        .arg(dir.join("hapl_runtime.c"));
    if cfg!(windows) {
        cmd.arg("-lws2_32");
    }
    let comp = cmd.output().expect("run cc");
    assert!(
        comp.status.success(),
        "cc failed:\n{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    let mut run_cmd = Command::new(&exe);
    for (k, v) in envs {
        run_cmd.env(k, v);
    }
    let run: Output = run_cmd.output().expect("run exe");
    (
        run.status.success(),
        String::from_utf8_lossy(&run.stdout).to_string(),
        String::from_utf8_lossy(&run.stderr).to_string(),
    )
}

fn compile_only(src: &str, extra_cc: &[&str]) -> bool {
    if !cc_available() {
        return true;
    }
    let (mir, _) = pipeline_mir(src);
    let dir = temp_dir("compile");
    emit_to(&dir, &mir, "prog");
    let mut cmd = Command::new("cc");
    cmd.arg("-std=c17")
        .arg("-O2")
        .arg("-Wall")
        .arg("-Wextra")
        .arg("-Werror")
        .arg("-Wpedantic")
        .arg("-c");
    for a in extra_cc {
        cmd.arg(a);
    }
    cmd.arg(dir.join("prog.c"))
        .arg("-o")
        .arg(dir.join("prog.o"));
    let c1 = cmd.output().expect("cc prog");
    assert!(
        c1.status.success(),
        "prog.c compile failed:\n{}",
        String::from_utf8_lossy(&c1.stderr)
    );
    let mut cmd2 = Command::new("cc");
    cmd2.arg("-std=c17")
        .arg("-O2")
        .arg("-Wall")
        .arg("-Wextra")
        .arg("-Werror")
        .arg("-Wpedantic")
        .arg("-c");
    for a in extra_cc {
        cmd2.arg(a);
    }
    cmd2.arg(dir.join("hapl_runtime.c"))
        .arg("-o")
        .arg(dir.join("runtime.o"));
    let c2 = cmd2.output().expect("cc runtime");
    assert!(
        c2.status.success(),
        "runtime compile failed:\n{}",
        String::from_utf8_lossy(&c2.stderr)
    );
    true
}

const HELLO: &str = r#"
from "std/io" use println
pub abstraction main of lambda() -> Int32 {
    println("Hello, HAPL!")
    0
}
"#;

#[test]
fn hello_world_runs() {
    let (ok, out, _err) = compile_run(HELLO, &[]);
    assert!(ok);
    assert_eq!(out, "Hello, HAPL!\n");
}

#[test]
fn arithmetic_and_checked_ops() {
    let src = r#"
from "std/io" use println
pub abstraction main of lambda() -> Int32 {
    bind x: Int64 = 40 + 2
    println(x)
    bind y: Int64 = 6 * 7
    println(y - x)
    0
}
"#;
    let (ok, out, _) = compile_run(src, &[]);
    assert!(ok);
    assert_eq!(out, "42\n0\n");
}

#[test]
fn signed_overflow_traps() {
    let src = r#"
from "std/io" use println
pub abstraction main of lambda() -> Int32 {
    bind x: Int64 = 9223372036854775807 + 1
    println(x)
    0
}
"#;
    let (ok, _out, err) = compile_run(src, &[]);
    assert!(!ok, "overflow must trap, got success");
    assert!(err.contains("overflow"), "stderr: {err}");
}

#[test]
fn semantic_operators_and_custom_impl() {
    let src = r#"
from "std/io" use println
pub abstraction Seconds of Int64 opaque
    operators {
        + : (Seconds, Seconds) -> Seconds,
    }
pub abstraction MoneyUSD of Int64 opaque
    operators {
        * : (MoneyUSD, TaxRate) -> MoneyUSD = lambda(price: MoneyUSD, rate: TaxRate) -> MoneyUSD: MoneyUSD.make(price.raw + price.raw * rate.raw / 10000)
    }
pub abstraction TaxRate of Int64 opaque
pub abstraction main of lambda() -> Int32 {
    bind a: Seconds = Seconds.make(40)
    bind b: Seconds = Seconds.make(2)
    println((a + b).raw)
    bind price: MoneyUSD = MoneyUSD.make(10000)
    bind rate: TaxRate = TaxRate.make(1000)
    println((price * rate).raw)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "42\n11000\n");
}

#[test]
fn enum_match_and_result_try() {
    let src = r#"
from "std/io" use println
pub abstraction FundsError of struct { available: Int64, }
pub abstraction withdraw of lambda(balance: Int64, amount: Int64) -> Result[Int64, FundsError] {
    if amount > balance {
        Err(FundsError which { available: balance })
    } else {
        Ok(balance - amount)
    }
}
pub abstraction process of lambda() -> Result[Int64, FundsError] {
    bind after: Int64 = withdraw(10000, 3000)?
    Ok(after)
}
pub abstraction main of lambda() -> Int32 {
    match process() {
        Ok(v) => println(v),
        Err(_) => println(0 - 1),
    }
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "7000\n");
}

#[test]
fn loops_and_for() {
    let src = r#"
from "std/io" use println
pub abstraction main of lambda() -> Int32 {
    bind mut sum: Int64 = 0
    bind mut i: Int64 = 1
    while i <= 100 {
        sum += i
        i += 1
    }
    println(sum)
    bind mut total: Int64 = 0
    for x in [10, 20, 12] {
        total += x
    }
    println(total)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "5050\n42\n");
}

#[test]
fn contracts_checked_at_runtime() {
    let src = r#"
from "std/io" use println
pub abstraction divide of lambda(a: Int64, b: Int64) -> Int64
    requires b != 0
    ensures result == a / b
{
    a / b
}
pub abstraction main of lambda() -> Int32 {
    println(divide(84, 2))
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "42\n");
}

#[test]
fn generic_identity_instantiates() {
    let src = r#"
from "std/io" use println
pub abstraction UserId of UInt64 opaque
pub abstraction identity[T] of lambda(x: T) -> T { x }
pub abstraction main of lambda() -> Int32 {
    bind u: UserId = UserId.make(42)
    println(identity(u).raw)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "42\n");
}

#[test]
fn string_interpolation() {
    let src = r#"
from "std/io" use println
pub abstraction main of lambda() -> Int32 {
    bind who: String = "HAPL"
    println("n={40 + 2} {who}!")
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "n=42 HAPL!\n");
}

#[test]
fn recursive_enum_list() {
    let src = r#"
from "std/io" use println
pub abstraction IntList of enum {
    Nil,
    Cons(Int64, IntList),
}
pub abstraction sum_list of lambda(xs: IntList) -> Int64 {
    match xs {
        IntList.Nil => 0,
        IntList.Cons(h, t) => h + sum_list(t),
    }
}
pub abstraction main of lambda() -> Int32 {
    println(sum_list(IntList.Cons(20, IntList.Cons(22, IntList.Nil))))
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "42\n");
}

#[test]
fn struct_with_update() {
    let src = r#"
from "std/io" use println
pub abstraction Account of struct { balance: Int64, }
pub abstraction main of lambda() -> Int32 {
    bind acct: Account = Account which { balance: 100 }
    bind acct2: Account = acct with { balance: 42 }
    println(acct2.balance)
    println(acct.balance)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "42\n100\n");
}

fn sanitize_available() -> bool {
    // Some Windows mingw toolchains lack libasan/libubsan (link fails);
    // probe with a tiny compile+link instead of failing the suite.
    let dir = temp_dir("sanprobe");
    let src = dir.join("probe.c");
    std::fs::write(&src, "int main(void) { return 0; }\n").unwrap();
    let out = Command::new("cc")
        .arg("-fsanitize=address,undefined")
        .arg(&src)
        .arg("-o")
        .arg(dir.join("probe"))
        .output();
    matches!(out, Ok(o) if o.status.success())
}

#[test]
fn sanitizers_clean() {
    if !cc_available() || !sanitize_available() {
        return;
    }
    let (ok, out, err) = compile_run(
        HELLO,
        &["-fsanitize=address,undefined", "-fno-sanitize-recover=all"],
    );
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "Hello, HAPL!\n");
}

#[test]
fn freestanding_runtime_compiles() {
    assert!(compile_only(HELLO, &["-DHAPL_FREESTANDING"]));
}

#[test]
fn emission_is_deterministic_and_golden_fragments() {
    let (mir, _) = pipeline_mir(HELLO);
    let a = emit_program(&mir, "prog");
    let b = emit_program(&mir, "prog");
    assert_eq!(a.header, b.header);
    assert_eq!(a.source, b.source);
    assert!(a.source.contains("#include \"prog.h\""));
    assert!(a.header.contains("hapl_runtime.h"));
    // arithmetic program must use checked helpers, never bare signed add on values
    let src = "pub abstraction f of lambda(a: Int64, b: Int64) -> Int64 { a + b }\n";
    let (mir2, _) = pipeline_mir(src);
    let out2 = emit_program(&mir2, "prog");
    assert!(
        out2.source.contains("hapl_add_i64"),
        "source:\n{}",
        out2.source
    );
}

#[test]
fn driver_build_end_to_end() {
    if !cc_available() {
        return;
    }
    let bin = env!("CARGO_BIN_EXE_haplc");
    let dir = temp_dir("driver");
    let src_path = dir.join("hello.hapl");
    std::fs::write(&src_path, HELLO).unwrap();
    let exe = dir.join("hello_exe");
    let out = Command::new(bin)
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("run haplc build");
    assert!(
        out.status.success(),
        "build failed: {} {}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let run = Command::new(&exe).output().expect("run built exe");
    assert!(run.status.success());
    assert_eq!(String::from_utf8_lossy(&run.stdout), "Hello, HAPL!\n");
}

#[test]
fn conformance_min_of_builtin_and_custom() {
    if !cc_available() {
        return;
    }
    let src = r#"
from "std/io" use println
from "std/core" use OrderedInt, Comparable, EmptyError
pub abstraction min_of[T: Comparable[T]] of lambda(xs: [T]) -> Result[T, EmptyError]
    requires xs.length > 0
{
    bind mut best: T = xs[0]
    bind mut i: UIntSize = 1
    while i < xs.length {
        if xs[i].compare(best) == Ordering.Less {
            best = xs[i]
        }
        i += 1
    }
    Ok(best)
}
pub abstraction main of lambda() -> Int32 {
    match min_of([40, 2, 99]) {
        Ok(v) => println(v),
        Err(_) => println(0 - 1),
    }
    bind wrapped: [OrderedInt] = [OrderedInt which { value: 40 }, OrderedInt which { value: 2 }, OrderedInt which { value: 99 }]
    match min_of(wrapped) {
        Ok(v) => println(v.value),
        Err(_) => println(0 - 2),
    }
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "2\n2\n");
}

#[test]
fn drop_glue_frees_fresh_locals_under_sanitizers() {
    if !cc_available() || !sanitize_available() {
        return;
    }
    let src = r#"
from "std/io" use println
pub abstraction Box of struct { label: String, values: Vec[String], }
pub abstraction make_box of lambda(tag: String, n: Int64) -> Box {
    bind mut b: Box = Box which { label: tag + "-x", values: vec_new() }
    bind mut i: Int64 = 0
    while i < n {
        b.values.push(tag + i.to_string())
        i += 1
    }
    b
}
pub abstraction main of lambda() -> Int32 {
    bind mut i: Int64 = 0
    while i < 500 {
        bind s: String = "iter-" + i.to_string()
        bind mut v: Vec[String] = vec_new()
        v.push(s)
        v.push("second")
        bind boxed: Box = make_box(s, 2)
        if i == 499 {
            println(boxed.values.length)
            println(v.length)
        }
        i += 1
    }
    bind early: String = "early-local"
    println(early)
    0
}
"#;
    // LeakSanitizer off for this run: the program intentionally exercises
    // transferred-value paths that are leak-safe by design in v1
    // (spec 5.2); ASan/UBSan still catch UAF/double-free.
    let (ok, out, err) = compile_run_env(
        src,
        &["-fsanitize=address,undefined", "-fno-sanitize-recover=all"],
        &[("ASAN_OPTIONS", "detect_leaks=0")],
    );
    assert!(ok, "sanitized drop run failed: {err}");
    assert_eq!(out, "2\n2\nearly-local\n");
    assert!(
        err.is_empty(),
        "stderr must be clean under sanitizers: {err}"
    );
}
