//! haplc driver.
//!
//! Commands: `check` (full pipeline, structured diagnostics),
//! `emit-c` (write generated C + runtime to a directory),
//! `build` (emit C and compile it with a stock C toolchain to a native
//! executable). See ../spec/07-tooling-and-diagnostics.md and ../PLAN.md
//! for the roadmap (project manifests, multi-module compilation, LSP...).

use haplc::cgen::{emit_program, RUNTIME_C, RUNTIME_H};
use haplc::diagnostic::{render_json_document, Diagnostic, Severity};
use haplc::mlir::MirProgram;
use haplc::parser::lex_and_parse;
use haplc::resolve::resolve;
use haplc::span::{FileId, SourceFile, SourceMap};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};

const VERSION: &str = "0.1.0-dev";

const HELP: &str = "\
haplc — HAPL compiler (Rust implementation)

Usage:
  haplc --version
  haplc check <file.hapl> [--json]
  haplc emit-c <file.hapl> [--out <dir>]
  haplc build <file.hapl> [--out <exe>] [--cc <compiler>] [-O0|-O2|-Os]
              [--sanitize] [--freestanding]

Flags:
  --json          Emit diagnostics as a single JSON document (schema: 1)
  --out <path>    Output directory (emit-c, default: hapl_build)
                  or executable path (build, default: <file-stem>)
  --cc <cmd>      C compiler to invoke (default: $CC or cc; MSVC `cl` supported)
  --sanitize      Build with AddressSanitizer + UndefinedBehaviorSanitizer
  --freestanding  Compile with -DHAPL_FREESTANDING (static arena, no libc I/O)

Status: lex/parse/resolve/typecheck/contracts/memory/MLIR/C-backend implemented
for single-file modules (see ../PLAN.md). The legacy OCaml compiler remains in
lib/+bin/ until the Rust compiler is feature-complete.
";

