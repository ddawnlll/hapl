//! haplc driver.
//!
//! Commands: `check` (full pipeline, structured diagnostics),
//! `emit-c` (write generated C + runtime to a directory),
//! `build` (emit C and compile it with a stock C toolchain to a native
//! executable). See ../spec/07-tooling-and-diagnostics.md and ../PLAN.md
//! for the roadmap (project manifests, multi-module compilation, LSP...).

use haplc::diagnostic::{render_json_document, Diagnostic, Severity};
use haplc::mlir::MirProgram;
use haplc::pipeline::collect_exprs;
use haplc::span::SourceMap;
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};

const VERSION: &str = "0.1.0";

const HELP: &str = "\
haplc — HAPL compiler (Rust implementation)

Usage:
  haplc --version
  haplc new <name> | haplc init
  haplc check [<file.hapl>] [--json] [--verify-smt]  (in a project: checks its entry)
  haplc emit-c <file.hapl> [--out <dir>]
  haplc build [<file.hapl>] [--release] [--out <exe>] [--cc <compiler>] [-O0|-O2|-Os]
              [--sanitize] [--freestanding] [--nostdlib] [--verify-smt]
  haplc run [<file.hapl>] [-- <args…>]
  haplc test [<file.hapl>] [--json]
  haplc fmt [--check] [<files…>]
  haplc query type|symbols|definition|references|contract|context <file.hapl>[:<byte>] [name]
  haplc explain <CODE> [--json]
  haplc fix <file.hapl> [--dry-run|--safe|--all]
  haplc doc [<file.hapl>] [--out <dir>]
  haplc lsp

Flags:
  --json          Emit diagnostics as a single JSON document (schema: 1)
  --out <path>    Output directory (emit-c, default: hapl_build)
                  or executable path (build, default: <file-stem>)
  --cc <cmd>      C compiler to invoke (default: $CC or cc; MSVC `cl` supported)
  --sanitize      Build with AddressSanitizer + UndefinedBehaviorSanitizer
  --freestanding  Compile with -DHAPL_FREESTANDING (static arena, no libc I/O)
  --nostdlib      Link without the default C runtime (kernel linking; you supply the entry point)

Status: lex/parse/resolve/typecheck/contracts/memory/MLIR/C-backend implemented
for single-file modules (see ../PLAN.md). The legacy OCaml compiler is preserved under
compiler/legacy/ocaml/ (historical only; not built — see its README-LEGACY.md).
";

fn main() -> ExitCode {
    // Run on a large-stack thread: recursive-descent parsing/checking of
    // deeply nested (but under-limit) inputs needs more than the default
    // main-thread stack on some platforms.
    let handle = std::thread::Builder::new()
        .stack_size(64 * 1024 * 1024)
        .spawn(real_main);
    match handle {
        Ok(h) => match h.join() {
            Ok(code) => code,
            Err(_) => ExitCode::FAILURE,
        },
        Err(_) => real_main(),
    }
}

fn real_main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        Some("--version") | Some("-V") | Some("version") => {
            println!("haplc {VERSION}");
            ExitCode::SUCCESS
        }
        Some("--help") | Some("-h") | Some("help") | None => {
            print!("{HELP}");
            ExitCode::SUCCESS
        }
        Some("check") => run_check(&args[1..]),
        Some("emit-c") => run_emit_c(&args[1..]),
        Some("build") => cmd_build_project(&args[1..]),
        Some("new") => cmd_new(&args[1..]),
        Some("init") => cmd_init(&args[1..]),
        Some("run") => cmd_run(&args[1..]),
        Some("test") => cmd_test(&args[1..]),
        Some("fmt") => cmd_fmt(&args[1..]),
        Some("query") => cmd_query(&args[1..]),
        Some("explain") => cmd_explain(&args[1..]),
        Some("fix") => cmd_fix(&args[1..]),
        Some("doc") => cmd_doc(&args[1..]),
        Some("lsp") => haplc::lsp::run_stdio(),
        Some("lint") => cmd_lint(&args[1..]),
        Some("clean") => cmd_clean(&args[1..]),
        Some(other) => {
            eprintln!("error: unknown command '{other}'\n\n{HELP}");
            ExitCode::FAILURE
        }
    }
}

/// Full pipeline for one file: lex/parse → resolve → typecheck →
/// contracts (full, with sites) → HLIR → memory → MLIR.
/// Stages stop at the first stage with errors. Returns diagnostics and,
/// on success, the MLIR program.
fn run_pipeline(path: &str, sources: &mut SourceMap) -> (Vec<Diagnostic>, Option<MirProgram>) {
    let full = haplc::pipeline::run_pipeline_full(path, sources);
    (full.diags, full.mir)
}

fn print_diags(diags: &[Diagnostic], sources: &SourceMap, json: bool) {
    if json {
        println!("{}", render_json_document(diags, sources));
    } else {
        for d in diags {
            eprintln!("{}", d.to_human(sources));
        }
    }
}

fn run_check(args: &[String]) -> ExitCode {
    apply_smt_flag(args);
    let json = args.iter().any(|a| a == "--json");
    let file = args.iter().find(|a| !a.starts_with('-'));
    let mut sources = SourceMap::new();
    let (mut diags, mir) = match file {
        None => (
            vec![Diagnostic::error(
                "HAPL_CLI_USAGE",
                "check requires a <file.hapl> argument",
            )],
            None,
        ),
        Some(path) => run_pipeline(path, &mut sources),
    };
    if mir.is_some() {
        let mut d = Diagnostic::error(
            "HAPL_NOTE_CODEGEN_AVAILABLE",
            "all compiler phases passed (lex/parse/resolve/typecheck/contracts/memory/MLIR); use `emit-c` or `build` to generate C",
        );
        d.severity = Severity::Warning;
        diags.push(d);
    }
    let has_error = diags.iter().any(Diagnostic::has_error);
    print_diags(&diags, &sources, json);
    if has_error {
        ExitCode::FAILURE
    } else {
        ExitCode::SUCCESS
    }
}

/// Positional arguments skipping values consumed by --out/--cc/--out-dir.
fn positional_args(args: &[String]) -> Vec<String> {
    let mut out = Vec::new();
    let mut i = 0;
    while i < args.len() {
        let a = &args[i];
        if a == "--out" || a == "--cc" || a == "--out-dir" {
            i += 2;
            continue;
        }
        if !a.starts_with('-') {
            out.push(a.clone());
        }
        i += 1;
    }
    out
}

fn apply_smt_flag(args: &[String]) {
    if args.iter().any(|a| a == "--verify-smt") {
        std::env::set_var("HAPL_VERIFY_SMT", "1");
    }
}

fn flag_value(args: &[String], flag: &str) -> Option<String> {
    args.windows(2).find(|w| w[0] == flag).map(|w| w[1].clone())
}

fn module_stem(path: &str) -> String {
    Path::new(path)
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "main".into())
}

fn write_emit_out(mir: &MirProgram, stem: &str, out_dir: &Path) -> Result<Vec<PathBuf>, String> {
    std::fs::create_dir_all(out_dir)
        .map_err(|e| format!("cannot create {}: {e}", out_dir.display()))?;
    let file_stem = haplc::mlir::sanitize(stem);
    let files = haplc::cgen::emit_program_modules(mir, &file_stem);
    let mut sources: Vec<PathBuf> = Vec::new();
    for (name, content) in &files {
        let path = out_dir.join(name);
        std::fs::write(&path, content)
            .map_err(|e| format!("cannot write {}: {e}", path.display()))?;
        if name.ends_with(".c") {
            sources.push(path);
        }
    }
    std::fs::write(out_dir.join("hapl_runtime.h"), haplc::cgen::RUNTIME_H)
        .map_err(|e| format!("cannot write runtime header: {e}"))?;
    std::fs::write(out_dir.join("hapl_runtime.c"), haplc::cgen::RUNTIME_C)
        .map_err(|e| format!("cannot write runtime source: {e}"))?;
    Ok(sources)
}

fn run_emit_c(args: &[String]) -> ExitCode {
    apply_smt_flag(args);
    let file = positional_args(args).into_iter().next();
    let out_dir = flag_value(args, "--out").unwrap_or_else(|| "hapl_build".into());
    let mut sources = SourceMap::new();
    let Some(path) = file else {
        eprintln!("error[HAPL_CLI_USAGE]: emit-c requires a <file.hapl> argument");
        return ExitCode::FAILURE;
    };
    let (diags, mir) = run_pipeline(&path, &mut sources);
    print_diags(&diags, &sources, false);
    let Some(mir) = mir else {
        return ExitCode::FAILURE;
    };
    let stem = module_stem(&path);
    match write_emit_out(&mir, &stem, Path::new(&out_dir)) {
        Ok(paths) => {
            for pth in &paths {
                println!("{}", pth.display());
            }
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("error[HAPL_IO_WRITE_FAILED]: {e}");
            ExitCode::FAILURE
        }
    }
}

