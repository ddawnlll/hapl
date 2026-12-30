//! Validation-program tests (task `validation-programs-benchmarks`):
//! every program under examples/ is built to a native binary, run, and
//! checked against its expected output/exit behaviour.

use haplc::cgen::{emit_program, RUNTIME_C, RUNTIME_H};
use haplc::check::{special_symbols, typecheck};
use haplc::contracts::analyze_contracts_full;
use haplc::diagnostic::Diagnostic;
use haplc::hlir::lower_to_hlir;
use haplc::loader::load_program;
use haplc::memory::analyze_memory;
use haplc::mlir::{lower_program, MirProgram};
use haplc::resolve::resolve;
use haplc::span::SourceMap;
use std::io::{Read, Write};
use std::net::TcpStream;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

static COUNTER: AtomicUsize = AtomicUsize::new(0);

fn cc_available() -> bool {
    Command::new("cc")
        .arg("--version")
        .stdout(Stdio::null())
        .stderr(Stdio::null())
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
    let dir = std::env::temp_dir().join(format!("hapl_valid_{}_{}_{}", std::process::id(), tag, n));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn pipeline_mir(entry: &Path) -> (MirProgram, Vec<Diagnostic>) {
    let std_root = Path::new(env!("CARGO_MANIFEST_DIR")).join("std");
    let mut sources = SourceMap::new();
    let (loaded, load_diags) = load_program(entry, &mut sources, Some(&std_root));
    let program = loaded.program;
    let mut interner = loaded.interner;
    let mut diags = load_diags;
    assert!(
        diags.iter().all(|d| !d.has_error()),
        "load {}: {:?}",
        entry.display(),
        diags.iter().map(|d| d.code).collect::<Vec<_>>()
    );
    diags.extend(resolve(&program, &mut interner));
    assert!(
        diags.iter().all(|d| !d.has_error()),
        "resolve {}: {:?}",
        entry.display(),
        diags.iter().map(|d| d.code).collect::<Vec<_>>()
    );
    let specials = special_symbols(&mut interner);
    let checked = typecheck(&program, &interner, &specials);
    assert!(
        checked.diagnostics.iter().all(|d| !d.has_error()),
        "types {}: {:?}",
        entry.display(),
        checked
            .diagnostics
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
    let (contract_diags, sites) = analyze_contracts_full(&program, &interner);
    assert!(
        contract_diags.iter().all(|d| !d.has_error()),
        "contracts {}: {:?}",
        entry.display(),
        contract_diags.iter().map(|d| d.code).collect::<Vec<_>>()
    );
    let typed = lower_to_hlir(&program, checked.expr_types.clone());
    let memory = analyze_memory(&typed, &interner, &checked.defs);
    assert!(
        memory.diagnostics.iter().all(|d| !d.has_error()),
        "memory {}: {:?}",
        entry.display(),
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
        "mlir {}: {:?}",
        entry.display(),
        mlir_diags
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
    (mir.expect("MLIR"), diags)
}

fn build_example(name: &str) -> (PathBuf, PathBuf) {
    let dir = temp_dir(name.trim_end_matches(".hapl"));
    let entry = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../examples")
        .join(name);
    let (mir, _) = pipeline_mir(&entry);
    let stem = "prog";
    let out = emit_program(&mir, stem);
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
        .arg("-lm")
        .args(if cfg!(windows) {
            &["-lws2_32"][..]
        } else {
            &[][..]
        })
        .output()
        .expect("cc");
    assert!(
        comp.status.success(),
        "cc failed for {name}:\n{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    (dir, exe)
}

fn run(exe: &Path, args: &[&str]) -> (bool, String, String, i32) {
    let out = Command::new(exe).args(args).output().expect("run exe");
    (
        out.status.success(),
        String::from_utf8_lossy(&out.stdout).to_string(),
        String::from_utf8_lossy(&out.stderr).to_string(),
        out.status.code().unwrap_or(-1),
    )
}

#[test]
fn cli_grep_finds_matches() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("cli-grep.hapl");
    let fdir = temp_dir("grepdata");
    let file = fdir.join("in.txt");
    std::fs::write(&file, "foo\nbar foobar\nbaz\n").unwrap();
    let (ok, out, _err, _code) = run(&exe, &["foo", &file.display().to_string()]);
    assert!(ok);
    assert_eq!(out, "foo\nbar foobar\nmatches: 2\n");
}

#[test]
fn config_tool_lookup_list_and_missing() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("config-tool.hapl");
    let fdir = temp_dir("cfgdata");
    let file = fdir.join("app.ini");
    std::fs::write(
        &file,
        "# comment\nhost = example.com\nport = 8080\n\nempty =\n",
    )
    .unwrap();
    let p = file.display().to_string();
    let (ok, out, _, _c) = run(&exe, &[&p, "port"]);
    assert!(ok);
    assert_eq!(out, "8080\n");
    let (ok2, _o, _e, code) = run(&exe, &[&p, "missing"]);
    assert!(!ok2);
    assert_eq!(code, 2);
    let (ok3, out3, _, _c) = run(&exe, &[&p, "--list"]);
    assert!(ok3);
    assert_eq!(out3, "host\nport\nempty\n");
}

#[test]
fn interpreter_evaluates_and_errors() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("interpreter.hapl");
    let (ok, out, _, _) = run(&exe, &["2 + 3 * (4 - 1)"]);
    assert!(ok);
    assert_eq!(out, "11\n");
    let (ok, out, _, _) = run(&exe, &["(10 - 4) / 3 + 10 % 4"]);
    assert!(ok);
    assert_eq!(out, "4\n");
    let (ok, out, _, code) = run(&exe, &["1 / 0"]);
    assert!(!ok);
    assert_eq!(code, 1);
    assert!(out.contains("division by zero"), "{out}");
    let (ok, _out, _, code) = run(&exe, &["2 +"]);
    assert!(!ok);
    assert_eq!(code, 1);
}

#[test]
fn json_tool_selftest_minify_get() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("json-tool.hapl");
    let (ok, out, _, _) = run(&exe, &["test"]);
    assert!(ok);
    assert_eq!(out, "json ok\n");
    let fdir = temp_dir("jsondata");
    let file = fdir.join("s.json");
    std::fs::write(&file, "{\"a\": [1, 2.5, true], \"b\": \"x\\ny\"}").unwrap();
    let p = file.display().to_string();
    let (ok, out, _, _) = run(&exe, &["minify", &p]);
    assert!(ok);
    assert_eq!(out, "{\"a\":[1,2.5,true],\"b\":\"x\\ny\"}\n");
    let (ok, out, _, _) = run(&exe, &["get", &p, "a"]);
    assert!(ok);
    assert_eq!(out, "[1,2.5,true]\n");
}

