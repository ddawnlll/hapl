//! Kernel-development foundation tests (freestanding core task):
//! freestanding runtime object symbol audit, configurable trap handler
//! end-to-end through the driver, and the C-level allocator interface
//! (routing + failure injection) via a small C harness.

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
    let dir =
        std::env::temp_dir().join(format!("hapl_kernel_{}_{}_{}", std::process::id(), tag, n));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn runtime_dir() -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("runtime")
}

#[test]
fn freestanding_runtime_object_has_no_hosted_symbols() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("fsobj");
    let obj = dir.join("hapl_runtime.o");
    let comp = Command::new("cc")
        .arg("-std=c17")
        .arg("-O2")
        .arg("-DHAPL_FREESTANDING")
        .arg("-fno-stack-protector")
        .arg("-I")
        .arg(runtime_dir())
        .arg("-c")
        .arg(runtime_dir().join("hapl_runtime.c"))
        .arg("-o")
        .arg(&obj)
        .output()
        .expect("cc freestanding runtime");
    assert!(
        comp.status.success(),
        "freestanding runtime compile failed:\n{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    let nm = Command::new("nm").arg("-u").arg(&obj).output().expect("nm");
    if !nm.status.success() {
        return; // nm unavailable on this platform; compile above still verified
    }
    let text = String::from_utf8_lossy(&nm.stdout);
    // Compiler-emitted string/memory routines are the only permitted
    // undefined references (names vary by platform: leading underscore
    // on Mach-O, _bzero alias on Darwin).
    let allowed = ["memcpy", "memmove", "memset", "strlen", "bzero", "memcmp"];
    let mut unexpected: Vec<String> = Vec::new();
    for line in text.lines() {
        let toks: Vec<&str> = line.split_whitespace().collect();
        // Only undefined (U) symbols count: PE nm -u also lists weak
        // definitions (w), which are our intentional weak stubs.
        if toks.len() < 2 || toks[toks.len() - 2] != "U" {
            continue;
        }
        let sym = toks[toks.len() - 1];
        let bare = sym.split('@').next().unwrap_or(sym);
        let bare = bare.trim_start_matches('_');
        let bare = bare.strip_prefix("imp_").unwrap_or(bare);
        if !allowed.contains(&bare) {
            unexpected.push(sym.to_string());
        }
    }
    assert!(
        unexpected.is_empty(),
        "freestanding runtime object has hosted/undeclared undefined symbols: {unexpected:?}\n{full}",
        full = text
    );
}

#[test]
fn trap_handler_runs_and_exits_with_code() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("trap");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        r#"
from "std/io" use println
from "std/trap" use set_trap_handler
from "std/process" use exit_with
pub abstraction main of lambda() -> Int32 {
    set_trap_handler(lambda(message: String) -> Void {
        println("trapped")
        exit_with(42)
        println("")
    })
    bind big: Int64 = 9223372036854775807
    bind boom: Int64 = big + 1
    println(boom)
    0
}
"#,
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert_eq!(
        run.status.code(),
        Some(42),
        "stdout: {}",
        String::from_utf8_lossy(&run.stdout)
    );
    assert!(
        String::from_utf8_lossy(&run.stdout).contains("trapped"),
        "expected handler output, got: {}",
        String::from_utf8_lossy(&run.stdout)
    );
}

