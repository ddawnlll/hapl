//! Hardening tests: mutation fuzzing (no panics), deep-nesting guards,
//! cross-toolchain differential runs, and generated-expression properties.

use haplc::parser::lex_and_parse;
use haplc::span::FileId;
use std::path::{Path, PathBuf};
use std::process::Command;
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
    let dir = std::env::temp_dir().join(format!("hapl_hard_{}_{}_{}", std::process::id(), tag, n));
    std::fs::create_dir_all(&dir).unwrap();
    dir
}

/// Tiny deterministic PRNG (LCG) — no external crates.
struct Rng(u64);
impl Rng {
    fn next(&mut self) -> u64 {
        self.0 = self
            .0
            .wrapping_mul(6364136223846793005)
            .wrapping_add(1442695040888963407);
        self.0 >> 33
    }
    fn below(&mut self, n: usize) -> usize {
        (self.next() % n as u64) as usize
    }
}

#[test]
fn mutated_corpus_never_panics_frontend() {
    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    let base = std::fs::read_to_string(manifest.join("../spec/corpus/a2-contracts-generics.hapl"))
        .unwrap();
    let mut rng = Rng(0xC0FFEE);
    for iter in 0..300 {
        let mut bytes = base.clone().into_bytes();
        let mutations = 1 + rng.below(8);
        for _ in 0..mutations {
            if bytes.is_empty() {
                break;
            }
            match rng.below(3) {
                0 => {
                    // flip a byte
                    let i = rng.below(bytes.len());
                    bytes[i] = b"{}()[]<>=!+-*/%\"#abcXYZ012 \n\t"[rng.below(28)];
                }
                1 => {
                    // delete a byte
                    let i = rng.below(bytes.len());
                    bytes.remove(i);
                }
                _ => {
                    // insert a byte
                    let i = rng.below(bytes.len());
                    bytes.insert(i, b"{}()abc012\"# "[rng.below(12)]);
                }
            }
        }
        let src = String::from_utf8_lossy(&bytes).to_string();
        // Must return (diagnostics or program), never panic.
        let (out, _interner, _lex) = lex_and_parse(&src, FileId(0));
        let _ = out.program.items.len();
        if iter == 299 {
            break;
        }
    }
}

#[test]
fn deep_nesting_is_diagnosed_not_crash() {
    // Parser frames are heavy; run on a large-stack thread (the driver
    // does the same in main).
    let handle = std::thread::Builder::new()
        .stack_size(64 * 1024 * 1024)
        .spawn(deep_nesting_inner)
        .expect("spawn deep test thread");
    handle.join().expect("deep nesting thread panicked");
}

fn deep_nesting_inner() {
    let parens = format!(
        "pub abstraction main of lambda() -> Int64 {{ {}1{} }}",
        "(".repeat(2000),
        ")".repeat(2000)
    );
    let (out, _i, lex) = lex_and_parse(&parens, FileId(0));
    let codes: Vec<&str> = lex
        .iter()
        .chain(out.diagnostics.iter())
        .map(|d| d.code)
        .collect();
    assert!(codes.contains(&"HAPL_PARSE_TOO_DEEP"), "{codes:?}");

    let unary = format!(
        "pub abstraction main of lambda() -> Int64 {{ {}1 }}",
        "-".repeat(5000)
    );
    let (out2, _i2, lex2) = lex_and_parse(&unary, FileId(0));
    let codes2: Vec<&str> = lex2
        .iter()
        .chain(out2.diagnostics.iter())
        .map(|d| d.code)
        .collect();
    assert!(codes2.contains(&"HAPL_PARSE_TOO_DEEP"), "{codes2:?}");

    // Moderate nesting still parses.
    let ok = format!(
        "pub abstraction main of lambda() -> Int64 {{ {}1{} }}",
        "(".repeat(50),
        ")".repeat(50)
    );
    let (out3, _i3, lex3) = lex_and_parse(&ok, FileId(0));
    assert!(lex3
        .iter()
        .chain(out3.diagnostics.iter())
        .all(|d| !d.has_error()));
}

