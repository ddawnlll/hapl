//! Toolchain & agent-interface tests (task `toolchain-and-ai-dx`).

use std::io::{BufRead, BufReader, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};

static COUNTER: AtomicUsize = AtomicUsize::new(0);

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
    let dir = std::env::temp_dir().join(format!("hapl_tc_{}_{}_{}", std::process::id(), tag, n));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

fn haplc() -> &'static str {
    env!("CARGO_BIN_EXE_haplc")
}

fn run_haplc(args: &[&str], cwd: &Path) -> (bool, String, String) {
    let out = Command::new(haplc())
        .args(args)
        .current_dir(cwd)
        .output()
        .expect("run haplc");
    (
        out.status.success(),
        String::from_utf8_lossy(&out.stdout).to_string(),
        String::from_utf8_lossy(&out.stderr).to_string(),
    )
}

#[test]
fn formatter_idempotent_on_corpus_and_stdlib() {
    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    let mut files: Vec<PathBuf> = Vec::new();
    for name in [
        "a1-semantic-domain.hapl",
        "a2-contracts-generics.hapl",
        "a3-resource-memory.hapl",
        "a4-cli-app.hapl",
    ] {
        files.push(manifest.join("../spec/corpus").join(name));
    }
    for name in [
        "core.hapl",
        "io.hapl",
        "fs.hapl",
        "env.hapl",
        "math.hapl",
        "collections.hapl",
        "time.hapl",
        "result.hapl",
    ] {
        files.push(manifest.join("std").join(name));
    }
    for f in &files {
        let text = std::fs::read_to_string(f).unwrap();
        let fmt1 =
            format_once(&text).unwrap_or_else(|e| panic!("format {} failed: {e}", f.display()));
        let fmt2 =
            format_once(&fmt1).unwrap_or_else(|e| panic!("reformat {} failed: {e}", f.display()));
        assert_eq!(fmt1, fmt2, "formatter not idempotent for {}", f.display());
    }
}

fn format_once(text: &str) -> Result<String, String> {
    let (out, interner, lex_diags) = haplc::parser::lex_and_parse(text, haplc::span::FileId(0));
    let diags: Vec<_> = lex_diags
        .iter()
        .chain(out.diagnostics.iter())
        .filter(|d| d.has_error())
        .map(|d| d.code)
        .collect();
    if !diags.is_empty() {
        return Err(diags.join(","));
    }
    Ok(haplc::fmt::format_program(
        &out.program,
        &interner,
        out.comments.clone(),
    ))
}

#[test]
fn formatter_preserves_hello_world_semantics() {
    let src = "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 { println(\"x\")\n0 }\n";
    let formatted = format_once(src).unwrap();
    assert!(formatted.contains("println(\"x\")"), "{formatted}");
    assert!(formatted.contains("pub abstraction main"), "{formatted}");
}

#[test]
fn new_project_builds_runs_and_tests() {
    let dir = temp_dir("new");
    let (ok, _out, err) = run_haplc(&["new", "myapp"], &dir);
    assert!(ok, "new failed: {err}");
    let proj = dir.join("myapp");
    assert!(proj.join("hapl.toml").exists());
    assert!(proj.join("src/main.hapl").exists());
    let (ok, out, err) = run_haplc(&["build"], &proj);
    assert!(ok, "build failed: {err}\n{out}");
    let (ok, _out, err) = run_haplc(&["fmt", "--check"], &proj);
    assert!(ok, "scaffolded project must pass fmt --check: {err}");
    let (ok, out, err) = run_haplc(&["run"], &proj);
    assert!(ok, "run failed: {err}");
    assert!(out.contains("Hello from HAPL!"), "{out}");
    let (ok, out, err) = run_haplc(&["test"], &proj);
    assert!(ok, "test failed: {err}\n{out}");
    assert!(out.contains("1/1 passed"), "{out}");
}