#[test]
fn domain_model_outputs() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("domain-model.hapl");
    let (ok, out, err, _) = run(&exe, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(
        out,
        "invoice total (cents): 10825\n25C in F: 77\nemail ok: ada@example.com\nemail rejected: email must contain '@'\nbalance after withdraw: 7000\n"
    );
}

#[test]
fn ffi_demo_calls_libc() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("ffi-demo.hapl");
    let (ok, out, _, _) = run(&exe, &[]);
    assert!(ok);
    assert_eq!(out, "5\n1.4142135623730951\n");
}

#[test]
fn freestanding_example_compiles_freestanding() {
    if !cc_available() {
        return;
    }
    let entry = Path::new(env!("CARGO_MANIFEST_DIR")).join("../examples/freestanding.hapl");
    let (mir, _) = pipeline_mir(&entry);
    let dir = temp_dir("freestanding");
    let out = emit_program(&mir, "prog");
    std::fs::write(dir.join("prog.h"), &out.header).unwrap();
    std::fs::write(dir.join("prog.c"), &out.source).unwrap();
    std::fs::write(dir.join("hapl_runtime.h"), RUNTIME_H).unwrap();
    std::fs::write(dir.join("hapl_runtime.c"), RUNTIME_C).unwrap();
    for src in ["prog.c", "hapl_runtime.c"] {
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
            .arg("-DHAPL_FREESTANDING")
            .arg("-c")
            .arg(dir.join(src))
            .arg("-o")
            .arg(dir.join(format!("{src}.o")))
            .output()
            .expect("cc freestanding");
        assert!(
            comp.status.success(),
            "freestanding compile {src} failed:\n{}",
            String::from_utf8_lossy(&comp.stderr)
        );
    }
    // hosted link+run sanity: main returns 0 when fib(20)==6765
    let exe = dir.join("prog");
    let mut comp_cmd = Command::new("cc");
    if cfg!(windows) {
        comp_cmd.arg("-lws2_32");
    }
    let comp = comp_cmd
        .arg("-std=c17")
        .arg("-O2")
        .arg("-o")
        .arg(&exe)
        .arg(dir.join("prog.c"))
        .arg(dir.join("hapl_runtime.c"))
        .arg("-lm")
        .args(if cfg!(windows) {
            &["-lws2_32"][..]
        } else {
            &[][..]
        })
        .output()
        .expect("cc hosted");
    assert!(comp.status.success());
    let (ok, _o, _e, code) = run(&exe, &[]);
    assert!(ok);
    assert_eq!(code, 0);
}