// ---------- project manifests & toolchain commands (task 8) ----------

#[derive(Clone, Debug)]
struct Manifest {
    name: String,
    version: String,
    entry: String,
    opt_dev: String,
    opt_release: String,
}

#[allow(clippy::result_large_err)]
fn parse_manifest(text: &str, path: &Path) -> Result<Manifest, Diagnostic> {
    let mut m = Manifest {
        name: path
            .parent()
            .and_then(|p| p.file_name())
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_else(|| "hapl-app".into()),
        version: "0.1.0".into(),
        entry: "src/main.hapl".into(),
        opt_dev: "0".into(),
        opt_release: "2".into(),
    };
    let mut section = String::new();
    for (i, raw) in text.lines().enumerate() {
        let line = raw.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if line.starts_with('[') && line.ends_with(']') {
            section = line.trim_matches(|c| c == '[' || c == ']').to_string();
            continue;
        }
        let Some((k, v)) = line.split_once('=') else {
            return Err(Diagnostic::error(
                "HAPL_CLI_MANIFEST",
                format!(
                    "{}:{}: expected key = value in hapl.toml",
                    path.display(),
                    i + 1
                ),
            ));
        };
        let key = k.trim();
        let mut val = v.trim().to_string();
        if val.starts_with('"') && val.ends_with('"') && val.len() >= 2 {
            val = val[1..val.len() - 1].to_string();
        }
        match (section.as_str(), key) {
            ("project", "name") => m.name = val,
            ("project", "version") => m.version = val,
            ("project", "entry") => m.entry = val,
            ("profile.dev", "opt") => m.opt_dev = val,
            ("profile.release", "opt") => m.opt_release = val,
            _ => {}
        }
    }
    Ok(m)
}

fn find_project(start: &Path) -> Option<(PathBuf, Manifest)> {
    let mut dir = if start.is_file() {
        start.parent()?.to_path_buf()
    } else {
        start.to_path_buf()
    };
    loop {
        let cand = dir.join("hapl.toml");
        if cand.is_file() {
            let text = std::fs::read_to_string(&cand).ok()?;
            let m = parse_manifest(&text, &cand).ok()?;
            return Some((dir, m));
        }
        if !dir.pop() {
            return None;
        }
    }
}

struct Target {
    entry: PathBuf,
    root: Option<PathBuf>,
    manifest: Option<Manifest>,
}

#[allow(clippy::result_large_err)]
fn resolve_target(file_arg: Option<&str>) -> Result<Target, Diagnostic> {
    if let Some(f) = file_arg {
        return Ok(Target {
            entry: PathBuf::from(f),
            root: None,
            manifest: None,
        });
    }
    let cwd = std::env::current_dir().map_err(|e| {
        Diagnostic::error(
            "HAPL_CLI_USAGE",
            format!("cannot determine current directory: {e}"),
        )
    })?;
    match find_project(&cwd) {
        Some((root, m)) => {
            let entry = root.join(&m.entry);
            Ok(Target { entry, root: Some(root), manifest: Some(m) })
        }
        None => Err(Diagnostic::error(
            "HAPL_CLI_USAGE",
            "no <file.hapl> argument and no hapl.toml found in this directory or parents (use `haplc new <name>` to scaffold a project)",
        )),
    }
}

fn scaffold(dir: &Path, name: &str) -> Result<(), String> {
    if dir.join("hapl.toml").exists() {
        return Err(format!(
            "{} already exists (hapl.toml present)",
            dir.display()
        ));
    }
    std::fs::create_dir_all(dir.join("src")).map_err(|e| e.to_string())?;
    std::fs::create_dir_all(dir.join("tests")).map_err(|e| e.to_string())?;
    let toml = format!("[project]\nname = \"{name}\"\nversion = \"0.1.0\"\nentry = \"src/main.hapl\"\n\n[profile.dev]\nopt = \"0\"\n\n[profile.release]\nopt = \"2\"\n");
    std::fs::write(dir.join("hapl.toml"), toml).map_err(|e| e.to_string())?;
    std::fs::write(
        dir.join("src/main.hapl"),
        "from \"std/io\" use println\n\npub abstraction main of lambda() -> Int32 {\n    println(\"Hello from HAPL!\")\n    0\n}\n",
    )
    .map_err(|e| e.to_string())?;
    std::fs::write(
        dir.join("tests/smoke_test.hapl"),
        "from \"std/io\" use println\n\npub abstraction main of lambda() -> Int32 {\n    println(\"smoke ok\")\n    0\n}\n",
    )
    .map_err(|e| e.to_string())?;
    std::fs::write(
        dir.join("README.md"),
        format!("# {name}\n\nA HAPL project.\n\n```bash\nhaplc build            # build (dev profile)\nhaplc build --release    # build (release profile)\nhaplc run -- arg1        # run with arguments\nhaplc test               # run tests/*_test.hapl\n```\n"),
    )
    .map_err(|e| e.to_string())?;
    Ok(())
}

fn cmd_new(args: &[String]) -> ExitCode {
    let Some(name) = args.first() else {
        eprintln!("error[HAPL_CLI_USAGE]: `new` requires a project name");
        return ExitCode::FAILURE;
    };
    let dir = Path::new(name);
    let proj_name = dir
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| name.to_string());
    match scaffold(dir, &proj_name) {
        Ok(()) => {
            println!("created {}", dir.display());
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("error[HAPL_CLI_EXISTS]: {e}");
            ExitCode::FAILURE
        }
    }
}

fn cmd_init(_args: &[String]) -> ExitCode {
    let cwd = match std::env::current_dir() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("error[HAPL_CLI_USAGE]: {e}");
            return ExitCode::FAILURE;
        }
    };
    let name = cwd
        .file_name()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "hapl-app".into());
    match scaffold(&cwd, &name) {
        Ok(()) => {
            println!("initialized {}", cwd.display());
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("error[HAPL_CLI_EXISTS]: {e}");
            ExitCode::FAILURE
        }
    }
}

struct BuildOpts {
    cc: String,
    opt: String,
    sanitize: bool,
    freestanding: bool,
    nostdlib: bool,
}

fn build_exe(
    entry: &Path,
    out_exe: &Path,
    out_dir: &Path,
    opts: &BuildOpts,
    sources: &mut SourceMap,
) -> Result<PathBuf, Vec<Diagnostic>> {
    let cc = opts.cc.as_str();
    let opt = opts.opt.as_str();
    let sanitize = opts.sanitize;
    let freestanding = opts.freestanding;
    let nostdlib = opts.nostdlib;
    let entry_s = entry.display().to_string();
    let (diags, mir) = run_pipeline(&entry_s, sources);
    if diags.iter().any(Diagnostic::has_error) {
        return Err(diags);
    }
    let mir = match mir {
        Some(m) => m,
        None => return Err(diags),
    };
    if !mir.has_main {
        let mut d = diags;
        d.push(Diagnostic::error(
            "HAPL_BACKEND_NO_MAIN",
            "no `main` function found; build requires pub abstraction main of lambda() -> Int32 (or -> Void)",
        ));
        return Err(d);
    }
    let stem = entry
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "main".into());
    let source_paths = write_emit_out(&mir, &stem, out_dir)
        .map_err(|e| vec![Diagnostic::error("HAPL_IO_WRITE_FAILED", e)])?;
    let runtime_c = out_dir.join("hapl_runtime.c");
    let is_cl = cc.contains("cl") && !cc.contains("clang");
    let mut cmd = Command::new(cc);
    if is_cl {
        if sanitize || freestanding {
            return Err(vec![Diagnostic::error(
                "HAPL_CLI_USAGE",
                "--sanitize/--freestanding are not supported with MSVC cl",
            )]);
        }
        cmd.arg("/std:c17")
            .arg("/W4")
            .arg("/WX")
            .arg(if opt == "-O0" { "/Od" } else { "/O2" });
        cmd.arg(format!("/Fe:{}", out_exe.display()));
        cmd.args(&source_paths).arg(&runtime_c);
        if nostdlib {
            cmd.arg("/NODEFAULTLIB");
        }
        cmd.arg("ws2_32.lib");
    } else {
        cmd.arg("-std=c17")
            .arg(opt)
            .arg("-Wall")
            .arg("-Wextra")
            .arg("-Werror")
            .arg("-Wpedantic");
        if freestanding {
            cmd.arg("-DHAPL_FREESTANDING");
            cmd.arg("-fno-stack-protector");
            cmd.arg("-fno-builtin");
            if !cfg!(target_os = "macos") {
                cmd.arg("-fno-stack-clash-protection");
            }
        }
        if sanitize {
            cmd.arg("-fsanitize=address,undefined")
                .arg("-fno-sanitize-recover=all");
        }
        if nostdlib {
            cmd.arg("-nostdlib");
            cmd.arg("-DHAPL_NOSTDLIB_ENTRY");
            cmd.arg("-static");
            if cfg!(target_os = "macos") {
                cmd.arg("-e");
                cmd.arg("_start");
            }
        }
        cmd.arg("-o").arg(out_exe);
        cmd.args(&source_paths).arg(&runtime_c);
        if !nostdlib {
            cmd.arg("-lm");
        }
        if !freestanding && !nostdlib {
            cmd.arg("-pthread");
        }
        if cc.contains("mingw") || cfg!(windows) {
            cmd.arg("-lws2_32");
        }
    }
    match cmd.status() {
        Ok(s) if s.success() => {
            if nostdlib && cfg!(target_os = "macos") {
                // arm64 Mach-O requires a signature to execute; ad-hoc sign
                // the static nostdlib binary so dyld/kernel accepts it.
                let _ = Command::new("codesign")
                    .arg("--force")
                    .arg("--sign")
                    .arg("-")
                    .arg(out_exe)
                    .status();
            }
            update_lockfile(entry, sources);
            Ok(out_exe.to_path_buf())
        }
        Ok(s) => Err(vec![Diagnostic::error(
            "HAPL_C_BUILD_FAILED",
            format!("C compiler exited with {s}"),
        )]),
        Err(e) => Err(vec![Diagnostic::error(
            "HAPL_C_COMPILER_NOT_FOUND",
            format!("cannot run '{cc}': {e}"),
        )]),
    }
}