#[test]
fn custom_allocator_routing_and_failure_trap() {
    if !cc_available() || cfg!(windows) {
        return; // harness uses _Exit/<unistd.h>: unix hosts only
    }
    let dir = temp_dir("alloc");
    let harness = dir.join("harness.c");
    std::fs::write(
        &harness,
        r##"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "hapl_runtime.h"
static int allocs = 0;
static int frees = 0;
static int fail_after = -1;
static void *counting_alloc(void *ctx, size_t size, size_t align) {
    (void)ctx;
    (void)align;
    if (fail_after >= 0 && allocs >= fail_after) {
        return NULL;
    }
    allocs++;
    return malloc(size == 0 ? 1u : size);
}
static void counting_free(void *ctx, void *ptr) {
    (void)ctx;
    if (ptr != NULL) {
        frees++;
        free(ptr);
    }
}
static void trap_exit(void *ctx, hapl_String msg) {
    (void)ctx;
    fprintf(stderr, "trapped:");
    fwrite(msg.ptr, 1, msg.len, stderr);
    fprintf(stderr, "\n");
    _Exit(7);
}
int main(void) {
    hapl_set_trap_handler(trap_exit, NULL);
    hapl_set_allocator(counting_alloc, counting_free, NULL);
    {
        hapl_String a = hapl_str_from_cstr("hello");
        hapl_String t = hapl_str_from_cstr(" world");
        hapl_String b = hapl_str_concat(a, t);
        hapl_drop_string(&t);
        hapl_drop_string(&b);
        hapl_drop_string(&a);
    }
    if (allocs == 0 || allocs != frees) {
        fprintf(stderr, "balance allocs=%d frees=%d\n", allocs, frees);
        return 3;
    }
    allocs = 0;
    frees = 0;
    fail_after = 0;
    {
        hapl_String c = hapl_str_from_cstr("boom");
        (void)c;
    }
    return 5;
}
"##,
    )
    .unwrap();
    let exe = dir.join("harness");
    let comp = Command::new("cc")
        .arg("-std=c17")
        .arg("-O2")
        .arg("-Wall")
        .arg("-Wextra")
        .arg("-Werror")
        .arg("-I")
        .arg(runtime_dir())
        .arg(&harness)
        .arg(runtime_dir().join("hapl_runtime.c"))
        .arg("-o")
        .arg(&exe)
        .arg("-lm")
        .arg("-pthread")
        .args(if cfg!(windows) {
            &["-lws2_32"][..]
        } else {
            &[][..]
        })
        .output()
        .expect("cc harness");
    assert!(
        comp.status.success(),
        "harness compile failed:\n{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    let run = Command::new(&exe).output().expect("run harness");
    assert_eq!(
        run.status.code(),
        Some(7),
        "stdout={} stderr={}",
        String::from_utf8_lossy(&run.stdout),
        String::from_utf8_lossy(&run.stderr)
    );
    assert!(
        String::from_utf8_lossy(&run.stderr).contains("trapped:out of memory (custom allocator)"),
        "stderr: {}",
        String::from_utf8_lossy(&run.stderr)
    );
}

fn driver_check(src: &str) -> (bool, String) {
    let dir = temp_dir("alloccheck");
    let src_path = dir.join("prog.hapl");
    std::fs::write(&src_path, src).unwrap();
    let out = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("check")
        .arg(&src_path)
        .current_dir(&dir)
        .output()
        .expect("haplc check");
    let mut text = String::from_utf8_lossy(&out.stdout).to_string();
    text.push_str(&String::from_utf8_lossy(&out.stderr));
    (out.status.success(), text)
}

#[test]
fn allocation_clauses_end_to_end() {
    // Positive: pure arithmetic under allocation_free.
    let (ok, out) = driver_check(
        "pub abstraction add_free of lambda(a: Int64, b: Int64) -> Int64\n    allocation_free\n{\n    a + b\n}\npub abstraction main of lambda() -> Int32 {\n    bind r: Int64 = add_free(1, 2)\n    0\n}\n",
    );
    assert!(ok, "positive case must check clean:\n{out}");

    // Negative (direct): VecLit inside allocation_free.
    let (ok, out) = driver_check(
        "pub abstraction bad of lambda() -> Int64\n    allocation_free\n{\n    bind v: Vec[Int64] = vec![1, 2]\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n",
    );
    assert!(!ok, "direct allocation must be rejected");
    assert!(out.contains("HAPL_ALLOC_IN_ALLOCATION_FREE"), "out:\n{out}");

    // Negative (indirect): allocation-free caller of an allocating helper.
    let (ok, out) = driver_check(
        "pub abstraction helper of lambda() -> Vec[Int64] { vec![7] }\npub abstraction bad2 of lambda() -> Int64\n    allocation_free\n{\n    bind v: Vec[Int64] = helper()\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n",
    );
    assert!(!ok, "indirect allocation must be rejected");
    assert!(out.contains("HAPL_ALLOC_IN_ALLOCATION_FREE"), "out:\n{out}");

    // Budget pass: two VecLit sites under alloc_budget: 2.
    let (ok, out) = driver_check(
        "pub abstraction within of lambda() -> Int64\n    alloc_budget: 2\n{\n    bind a: Vec[Int64] = vec![1]\n    bind b: Vec[Int64] = vec![2]\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n",
    );
    assert!(ok, "budget-pass case must check clean:\n{out}");

    // Budget exceeded: same body under alloc_budget: 1.
    let (ok, out) = driver_check(
        "pub abstraction over of lambda() -> Int64\n    alloc_budget: 1\n{\n    bind a: Vec[Int64] = vec![1]\n    bind b: Vec[Int64] = vec![2]\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n",
    );
    assert!(!ok, "budget-exceeded case must be rejected");
    assert!(out.contains("HAPL_ALLOC_BUDGET_EXCEEDED"), "out:\n{out}");

    // Both clauses together are malformed.
    let (ok, out) = driver_check(
        "pub abstraction bothbad of lambda() -> Int64\n    allocation_free\n    alloc_budget: 0\n{\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n",
    );
    assert!(!ok, "conflicting clauses must be rejected");
    assert!(out.contains("HAPL_ALLOC_BAD_CLAUSE"), "out:\n{out}");
}

#[test]
fn cleanup_match_exit_paths() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("cleanup");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        r#"
from "std/io" use println, to_upper
pub abstraction pick of lambda(n: Int64) -> String {
    bind a: String = to_upper("aa")
    bind b: String = to_upper("bb")
    match n {
        0 => a,
        _ => b,
    }
}
pub abstraction main of lambda() -> Int32 {
    println(pick(0))
    println(pick(1))
    0
}
"#,
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(String::from_utf8_lossy(&run.stdout).to_string(), "AA\nBB\n");
}