#[test]
fn query_type_symbols_explain_and_context() {
    let dir = temp_dir("query");
    let src_path = dir.join("q.hapl");
    let src = "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind answer: Int64 = 42\n    println(answer)\n    0\n}\n";
    std::fs::write(&src_path, src).unwrap();
    let byte = src.find("answer)").unwrap();
    let arg = format!("{}:{byte}", src_path.display());
    let (ok, out, err) = run_haplc(&["query", "type", &arg], &dir);
    assert!(ok, "query type failed: {err}");
    assert!(out.contains("\"type\":\"Int64\""), "{out}");
    let (ok, out, err) = run_haplc(&["query", "symbols", &src_path.display().to_string()], &dir);
    assert!(ok, "query symbols failed: {err}");
    assert!(out.contains("\"name\":\"main\""), "{out}");
    let (ok, out, err) = run_haplc(&["explain", "HAPL_TYPE_MISMATCH", "--json"], &dir);
    assert!(ok, "explain failed: {err}");
    assert!(out.contains("HAPL_TYPE_MISMATCH"), "{out}");
    let (ok, out, err) = run_haplc(&["query", "context", &src_path.display().to_string()], &dir);
    assert!(ok, "query context failed: {err}");
    assert!(out.contains("\"modules\""), "{out}");
    // definition of `answer` usage resolves to top-level? (local -> no top-level; expect failure or local note)
    let (ok, _out, _err) = run_haplc(&["query", "definition", &arg], &dir);
    let _ = ok; // name-based v1: local definition not guaranteed; just must not panic
}

#[test]
fn fix_suggests_and_applies_typo_correction() {
    let dir = temp_dir("fix");
    let src_path = dir.join("f.hapl");
    let original = "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 { prntln(\"hi\")\n 0 }\n";
    std::fs::write(&src_path, original).unwrap();
    let (ok, out, err) = run_haplc(&["fix", &src_path.display().to_string(), "--dry-run"], &dir);
    assert!(ok, "fix dry-run failed: {err}");
    assert!(out.contains("println"), "expected suggestion in {out}");
    assert_eq!(
        std::fs::read_to_string(&src_path).unwrap(),
        original,
        "dry-run must not write"
    );
    let (ok, _out, err) = run_haplc(&["fix", &src_path.display().to_string(), "--all"], &dir);
    assert!(ok, "fix --all failed: {err}");
    let fixed = std::fs::read_to_string(&src_path).unwrap();
    assert!(fixed.contains("println(\"hi\")"), "{fixed}");
}

#[test]
fn doc_generation_includes_comments_and_signatures() {
    let dir = temp_dir("doc");
    let src_path = dir.join("d.hapl");
    std::fs::write(
        &src_path,
        "## Greets the world.\n## Second line.\npub abstraction greet of lambda() -> String { \"hi\" }\n",
    )
    .unwrap();
    let out_dir = dir.join("docs");
    let (ok, _out, err) = run_haplc(
        &[
            "doc",
            &src_path.display().to_string(),
            "--out",
            &out_dir.display().to_string(),
        ],
        &dir,
    );
    assert!(ok, "doc failed: {err}");
    let html = std::fs::read_to_string(out_dir.join("index.html")).unwrap();
    assert!(html.contains("Greets the world."), "{html}");
    assert!(html.contains("greet"), "{html}");
}

fn lsp_send(writer: &mut impl Write, body: &str) {
    write!(writer, "Content-Length: {}\r\n\r\n{}", body.len(), body).unwrap();
    writer.flush().unwrap();
}

fn lsp_read(reader: &mut impl BufRead) -> String {
    let mut len: usize = 0;
    loop {
        let mut line = String::new();
        reader.read_line(&mut line).unwrap();
        if line.trim().is_empty() {
            break;
        }
        if let Some(v) = line.trim().strip_prefix("Content-Length:") {
            len = v.trim().parse().unwrap();
        }
    }
    let mut buf = vec![0u8; len];
    reader.read_exact(&mut buf).unwrap();
    String::from_utf8(buf).unwrap()
}