fn gen_expr(rng: &mut Rng, depth: u32) -> (String, i64) {
    if depth == 0 || rng.below(3) == 0 {
        let v = rng.below(20) as i64;
        return (v.to_string(), v);
    }
    let (ls, lv) = gen_expr(rng, depth - 1);
    let (rs, rv) = gen_expr(rng, depth - 1);
    match rng.below(4) {
        0 => (format!("({ls} + {rs})"), lv + rv),
        1 => (format!("({ls} - {rs})"), lv - rv),
        2 => (format!("({ls} * {rs})"), lv * rv),
        _ => {
            // division: guard zero in the generated expected value
            if rv == 0 {
                (format!("({ls} * {rs})"), lv * rv)
            } else {
                (format!("({ls} / {rs})"), lv / rv)
            }
        }
    }
}

#[test]
fn generated_expressions_evaluate_correctly() {
    if !cc_available() {
        return;
    }
    // Build the interpreter example once.
    let dir = temp_dir("genexpr");
    let bin = env!("CARGO_BIN_EXE_haplc");
    let interp = Path::new(env!("CARGO_MANIFEST_DIR")).join("../examples/interpreter.hapl");
    let exe = dir.join("interp");
    let out = Command::new(bin)
        .arg("build")
        .arg(&interp)
        .arg("--out")
        .arg(&exe)
        .current_dir(&dir)
        .output()
        .expect("build interpreter");
    assert!(
        out.status.success(),
        "{}",
        String::from_utf8_lossy(&out.stderr)
    );

    let mut rng = Rng(42);
    for _ in 0..25 {
        let (src, expected) = gen_expr(&mut rng, 3);
        let run = Command::new(&exe)
            .arg(&src)
            .output()
            .expect("run interpreter");
        assert!(
            run.status.success(),
            "interp failed on {src}: {}",
            String::from_utf8_lossy(&run.stderr)
        );
        let got: i64 = String::from_utf8_lossy(&run.stdout)
            .trim()
            .parse()
            .expect("parse result");
        assert_eq!(got, expected, "expr: {src}");
    }
}