#[test]
fn pointer_deref_requires_unsafe_and_roundtrips() {
    if !cc_available() {
        return;
    }
    // Negative: deref read outside unsafe is rejected.
    let (ok, out) = driver_check(
        "pub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 41\n    bind p: *mut Int64 = &mut cell\n    bind v: Int64 = *p\n    0\n}\n",
    );
    assert!(!ok, "deref outside unsafe must be rejected");
    assert!(out.contains("HAPL_TYPE_UNSAFE_REQUIRED"), "out:\n{out}");

    // Positive: address-of-mut + write_ptr + *p read inside unsafe.
    let dir = temp_dir("ptr");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 41\n    unsafe {\n        bind p: *mut Int64 = &mut cell\n        write_ptr(p, 42)\n        println(*p)\n    }\n    println(cell)\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(String::from_utf8_lossy(&run.stdout).to_string(), "42\n42\n");
}

#[test]
fn volatile_mmio_read_write() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("mmio");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 0\n    unsafe {\n        volatile_write(&mut cell, 41)\n        println(volatile_read(&mut cell) + 1)\n    }\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(String::from_utf8_lossy(&run.stdout).to_string(), "42\n");
    // Generated C must contain volatile accesses (non-elided MMIO).
    let mut c_text = String::new();
    let build_dir = dir.join("hapl_build");
    if let Ok(entries) = std::fs::read_dir(&build_dir) {
        for e in entries.flatten() {
            if e.path().extension().map(|x| x == "c").unwrap_or(false) {
                c_text.push_str(&std::fs::read_to_string(e.path()).unwrap_or_default());
            }
        }
    }
    assert!(
        c_text.contains("volatile"),
        "generated C lacks volatile:\n{c_text}"
    );
}

