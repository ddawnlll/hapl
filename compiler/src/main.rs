//! haplc driver.
//!
//! Implemented so far: `--version`/`--help`, and `check <file> [--json]`
//! running lex → parse → name resolution → type checking → contract
//! tiers 0–1 (spec/02–04). A file that passes those phases currently yields
//! a warning (`HAPL_INTERNAL_BACKEND_NOT_IMPLEMENTED`) rather than pretending
//! to be compiled; the C backend is task `c-backend-runtime`.

use haplc::diagnostic::{render_json_document, Diagnostic, Severity};
use haplc::parser::lex_and_parse;
use haplc::resolve::resolve;
use haplc::span::{FileId, SourceFile, SourceMap};
use std::process::ExitCode;

const VERSION: &str = "0.1.0-dev";

const HELP: &str = "\
haplc — HAPL compiler (Rust implementation, in development)

Usage:
  haplc --version
  haplc check <file.hapl> [--json]

Flags:
  --json   Emit diagnostics as a single JSON document (schema: 1)

Status: frontend + type checking + contracts implemented; backend in progress
(see ../PLAN.md). The legacy OCaml compiler remains in lib/+bin/ until the
Rust compiler passes the spec corpus.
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
        Some(other) => {
            eprintln!("error: unknown command '{other}'\n\n{HELP}");
            ExitCode::FAILURE
        }
    }
}

fn run_check(args: &[String]) -> ExitCode {
    let json = args.iter().any(|a| a == "--json");
    let file = args.iter().find(|a| !a.starts_with('-'));
    let mut sources = SourceMap::new();
    let mut diags: Vec<Diagnostic> = Vec::new();

    match file {
        None => {
            diags.push(Diagnostic::error(
                "HAPL_CLI_USAGE",
                "check requires a <file.hapl> argument",
            ));
        }
        Some(path) => match std::fs::read_to_string(path) {
            Err(e) => {
                let mut d =
                    Diagnostic::error("HAPL_IO_READ_FAILED", format!("cannot read '{path}': {e}"));
                d.children
                    .push("help: check the path and file permissions".into());
                diags.push(d);
            }
            Ok(text) => {
                let file_id = sources.add(SourceFile::new(path.clone(), text.clone()));
                let (mut out, mut interner, lex_diags) = lex_and_parse(&text, FileId(file_id.0));
                diags.extend(lex_diags);
                diags.append(&mut out.diagnostics);
                let resolve_diags = resolve(&out.program, &mut interner);
                diags.extend(resolve_diags);
                if !diags.iter().any(Diagnostic::has_error) {
                    let specials = haplc::check::special_symbols(&mut interner);
                    let checked = haplc::check::typecheck(&out.program, &interner, &specials);
                    diags.extend(checked.diagnostics.iter().cloned());
                    if !checked.diagnostics.iter().any(Diagnostic::has_error) {
                        let contract_diags =
                            haplc::contracts::analyze_contracts(&out.program, &interner);
                        let contracts_clean = !contract_diags.iter().any(Diagnostic::has_error);
                        diags.extend(contract_diags);
                        if contracts_clean {
                            let hlir = haplc::hlir::lower_to_hlir(
                                &out.program,
                                checked.expr_types.clone(),
                            );
                            let memory =
                                haplc::memory::analyze_memory(&hlir, &interner, &checked.defs);
                            diags.extend(memory.diagnostics);
                        }
                    }
                }
                if !diags.iter().any(Diagnostic::has_error) {
                    let mut d = Diagnostic::error(
                        "HAPL_INTERNAL_BACKEND_NOT_IMPLEMENTED",
                        "frontend + type checking + contracts + memory analysis passed; C backend is not yet implemented",
                    )
                    .with_span(haplc::span::Span::point(file_id, 0));
                    d.severity = Severity::Warning;
                    d.children.push(
                        "note: memory analysis and C code generation arrive in later compiler phases"
                            .into(),
                    );
                    diags.push(d);
                }
            }
        },
    }

    let has_error = diags.iter().any(Diagnostic::has_error);
    if json {
        println!("{}", render_json_document(&diags, &sources));
    } else {
        for d in &diags {
            eprintln!("{}", d.to_human(&sources));
        }
        if diags.is_empty() {
            eprintln!("ok: no diagnostics");
        }
    }
    if has_error {
        ExitCode::FAILURE
    } else {
        ExitCode::SUCCESS
    }
}
