//! Standard-library end-to-end tests: HAPL programs importing std/*
//! modules, compiled through the multi-module loader to native code.

use haplc::cgen::{emit_program, RUNTIME_C, RUNTIME_H};
use haplc::check::{special_symbols, typecheck};
use haplc::contracts::analyze_contracts_full;
use haplc::diagnostic::Diagnostic;
use haplc::hlir::lower_to_hlir;
use haplc::loader::{find_std_root, load_program};
use haplc::memory::analyze_memory;
use haplc::mlir::{lower_program, MirProgram};
use haplc::resolve::resolve;
use haplc::span::SourceMap;
use std::path::{Path, PathBuf};
use std::process::Command;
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
    let dir = std::env::temp_dir().join(format!("hapl_std_{}_{}_{}", std::process::id(), tag, n));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn std_root() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("std")
}

fn pipeline_mir(entry: &Path) -> (MirProgram, Vec<Diagnostic>) {
    let mut sources = SourceMap::new();
    let (loaded, load_diags) = load_program(entry, &mut sources, Some(&std_root()));
    let program = loaded.program;
    let mut interner = loaded.interner;
    assert!(
        load_diags.iter().all(|d| !d.has_error()),
        "load: {:?}",
        load_diags
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
    let mut diags = load_diags;
    diags.extend(resolve(&program, &mut interner));
    assert!(
        diags.iter().all(|d| !d.has_error()),
        "resolve: {:?}",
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
        &haplc::loader::module_stems(&sources),
    );
    assert!(
        mlir_diags.iter().all(|d| !d.has_error()),
        "mlir: {:?}",
        mlir_diags
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
    (mir.expect("MLIR"), diags)
}

fn compile_run(src: &str, args: &[&str], envs: &[(&str, &str)]) -> (bool, String, String) {
    if !cc_available() {
        return (true, String::new(), "cc unavailable".into());
    }
    let dir = temp_dir("run");
    let src_path = dir.join("prog.hapl");
    std::fs::write(&src_path, src).unwrap();
    let (mir, _) = pipeline_mir(&src_path);
    let out = emit_program(&mir, "prog");
    std::fs::write(dir.join("prog.h"), &out.header).unwrap();
    std::fs::write(dir.join("prog.c"), &out.source).unwrap();
    std::fs::write(dir.join("hapl_runtime.h"), RUNTIME_H).unwrap();
    std::fs::write(dir.join("hapl_runtime.c"), RUNTIME_C).unwrap();
    let exe = dir.join("prog");
    let mut comp_cmd = Command::new("cc");
    if cfg!(windows) {
        comp_cmd.arg("-lws2_32");
    }
    let comp = comp_cmd
        .arg("-std=c17")
        .arg("-O2")
        .arg("-Wall")
        .arg("-Wextra")
        .arg("-Werror")
        .arg("-Wpedantic")
        .arg("-o")
        .arg(&exe)
        .arg(dir.join("prog.c"))
        .arg(dir.join("hapl_runtime.c"))
        .args(if cfg!(windows) {
            &["-lws2_32"][..]
        } else {
            &[][..]
        })
        .output()
        .expect("cc");
    assert!(
        comp.status.success(),
        "cc failed:\n{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    let mut cmd = Command::new(&exe);
    cmd.args(args);
    for (k, v) in envs {
        cmd.env(k, v);
    }
    let run = cmd.output().expect("run");
    (
        run.status.success(),
        String::from_utf8_lossy(&run.stdout).to_string(),
        String::from_utf8_lossy(&run.stderr).to_string(),
    )
}

#[test]
fn stdlib_text_math_collections_result() {
    let src = r#"
from "std/io" use println, trim, starts_with, contains_str, count_words_in_text
from "std/math" use gcd_i64, pow_i64, clamp_i64
from "std/collections" use slice_sum_i64
from "std/result" use unwrap_or, map_result
pub abstraction main of lambda() -> Int32 {
    println(trim("  hello world  "))
    println(starts_with("hello", "he"))
    println(contains_str("hello world", "wor"))
    println(count_words_in_text("a b  c"))
    println(gcd_i64(48, 36))
    println(pow_i64(2, 10))
    println(clamp_i64(42, 0, 10))
    println(slice_sum_i64([1, 2, 3, 36]))
    bind r: Result[Int64, String] = Ok(40)
    println(unwrap_or(map_result(r, lambda(x: Int64) -> Int64: x + 2), 0 - 1))
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "hello world\ntrue\ntrue\n3\n12\n1024\n10\n42\n42\n");
}

#[test]
fn fs_roundtrip_and_missing_file() {
    let src = r#"
from "std/io" use println
from "std/fs" use read_file, write_file, exists
from "std/core" use IoError
pub abstraction main of lambda() -> Int32 {
    bind path: String = "placeholder"
    match write_file(path, "hello\n42") {
        Ok(_) => println(exists(path)),
        Err(_) => println("write-failed"),
    }
    match read_file(path) {
        Ok(content) => println(content),
        Err(_) => println("read-failed"),
    }
    match read_file(path + ".missing") {
        Ok(_) => println("unexpected-ok"),
        Err(IoError.NotFound(_)) => println("notfound"),
        Err(_) => println("other-error"),
    }
    0
}
"#;
    let dir = temp_dir("fs");
    let target = dir.join("data.txt");
    let escaped = target
        .display()
        .to_string()
        .replace('\\', "\\\\")
        .replace('"', "\\\"");
    let src2 = src.replace("\"placeholder\"", &format!("\"{escaped}\""));
    let (ok, out, err) = compile_run(&src2, &[], &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "true\nhello\n42\nnotfound\n");
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "hello\n42");
}

#[test]
fn env_args_and_get_env() {
    let src = r#"
from "std/io" use println
from "std/env" use args, get_env_or
pub abstraction main of lambda() -> Int32 {
    bind argv: Vec[String] = args()
    println(argv.length)
    println(argv[1])
    println(get_env_or("HAPL_STD_TEST", "fallback"))
    println(get_env_or("HAPL_STD_MISSING_XYZ", "fallback"))
    0
}
"#;
    let (ok, out, err) = compile_run(src, &["hello-arg"], &[("HAPL_STD_TEST", "from-env")]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "2\nhello-arg\nfrom-env\nfallback\n");
}

#[test]
fn time_monotonic_basics() {
    let src = r#"
from "std/io" use println
from "std/time" use now_ns, elapsed_ms
pub abstraction main of lambda() -> Int32 {
    bind t0: Int64 = now_ns()
    println(t0 >= 0)
    println(elapsed_ms(t0) >= 0)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "true\ntrue\n");
}

#[test]
fn collections_slice_range_and_max() {
    let src = r#"
from "std/io" use println
from "std/collections" use slice_max_i64, slice_min_i64, slice_contains_i64, slice_index_of_i64
from "std/core" use EmptyError
pub abstraction main of lambda() -> Int32 {
    bind xs: [Int64] = [3, 9, 4][0..2]
    match slice_max_i64(xs) {
        Ok(v) => println(v),
        Err(EmptyError.Empty) => println(0 - 1),
    }
    match slice_min_i64(xs) {
        Ok(v) => println(v),
        Err(_) => println(0 - 2),
    }
    println(slice_contains_i64(xs, 9))
    println(slice_contains_i64(xs, 4))
    match slice_index_of_i64(xs, 9) {
        Some(i) => println(i),
        None => println(0 - 3),
    }
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "stderr: {err}");
    // xs = [3,9] (range 0..2): max 9, min 3, contains 9 true, contains 4 false, index 1
    assert_eq!(out, "9\n3\ntrue\nfalse\n1\n");
}

#[test]
fn io_utf8_validation() {
    let src = r#"
from "std/io" use println, decode_utf8, is_valid_utf8
pub abstraction main of lambda() -> Int32 {
    println(is_valid_utf8([104, 105]))
    println(is_valid_utf8([255, 254]))
    match decode_utf8([104, 105]) {
        Ok(s) => println(s),
        Err(_) => println("bad"),
    }
    match decode_utf8([237, 160, 128]) {
        Ok(_) => println("surrogate-accepted"),
        Err(_) => println("surrogate-rejected"),
    }
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "true\nfalse\nhi\nsurrogate-rejected\n");
}

#[test]
fn loader_missing_import_is_diagnostic() {
    let dir = temp_dir("load");
    let entry = dir.join("main.hapl");
    std::fs::write(
        &entry,
        "from \"nope\" use thing\npub abstraction main of lambda() -> Int32 { 0 }\n",
    )
    .unwrap();
    let mut sources = SourceMap::new();
    let (_loaded, diags) = load_program(&entry, &mut sources, Some(&std_root()));
    assert!(
        diags.iter().any(|d| d.code == "HAPL_IO_IMPORT_NOT_FOUND"),
        "{:?}",
        diags.iter().map(|d| d.code).collect::<Vec<_>>()
    );
}

#[test]
fn find_std_root_locates_checked_in_std() {
    let root = find_std_root(Some(&std_root())).expect("explicit root");
    assert!(root.join("io.hapl").exists());
    assert!(root.join("fs.hapl").exists());
    assert!(root.join("core.hapl").exists());
}

#[test]
fn driver_build_finds_std_from_any_cwd() {
    if !cc_available() {
        return;
    }
    let bin = env!("CARGO_BIN_EXE_haplc");
    let dir = temp_dir("driverstd");
    let src_path = dir.join("p.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 { println(\"via std\")\n 0 }\n",
    )
    .unwrap();
    let exe = dir.join("p_exe");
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
        "{} {}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let run = Command::new(&exe).output().expect("run");
    assert_eq!(String::from_utf8_lossy(&run.stdout), "via std\n");
}

#[test]
fn new_stdlib_modules_path_format_process_alloc_thread() {
    let src = r#"
from "std/io" use println
from "std/path" use Path, path_parse, path_join, path_to_string, path_basename, path_dirname, path_extension, path_is_absolute
from "std/format" use repeat_str, pad_left, pad_right, center, format_int_padded
from "std/process" use run_capture, run_status
from "std/alloc" use default_allocator, alloc_string, alloc_total_bytes
from "std/thread" use spawn_int, join_int

pub abstraction fib of lambda(n: Int64) -> Int64 {
    bind mut a: Int64 = 0
    bind mut b: Int64 = 1
    bind mut i: Int64 = 0
    while i < n {
        bind t: Int64 = a + b
        a = b
        b = t
        i += 1
    }
    a
}

pub abstraction main of lambda() -> Int32 {
    bind p: Path = path_parse("/home/user/project/main.hapl")
    println(path_basename(p))
    println(path_to_string(path_dirname(p)))
    match path_extension(p) {
        Some(e) => println(e),
        None => println("noext"),
    }
    println(path_is_absolute("/x"))
    println(path_to_string(path_join(path_parse("/a/b"), "c/d.txt")))
    println(repeat_str("ab", 3))
    println(pad_left("42", 5, "0"))
    println(pad_right("42", 5, "."))
    println(center("x", 5))
    println(format_int_padded(-42, 6))
    println(run_status("true"))
    bind r = run_capture("printf 'hi-from-process'")
    println(r.status)
    println(r.output)
    bind h = spawn_int(lambda() -> Int64: fib(20))
    println(join_int(h))
    bind alloc: String = alloc_string(default_allocator(), "owned copy")
    println(alloc)
    println(alloc_total_bytes() > 0)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(
        out,
        "main.hapl\nhome/user/project\nhapl\ntrue\na/b/c/d.txt\nababab\n00042\n42...\n  x  \n-000042\n0\n0\nhi-from-process\n6765\nowned copy\ntrue\n"
    );
}

#[test]
fn vec_literals_end_to_end() {
    let src = r#"
from "std/io" use println
pub abstraction main of lambda() -> Int32 {
    bind xs: Vec[Int64] = vec![10, 20, 12]
    println(xs.length)
    println(xs[0] + xs[1] + xs[2])
    bind empty: Vec[String] = vec![]
    println(empty.length)
    bind mut ys: Vec[String] = vec!["a", "b"]
    ys.push("c")
    println(ys[2])
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "3\n42\n0\nc\n");
}

#[test]
fn iterator_protocol_end_to_end() {
    let src = r#"
from "std/io" use println
from "std/iter" use Iterator, VecIter, vec_iter, count_iter, map_slice, sum_i64s
pub abstraction main of lambda() -> Int32 {
    bind xs: Vec[Int64] = vec![10, 20, 12]
    println(sum_i64s(map_slice(xs, lambda(x: Int64) -> Int64: x + 1)))
    bind mut it: VecIter[Int64] = vec_iter(xs)
    println(count_iter(inout it))
    match it.next() {
        Some(_) => println(0 - 9),
        None => println("exhausted"),
    }
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "45\n3\nexhausted\n");
}

#[test]
fn vec_iter_next_yields_elements_in_order() {
    let src = r#"
from "std/io" use println
from "std/iter" use Iterator, VecIter, vec_iter
pub abstraction main of lambda() -> Int32 {
    bind xs: Vec[Int64] = vec![10, 20, 12]
    bind mut it: VecIter[Int64] = vec_iter(xs)
    match it.next() {
        Some(v) => println(v),
        None => println(0 - 1),
    }
    match it.next() {
        Some(v) => println(v),
        None => println(0 - 1),
    }
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "10\n20\n");
}

#[test]
fn multi_module_same_helper_names_coexist() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("ns");
    std::fs::write(
        dir.join("nsa.hapl"),
        "pub abstraction inc of lambda(x: Int64) -> Int64 {\n    x + 1\n}\npub abstraction from_a of lambda(x: Int64) -> Int64 {\n    inc(x)\n}\n",
    )
    .unwrap();
    std::fs::write(
        dir.join("nsb.hapl"),
        "pub abstraction inc of lambda(x: Int64) -> Int64 {\n    x + 100\n}\npub abstraction from_b of lambda(x: Int64) -> Int64 {\n    inc(x)\n}\n",
    )
    .unwrap();
    std::fs::write(
        dir.join("main.hapl"),
        "from \"std/io\" use println\nfrom \"nsa\" use from_a\nfrom \"nsb\" use from_b\npub abstraction main of lambda() -> Int32 {\n    println(from_a(10))\n    println(from_b(10))\n    0\n}\n",
    )
    .unwrap();
    let (mir, _) = pipeline_mir(&dir.join("main.hapl"));
    let out = emit_program(&mir, "prog");
    std::fs::write(dir.join("prog.h"), &out.header).unwrap();
    std::fs::write(dir.join("prog.c"), &out.source).unwrap();
    std::fs::write(dir.join("hapl_runtime.h"), RUNTIME_H).unwrap();
    std::fs::write(dir.join("hapl_runtime.c"), RUNTIME_C).unwrap();
    let exe = dir.join("prog");
    let mut comp_cmd = Command::new("cc");
    if cfg!(windows) {
        comp_cmd.arg("-lws2_32");
    }
    let comp = comp_cmd
        .arg("-std=c17")
        .arg("-O2")
        .arg("-Wall")
        .arg("-Wextra")
        .arg("-Werror")
        .arg("-Wpedantic")
        .arg("-o")
        .arg(&exe)
        .arg(dir.join("prog.c"))
        .arg(dir.join("hapl_runtime.c"))
        .args(if cfg!(windows) {
            &["-lws2_32"][..]
        } else {
            &[][..]
        })
        .output()
        .expect("cc");
    assert!(
        comp.status.success(),
        "cc failed:\n{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    let run = Command::new(&exe).output().expect("run");
    assert!(run.status.success());
    assert_eq!(
        String::from_utf8_lossy(&run.stdout).to_string(),
        "11\n110\n"
    );
}

#[test]
fn unicode_case_mapping_latin() {
    let src = r#"
from "std/io" use println, to_upper, to_lower
pub abstraction main of lambda() -> Int32 {
    println(to_upper("café ÿ ā"))
    println(to_lower("CAFÉ Ÿ Ā"))
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "CAFÉ Ÿ Ā\ncafé ÿ ā\n");
}

#[test]
fn expanded_thread_time_process_helpers() {
    let src = r#"
from "std/io" use println
from "std/thread" use yield_now, current_thread_id
from "std/time" use sleep_ms, elapsed_ns, deadline_passed, now_ns
from "std/process" use cwd
pub abstraction main of lambda() -> Int32 {
    yield_now()
    sleep_ms(1)
    println(current_thread_id() != 0)
    println(cwd() != "")
    bind t0: Int64 = now_ns()
    println(elapsed_ns(t0) >= 0)
    println(deadline_passed(t0, 0))
    println(deadline_passed(now_ns(), 3600000))
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "true\ntrue\ntrue\ntrue\nfalse\n");
}

#[test]
fn exit_with_compiles_clean() {
    let dir = temp_dir("exitwith");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/process\" use exit_with\npub abstraction main of lambda() -> Int32 {\n    bind code: Int64 = exit_with(3)\n    0\n}\n",
    )
    .unwrap();
    let (_mir, _) = pipeline_mir(&src_path);
}

#[test]
fn printed_owned_strings_stay_valid() {
    let src = r#"
from "std/io" use println, to_upper
pub abstraction main of lambda() -> Int32 {
    bind s: String = to_upper("abc")
    println(s)
    println(s)
    {
        bind t: String = to_upper("xyz")
        println(t)
    }
    println(s)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "ABC\nABC\nXYZ\nABC\n");
}

#[test]
fn unicode_case_special_cases() {
    let src = r#"
from "std/io" use println, to_upper, to_lower
pub abstraction main of lambda() -> Int32 {
    println(to_upper("straße ſ ı"))
    println(to_lower("İ"))
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "STRASSE S I\ni̇\n");
}

#[test]
fn assign_overwrite_rebinds_owned_local() {
    let src = r#"
from "std/io" use println, to_upper
pub abstraction main of lambda() -> Int32 {
    bind mut s: String = to_upper("aaa")
    s = to_upper("bbb")
    println(s)
    s = s
    println(s)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "BBB\nBBB\n");
}

#[test]
fn last_use_argument_to_non_escaping_callee() {
    let src = r#"
from "std/io" use println, to_upper
pub abstraction Holder of struct {
    v: String,
}
pub abstraction foo of lambda(s: String) -> Void {
    println(s)
}
pub abstraction wrap of lambda(s: String) -> Holder {
    Holder which { v: s }
}
pub abstraction main of lambda() -> Int32 {
    bind s: String = to_upper("last")
    foo(s)
    bind t: String = to_upper("keep")
    bind h: Holder = wrap(t)
    println(t)
    println(h.v)
    0
}
"#;
    let (ok, out, err) = compile_run(src, &[], &[]);
    assert!(ok, "run failed: {err}");
    assert_eq!(out, "LAST\nKEEP\nKEEP\n");
}