#[test]
fn asm_requires_unsafe_literal_template_and_runs() {
    if !cc_available() || cfg!(windows) {
        return; // GNU inline asm syntax; MSVC cl path documented as unsupported
    }
    // Negative: asm outside unsafe.
    let (ok, out) =
        driver_check("pub abstraction main of lambda() -> Int32 {\n    asm(\"nop\")\n    0\n}\n");
    assert!(!ok, "asm outside unsafe must be rejected");
    assert!(out.contains("HAPL_TYPE_UNSAFE_REQUIRED"), "out:\n{out}");

    // Negative: non-literal template.
    let (ok, out) = driver_check(
        "pub abstraction main of lambda() -> Int32 {\n    bind t: String = \"nop\"\n    unsafe {\n        asm(t)\n    }\n    0\n}\n",
    );
    assert!(!ok, "non-literal asm template must be rejected");
    assert!(out.contains("HAPL_ASM_TEMPLATE_NOT_LITERAL"), "out:\n{out}");

    // Positive: template-only and one-operand asm inside unsafe, runs.
    let dir = temp_dir("asm");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind acc: Int64 = 40\n    unsafe {\n        asm(\"nop\")\n        asm(\"nop\", acc)\n    }\n    println(acc + 2)\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(String::from_utf8_lossy(&run.stdout).to_string(), "42\n");
}

#[test]
fn pointer_arithmetic_inside_unsafe_only() {
    // Outside unsafe: rejected.
    let (ok, out) = driver_check(
        "pub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 1\n    bind p: *mut Int64 = &mut cell\n    bind q: *mut Int64 = p + 1\n    0\n}\n",
    );
    assert!(!ok, "pointer arithmetic outside unsafe must be rejected");
    assert!(out.contains("HAPL_TYPE_UNSAFE_REQUIRED"), "out:\n{out}");

    // Inside unsafe: checks clean (no deref of the offset pointer).
    let (ok, out) = driver_check(
        "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 1\n    unsafe {\n        bind p: *mut Int64 = &mut cell\n        bind q: *mut Int64 = p + 1\n        bind d: Int64 = q - p\n        println(d)\n    }\n    0\n}\n",
    );
    assert!(
        ok,
        "pointer arithmetic inside unsafe must check clean:\n{out}"
    );
}

#[test]
fn query_unsafe_lists_blocks() {
    let dir = temp_dir("qunsafe");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "pub abstraction f of lambda() -> Int32 {\n    unsafe {\n        1\n    }\n}\npub abstraction main of lambda() -> Int32 { f() }\n",
    )
    .unwrap();
    let out = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("query")
        .arg("unsafe")
        .arg(&src_path)
        .current_dir(&dir)
        .output()
        .expect("haplc query unsafe");
    assert!(
        out.status.success(),
        "query unsafe failed:\n{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    assert!(text.contains("unsafe block in f"), "out:\n{text}");
    assert!(text.contains("\"unsafe_blocks\":1"), "out:\n{text}");
}

#[test]
fn atomics_single_thread_and_cas() {
    if !cc_available() {
        return;
    }
    // Negative: atomic op outside unsafe is rejected.
    let (ok, out) = driver_check(
        "from \"std/core\" use MemoryOrder\npub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 0\n    bind p: *mut Int64 = &mut cell\n    atomic_store(p, 1, MemoryOrder.SeqCst)\n    0\n}\n",
    );
    assert!(!ok, "atomic store outside unsafe must be rejected");
    assert!(out.contains("HAPL_TYPE_UNSAFE_REQUIRED"), "out:\n{out}");

    let dir = temp_dir("atomics");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\nfrom \"std/core\" use MemoryOrder\npub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 10\n    unsafe {\n        bind p: *mut Int64 = &mut cell\n        bind old: Int64 = atomic_add(p, 5, MemoryOrder.SeqCst)\n        println(old)\n        println(atomic_load(p, MemoryOrder.SeqCst))\n        bind mut expected: Int64 = 15\n        bind ok: Bool = atomic_compare_exchange(p, inout expected, 20, MemoryOrder.SeqCst)\n        println(ok)\n        println(atomic_load(p, MemoryOrder.SeqCst))\n        atomic_thread_fence(MemoryOrder.SeqCst)\n        atomic_store(p, 7, MemoryOrder.Release)\n        println(atomic_load(p, MemoryOrder.Acquire))\n    }\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(
        String::from_utf8_lossy(&run.stdout).to_string(),
        "10\n15\ntrue\n20\n7\n"
    );
    // Generated C must use __atomic builtins with explicit ordering.
    let mut c_text = String::new();
    let build_dir = dir.join("hapl_build");
    if let Ok(entries) = std::fs::read_dir(&build_dir) {
        for e in entries.flatten() {
            if e.path().extension().map(|x| x == "c").unwrap_or(false) {
                c_text.push_str(&std::fs::read_to_string(e.path()).unwrap_or_default());
            }
        }
    }
    assert!(
        c_text.contains("__atomic_fetch_add"),
        "C lacks fetch_add:\n{c_text}"
    );
    assert!(
        c_text.contains("__atomic_compare_exchange_n"),
        "C lacks CAS:\n{c_text}"
    );
    assert!(
        c_text.contains("__ATOMIC_SEQ_CST"),
        "C lacks ordering:\n{c_text}"
    );
}

#[test]
fn atomics_concurrent_counter() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("atomics2");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\nfrom \"std/core\" use MemoryOrder\nfrom \"std/thread\" use spawn_int, join_int, ThreadHandle\npub abstraction bump of lambda(p: *mut Int64) -> Int64 {\n    bind mut i: Int64 = 0\n    while i < 250 {\n        unsafe {\n            atomic_add(p, 1, MemoryOrder.SeqCst)\n        }\n        i += 1\n    }\n    0\n}\npub abstraction main of lambda() -> Int32 {\n    bind mut cell: Int64 = 0\n    unsafe {\n        bind p: *mut Int64 = &mut cell\n        bind h1: ThreadHandle = spawn_int(lambda() -> Int64 { bump(p) })\n        bind h2: ThreadHandle = spawn_int(lambda() -> Int64 { bump(p) })\n        bind h3: ThreadHandle = spawn_int(lambda() -> Int64 { bump(p) })\n        bind h4: ThreadHandle = spawn_int(lambda() -> Int64 { bump(p) })\n        join_int(h1)\n        join_int(h2)\n        join_int(h3)\n        join_int(h4)\n        println(atomic_load(p, MemoryOrder.SeqCst))\n    }\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(String::from_utf8_lossy(&run.stdout).to_string(), "1000\n");
}