fn profile_opt(manifest: &Option<Manifest>, release: bool, args: &[String]) -> String {
    if let Some(o) = args.iter().find(|a| a.starts_with("-O")) {
        return o.clone();
    }
    let raw = manifest.as_ref().map(|m| {
        if release {
            m.opt_release.clone()
        } else {
            m.opt_dev.clone()
        }
    });
    match raw.as_deref() {
        Some("0") => "-O0".into(),
        Some("2") => "-O2".into(),
        Some("s") => "-Os".into(),
        Some(other) if other.starts_with('-') => other.to_string(),
        _ => {
            if release {
                "-O2".into()
            } else {
                "-O0".into()
            }
        }
    }
}

fn cmd_build_project(args: &[String]) -> ExitCode {
    apply_smt_flag(args);
    let file = positional_args(args).into_iter().next();
    let target = match resolve_target(file.as_deref()) {
        Ok(t) => t,
        Err(d) => {
            eprintln!("{}", d.to_human(&SourceMap::new()));
            return ExitCode::FAILURE;
        }
    };
    let release = args.iter().any(|a| a == "--release");
    let opt = profile_opt(&target.manifest, release, args);
    let cc = flag_value(args, "--cc")
        .or_else(|| std::env::var("CC").ok())
        .unwrap_or_else(|| "cc".into());
    let sanitize = args.iter().any(|a| a == "--sanitize");
    let freestanding = args.iter().any(|a| a == "--freestanding");
    let nostdlib = args.iter().any(|a| a == "--nostdlib");
    let stem = target
        .entry
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "main".into());
    let (out_dir, out_exe) = match (&target.root, flag_value(args, "--out")) {
        (Some(root), Some(o)) => (root.join("target"), PathBuf::from(o)),
        (Some(root), None) => (root.join("target"), root.join("target").join(&stem)),
        (None, Some(o)) => (PathBuf::from("hapl_build"), PathBuf::from(o)),
        (None, None) => (PathBuf::from("hapl_build"), PathBuf::from(&stem)),
    };
    let mut sources = SourceMap::new();
    match build_exe(
        &target.entry,
        &out_exe,
        &out_dir,
        &BuildOpts {
            cc: cc.clone(),
            opt: opt.clone(),
            sanitize,
            freestanding,
            nostdlib,
        },
        &mut sources,
    ) {
        Ok(p) => {
            println!("{}", p.display());
            ExitCode::SUCCESS
        }
        Err(diags) => {
            print_diags(&diags, &sources, false);
            ExitCode::FAILURE
        }
    }
}

fn cmd_run(args: &[String]) -> ExitCode {
    apply_smt_flag(args);
    let (file_args, run_args): (Vec<String>, Vec<String>) =
        match args.iter().position(|a| a == "--") {
            Some(i) => (args[..i].to_vec(), args[i + 1..].to_vec()),
            None => (args.to_vec(), Vec::new()),
        };
    let file = positional_args(&file_args).into_iter().next();
    let target = match resolve_target(file.as_deref()) {
        Ok(t) => t,
        Err(d) => {
            eprintln!("{}", d.to_human(&SourceMap::new()));
            return ExitCode::FAILURE;
        }
    };
    let opt = profile_opt(&target.manifest, false, &file_args);
    let cc = flag_value(&file_args, "--cc")
        .or_else(|| std::env::var("CC").ok())
        .unwrap_or_else(|| "cc".into());
    let stem = target
        .entry
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "main".into());
    let (out_dir, out_exe) = match &target.root {
        Some(root) => (root.join("target"), root.join("target").join(&stem)),
        None => (PathBuf::from("hapl_build"), PathBuf::from(&stem)),
    };
    let mut sources = SourceMap::new();
    match build_exe(
        &target.entry,
        &out_exe,
        &out_dir,
        &BuildOpts {
            cc: cc.clone(),
            opt: opt.clone(),
            sanitize: false,
            freestanding: false,
            nostdlib: false,
        },
        &mut sources,
    ) {
        Ok(exe) => match Command::new(&exe).args(&run_args).status() {
            Ok(s) => s
                .code()
                .map(|c| ExitCode::from(c as u8))
                .unwrap_or(ExitCode::FAILURE),
            Err(e) => {
                eprintln!(
                    "error[HAPL_CLI_RUN_FAILED]: cannot run {}: {e}",
                    exe.display()
                );
                ExitCode::FAILURE
            }
        },
        Err(diags) => {
            print_diags(&diags, &sources, false);
            ExitCode::FAILURE
        }
    }
}

fn collect_hapl_files(dir: &Path, pred: &dyn Fn(&Path) -> bool, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    let mut entries: Vec<PathBuf> = rd.filter_map(|e| e.ok().map(|e| e.path())).collect();
    entries.sort();
    for p in entries {
        if p.is_dir() {
            collect_hapl_files(&p, pred, out);
        } else if p.extension().map(|e| e == "hapl").unwrap_or(false) && pred(&p) {
            out.push(p);
        }
    }
}

fn cmd_test(args: &[String]) -> ExitCode {
    apply_smt_flag(args);
    let json = args.iter().any(|a| a == "--json");
    let file = args.iter().find(|a| !a.starts_with('-'));
    let mut files: Vec<PathBuf> = Vec::new();
    let mut root: Option<PathBuf> = None;
    if let Some(f) = file {
        files.push(PathBuf::from(f));
    } else {
        let cwd = std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
        match find_project(&cwd) {
            Some((r, _m)) => {
                collect_hapl_files(&r.join("tests"), &|_| true, &mut files);
                collect_hapl_files(
                    &r.join("src"),
                    &|p| {
                        p.file_name()
                            .map(|n| n.to_string_lossy().contains("_test"))
                            .unwrap_or(false)
                    },
                    &mut files,
                );
                root = Some(r);
            }
            None => {
                eprintln!(
                    "error[HAPL_CLI_USAGE]: no test file argument and no hapl.toml project found"
                );
                return ExitCode::FAILURE;
            }
        }
    }
    if files.is_empty() {
        eprintln!(
            "error[HAPL_CLI_USAGE]: no test files found (looked in tests/ and src/*_test.hapl)"
        );
        return ExitCode::FAILURE;
    }
    let cc = flag_value(args, "--cc")
        .or_else(|| std::env::var("CC").ok())
        .unwrap_or_else(|| "cc".into());
    let mut results: Vec<(String, bool, i32, String)> = Vec::new();
    for f in &files {
        let stem = f
            .file_stem()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_else(|| "test".into());
        let base = root.clone().unwrap_or_else(|| PathBuf::from("."));
        let out_dir = base.join("target").join("test").join(&stem);
        let exe = out_dir.join(&stem);
        let mut sources = SourceMap::new();
        let display = f.display().to_string();
        match build_exe(
            f,
            &exe,
            &out_dir,
            &BuildOpts {
                cc: cc.clone(),
                opt: "-O0".into(),
                sanitize: false,
                freestanding: false,
                nostdlib: false,
            },
            &mut sources,
        ) {
            Ok(exe_path) => match Command::new(&exe_path).output() {
                Ok(out) => {
                    let code = out.status.code().unwrap_or(-1);
                    let stdout = String::from_utf8_lossy(&out.stdout).to_string();
                    let stderr = String::from_utf8_lossy(&out.stderr).to_string();
                    let detail = format!("{stdout}{stderr}");
                    results.push((display, out.status.success(), code, detail));
                }
                Err(e) => {
                    results.push((display, false, -1, format!("cannot run test binary: {e}")))
                }
            },
            Err(diags) => {
                let detail = diags
                    .iter()
                    .map(|d| d.to_human(&sources))
                    .collect::<Vec<_>>()
                    .join("\n");
                results.push((display, false, -1, detail));
            }
        }
    }
    let all_pass = results.iter().all(|(_, ok, _, _)| *ok);
    if json {
        let mut s = String::from("{\"schema\":1,\"tests\":[");
        for (i, (f, ok, code, _)) in results.iter().enumerate() {
            if i > 0 {
                s.push(',');
            }
            s.push_str(&format!(
                "{{\"file\":{},\"status\":{},\"exit_code\":{}}}",
                haplc::diagnostic::json_str(f),
                haplc::diagnostic::json_str(if *ok { "pass" } else { "fail" }),
                code
            ));
        }
        s.push_str("]}");
        println!("{s}");
    } else {
        for (f, ok, code, detail) in &results {
            if *ok {
                println!("PASS {f}");
            } else {
                println!("FAIL {f} (exit {code})");
                if !detail.trim().is_empty() {
                    for line in detail.lines() {
                        println!("    {line}");
                    }
                }
            }
        }
        let passed = results.iter().filter(|(_, ok, _, _)| *ok).count();
        println!("{passed}/{} passed", results.len());
    }
    if all_pass {
        ExitCode::SUCCESS
    } else {
        ExitCode::FAILURE
    }
}