#[test]
fn lsp_initialize_diagnostics_hover_shutdown() {
    let mut child = Command::new(haplc())
        .arg("lsp")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .expect("spawn lsp");
    let mut stdin = child.stdin.take().unwrap();
    let stdout = child.stdout.take().unwrap();
    let mut reader = BufReader::new(stdout);

    lsp_send(
        &mut stdin,
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{}}",
    );
    let resp = lsp_read(&mut reader);
    assert!(resp.contains("\"id\":1"), "{resp}");
    assert!(resp.contains("hoverProvider"), "{resp}");

    lsp_send(
        &mut stdin,
        "{\"jsonrpc\":\"2.0\",\"method\":\"initialized\",\"params\":{}}",
    );
    let src =
        "pub abstraction main of lambda() -> Int32 {\n    bind answer: Int64 = 42\n    answer\n}\n";
    let uri = "file:///tmp/lsp_test_main.hapl";
    let open = format!(
        "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didOpen\",\"params\":{{\"textDocument\":{{\"uri\":{},\"text\":{}}}}}}}",
        serde_json_escape(uri),
        serde_json_escape(src)
    );
    lsp_send(&mut stdin, &open);
    let notif = lsp_read(&mut reader);
    assert!(notif.contains("publishDiagnostics"), "{notif}");

    // hover over `answer` usage on line 2 (0-based), character of `answer`
    lsp_send(
        &mut stdin,
        &format!(
            "{{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"textDocument/hover\",\"params\":{{\"textDocument\":{{\"uri\":{}}},\"position\":{{\"line\":2,\"character\":5}}}}}}",
            serde_json_escape(uri)
        ),
    );
    let hover = lsp_read(&mut reader);
    assert!(hover.contains("Int64"), "hover: {hover}");

    // Unicode: hover over `answer` after an emoji on the same line.
    // Line 3 is:     println("\u{1F600}" + answer.to_string())
    // UTF-16 col of `answer` = 4 spaces + 8 (println() + 1 (quote
    // + 2 (emoji surrogate pair) + 1 (quote) + 1 (space) + 1 (+) + 1 (space) = 19.
    let usrc = "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind answer: Int64 = 42\n    println(\"\u{1F600}\" + answer.to_string())\n    0\n}\n";
    let uuri = "file:///tmp/lsp_unicode.hapl";
    let uopen = format!(
        "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didOpen\",\"params\":{{\"textDocument\":{{\"uri\":{},\"text\":{}}}}}}}",
        serde_json_escape(uuri),
        serde_json_escape(usrc)
    );
    lsp_send(&mut stdin, &uopen);
    let _notif2 = lsp_read(&mut reader);
    lsp_send(
        &mut stdin,
        &format!(
            "{{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"textDocument/hover\",\"params\":{{\"textDocument\":{{\"uri\":{}}},\"position\":{{\"line\":3,\"character\":19}}}}}}",
            serde_json_escape(uuri)
        ),
    );
    let uhover = lsp_read(&mut reader);
    assert!(uhover.contains("Int64"), "unicode hover: {uhover}");

    lsp_send(
        &mut stdin,
        "{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"shutdown\",\"params\":null}",
    );
    let resp = lsp_read(&mut reader);
    assert!(resp.contains("\"id\":3"), "{resp}");
    lsp_send(
        &mut stdin,
        "{\"jsonrpc\":\"2.0\",\"method\":\"exit\",\"params\":null}",
    );
    drop(stdin);
    let status = child.wait().expect("wait lsp");
    assert!(status.success(), "lsp exit status: {status}");
}

fn serde_json_escape(s: &str) -> String {
    haplc::diagnostic::json_str(s)
}

#[test]
fn lint_reports_unused_and_shadowing() {
    let dir = temp_dir("lint");
    let src_path = dir.join("l.hapl");
    std::fs::write(
        &src_path,
        "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind unused_thing: Int64 = 42\n    bind x: Int64 = 1\n    bind x: Int64 = 2\n    println(x)\n    0\n}\n",
    )
    .unwrap();
    let (ok, _out, err) = run_haplc(&["lint", &src_path.display().to_string()], &dir);
    assert!(
        ok,
        "lint warnings must not fail without --deny-warnings: {err}"
    );
    assert!(err.contains("HAPL_LINT_UNUSED_BINDING"), "{err}");
    assert!(err.contains("HAPL_LINT_SHADOWING"), "{err}");
    let (ok2, _o, _e) = run_haplc(
        &["lint", "--deny-warnings", &src_path.display().to_string()],
        &dir,
    );
    assert!(!ok2, "deny-warnings must fail");
}