#[test]
fn tls_counter_per_thread() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("tls");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\nfrom \"std/thread\" use spawn_int, join_int\nthread_local pub abstraction counter of Int64 = 0\npub abstraction bump5 of lambda() -> Int64 {\n    bind mut i: Int64 = 0\n    while i < 5 {\n        counter = counter + 1\n        i += 1\n    }\n    counter\n}\npub abstraction main of lambda() -> Int32 {\n    bind r: Int64 = join_int(spawn_int(bump5))\n    println(r)\n    println(counter)\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(String::from_utf8_lossy(&run.stdout).to_string(), "5\n0\n");
}

#[test]
fn cpu_id_and_per_cpu_array() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("percpu");
    let src_path = dir.join("prog.hapl");
    let zeros = vec!["0"; 64].join(", ");
    let src = format!(
        "from \"std/io\" use println\nfrom \"std/thread\" use cpu_id\npub abstraction main of lambda() -> Int32 {{\n    bind mut counters: [UInt64; 64] = [{}]\n    bind id: UIntSize = cpu_id()\n    bind idx: UIntSize = id % 64\n    counters[idx] = 7\n    println(counters[idx])\n    println(id < 64)\n    0\n}}\n",
        zeros
    );
    std::fs::write(&src_path, src).unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(
        String::from_utf8_lossy(&run.stdout).to_string(),
        "7\ntrue\n"
    );
}

#[test]
fn callback_qsort_plain() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("qsort");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\npub abstraction c_qsort of extern \"qsort\" lambda(base: *mut UInt8, nmemb: UIntSize, size: UIntSize, compar: (*const Void, *const Void) -> Int32) -> Void\npub abstraction cmp_i64 of lambda(a: *const Void, b: *const Void) -> Int32 {\n    unsafe {\n        bind pa: *const Int64 = ptr_cast(a)\n        bind pb: *const Int64 = ptr_cast(b)\n        bind x: Int64 = read_ptr(pa)\n        bind y: Int64 = read_ptr(pb)\n        if x < y {\n            0 - 1\n        } else if x > y {\n            1\n        } else {\n            0\n        }\n    }\n}\npub abstraction main of lambda() -> Int32 {\n    bind mut xs: [Int64; 3] = [3, 1, 2]\n    unsafe {\n        c_qsort(ptr_cast(&mut xs), 3, 8, cmp_i64)\n    }\n    println(xs[0])\n    println(xs[1])\n    println(xs[2])\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(
        String::from_utf8_lossy(&run.stdout).to_string(),
        "1\n2\n3\n"
    );
}

#[test]
fn layout_static_asserts_pass_and_fail() {
    // Positive: repr(C) Point layout assertions hold in checker const-eval.
    let (ok, out) = driver_check(
        "pub abstraction Point of struct repr(C) {\n    x: Float64,\n    y: Float64,\n}\nstatic_assert sizeof(Point which { x: 0.0, y: 0.0 }) == 16, \"Point is 16 bytes\"\nstatic_assert alignof(Point which { x: 0.0, y: 0.0 }) == 8, \"Point aligns to 8\"\nstatic_assert offsetof(Point which { x: 0.0, y: 0.0 }, Point which { x: 0.0, y: 0.0 }.y) == 8, \"y at offset 8\"\npub abstraction main of lambda() -> Int32 { 0 }\n",
    );
    assert!(ok, "positive layout static_asserts must pass:\n{out}");

    // Negative: wrong size fails in the checker with the static-assert code.
    let (ok, out) = driver_check(
        "pub abstraction Point of struct repr(C) {\n    x: Float64,\n    y: Float64,\n}\nstatic_assert sizeof(Point which { x: 0.0, y: 0.0 }) == 24, \"wrong size\"\npub abstraction main of lambda() -> Int32 { 0 }\n",
    );
    assert!(!ok, "false static_assert must be rejected");
    assert!(out.contains("HAPL_STATIC_ASSERT_FAILED"), "out:\n{out}");

    // C side: generated C carries real _Static_assert checks.
    if !cc_available() {
        return;
    }
    let dir = temp_dir("layoutc");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "pub abstraction Point of struct repr(C) {\n    x: Float64,\n    y: Float64,\n}\nstatic_assert sizeof(Point which { x: 0.0, y: 0.0 }) == 16, \"Point is 16 bytes\"\npub abstraction main of lambda() -> Int32 { 0 }\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let mut c_text = String::new();
    let build_dir = dir.join("hapl_build");
    if let Ok(entries) = std::fs::read_dir(&build_dir) {
        for e in entries.flatten() {
            if e.path().extension().map(|x| x == "c").unwrap_or(false) {
                c_text.push_str(&std::fs::read_to_string(e.path()).unwrap_or_default());
            }
        }
    }
    assert!(
        c_text.contains("_Static_assert"),
        "C lacks _Static_assert:\n{c_text}"
    );
    assert!(c_text.contains("sizeof"), "C lacks sizeof:\n{c_text}");
}