fn cmd_fmt(args: &[String]) -> ExitCode {
    let check_only = args.iter().any(|a| a == "--check");
    let mut files: Vec<PathBuf> = Vec::new();
    let file_args: Vec<String> = args
        .iter()
        .filter(|a| !a.starts_with('-'))
        .cloned()
        .collect();
    if !file_args.is_empty() {
        for f in &file_args {
            files.push(PathBuf::from(f));
        }
    } else {
        let cwd = std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
        match find_project(&cwd) {
            Some((root, m)) => {
                collect_hapl_files(&root.join("src"), &|_| true, &mut files);
                collect_hapl_files(&root.join("tests"), &|_| true, &mut files);
                let entry = root.join(&m.entry);
                if entry.is_file() && !files.contains(&entry) {
                    files.push(entry);
                }
            }
            None => {
                eprintln!(
                    "error[HAPL_CLI_USAGE]: fmt requires file arguments or a hapl.toml project"
                );
                return ExitCode::FAILURE;
            }
        }
    }
    let mut failed = false;
    let mut changed: Vec<String> = Vec::new();
    for f in &files {
        let text = match std::fs::read_to_string(f) {
            Ok(t) => t,
            Err(e) => {
                eprintln!(
                    "error[HAPL_IO_READ_FAILED]: cannot read {}: {e}",
                    f.display()
                );
                failed = true;
                continue;
            }
        };
        let (out, _interner, lex_diags) =
            haplc::parser::lex_and_parse(&text, haplc::span::FileId(0));
        let mut diags = lex_diags;
        diags.extend(out.diagnostics.iter().cloned());
        if diags.iter().any(Diagnostic::has_error) {
            let mut sources = SourceMap::new();
            sources.add(haplc::span::SourceFile::new(
                f.display().to_string(),
                text.clone(),
            ));
            print_diags(&diags, &sources, false);
            failed = true;
            continue;
        }
        let formatted = haplc::fmt::format_program(&out.program, &_interner, out.comments.clone());
        if formatted != text {
            changed.push(f.display().to_string());
            if check_only {
                failed = true;
            } else if std::fs::write(f, &formatted).is_err() {
                eprintln!("error[HAPL_IO_WRITE_FAILED]: cannot write {}", f.display());
                failed = true;
            } else {
                println!("{}", f.display());
            }
        }
    }
    if check_only {
        for c in &changed {
            println!("needs formatting: {c}");
        }
        if !changed.is_empty() {
            failed = true;
        }
    }
    if failed {
        ExitCode::FAILURE
    } else {
        ExitCode::SUCCESS
    }
}

// ---------- query / explain / fix / doc (agent interfaces) ----------

fn span_json_main(span: haplc::span::Span, sources: &SourceMap) -> String {
    let (file, l1, c1, l2, c2) = match sources.get(span.file) {
        Some(f) => {
            let (a, b) = f.line_col(span.start as usize);
            let (c, d) = f.line_col(span.end as usize);
            (haplc::diagnostic::json_str(&f.path), a, b, c, d)
        }
        None => ("\"<unknown>\"".to_string(), 0, 0, 0, 0),
    };
    format!(
        "{{\"file\":{file},\"bytes\":[{},{}],\"line\":[{l1},{l2}],\"col\":[{c1},{c2}]}}",
        span.start, span.end
    )
}

fn parse_file_byte(arg: &str) -> Option<(String, u32)> {
    let (f, b) = arg.rsplit_once(':')?;
    b.parse::<u32>().ok().map(|n| (f.to_string(), n))
}