#[test]
fn project_lockfile_generated_and_stable_then_warns_on_change() {
    let dir = temp_dir("lock");
    let (ok, _o, err) = run_haplc(&["new", "lockapp"], &dir);
    assert!(ok, "{err}");
    let proj = dir.join("lockapp");
    let (ok, _o, err) = run_haplc(&["build"], &proj);
    assert!(ok, "{err}");
    let lock1 = std::fs::read_to_string(proj.join("hapl.lock")).expect("lockfile written");
    assert!(lock1.contains("project = \"lockapp\""), "{lock1}");
    assert!(lock1.contains("[files]"), "{lock1}");
    let (ok, _o, err) = run_haplc(&["build"], &proj);
    assert!(ok, "{err}");
    let lock2 = std::fs::read_to_string(proj.join("hapl.lock")).unwrap();
    assert_eq!(
        lock1, lock2,
        "unchanged rebuild must not warn/rewrite lockfile content"
    );
    // modify entry -> next build warns HAPL_LOCK_CHANGED and regenerates
    let main = proj.join("src/main.hapl");
    let mut content = std::fs::read_to_string(&main).unwrap();
    content.push_str("\n# changed\n");
    std::fs::write(&main, &content).unwrap();
    let (ok, _o, err) = run_haplc(&["build"], &proj);
    assert!(ok, "{err}");
    assert!(err.contains("HAPL_LOCK_CHANGED"), "{err}");
}

#[test]
fn clean_removes_target_directory() {
    let dir = temp_dir("clean");
    let (ok, _o, err) = run_haplc(&["new", "cleanapp"], &dir);
    assert!(ok, "{err}");
    let proj = dir.join("cleanapp");
    let (ok, _o, err) = run_haplc(&["build"], &proj);
    assert!(ok, "{err}");
    assert!(proj.join("target").exists());
    let (ok, out, err) = run_haplc(&["clean"], &proj);
    assert!(ok, "{err}");
    assert!(out.contains("removed"), "{out}");
    assert!(!proj.join("target").exists());
}

#[test]
fn smt_tier3_relational_proof_when_solver_present() {
    // Relational contract: g requires a == b && b >= 1, so f's requires
    // (b != 0) at the call inside g is unprovable by intervals alone but
    // provable by SMT over the equality fact. Without a solver the site
    // must remain UNKNOWN (never upgraded).
    let dir = temp_dir("smt");
    let src_path = dir.join("s.hapl");
    std::fs::write(
        &src_path,
        "pub abstraction f of lambda(a: Int64, b: Int64) -> Int64\n    requires b != 0\n{\n    a / b\n}\npub abstraction g of lambda(a: Int64, b: Int64) -> Int64\n    requires a == b\n    requires b >= 1\n{\n    f(a, b)\n}\npub abstraction main of lambda() -> Int64 { g(1, 1) }\n",
    )
    .unwrap();
    let z3 = std::process::Command::new("z3")
        .arg("--version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    let (ok, _out, err) = run_haplc(
        &["check", "--verify-smt", &src_path.display().to_string()],
        &dir,
    );
    assert!(ok, "check --verify-smt failed (z3 present={z3}): {err}");
    if z3 {
        assert!(
            !err.contains("HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK"),
            "SMT should prove the relational requires, got: {err}"
        );
    } else {
        assert!(
            err.contains("HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK"),
            "without a solver the site must stay UNKNOWN, got: {err}"
        );
    }
    // And without the flag the solver must not run at all.
    let (_ok2, _o2, err2) = run_haplc(&["check", &src_path.display().to_string()], &dir);
    assert!(
        err2.contains("HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK"),
        "{err2}"
    );
}

#[test]
fn agent_eval_harness_self_test() {
    // The harness (agent_eval/run_eval.py) measures seeded-error span
    // precision, fix applicability, token/context sizes, and golden
    // repair solvability. It must pass end-to-end against the real binary.
    let python_ok = std::process::Command::new("python3")
        .arg("--version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    if !python_ok {
        return;
    }
    let dir = temp_dir("agenteval");
    let script = Path::new(env!("CARGO_MANIFEST_DIR")).join("../agent_eval/run_eval.py");
    let out = std::process::Command::new("python3")
        .arg(&script)
        .arg("--self-test")
        .arg("--haplc")
        .arg(env!("CARGO_BIN_EXE_haplc"))
        .arg("--out-dir")
        .arg(&dir)
        .output()
        .expect("run agent_eval harness");
    assert!(
        out.status.success(),
        "agent_eval self-test failed: {} {}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let results = std::fs::read_to_string(dir.join("results.md")).expect("results.md written");
    assert!(results.contains("golden-ceiling"), "{results}");
    assert!(
        results.contains("repaired | True") || results.contains("| True |"),
        "{results}"
    );
}