#[test]
fn layout_intrinsics_runtime_values() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("layoutrt");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\npub abstraction Point of struct repr(C) {\n    x: Float64,\n    y: Float64,\n}\npub abstraction main of lambda() -> Int32 {\n    bind p: Point = Point which { x: 1.5, y: 2.5 }\n    println(sizeof(p))\n    println(alignof(p))\n    println(offsetof(p, p.y))\n    println(p.x)\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(
        String::from_utf8_lossy(&run.stdout).to_string(),
        "16\n8\n8\n1.5\n"
    );
}

#[test]
fn exported_abi_c_harness() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("abi");
    let src_path = dir.join("lib.hapl");
    std::fs::write(
        &src_path,
        "abstraction helper_fn of lambda(x: Int64) -> Int64 {\n    x + 1\n}\npub abstraction add_magic of lambda(a: Int64, b: Int64) -> Int64 {\n    helper_fn(a) + b\n}\n",
    )
    .unwrap();
    let build_dir = dir.join("hapl_build");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("emit-c")
        .arg(&src_path)
        .arg("--out")
        .arg(&build_dir)
        .current_dir(&dir)
        .output()
        .expect("haplc emit-c");
    assert!(
        build.status.success(),
        "emit-c failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let common_h = build_dir.join("lib_common.h");
    let module_c = build_dir.join("lib_lib.c");
    let header_text = std::fs::read_to_string(&common_h).expect("common header");
    let module_text = std::fs::read_to_string(&module_c).expect("module C");

    // Visibility: pub add_magic is declared without static; private
    // helper_fn is defined static (internal linkage).
    let add_line = header_text
        .lines()
        .find(|l| l.contains("hapl__add_magic"))
        .expect("add_magic prototype in header");
    assert!(
        !add_line.trim_start().starts_with("static"),
        "pub add_magic must have extern linkage: {add_line}"
    );
    let helper_def = module_text
        .lines()
        .find(|l| {
            l.contains("hapl__helper_fn") && l.contains("(") && l.trim_start().starts_with("static")
        })
        .expect("private helper_fn defined static");
    assert!(helper_def.contains("{"), "helper def line: {helper_def}");

    // C harness calls the exported function through the emitted header.
    let harness = dir.join("harness.c");
    std::fs::write(
        &harness,
        "#include <stdio.h>\n#include \"lib_common.h\"\nint main(void) {\n    long long r = (long long)hapl__add_magic(40, 1);\n    printf(\"%lld\\n\", r);\n    return r == 42 ? 0 : 1;\n}\n",
    )
    .unwrap();
    let hexe = dir.join("harness");
    let comp = Command::new("cc")
        .arg("-std=c17")
        .arg("-O2")
        .arg("-Wall")
        .arg("-Wextra")
        .arg("-Werror")
        .arg("-I")
        .arg(&build_dir)
        .arg(&harness)
        .arg(&module_c)
        .arg(build_dir.join("hapl_runtime.c"))
        .arg("-o")
        .arg(&hexe)
        .arg("-lm")
        .arg("-pthread")
        .args(if cfg!(windows) {
            &["-lws2_32"][..]
        } else {
            &[][..]
        })
        .output()
        .expect("cc harness");
    assert!(
        comp.status.success(),
        "harness compile failed:\n{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    let run = Command::new(&hexe).output().expect("run harness");
    assert_eq!(run.status.code(), Some(0));
    let harness_out = String::from_utf8_lossy(&run.stdout).replace("\r\n", "\n");
    assert_eq!(harness_out, "42\n");
}

#[test]
fn stack_query_reports_frames_and_worst_case() {
    let dir = temp_dir("stackq");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "pub abstraction leaf of lambda(a: Int64, b: Int64) -> Int64 {\n    bind x: Int64 = a\n    bind y: Int64 = b\n    x + y\n}\npub abstraction caller of lambda() -> Int64 {\n    bind r: Int64 = leaf(1, 2)\n    r\n}\npub abstraction main of lambda() -> Int32 {\n    bind v: Int64 = caller()\n    0\n}\n",
    )
    .unwrap();
    let out = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("query")
        .arg("stack")
        .arg(&src_path)
        .current_dir(&dir)
        .output()
        .expect("haplc query stack");
    assert!(
        out.status.success(),
        "query stack failed:\n{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    assert!(text.contains("leaf: frame=32"), "out:\n{text}");
    assert!(text.contains("caller: frame=8"), "out:\n{text}");
    assert!(
        text.contains("worst_case_stack: 48 bytes via main -> caller -> leaf"),
        "out:\n{text}"
    );
}

#[test]
fn stack_query_reports_recursion_cycle() {
    let dir = temp_dir("stackcycle");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "pub abstraction fact of lambda(n: Int64) -> Int64 {\n    if n <= 1 {\n        1\n    } else {\n        n * fact(n - 1)\n    }\n}\npub abstraction main of lambda() -> Int32 {\n    bind r: Int64 = fact(5)\n    0\n}\n",
    )
    .unwrap();
    let out = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("query")
        .arg("stack")
        .arg(&src_path)
        .current_dir(&dir)
        .output()
        .expect("haplc query stack");
    assert!(
        out.status.success(),
        "query stack failed:\n{}",
        String::from_utf8_lossy(&out.stderr)
    );
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    assert!(text.contains("fact: frame="), "out:\n{text}");
    assert!(text.contains("unbounded"), "out:\n{text}");
    assert!(text.contains("fact"), "out:\n{text}");
}