fn cmd_query(args: &[String]) -> ExitCode {
    if args.first().map(|s| s.as_str()) == Some("unsafe") {
        let file = args.iter().skip(1).find(|a| !a.starts_with('-'));
        let Some(path) = file else {
            eprintln!("error[HAPL_CLI_USAGE]: query unsafe requires a <file.hapl> argument");
            return ExitCode::FAILURE;
        };
        let mut sources = haplc::span::SourceMap::new();
        let full = haplc::pipeline::run_pipeline_full(path, &mut sources);
        let Some(program) = &full.program else {
            return ExitCode::FAILURE;
        };
        let fallback = haplc::interner::Interner::new();
        let interner = full.interner.as_ref().unwrap_or(&fallback);
        let hits = collect_unsafe_program(program, interner, &sources);
        for h in &hits {
            println!("{h}");
        }
        println!("{{\"unsafe_blocks\":{}}}", hits.len());
        return ExitCode::SUCCESS;
    }
    if args.first().map(|s| s.as_str()) == Some("stack") {
        let file = args.iter().skip(1).find(|a| !a.starts_with('-'));
        let Some(path) = file else {
            eprintln!("error[HAPL_CLI_USAGE]: query stack requires a <file.hapl> argument");
            return ExitCode::FAILURE;
        };
        let mut sources = haplc::span::SourceMap::new();
        let std_root = haplc::loader::find_std_root(None);
        let (loaded, load_diags) = haplc::loader::load_program(
            std::path::Path::new(path),
            &mut sources,
            std_root.as_deref(),
        );
        if load_diags.iter().any(|d| d.has_error()) {
            print_diags(&load_diags, &sources, false);
            return ExitCode::FAILURE;
        }
        let mut interner = loaded.interner;
        let program = loaded.program;
        let resolve_diags = haplc::resolve::resolve(&program, &mut interner);
        if resolve_diags.iter().any(|d| d.has_error()) {
            print_diags(&resolve_diags, &sources, false);
            return ExitCode::FAILURE;
        }
        let specials = haplc::check::special_symbols(&mut interner);
        let checked = haplc::check::typecheck(&program, &interner, &specials);
        if checked.diagnostics.iter().any(|d| d.has_error()) {
            print_diags(&checked.diagnostics, &sources, false);
            return ExitCode::FAILURE;
        }
        let report = haplc::stackuse::analyze_stack(
            &program,
            &interner,
            &checked.expr_types,
            &checked.defs,
            &checked.values,
        );
        for (name, bytes) in &report.frames {
            println!("{name}: frame={bytes}");
        }
        match (&report.worst, &report.cycle) {
            (Some((total, path)), _) => {
                println!("worst_case_stack: {total} bytes via {}", path.join(" -> "));
            }
            (None, Some(cyc)) => {
                println!(
                    "worst_case_stack: unbounded (recursive cycle: {})",
                    cyc.join(" -> ")
                );
            }
            (None, None) => {
                println!("worst_case_stack: 0 bytes");
            }
        }
        return ExitCode::SUCCESS;
    }
    let json = args.iter().any(|a| a == "--json");
    let positional: Vec<String> = args
        .iter()
        .filter(|a| !a.starts_with('-'))
        .cloned()
        .collect();
    let Some(sub) = positional.first() else {
        eprintln!("error[HAPL_CLI_USAGE]: query requires a subcommand: type|symbols|definition|references|contract|context");
        return ExitCode::FAILURE;
    };
    // file argument is the positional containing ':' byte or a .hapl path
    let file_arg = positional
        .iter()
        .skip(1)
        .find(|a| a.contains(".hapl"))
        .cloned()
        .unwrap_or_default();
    let (path_str, byte) = match parse_file_byte(&file_arg) {
        Some((f, b)) => (f, Some(b)),
        None => (file_arg.clone(), None),
    };
    if path_str.is_empty() {
        eprintln!(
            "error[HAPL_CLI_USAGE]: query requires a <file.hapl> or <file.hapl>:<byte> argument"
        );
        return ExitCode::FAILURE;
    }
    let mut sources = SourceMap::new();
    let full = haplc::pipeline::run_pipeline_full(&path_str, &mut sources);
    if full.diags.iter().any(Diagnostic::has_error) && sub != "symbols" {
        print_diags(&full.diags, &sources, json);
        return ExitCode::FAILURE;
    }
    let Some(program) = &full.program else {
        print_diags(&full.diags, &sources, json);
        return ExitCode::FAILURE;
    };
    let Some(interner) = &full.interner else {
        return ExitCode::FAILURE;
    };
    let jstr = haplc::diagnostic::json_str;
    match sub.as_str() {
        "type" => {
            let Some(byte) = byte else {
                eprintln!("error[HAPL_CLI_USAGE]: query type requires <file>:<byte>");
                return ExitCode::FAILURE;
            };
            let mut exprs = Vec::new();
            collect_exprs(program, &mut exprs);
            let best = exprs
                .iter()
                .filter(|(_, sp, _)| sp.start <= byte && byte < sp.end)
                .min_by_key(|(_, sp, _)| sp.end - sp.start);
            match best {
                Some((id, sp, _)) => {
                    let ty = full
                        .type_names
                        .get(id)
                        .cloned()
                        .unwrap_or_else(|| "<unknown>".into());
                    println!(
                        "{{\"schema\":1,\"span\":{},\"type\":{}}}",
                        span_json_main(*sp, &sources),
                        jstr(&ty)
                    );
                    ExitCode::SUCCESS
                }
                None => {
                    eprintln!(
                        "error[HAPL_QUERY_NO_EXPRESSION]: no expression contains byte {byte}"
                    );
                    ExitCode::FAILURE
                }
            }
        }
        "symbols" => {
            let mut parts = Vec::new();
            for item in &program.items {
                if let haplc::ast::Item::Decl(d) = item {
                    let kind = match &d.rhs {
                        haplc::ast::DeclRhs::Function { .. } => "function",
                        haplc::ast::DeclRhs::Extern { .. } => "extern",
                        haplc::ast::DeclRhs::Struct { .. } => "struct",
                        haplc::ast::DeclRhs::Enum { .. } => "enum",
                        haplc::ast::DeclRhs::Opaque { .. } => "semantic-type",
                        haplc::ast::DeclRhs::Interface { .. } => "interface",
                        haplc::ast::DeclRhs::Value { .. } => "value",
                    };
                    parts.push(format!(
                        "{{\"name\":{},\"kind\":{},\"pub\":{},\"span\":{}}}",
                        jstr(interner.resolve(d.name).unwrap_or("?")),
                        jstr(kind),
                        d.is_pub,
                        span_json_main(d.name_span, &sources)
                    ));
                }
            }
            println!("{{\"schema\":1,\"symbols\":[{}]}}", parts.join(","));
            ExitCode::SUCCESS
        }
        "definition" | "references" => {
            let Some(byte) = byte else {
                eprintln!("error[HAPL_CLI_USAGE]: query {sub} requires <file>:<byte>");
                return ExitCode::FAILURE;
            };
            let mut exprs = Vec::new();
            collect_exprs(program, &mut exprs);
            let target = exprs
                .iter()
                .filter(|(_, sp, id_)| id_.is_some() && sp.start <= byte && byte < sp.end)
                .min_by_key(|(_, sp, _)| sp.end - sp.start)
                .and_then(|(_, _, id_)| *id_);
            let Some(target_sym) = target else {
                eprintln!("error[HAPL_QUERY_NO_EXPRESSION]: no identifier at byte {byte}");
                return ExitCode::FAILURE;
            };
            if sub == "definition" {
                // top-level declaration with that name wins; else closest preceding binder (name-based, v1)
                for item in &program.items {
                    if let haplc::ast::Item::Decl(d) = item {
                        if d.name == target_sym {
                            println!(
                                "{{\"schema\":1,\"name\":{},\"span\":{}}}",
                                jstr(interner.resolve(target_sym).unwrap_or("?")),
                                span_json_main(d.name_span, &sources)
                            );
                            return ExitCode::SUCCESS;
                        }
                    }
                }
                eprintln!("error[HAPL_QUERY_NO_DEFINITION]: no top-level definition for '{}' (local binder resolution is name-based in v1 queries)", interner.resolve(target_sym).unwrap_or("?"));
                ExitCode::FAILURE
            } else {
                let mut parts = Vec::new();
                let mut refs: Vec<&haplc::span::Span> = exprs
                    .iter()
                    .filter(|(_, _, id_)| *id_ == Some(target_sym))
                    .map(|(_, sp, _)| sp)
                    .collect();
                refs.sort_by_key(|sp| sp.start);
                for sp in refs {
                    parts.push(span_json_main(*sp, &sources));
                }
                println!(
                    "{{\"schema\":1,\"name\":{},\"references\":[{}]}}",
                    jstr(interner.resolve(target_sym).unwrap_or("?")),
                    parts.join(",")
                );
                ExitCode::SUCCESS
            }
        }
        "contract" => {
            let fname = positional
                .iter()
                .skip(1)
                .find(|a| !a.contains(".hapl"))
                .cloned()
                .unwrap_or_default();
            if fname.is_empty() {
                eprintln!("error[HAPL_CLI_USAGE]: query contract requires a function name");
                return ExitCode::FAILURE;
            }
            let mut parts = Vec::new();
            for site in &full.sites {
                if site.fn_name == fname {
                    parts.push(format!(
                        "{{\"kind\":{},\"state\":{},\"expr\":{},\"clause_span\":{},\"site_span\":{}}}",
                        jstr(&site.kind),
                        jstr(site.state.as_str()),
                        jstr(&haplc::contracts::render_expr(&site.expr, interner)),
                        span_json_main(site.clause_span, &sources),
                        span_json_main(site.clause_span, &sources)
                    ));
                }
            }
            // also list clauses with no sites yet (declared but unanalysed positions)
            println!(
                "{{\"schema\":1,\"function\":{},\"clauses\":[{}]}}",
                jstr(&fname),
                parts.join(",")
            );
            ExitCode::SUCCESS
        }
        "context" => {
            let mut mods = Vec::new();
            for (fi, f) in sources.files().iter().enumerate() {
                let fid = haplc::span::FileId(fi as u32);
                let mut decls = Vec::new();
                for item in &program.items {
                    if let haplc::ast::Item::Decl(d) = item {
                        if d.span.file == fid {
                            decls.push(format!(
                                "{{\"name\":{},\"pub\":{}}}",
                                jstr(interner.resolve(d.name).unwrap_or("?")),
                                d.is_pub
                            ));
                        }
                    }
                }
                mods.push(format!(
                    "{{\"file\":{},\"declarations\":[{}]}}",
                    jstr(&f.path),
                    decls.join(",")
                ));
            }
            println!("{{\"schema\":1,\"modules\":[{}]}}", mods.join(","));
            ExitCode::SUCCESS
        }
        other => {
            eprintln!("error[HAPL_CLI_USAGE]: unknown query subcommand '{other}'");
            ExitCode::FAILURE
        }
    }
}