#[test]
fn httpd_serves_http_over_socket() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("httpd.hapl");
    let mut child: Child = Command::new(&exe)
        .arg("18123")
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn httpd");
    let result = (|| {
        let deadline = std::time::Instant::now() + Duration::from_secs(10);
        let mut last_err = String::new();
        while std::time::Instant::now() < deadline {
            match TcpStream::connect("127.0.0.1:18123") {
                Ok(mut stream) => {
                    stream
                        .write_all(b"GET /hello HTTP/1.1\r\nHost: x\r\n\r\n")
                        .ok();
                    let mut data = Vec::new();
                    let mut buf = [0u8; 4096];
                    loop {
                        match stream.read(&mut buf) {
                            Ok(0) => break,
                            Ok(n) => data.extend_from_slice(&buf[..n]),
                            Err(_) => break,
                        }
                    }
                    return Ok(String::from_utf8_lossy(&data).to_string());
                }
                Err(e) => {
                    last_err = e.to_string();
                    std::thread::sleep(Duration::from_millis(100));
                }
            }
        }
        Err(last_err)
    })();
    let _ = child.kill();
    let _ = child.wait();
    let resp = result.expect("httpd responded");
    assert!(resp.contains("200 OK"), "{resp}");
    assert!(resp.contains("Hello from HAPL httpd!"), "{resp}");
}

#[test]
fn multi_module_project_builds_and_runs() {
    let bin = env!("CARGO_BIN_EXE_haplc");
    let src_proj = Path::new(env!("CARGO_MANIFEST_DIR")).join("../examples/multi");
    let dir = temp_dir("multi");
    // copy project (hapl.toml + src/) into temp dir
    copy_recursive(&src_proj, &dir).expect("copy multi project");
    let out = Command::new(bin)
        .arg("build")
        .current_dir(&dir)
        .output()
        .expect("haplc build multi");
    assert!(
        out.status.success(),
        "{} {}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let exe = dir.join("target/main");
    let (ok, out_s, _e, _c) = run(&exe, &[]);
    assert!(ok);
    assert_eq!(out_s, "total cents: 22000\n");
}

fn copy_recursive(src: &Path, dst: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(dst)?;
    for entry in std::fs::read_dir(src)? {
        let entry = entry?;
        let p = entry.path();
        if p.file_name()
            .map(|n| n == "target" || n == "hapl_build")
            .unwrap_or(false)
        {
            continue;
        }
        if p.is_dir() {
            copy_recursive(&p, &dst.join(p.file_name().unwrap()))?;
        } else {
            std::fs::copy(&p, dst.join(p.file_name().unwrap()))?;
        }
    }
    Ok(())
}

#[test]
fn bench_hapl_matches_c_baseline() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("../benchmarks/bench.hapl");
    let (ok, out, _e, _) = run(&exe, &["1"]);
    assert!(ok);
    // compile baseline.c with cc directly
    let dir = temp_dir("benchc");
    let baseline_src = Path::new(env!("CARGO_MANIFEST_DIR")).join("../benchmarks/baseline.c");
    let base_exe = dir.join("bench_c");
    let mut comp_cmd = Command::new("cc");
    if cfg!(windows) {
        comp_cmd.arg("-lws2_32");
    }
    let comp = comp_cmd
        .arg("-std=c17")
        .arg("-O2")
        .arg("-o")
        .arg(&base_exe)
        .arg(&baseline_src)
        .output()
        .expect("cc baseline");
    assert!(
        comp.status.success(),
        "{}",
        String::from_utf8_lossy(&comp.stderr)
    );
    let (ok2, out2, _, _) = run(&base_exe, &["1"]);
    assert!(ok2);
    assert_eq!(out, out2);
    assert_eq!(out, "fib=832040 sum=500000500000 vec=4999950000\n");
}

#[test]
fn datastructures_self_checks_pass() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("datastructures.hapl");
    let (ok, out, err, _c) = run(&exe, &[]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "all tests passed\n");
}

#[test]
fn resources_roundtrip_and_thread() {
    if !cc_available() {
        return;
    }
    let (_dir, exe) = build_example("resources.hapl");
    let fdir = temp_dir("resdata");
    let target = fdir.join("data.txt");
    let (ok, out, err, _c) = run(&exe, &[&target.display().to_string()]);
    assert!(ok, "stderr: {err}");
    assert_eq!(out, "fib=6765\nresources ok\n");
    assert_eq!(std::fs::read_to_string(&target).unwrap(), "resource-data");
}