fn main() -> ExitCode {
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
        Some("build") => run_build(&args[1..]),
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
    let mut diags: Vec<Diagnostic> = Vec::new();
    let text = match std::fs::read_to_string(path) {
        Ok(t) => t,
        Err(e) => {
            let mut d =
                Diagnostic::error("HAPL_IO_READ_FAILED", format!("cannot read '{path}': {e}"));
            d.children
                .push("help: check the path and file permissions".into());
            diags.push(d);
            return (diags, None);
        }
    };
    let file_id = sources.add(SourceFile::new(path.to_string(), text.clone()));
    let (mut out, mut interner, lex_diags) = lex_and_parse(&text, FileId(file_id.0));
    diags.extend(lex_diags);
    diags.append(&mut out.diagnostics);
    if diags.iter().any(Diagnostic::has_error) {
        return (diags, None);
    }
    diags.extend(resolve(&out.program, &mut interner));
    if diags.iter().any(Diagnostic::has_error) {
        return (diags, None);
    }
    let specials = haplc::check::special_symbols(&mut interner);
    let checked = haplc::check::typecheck(&out.program, &interner, &specials);
    let type_diags = checked.diagnostics.clone();
    diags.extend(type_diags);
    if diags.iter().any(Diagnostic::has_error) {
        return (diags, None);
    }
    let (contract_diags, sites) = haplc::contracts::analyze_contracts_full(&out.program, &interner);
    let contracts_clean = !contract_diags.iter().any(Diagnostic::has_error);
    diags.extend(contract_diags);
    if !contracts_clean {
        return (diags, None);
    }
    let hlir = haplc::hlir::lower_to_hlir(&out.program, checked.expr_types.clone());
    let memory = haplc::memory::analyze_memory(&hlir, &interner, &checked.defs);
    let memory_clean = !memory.diagnostics.iter().any(Diagnostic::has_error);
    diags.extend(memory.diagnostics);
    if !memory_clean {
        return (diags, None);
    }
    let (mir, mlir_diags) =
        haplc::mlir::lower_program(&hlir, &interner, &checked.defs, &checked.values, &sites);
    diags.extend(mlir_diags);
    (diags, mir)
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

fn flag_value(args: &[String], flag: &str) -> Option<String> {
    args.windows(2).find(|w| w[0] == flag).map(|w| w[1].clone())
}

fn module_stem(path: &str) -> String {
    Path::new(path)
        .file_stem()
        .map(|s| s.to_string_lossy().to_string())
        .unwrap_or_else(|| "main".into())
}

fn write_emit_out(mir: &MirProgram, stem: &str, out_dir: &Path) -> Result<PathBuf, String> {
    std::fs::create_dir_all(out_dir)
        .map_err(|e| format!("cannot create {}: {e}", out_dir.display()))?;
    let emitted = emit_program(mir, stem);
    let header_path = out_dir.join(format!("{stem}.h"));
    let source_path = out_dir.join(format!("{stem}.c"));
    std::fs::write(&header_path, &emitted.header)
        .map_err(|e| format!("cannot write {}: {e}", header_path.display()))?;
    std::fs::write(&source_path, &emitted.source)
        .map_err(|e| format!("cannot write {}: {e}", source_path.display()))?;
    std::fs::write(out_dir.join("hapl_runtime.h"), RUNTIME_H)
        .map_err(|e| format!("cannot write runtime header: {e}"))?;
    std::fs::write(out_dir.join("hapl_runtime.c"), RUNTIME_C)
        .map_err(|e| format!("cannot write runtime source: {e}"))?;
    Ok(source_path)
}

fn run_emit_c(args: &[String]) -> ExitCode {
    let file = args.iter().find(|a| !a.starts_with('-'));
    let out_dir = flag_value(args, "--out").unwrap_or_else(|| "hapl_build".into());
    let mut sources = SourceMap::new();
    let Some(path) = file else {
        eprintln!("error[HAPL_CLI_USAGE]: emit-c requires a <file.hapl> argument");
        return ExitCode::FAILURE;
    };
    let (diags, mir) = run_pipeline(path, &mut sources);
    print_diags(&diags, &sources, false);
    let Some(mir) = mir else {
        return ExitCode::FAILURE;
    };
    let stem = module_stem(path);
    match write_emit_out(&mir, &stem, Path::new(&out_dir)) {
        Ok(src) => {
            println!("{}", src.display());
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("error[HAPL_IO_WRITE_FAILED]: {e}");
            ExitCode::FAILURE
        }
    }
}

fn run_build(args: &[String]) -> ExitCode {
    let file = args.iter().find(|a| !a.starts_with('-'));
    let Some(path) = file else {
        eprintln!("error[HAPL_CLI_USAGE]: build requires a <file.hapl> argument");
        return ExitCode::FAILURE;
    };
    let stem = module_stem(path);
    let out_exe = flag_value(args, "--out").unwrap_or_else(|| stem.clone());
    let out_dir = flag_value(args, "--out-dir").unwrap_or_else(|| "hapl_build".into());
    let cc = flag_value(args, "--cc")
        .or_else(|| std::env::var("CC").ok())
        .unwrap_or_else(|| "cc".into());
    let sanitize = args.iter().any(|a| a == "--sanitize");
    let freestanding = args.iter().any(|a| a == "--freestanding");
    let opt = args
        .iter()
        .find(|a| a.starts_with("-O"))
        .cloned()
        .unwrap_or_else(|| "-O2".into());

    let mut sources = SourceMap::new();
    let (diags, mir) = run_pipeline(path, &mut sources);
    print_diags(&diags, &sources, false);
    let Some(mir) = mir else {
        return ExitCode::FAILURE;
    };
    if !mir.has_main {
        eprintln!("error[HAPL_BACKEND_NO_MAIN]: no `main` function found; `build` requires pub abstraction main of lambda() -> Int32 (or -> Void)");
        return ExitCode::FAILURE;
    }
    let out_dir_path = Path::new(&out_dir);
    let source_path = match write_emit_out(&mir, &stem, out_dir_path) {
        Ok(p) => p,
        Err(e) => {
            eprintln!("error[HAPL_IO_WRITE_FAILED]: {e}");
            return ExitCode::FAILURE;
        }
    };
    let runtime_c = out_dir_path.join("hapl_runtime.c");
    let is_cl = cc.contains("cl") && !cc.contains("clang");
    let mut cmd = Command::new(&cc);
    if is_cl {
        if sanitize || freestanding {
            eprintln!(
                "error[HAPL_CLI_USAGE]: --sanitize/--freestanding are not supported with MSVC cl"
            );
            return ExitCode::FAILURE;
        }
        let o_flag = if opt == "-O0" { "/Od" } else { "/O2" };
        cmd.arg("/std:c17").arg("/W4").arg("/WX").arg(o_flag);
        cmd.arg(format!("/Fe:{out_exe}"));
        cmd.arg(&source_path).arg(&runtime_c);
    } else {
        cmd.arg("-std=c17")
            .arg(&opt)
            .arg("-Wall")
            .arg("-Wextra")
            .arg("-Werror")
            .arg("-Wpedantic");
        if freestanding {
            cmd.arg("-DHAPL_FREESTANDING");
        }
        if sanitize {
            cmd.arg("-fsanitize=address,undefined")
                .arg("-fno-sanitize-recover=all");
        }
        cmd.arg("-o").arg(&out_exe);
        cmd.arg(&source_path).arg(&runtime_c);
    }
    eprintln!(
        "+ {cc} {}",
        cmd.get_args()
            .map(|a| a.to_string_lossy().to_string())
            .collect::<Vec<_>>()
            .join(" ")
    );
    match cmd.status() {
        Ok(status) if status.success() => {
            println!("{out_exe}");
            ExitCode::SUCCESS
        }
        Ok(status) => {
            eprintln!("error[HAPL_C_BUILD_FAILED]: C compiler exited with {status}");
            ExitCode::FAILURE
        }
        Err(e) => {
            eprintln!("error[HAPL_C_COMPILER_NOT_FOUND]: cannot run '{cc}': {e} (install clang/gcc or pass --cc)");
            ExitCode::FAILURE
        }
    }
}