fn explain_code(code: &str) -> Option<&'static str> {
    Some(match code {
        "HAPL_IO_READ_FAILED" => "The compiler could not read the input file. Check the path and permissions.",
        "HAPL_IO_IMPORT_NOT_FOUND" => "An imported module could not be found. Imports are resolved relative to the importing file, or under the stdlib root for std/ paths (set HAPL_STDPATH).",
        "HAPL_PARSE_EXPECTED" => "The parser expected a different token here. The failed production was skipped and parsing continued at the next declaration or statement.",
        "HAPL_RESOLVE_UNDEFINED_NAME" => "This name is not defined in scope. Check spelling, or add an import with `from \"...\" use <name>`.",
        "HAPL_RESOLVE_UNDEFINED_TYPE" => "This type name is not defined or imported in scope.",
        "HAPL_RESOLVE_DUPLICATE_DEFINITION" => "The same top-level name is defined twice in the merged program. Rename one of them (merged multi-module programs share one namespace in v1).",
        "HAPL_TYPE_MISMATCH" => "The expected type (from context) differs from the found type. Semantic types are nominal: distinct meanings never unify, even with equal representations. Use an explicit conversion function or Type.make(...) at boundaries.",
        "HAPL_TYPE_UNKNOWN_OPERATOR" => "This operator is not in the type's operator table. Semantic types only support their declared operations; add the operation to the type's table or write a named conversion function.",
        "HAPL_TYPE_NONEXHAUSTIVE_MATCH" => "A match does not cover every variant. Add the missing arms (the compiler lists them) or a wildcard arm.",
        "HAPL_TYPE_NOT_CALLABLE" => "This value's type is not a function type, so it cannot be called.",
        "HAPL_TYPE_ARG_COUNT" => "The number of arguments does not match the function signature.",
        "HAPL_TYPE_RAW_PRIVATE" => ".raw access to an opaque type's representation is private to its defining module. Use the type's operations or a conversion function instead.",
        "HAPL_CONTRACT_MALFORMED" => "A contract clause is ill-formed: it must be a pure, total boolean expression (no calls except Type.make in v1; old/result only in ensures; division only by provably nonzero values).",
        "HAPL_CONTRACT_DISPROVEN" => "Static interval/constant analysis found a counterexample to this contract clause at this site. Fix the value or the clause.",
        "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK" => "This contract clause could not be proven statically (state: unknown). Under the default check-unknown policy a runtime trap check will be emitted. This is never reported as proven.",
        "HAPL_ALLOC_IN_ALLOCATION_FREE" => "Allocating expression inside a function designated allocation_free. Remove the allocation or drop the clause.",
        "HAPL_ALLOC_BUDGET_EXCEEDED" => "Static allocation-site count exceeds the function's alloc_budget clause.",
        "HAPL_ALLOC_BAD_CLAUSE" => "allocation_free and alloc_budget clauses conflict, are duplicated, or alloc_budget is not a non-negative integer literal.",
        "HAPL_TYPE_UNSAFE_REQUIRED" => "This operation requires an 'unsafe' block: raw-pointer dereference or arithmetic, address-of-mut, volatile access, or inline assembly.",
        "HAPL_TYPE_BAD_POINTER_OPERAND" => "Raw-pointer operand has the wrong shape for this operation (e.g. writing through a *const pointer, adding two pointers, address-of a non-place).",
        "HAPL_ASM_TEMPLATE_NOT_LITERAL" => "The inline-assembly template must be a string literal.",
        "HAPL_ASM_BAD_OPERAND" => "Inline-assembly operands must be scalar (integer/float/bool/char) or raw-pointer values.",
        "HAPL_ATOMIC_BAD_ORDER" => "Atomic ordering argument must be a MemoryOrder variant (Relaxed/Acquire/Release/AcqRel/SeqCst).",
        "HAPL_ATOMIC_BAD_TYPE" => "Atomic target type is not supported for this operation (atomic_add requires an integer target).",
        "HAPL_ATOMIC_BAD_OPERAND" => "Atomic operand shape is wrong (e.g. not a *mut pointer, or expected value not passed inout).",
        "HAPL_TLS_BAD_DECLARATION" => "thread_local is only supported on value declarations in v1.",
        "HAPL_CALLBACK_CAPTURE_UNSUPPORTED" => "Capturing closures cannot be passed to plain C callbacks; use an env-first extern convention or a capture-free function.",
        "HAPL_STACK_BUDGET_EXCEEDED" => "Worst-case static stack depth from this function exceeds its stack_budget clause (recursive cycles are unbounded).",
        "HAPL_HANDLE_BUDGET_EXCEEDED" => "Static handle-acquiring call-site count exceeds the function's handle_budget clause.",
        "HAPL_RESOURCE_BAD_CLAUSE" => "stack_budget/handle_budget clause is duplicated or is not a non-negative integer literal.",
        "HAPL_STATIC_ASSERT_FAILED" => "The static_assert condition evaluated to false under the documented layout model.",
        "HAPL_LAYOUT_UNKNOWN_TYPE" => "sizeof/alignof/offsetof requires a concrete type without type parameters (offsetof also requires a struct field).",
        "HAPL_MEMORY_ASSIGN_IMMUTABLE" => "Assignment requires a `mut` binding or an `inout` parameter projection. Bindings are immutable by default.",
        "HAPL_MEMORY_INOUT_OVERLAP" => "Two inout projections in one call overlap (same place or one contains the other). Project disjoint places.",
        "HAPL_MEMORY_REGION_ESCAPE" => "A value or closure captures a binding from a region and escapes that region. Return owned values or read-only projections of parameters instead.",
        "HAPL_MEMORY_USE_AFTER_MOVE" => "This value was moved at its last use and is used again afterwards. Bind a copy explicitly before the move if both uses are needed.",
        "HAPL_BACKEND_UNSUPPORTED" => "The v1 C backend does not support this construct yet. The diagnostic names the construct; see PLAN.md limitations.",
        "HAPL_BACKEND_NO_MAIN" => "A buildable program needs `pub abstraction main of lambda() -> Int32` (or -> Void).",
        "HAPL_CLI_USAGE" => "Command-line usage error. Run `haplc --help`.",
        "HAPL_CLI_MANIFEST" => "The hapl.toml manifest could not be parsed.",
        _ => {
            if let Some(rest) = code.strip_prefix("HAPL_LEX_") {
                let _ = rest;
                return Some("Lexical error in the source text. Fix the highlighted token (string/number/comment syntax).");
            }
            if code.starts_with("HAPL_MEMORY_") {
                return Some("Memory-model violation (ownership, regions, or inout projections). See spec §5.");
            }
            if code.starts_with("HAPL_TYPE_") {
                return Some("Type error. Expected/found types are shown in the diagnostic; semantic types are nominal and never implicitly convert.");
            }
            return None;
        }
    })
}

fn cmd_explain(args: &[String]) -> ExitCode {
    let json = args.iter().any(|a| a == "--json");
    let Some(code) = args.iter().find(|a| !a.starts_with('-')) else {
        eprintln!("error[HAPL_CLI_USAGE]: explain requires a diagnostic code, e.g. `haplc explain HAPL_TYPE_MISMATCH`");
        return ExitCode::FAILURE;
    };
    match explain_code(code) {
        Some(text) => {
            if json {
                println!(
                    "{{\"schema\":1,\"code\":{},\"explanation\":{}}}",
                    haplc::diagnostic::json_str(code),
                    haplc::diagnostic::json_str(text)
                );
            } else {
                println!("{code}\n\n{text}");
            }
            ExitCode::SUCCESS
        }
        None => {
            eprintln!("error[HAPL_CLI_UNKNOWN_CODE]: no explanation registered for '{code}'");
            ExitCode::FAILURE
        }
    }
}

fn cmd_fix(args: &[String]) -> ExitCode {
    let dry_run = args.iter().any(|a| a == "--dry-run");
    let apply_all = args.iter().any(|a| a == "--all");
    // `--safe` is the default behaviour made explicit: apply only
    // machine-applicable fixes. `--all` additionally applies the rest.
    let _safe_only = args.iter().any(|a| a == "--safe");
    let file = args.iter().find(|a| !a.starts_with('-'));
    let Some(path) = file else {
        eprintln!("error[HAPL_CLI_USAGE]: fix requires a <file.hapl> argument");
        return ExitCode::FAILURE;
    };
    let mut sources = SourceMap::new();
    let full = haplc::pipeline::run_pipeline_full(path, &mut sources);
    // Collect applicable fixes grouped by file id.
    struct Edit {
        start: u32,
        end: u32,
        replacement: String,
        code: &'static str,
    }
    let mut by_file: std::collections::HashMap<u32, Vec<Edit>> = std::collections::HashMap::new();
    let mut report: Vec<String> = Vec::new();
    for d in &full.diags {
        for fix in &d.fixes {
            let applicable =
                apply_all || fix.confidence == haplc::diagnostic::FixConfidence::MachineApplicable;
            report.push(format!(
                "{{\"file\":{},\"code\":{},\"replacement\":{},\"confidence\":{},\"applied\":{}}}",
                haplc::diagnostic::json_str(
                    sources
                        .get(fix.span.file)
                        .map(|f| f.path.as_str())
                        .unwrap_or("<unknown>")
                ),
                haplc::diagnostic::json_str(d.code),
                haplc::diagnostic::json_str(&fix.replacement),
                haplc::diagnostic::json_str(fix.confidence.as_str()),
                applicable && !dry_run
            ));
            if applicable && !dry_run {
                by_file.entry(fix.span.file.0).or_default().push(Edit {
                    start: fix.span.start,
                    end: fix.span.end,
                    replacement: fix.replacement.clone(),
                    code: d.code,
                });
            }
        }
    }
    println!(
        "{{\"schema\":1,\"dry_run\":{},\"fixes\":[{}]}}",
        dry_run,
        report.join(",")
    );
    if dry_run {
        return ExitCode::SUCCESS;
    }
    for (fid, mut edits) in by_file {
        let Some(src) = sources.get(haplc::span::FileId(fid)) else {
            continue;
        };
        let mut text = src.text.clone();
        edits.sort_by_key(|e| std::cmp::Reverse(e.start));
        let mut last_start = u32::MAX;
        for e in edits {
            if e.end > last_start {
                continue; // overlapping edit skipped
            }
            text.replace_range(e.start as usize..e.end as usize, &e.replacement);
            last_start = e.start;
            let _ = e.code;
        }
        if std::fs::write(&src.path, &text).is_err() {
            eprintln!("error[HAPL_IO_WRITE_FAILED]: cannot write {}", src.path);
            return ExitCode::FAILURE;
        }
        println!("fixed {}", src.path);
    }
    ExitCode::SUCCESS
}

fn html_escape(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
}