#[test]
fn compact_ptr_roundtrip() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("compact");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\nfrom \"std/core\" use CompactPtr, set_compact_base\npub abstraction main of lambda() -> Int32 {\n    bind mut buf: [UInt8; 16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]\n    unsafe {\n        set_compact_base(ptr_cast(&mut buf))\n        bind p: *mut UInt8 = ptr_cast(&mut buf)\n        bind cp: CompactPtr[UInt8] = compact_from_ptr(p)\n        println(sizeof(cp))\n        bind mp: *mut UInt8 = compact_to_mut_ptr(cp)\n        write_ptr(mp, 65)\n        println(read_ptr(mp))\n    }\n    println(buf[0])\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(
        String::from_utf8_lossy(&run.stdout).to_string(),
        "4\n65\n65\n"
    );
}

#[test]
fn datastack_alloc_mark_rewind() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("datastack");
    let src_path = dir.join("prog.hapl");
    let zeros = vec!["0"; 64].join(", ");
    let src = format!(
        "from \"std/io\" use println\nfrom \"std/datastack\" use init_data_stack, ds_alloc, ds_mark, ds_rewind, ds_used\npub abstraction main of lambda() -> Int32 {{\n    bind mut buf: [UInt8; 64] = [{}]\n    unsafe {{\n        init_data_stack(ptr_cast(&mut buf), 64)\n        bind m0: UIntSize = ds_mark()\n        println(m0)\n        bind p1: *mut UInt8 = ds_alloc(8, 8)\n        write_ptr(p1, 65)\n        bind m1: UIntSize = ds_mark()\n        bind p2: *mut UInt8 = ds_alloc(8, 8)\n        println(read_ptr(p2) == 0)\n        ds_rewind(m1)\n        bind p3: *mut UInt8 = ds_alloc(8, 8)\n        write_ptr(p3, 66)\n        println(buf[8])\n        println(ds_used())\n    }}\n    0\n}}\n",
        zeros
    );
    std::fs::write(&src_path, src).unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert!(run.status.success());
    assert_eq!(
        String::from_utf8_lossy(&run.stdout).to_string(),
        "0\ntrue\n66\n16\n"
    );
}

