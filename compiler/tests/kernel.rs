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
        let Some(sym) = line.split_whitespace().last() else {
            continue;
        };
        let bare = sym.trim_start_matches('_');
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