fn cmd_doc(args: &[String]) -> ExitCode {
    let file = args.iter().find(|a| !a.starts_with('-'));
    let out_dir = flag_value(args, "--out").unwrap_or_else(|| "docs/hapl".into());
    let target = match resolve_target(file.map(|s| s.as_str())) {
        Ok(t) => t,
        Err(d) => {
            eprintln!("{}", d.to_human(&SourceMap::new()));
            return ExitCode::FAILURE;
        }
    };
    let mut sources = SourceMap::new();
    let full =
        haplc::pipeline::run_pipeline_full(&target.entry.display().to_string(), &mut sources);
    if full.diags.iter().any(Diagnostic::has_error) {
        print_diags(&full.diags, &sources, false);
        return ExitCode::FAILURE;
    }
    let (Some(program), Some(interner)) = (&full.program, &full.interner) else {
        return ExitCode::FAILURE;
    };
    // doc comments per file, sorted
    let mut doc_comments: Vec<(u32, u32, String)> = full
        .comments
        .iter()
        .filter(|(_, c)| c.is_doc)
        .map(|(fid, c)| {
            let text = c.text.trim_start_matches('#').trim().to_string();
            (fid.0, c.span.start, text)
        })
        .collect();
    doc_comments.sort_by_key(|(_, s, _)| *s);
    let mut pub_decls: Vec<&haplc::ast::Decl> = program
        .items
        .iter()
        .filter_map(|i| {
            if let haplc::ast::Item::Decl(d) = i {
                Some(d)
            } else {
                None
            }
        })
        .filter(|d| d.is_pub)
        .collect();
    pub_decls.sort_by_key(|d| d.span.start);
    let mut html = String::from("<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><title>HAPL API</title><style>body{font-family:system-ui;max-width:56em;margin:2em auto;padding:0 1em}pre{background:#f4f4f4;padding:1em;overflow:auto}code{font-family:ui-monospace,monospace}</style></head><body>\n");
    html.push_str(&format!(
        "<h1>HAPL API — {}</h1>\n",
        html_escape(&target.entry.display().to_string())
    ));
    let mut prev_end: u32 = 0;
    for d in &pub_decls {
        let docs: Vec<String> = doc_comments
            .iter()
            .filter(|(fid, start, _)| {
                *fid == d.span.file.0 && *start < d.span.start && *start >= prev_end
            })
            .map(|(_, _, t)| t.clone())
            .collect();
        prev_end = d.span.end;
        let single = haplc::ast::Program {
            items: vec![haplc::ast::Item::Decl((*d).clone())],
        };
        let sig = haplc::fmt::format_program(&single, interner, Vec::new());
        html.push_str(&format!(
            "<h2 id=\"{}\"><code>{}</code></h2>\n",
            html_escape(interner.resolve(d.name).unwrap_or("?")),
            html_escape(interner.resolve(d.name).unwrap_or("?"))
        ));
        for line in &docs {
            html.push_str(&format!("<p>{}</p>\n", html_escape(line)));
        }
        html.push_str(&format!("<pre>{}</pre>\n", html_escape(sig.trim())));
    }
    html.push_str("</body></html>\n");
    let out_path = Path::new(&out_dir);
    if std::fs::create_dir_all(out_path).is_err() {
        eprintln!(
            "error[HAPL_IO_WRITE_FAILED]: cannot create {}",
            out_path.display()
        );
        return ExitCode::FAILURE;
    }
    let file = out_path.join("index.html");
    match std::fs::write(&file, html) {
        Ok(()) => {
            println!("{}", file.display());
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!(
                "error[HAPL_IO_WRITE_FAILED]: cannot write {}: {e}",
                file.display()
            );
            ExitCode::FAILURE
        }
    }
}

// ---------- lint / clean / lockfile (rework) ----------

fn cmd_lint(args: &[String]) -> ExitCode {
    let json = args.iter().any(|a| a == "--json");
    let deny = args.iter().any(|a| a == "--deny-warnings");
    let mut files: Vec<PathBuf> = Vec::new();
    let file_args: Vec<String> = args
        .iter()
        .filter(|a| !a.starts_with('-'))
        .cloned()
        .collect();
    if !file_args.is_empty() {
        for f in &file_args {
            files.push(PathBuf::from(f));
        }
    } else {
        let cwd = std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
        match find_project(&cwd) {
            Some((root, m)) => {
                collect_hapl_files(&root.join("src"), &|_| true, &mut files);
                collect_hapl_files(&root.join("tests"), &|_| true, &mut files);
                let entry = root.join(&m.entry);
                if entry.is_file() && !files.contains(&entry) {
                    files.push(entry);
                }
            }
            None => {
                eprintln!(
                    "error[HAPL_CLI_USAGE]: lint requires file arguments or a hapl.toml project"
                );
                return ExitCode::FAILURE;
            }
        }
    }
    let mut all_diags: Vec<Diagnostic> = Vec::new();
    let mut had_errors = false;
    let mut sources = SourceMap::new();
    for f in &files {
        let text = match std::fs::read_to_string(f) {
            Ok(t) => t,
            Err(e) => {
                eprintln!(
                    "error[HAPL_IO_READ_FAILED]: cannot read {}: {e}",
                    f.display()
                );
                had_errors = true;
                continue;
            }
        };
        let fid = sources.add(haplc::span::SourceFile::new(
            f.display().to_string(),
            text.clone(),
        ));
        let mut intern2 = haplc::interner::Interner::new();
        let (out2, lex2) = haplc::parser::lex_and_parse_with(&text, fid, &mut intern2, 0);
        let mut diags = lex2;
        diags.extend(out2.diagnostics.iter().cloned());
        if diags.iter().any(Diagnostic::has_error) {
            had_errors = true;
            all_diags.extend(diags);
            continue;
        }
        all_diags.extend(haplc::lint::lint_program(&out2.program, &intern2));
    }
    let has_warnings = !all_diags.is_empty();
    print_diags(&all_diags, &sources, json);
    if !json && !has_warnings && !had_errors {
        println!("lint: no issues");
    }
    if had_errors || (deny && has_warnings) {
        ExitCode::FAILURE
    } else {
        ExitCode::SUCCESS
    }
}

fn cmd_clean(args: &[String]) -> ExitCode {
    let _ = args;
    let cwd = std::env::current_dir().unwrap_or_else(|_| PathBuf::from("."));
    let mut targets: Vec<PathBuf> = Vec::new();
    if let Some((root, _)) = find_project(&cwd) {
        targets.push(root.join("target"));
        targets.push(root.join("hapl_build"));
    }
    targets.push(cwd.join("hapl_build"));
    targets.push(cwd.join("target"));
    let mut seen = std::collections::HashSet::new();
    let mut removed = 0;
    for t in targets {
        if !seen.insert(t.clone()) {
            continue;
        }
        let name = t
            .file_name()
            .map(|s| s.to_string_lossy().to_string())
            .unwrap_or_default();
        if name != "target" && name != "hapl_build" {
            continue;
        }
        if t.exists() {
            match std::fs::remove_dir_all(&t) {
                Ok(()) => {
                    println!("removed {}", t.display());
                    removed += 1;
                }
                Err(e) => {
                    eprintln!(
                        "error[HAPL_IO_WRITE_FAILED]: cannot remove {}: {e}",
                        t.display()
                    );
                    return ExitCode::FAILURE;
                }
            }
        }
    }
    if removed == 0 {
        println!("clean: nothing to remove");
    }
    ExitCode::SUCCESS
}

/// FNV-1a 64-bit hash (deterministic across processes/runs).
fn fnv1a64(bytes: &[u8]) -> u64 {
    let mut h: u64 = 0xcbf29ce484222325;
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    h
}

fn update_lockfile(entry: &Path, sources: &SourceMap) {
    let Some((root, manifest)) = find_project(entry) else {
        return;
    };
    let lock_path = root.join("hapl.lock");
    let mut entries: Vec<(String, String)> = Vec::new();
    for f in sources.files() {
        let key = Path::new(&f.path)
            .strip_prefix(&root)
            .map(|p| p.display().to_string())
            .unwrap_or_else(|_| f.path.clone());
        entries.push((key, format!("{:016x}", fnv1a64(f.text.as_bytes()))));
    }
    entries.sort();
    let mut content =
        String::from("# HAPL lockfile v1 — generated by `haplc build`; do not edit manually.\n");
    content.push_str(&format!(
        "project = \"{}\"\nversion = \"{}\"\nentry = \"{}\"\n",
        manifest.name, manifest.version, manifest.entry
    ));
    content.push_str("[files]\n");
    for (k, h) in &entries {
        content.push_str(&format!("\"{k}\" = \"{h}\"\n"));
    }
    let previous = std::fs::read_to_string(&lock_path).ok();
    if previous.as_deref() == Some(content.as_str()) {
        return;
    }
    if previous.is_some() {
        let mut d = Diagnostic::error(
            "HAPL_LOCK_CHANGED",
            "hapl.lock was out of date and has been regenerated (inputs changed since the last build)",
        );
        d.severity = Severity::Warning;
        eprintln!("{}", d.to_human(sources));
    }
    if std::fs::write(&lock_path, content).is_err() {
        let mut d = Diagnostic::error(
            "HAPL_IO_WRITE_FAILED",
            format!("cannot write {}", lock_path.display()),
        );
        d.severity = Severity::Warning;
        eprintln!("{}", d.to_human(sources));
    }
}