#[test]
fn datastack_overflow_traps() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("dsoverflow");
    let src_path = dir.join("prog.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\nfrom \"std/trap\" use set_trap_handler\nfrom \"std/process\" use exit_with\nfrom \"std/datastack\" use init_data_stack, ds_alloc\npub abstraction main of lambda() -> Int32 {\n    set_trap_handler(lambda(message: String) -> Void {\n        println(\"trapped\")\n        exit_with(9)\n        println(\"\")\n    })\n    bind mut buf: [UInt8; 8] = [0, 0, 0, 0, 0, 0, 0, 0]\n    unsafe {\n        init_data_stack(ptr_cast(&mut buf), 8)\n        bind p: *mut UInt8 = ds_alloc(16, 8)\n        println(read_ptr(p))\n    }\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg(&src_path)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build");
    assert!(
        build.status.success(),
        "build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert_eq!(run.status.code(), Some(9));
    assert!(
        String::from_utf8_lossy(&run.stdout).contains("trapped"),
        "stdout: {}",
        String::from_utf8_lossy(&run.stdout)
    );
}

#[test]
fn kernel_freestanding_example_builds_and_runs() {
    if !cc_available() {
        return;
    }
    let dir = temp_dir("kfreestanding");
    let entry = Path::new(env!("CARGO_MANIFEST_DIR")).join("../examples/kernel-freestanding.hapl");
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg("--freestanding")
        .arg(&entry)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build --freestanding");
    assert!(
        build.status.success(),
        "freestanding build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    let run = Command::new(&exe).output().expect("run exe");
    assert_eq!(run.status.code(), Some(0));
}

#[test]
fn resource_budgets_end_to_end() {
    let stack_prog = |budget: u64| {
        format!(
            "pub abstraction leaf of lambda(a: Int64, b: Int64) -> Int64 {{\n    bind x: Int64 = a\n    bind y: Int64 = b\n    x + y\n}}\npub abstraction caller of lambda() -> Int64 {{\n    bind r: Int64 = leaf(1, 2)\n    r\n}}\npub abstraction main of lambda() -> Int32\n    stack_budget: {budget}\n{{\n    bind v: Int64 = caller()\n    0\n}}\n"
        )
    };
    let (ok, out) = driver_check(&stack_prog(48));
    assert!(ok, "stack budget 48 must pass (worst=48):\n{out}");
    let (ok, out) = driver_check(&stack_prog(47));
    assert!(!ok, "stack budget 47 must fail");
    assert!(out.contains("HAPL_STACK_BUDGET_EXCEEDED"), "out:\n{out}");

    let handle_prog = |budget: u64| {
        format!(
            "from \"std/thread\" use spawn_int, join_int, ThreadHandle\npub abstraction worker of lambda() -> Int64 {{ 0 }}\npub abstraction spawner of lambda() -> Int64\n    handle_budget: {budget}\n{{\n    bind a: ThreadHandle = spawn_int(worker)\n    bind b: ThreadHandle = spawn_int(worker)\n    join_int(a) + join_int(b)\n}}\npub abstraction main of lambda() -> Int32 {{ 0 }}\n"
        )
    };
    let (ok, out) = driver_check(&handle_prog(2));
    assert!(ok, "handle budget 2 must pass:\n{out}");
    let (ok, out) = driver_check(&handle_prog(1));
    assert!(!ok, "handle budget 1 must fail");
    assert!(out.contains("HAPL_HANDLE_BUDGET_EXCEEDED"), "out:\n{out}");

    let (ok, out) = driver_check(
        "pub abstraction main of lambda() -> Int32\n    stack_budget: \"x\"\n{\n    0\n}\n",
    );
    assert!(!ok, "non-literal stack budget must be rejected");
    assert!(out.contains("HAPL_RESOURCE_BAD_CLAUSE"), "out:\n{out}");
}

#[test]
fn nostdlib_link_succeeds() {
    if !cc_available() || cfg!(windows) {
        return; // nostdlib link proven on unix; run assert on Linux only (Mach-O arm64 static binaries cannot execute)
    }
    let dir = temp_dir("nostdlib");
    let entry = Path::new(env!("CARGO_MANIFEST_DIR")).join("../examples/freestanding.hapl");
    let exe = dir.join("prog");
    let build = Command::new(env!("CARGO_BIN_EXE_haplc"))
        .arg("build")
        .arg("--freestanding")
        .arg("--nostdlib")
        .arg(&entry)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("haplc build nostdlib");
    assert!(
        build.status.success(),
        "nostdlib build failed:\n{}",
        String::from_utf8_lossy(&build.stderr)
    );
    if cfg!(target_os = "linux") {
        let run = Command::new(&exe).output().expect("run exe");
        assert_eq!(run.status.code(), Some(0));
    }
}