fn cc_available() -> bool {
    Command::new("cc")
        .arg("--version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

fn compiler_available(name: &str) -> bool {
    Command::new(name)
        .arg("--version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false)
}

#[test]
fn differential_cc_clang_o0_o2_same_output() {
    if !cc_available() {
        return;
    }
    let bin = env!("CARGO_BIN_EXE_haplc");
    let src = "from \"std/io\" use println\npub abstraction Seconds of Int64 opaque\n    operators {\n        + : (Seconds, Seconds) -> Seconds,\n    }\npub abstraction main of lambda() -> Int32 {\n    bind a: Seconds = Seconds.make(20)\n    bind b: Seconds = Seconds.make(22)\n    println((a + b).raw)\n    bind mut s: Int64 = 0\n    bind mut i: Int64 = 1\n    while i <= 100 { s += i\n        i += 1 }\n    println(s)\n    0\n}\n";
    let dir = temp_dir("diff");
    let src_path = dir.join("d.hapl");
    std::fs::write(&src_path, src).unwrap();
    let mut outputs = Vec::new();
    for (cc, opt) in [
        ("cc", "-O0"),
        ("cc", "-O2"),
        ("clang", "-O0"),
        ("clang", "-O2"),
        ("gcc", "-O2"),
    ] {
        if cfg!(windows) && cc == "clang" {
            continue; // Windows clang targets vary (MSVC ABI); cc/gcc cover GCC
        }
        if !compiler_available(cc) {
            continue;
        }
        let exe = dir.join(format!("d_{cc}_{opt}"));
        let out = Command::new(bin)
            .arg("build")
            .arg(&src_path)
            .arg("--out")
            .arg(&exe)
            .arg("--cc")
            .arg(cc)
            .arg(opt)
            .current_dir(&dir)
            .output()
            .expect("haplc build");
        assert!(
            out.status.success(),
            "{cc} {opt} build failed: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        let run = Command::new(&exe).output().expect("run");
        assert!(run.status.success(), "{cc} {opt} run failed");
        outputs.push(String::from_utf8_lossy(&run.stdout).to_string());
    }
    assert!(!outputs.is_empty());
    for o in &outputs {
        assert_eq!(o, &outputs[0]);
    }
    assert_eq!(outputs[0], "42\n5050\n");
}

fn sanitize_available() -> bool {
    // Some Windows mingw toolchains lack libasan/libubsan; probe instead
    // of failing the suite at link time.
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
fn sanitizer_runs_at_o0_and_o2_match() {
    if !cc_available() || !sanitize_available() {
        return;
    }
    let bin = env!("CARGO_BIN_EXE_haplc");
    let src = "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind mut v: Vec[Int64] = vec_new()\n    bind mut i: Int64 = 0\n    while i < 1000 { v.push(i)\n        i += 1 }\n    bind mut s: Int64 = 0\n    for x in v { s += x }\n    println(s)\n    0\n}\n";
    let dir = temp_dir("san");
    let src_path = dir.join("s.hapl");
    std::fs::write(&src_path, src).unwrap();
    let mut outputs = Vec::new();
    for opt in ["-O0", "-O2"] {
        let exe = dir.join(format!("s_{opt}"));
        let out = Command::new(bin)
            .arg("build")
            .arg(&src_path)
            .arg("--out")
            .arg(&exe)
            .arg(opt)
            .arg("--sanitize")
            .current_dir(&dir)
            .output()
            .expect("haplc build sanitize");
        assert!(
            out.status.success(),
            "sanitized build {opt} failed: {}",
            String::from_utf8_lossy(&out.stderr)
        );
        let run = Command::new(&exe)
            .env("ASAN_OPTIONS", "detect_leaks=0")
            .output()
            .expect("run sanitized");
        assert!(
            run.status.success(),
            "sanitized run {opt} failed: {}",
            String::from_utf8_lossy(&run.stderr)
        );
        assert!(
            String::from_utf8_lossy(&run.stderr).is_empty(),
            "sanitizer stderr not clean at {opt}"
        );
        outputs.push(String::from_utf8_lossy(&run.stdout).to_string());
    }
    assert_eq!(outputs[0], outputs[1]);
    assert_eq!(outputs[0], "499500\n");
}

#[test]
fn windows_cross_compile_produces_pe_executable() {
    // Cross-compile a hello-world (generated C + runtime) to a Windows PE
    // binary with mingw-w64 when available. This exercises the driver
    // build path with a non-host C compiler and proves the generated C +
    // runtime compile for the Windows target (link-level). Running the
    // PE requires Windows/Wine and is not claimed here.
    let cc = "x86_64-w64-mingw32-gcc";
    let available = std::process::Command::new(cc)
        .arg("--version")
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    if !available {
        return;
    }
    let bin = env!("CARGO_BIN_EXE_haplc");
    let dir = temp_dir("winx");
    let src = dir.join("hello.hapl");
    std::fs::write(
        &src,
        "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    println(\"hello from windows target\")\n    0\n}\n",
    )
    .unwrap();
    let exe = dir.join("hello.exe");
    let out = std::process::Command::new(bin)
        .arg("build")
        .arg(&src)
        .arg("--out")
        .arg(&exe)
        .arg("--cc")
        .arg(cc)
        .current_dir(&dir)
        .output()
        .expect("haplc build (mingw)");
    assert!(
        out.status.success(),
        "mingw cross-compile failed: {} {}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let bytes = std::fs::read(&exe).expect("exe exists");
    assert!(
        bytes.len() > 1024,
        "exe suspiciously small: {}",
        bytes.len()
    );
    assert_eq!(&bytes[0..2], b"MZ", "missing MZ PE header");
    let pe_off = u32::from_le_bytes(bytes[0x3c..0x40].try_into().unwrap()) as usize;
    assert_eq!(
        &bytes[pe_off..pe_off + 4],
        b"PE\0\0",
        "missing PE signature"
    );
}