// ---------- query unsafe: list unsafe blocks (audit points, spec 5.7) ----------

fn unsafe_hit(sources: &haplc::span::SourceMap, span: haplc::span::Span, ctx: &str) -> String {
    let Some(file) = sources.get(span.file) else {
        return format!("<unknown>: unsafe block in {ctx}");
    };
    let offset = (span.start as usize).min(file.text.len());
    let mut line = 1usize;
    let mut line_start = 0usize;
    for (i, b) in file.text.bytes().enumerate() {
        if i >= offset {
            break;
        }
        if b == b'\n' {
            line += 1;
            line_start = i + 1;
        }
    }
    format!(
        "{}:{}:{}: unsafe block in {ctx}",
        file.path,
        line,
        offset - line_start + 1
    )
}

fn collect_unsafe_program(
    program: &haplc::ast::Program,
    interner: &haplc::interner::Interner,
    sources: &haplc::span::SourceMap,
) -> Vec<String> {
    let mut hits = Vec::new();
    for item in &program.items {
        match item {
            haplc::ast::Item::Decl(d) => collect_unsafe_decl(d, interner, sources, &mut hits),
            haplc::ast::Item::StaticAssert { expr, .. } => {
                collect_unsafe_expr(expr, sources, "static_assert", &mut hits)
            }
            haplc::ast::Item::Import(_) => {}
        }
    }
    hits
}

fn collect_unsafe_decl(
    d: &haplc::ast::Decl,
    interner: &haplc::interner::Interner,
    sources: &haplc::span::SourceMap,
    hits: &mut Vec<String>,
) {
    use haplc::ast::DeclRhs;
    let ctx = interner.resolve(d.name).unwrap_or("?").to_string();
    match &d.rhs {
        DeclRhs::Function {
            contracts, body, ..
        } => {
            for c in contracts {
                collect_unsafe_expr(&c.expr, sources, &ctx, hits);
            }
            collect_unsafe_block(body, sources, &ctx, hits);
        }
        DeclRhs::Value { value, .. } => collect_unsafe_expr(value, sources, &ctx, hits),
        DeclRhs::Opaque {
            operators,
            contracts,
            ..
        } => {
            for op in operators {
                if let Some(e) = &op.implementation {
                    collect_unsafe_expr(e, sources, &ctx, hits);
                }
            }
            for c in contracts {
                collect_unsafe_expr(&c.expr, sources, &ctx, hits);
            }
        }
        DeclRhs::Struct { contracts, .. } | DeclRhs::Enum { contracts, .. } => {
            for c in contracts {
                collect_unsafe_expr(&c.expr, sources, &ctx, hits);
            }
        }
        DeclRhs::Interface { .. } | DeclRhs::Extern { .. } => {}
    }
    for m in &d.methods {
        let mctx = format!("{ctx}.{}", interner.resolve(m.name).unwrap_or("?"));
        match &m.body {
            haplc::ast::LambdaBody::Expr(e) => collect_unsafe_expr(e, sources, &mctx, hits),
            haplc::ast::LambdaBody::Block(b) => collect_unsafe_block(b, sources, &mctx, hits),
        }
    }
}

fn collect_unsafe_block(
    b: &haplc::ast::Block,
    sources: &haplc::span::SourceMap,
    ctx: &str,
    hits: &mut Vec<String>,
) {
    for stmt in &b.stmts {
        collect_unsafe_stmt(stmt, sources, ctx, hits);
    }
    if let Some(fe) = &b.final_expr {
        collect_unsafe_expr(fe, sources, ctx, hits);
    }
}

fn collect_unsafe_stmt(
    stmt: &haplc::ast::Stmt,
    sources: &haplc::span::SourceMap,
    ctx: &str,
    hits: &mut Vec<String>,
) {
    use haplc::ast::Stmt;
    match stmt {
        Stmt::Bind { value, .. } => collect_unsafe_expr(value, sources, ctx, hits),
        Stmt::Assign { target, value, .. } => {
            collect_unsafe_expr(target, sources, ctx, hits);
            collect_unsafe_expr(value, sources, ctx, hits);
        }
        Stmt::Return { value, .. } => {
            if let Some(v) = value {
                collect_unsafe_expr(v, sources, ctx, hits);
            }
        }
        Stmt::Expr(e) => collect_unsafe_expr(e, sources, ctx, hits),
        Stmt::Break { .. } | Stmt::Continue { .. } => {}
    }
}

fn collect_unsafe_expr(
    e: &haplc::ast::Expr,
    sources: &haplc::span::SourceMap,
    ctx: &str,
    hits: &mut Vec<String>,
) {
    use haplc::ast::{ExprKind, LambdaBody};
    match &e.kind {
        ExprKind::IntLit(_)
        | ExprKind::FloatLit(_)
        | ExprKind::StrLit(_)
        | ExprKind::CharLit(_)
        | ExprKind::BoolLit(_)
        | ExprKind::Ident(_) => {}
        ExprKind::Unsafe(b) => {
            hits.push(unsafe_hit(sources, e.span, ctx));
            collect_unsafe_block(b, sources, ctx, hits);
        }
        ExprKind::Interp(parts) => {
            for p in parts {
                if let haplc::ast::StrPartKind::Expr(ex) = &p.kind {
                    collect_unsafe_expr(ex, sources, ctx, hits);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
            for x in es {
                collect_unsafe_expr(x, sources, ctx, hits);
            }
        }
        ExprKind::Lambda { body, .. } => match body {
            LambdaBody::Expr(ex) => collect_unsafe_expr(ex, sources, ctx, hits),
            LambdaBody::Block(b) => collect_unsafe_block(b, sources, ctx, hits),
        },
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            collect_unsafe_expr(cond, sources, ctx, hits);
            collect_unsafe_block(then_block, sources, ctx, hits);
            if let Some(el) = else_expr {
                collect_unsafe_expr(el, sources, ctx, hits);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            collect_unsafe_expr(scrutinee, sources, ctx, hits);
            for arm in arms {
                if let Some(g) = &arm.guard {
                    collect_unsafe_expr(g, sources, ctx, hits);
                }
                collect_unsafe_expr(&arm.expr, sources, ctx, hits);
            }
        }
        ExprKind::While { cond, body } => {
            collect_unsafe_expr(cond, sources, ctx, hits);
            collect_unsafe_block(body, sources, ctx, hits);
        }
        ExprKind::For { iter, body, .. } => {
            collect_unsafe_expr(iter, sources, ctx, hits);
            collect_unsafe_block(body, sources, ctx, hits);
        }
        ExprKind::Region(b) | ExprKind::Block(b) => {
            collect_unsafe_block(b, sources, ctx, hits);
        }
        ExprKind::Comptime(inner) | ExprKind::Try(inner) => {
            collect_unsafe_expr(inner, sources, ctx, hits)
        }
        ExprKind::Call { callee, args } => {
            collect_unsafe_expr(callee, sources, ctx, hits);
            for a in args {
                collect_unsafe_expr(&a.expr, sources, ctx, hits);
            }
        }
        ExprKind::Index { base, index } => {
            collect_unsafe_expr(base, sources, ctx, hits);
            collect_unsafe_expr(index, sources, ctx, hits);
        }
        ExprKind::SliceRange { base, lo, hi } => {
            collect_unsafe_expr(base, sources, ctx, hits);
            collect_unsafe_expr(lo, sources, ctx, hits);
            collect_unsafe_expr(hi, sources, ctx, hits);
        }
        ExprKind::Member { base, .. } => collect_unsafe_expr(base, sources, ctx, hits),
        ExprKind::With { base, fields } => {
            collect_unsafe_expr(base, sources, ctx, hits);
            for f in fields {
                collect_unsafe_expr(&f.value, sources, ctx, hits);
            }
        }
        ExprKind::Construct { fields, .. } => {
            for f in fields {
                collect_unsafe_expr(&f.value, sources, ctx, hits);
            }
        }
        ExprKind::Unop { expr, .. } => collect_unsafe_expr(expr, sources, ctx, hits),
        ExprKind::BinOp { left, right, .. } => {
            collect_unsafe_expr(left, sources, ctx, hits);
            collect_unsafe_expr(right, sources, ctx, hits);
        }
        ExprKind::Assign { target, value, .. } => {
            collect_unsafe_expr(target, sources, ctx, hits);
            collect_unsafe_expr(value, sources, ctx, hits);
        }
    }
}
