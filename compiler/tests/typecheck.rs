//! Type-system & contract conformance tests (spec §3–§4).
//! Pipeline stages run in order; a stage's errors stop later stages,
//! mirroring the `check` driver.

use haplc::check::{special_symbols, typecheck};
use haplc::contracts::analyze_contracts;
use haplc::diagnostic::Diagnostic;
use haplc::parser::lex_and_parse;
use haplc::resolve::resolve;
use haplc::span::FileId;

struct Stages {
    frontend: Vec<Diagnostic>,
    types: Vec<Diagnostic>,
    contracts: Vec<Diagnostic>,
}

fn run(src: &str) -> Stages {
    let (mut out, mut interner, lex_diags) = lex_and_parse(src, FileId(0));
    let mut frontend = lex_diags;
    frontend.append(&mut out.diagnostics);
    frontend.extend(resolve(&out.program, &mut interner));
    if frontend.iter().any(|d| d.has_error()) {
        return Stages {
            frontend,
            types: Vec::new(),
            contracts: Vec::new(),
        };
    }
    let specials = special_symbols(&mut interner);
    let checked = typecheck(&out.program, &interner, &specials);
    let types = checked.diagnostics;
    let contracts = if types.iter().any(|d| d.has_error()) {
        Vec::new()
    } else {
        analyze_contracts(&out.program, &interner)
    };
    Stages {
        frontend,
        types,
        contracts,
    }
}

fn error_codes(diags: &[Diagnostic]) -> Vec<&'static str> {
    diags
        .iter()
        .filter(|d| d.has_error())
        .map(|d| d.code)
        .collect()
}

fn corpus(name: &str) -> String {
    let path = format!("{}/../spec/corpus/{name}", env!("CARGO_MANIFEST_DIR"));
    std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"))
}

#[test]
fn corpus_programs_typecheck_without_errors() {
    for name in [
        "a1-semantic-domain.hapl",
        "a2-contracts-generics.hapl",
        "a3-resource-memory.hapl",
        "a4-cli-app.hapl",
    ] {
        let s = run(&corpus(name));
        assert!(
            error_codes(&s.frontend).is_empty(),
            "{name} frontend: {:?}",
            error_codes(&s.frontend)
        );
        assert!(
            error_codes(&s.types).is_empty(),
            "{name} types: {:?}",
            error_codes(&s.types)
        );
        assert!(
            error_codes(&s.contracts).is_empty(),
            "{name} contracts: {:?}",
            error_codes(&s.contracts)
        );
    }
}

#[test]
fn corpus_a2_contract_unknowns_are_warnings_not_proven() {
    let s = run(&corpus("a2-contracts-generics.hapl"));
    let warnings: Vec<&Diagnostic> = s
        .contracts
        .iter()
        .filter(|d| d.code == "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK")
        .collect();
    // divide ensures at return site + divide requires inside divide_checked
    assert_eq!(
        warnings.len(),
        2,
        "expected 2 unknown warnings, got {:?}",
        s.contracts.iter().map(|d| d.code).collect::<Vec<_>>()
    );
    for w in &warnings {
        assert_eq!(w.severity.as_str(), "warning");
        let c = w.contract.as_ref().expect("contract info");
        assert_eq!(c.state.as_str(), "unknown");
    }
}

const SEMANTIC_PRELUDE: &str = "
pub abstraction UserId of UInt64 opaque
pub abstraction OrderId of UInt64 opaque
pub abstraction Seconds of Int64 opaque
    operators {
        + : (Seconds, Seconds) -> Seconds,
        - : (Seconds, Seconds) -> Seconds,
        * : (Seconds, Int64) -> Seconds,
    }
pub abstraction Milliseconds of Int64 opaque
pub abstraction Celsius of Float64 opaque
    operators {
        + : (Celsius, Celsius) -> Celsius,
    }
pub abstraction Fahrenheit of Float64 opaque
    operators {
        + : (Fahrenheit, Fahrenheit) -> Fahrenheit,
    }
";

#[test]
fn user_id_cannot_be_order_id() {
    let src =
        format!("{SEMANTIC_PRELUDE}\npub abstraction f of lambda(a: UserId) -> OrderId {{ a }}\n");
    let s = run(&src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_MISMATCH"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn celsius_plus_fahrenheit_rejected() {
    let src = format!("{SEMANTIC_PRELUDE}\npub abstraction f of lambda(a: Celsius, b: Fahrenheit) -> Celsius {{ a + b }}\n");
    let s = run(&src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_MISMATCH"),
        "expected mismatch, got {:?}",
        s.types
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
}

#[test]
fn seconds_times_seconds_rejected() {
    let src = format!("{SEMANTIC_PRELUDE}\npub abstraction f of lambda(a: Seconds, b: Seconds) -> Seconds {{ a * b }}\n");
    let s = run(&src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_MISMATCH"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn bare_literal_does_not_elaborate_to_opaque() {
    let src = format!("{SEMANTIC_PRELUDE}\npub abstraction f of lambda() -> Seconds {{ 42 }}\n");
    let s = run(&src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_MISMATCH"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn make_without_invariant_returns_value_directly() {
    let src = format!("{SEMANTIC_PRELUDE}\npub abstraction f of lambda(x: Int64) -> Seconds {{ Seconds.make(x) }}\n");
    let s = run(&src);
    assert!(
        error_codes(&s.types).is_empty(),
        "{:?}",
        s.types.iter().map(|d| d.code).collect::<Vec<_>>()
    );
}

#[test]
fn make_with_invariant_returns_result() {
    let src = "
pub abstraction Temperature of Float64 opaque
    ensures self >= -273.15
pub abstraction f of lambda(x: Float64) -> Temperature { Temperature.make(x) }
";
    let s = run(src);
    // Temperature.make returns Result[Temperature, ValidationError] ≠ Temperature
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_MISMATCH"),
        "{:?}",
        error_codes(&s.types)
    );
    assert!(error_codes(&s.contracts).is_empty());
}

#[test]
fn nonexhaustive_match_rejected() {
    let src = "
pub abstraction f of lambda(r: Result[Int64, String]) -> Int64 {
    match r {
        Ok(v) => v,
    }
}
";
    let s = run(src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_NONEXHAUSTIVE_MATCH"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn missing_struct_field_rejected() {
    let src = "
pub abstraction P of struct { x: Int64, y: Int64, }
pub abstraction f of lambda() -> P { P which { x: 1 } }
";
    let s = run(src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_MISSING_FIELD"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn unknown_field_update_rejected() {
    let src = "
pub abstraction P of struct { x: Int64, }
pub abstraction f of lambda(p: P) -> P { p with { z: 1 } }
";
    let s = run(src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_UNKNOWN_FIELD"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn raw_of_imported_type_is_private() {
    let src = "
from \"elsewhere\" use External
pub abstraction f of lambda(x: External) -> Int64 { x.raw }
";
    let s = run(src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_RAW_PRIVATE"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn contract_disproven_at_call_is_error() {
    let src = "
pub abstraction divide of lambda(a: Int64, b: Int64) -> Int64
    requires b != 0
{
    a / b
}
pub abstraction main of lambda() -> Int64 { divide(10, 0) }
";
    let s = run(src);
    assert!(
        error_codes(&s.types).is_empty(),
        "{:?}",
        error_codes(&s.types)
    );
    assert!(
        error_codes(&s.contracts).contains(&"HAPL_CONTRACT_DISPROVEN"),
        "{:?}",
        error_codes(&s.contracts)
    );
    for d in s
        .contracts
        .iter()
        .filter(|d| d.code == "HAPL_CONTRACT_DISPROVEN")
    {
        assert_eq!(d.contract.as_ref().unwrap().state.as_str(), "disproven");
    }
}

#[test]
fn contract_impure_call_is_malformed() {
    let src = "
pub abstraction check of lambda(x: Int64) -> Bool { x > 0 }
pub abstraction f of lambda(a: Int64) -> Int64
    requires check(a)
{
    a
}
";
    let s = run(src);
    assert!(
        error_codes(&s.contracts).contains(&"HAPL_CONTRACT_MALFORMED"),
        "{:?}",
        error_codes(&s.contracts)
    );
}

#[test]
fn contract_proven_by_constant_and_interval() {
    // requires b != 0 proven when b is a nonzero constant at the call site;
    // and inside divide, ensures about the returned quotient of constants
    // is proven via interval/const propagation at the return site.
    let src = "
pub abstraction divide of lambda(a: Int64, b: Int64) -> Int64
    requires b != 0
    ensures result == a / b
{
    a / b
}
pub abstraction main of lambda() -> Int64 { divide(10, 2) }
";
    let s = run(src);
    assert!(
        error_codes(&s.types).is_empty(),
        "{:?}",
        error_codes(&s.types)
    );
    // No disproven/malformed; the ensures at the symbolic return site may be
    // unknown (a/b symbolic) — but the call-site requires must NOT be
    // reported unknown or disproven since b=2 is a nonzero constant.
    for d in &s.contracts {
        assert_ne!(d.code, "HAPL_CONTRACT_DISPROVEN");
        assert_ne!(d.code, "HAPL_CONTRACT_MALFORMED");
    }
    let unknown_requires: Vec<_> = s
        .contracts
        .iter()
        .filter(|d| {
            d.code == "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK"
                && d.contract.as_ref().map(|c| c.kind.as_str()) == Some("requires")
        })
        .collect();
    assert!(
        unknown_requires.is_empty(),
        "requires with constant b=2 must be proven, got unknowns"
    );
}

#[test]
fn temperature_conversion_make_is_not_disproven() {
    // a1's celsius_to_fahrenheit: Fahrenheit ≥ -459.67 must be proven or
    // unknown (runtime check), never disproven.
    let s = run(&corpus("a1-semantic-domain.hapl"));
    for d in &s.contracts {
        assert_ne!(
            d.code, "HAPL_CONTRACT_DISPROVEN",
            "unexpected disproven: {}",
            d.message
        );
        assert_ne!(
            d.code, "HAPL_CONTRACT_MALFORMED",
            "unexpected malformed: {}",
            d.message
        );
    }
}

#[test]
fn hlir_desugars_pipes_to_calls() {
    let src = "
pub abstraction inc of lambda(x: Int64) -> Int64 { x + 1 }
pub abstraction main of lambda() -> Int64 { 41 |> inc }
";
    let (out, mut interner, _lex) = lex_and_parse(src, FileId(0));
    assert!(resolve(&out.program, &mut interner).is_empty());
    let specials = special_symbols(&mut interner);
    let checked = typecheck(&out.program, &interner, &specials);
    assert!(
        checked.diagnostics.iter().all(|d| !d.has_error()),
        "{:?}",
        checked.diagnostics
    );
    let typed = haplc::hlir::lower_to_hlir(&out.program, checked.expr_types);
    fn count_pipe(e: &haplc::ast::Expr) -> usize {
        let mut n = if matches!(
            &e.kind,
            haplc::ast::ExprKind::BinOp {
                op: haplc::ast::BinOp::Pipe,
                ..
            }
        ) {
            1
        } else {
            0
        };
        match &e.kind {
            haplc::ast::ExprKind::Call { callee, args } => {
                n += count_pipe(callee);
                for a in args {
                    n += count_pipe(&a.expr);
                }
            }
            haplc::ast::ExprKind::BinOp { left, right, .. } => {
                n += count_pipe(left) + count_pipe(right);
            }
            _ => {}
        }
        n
    }
    let mut pipes = 0;
    for item in &typed.program.items {
        if let haplc::ast::Item::Decl(d) = item {
            if let haplc::ast::DeclRhs::Function { body, .. } = &d.rhs {
                if let Some(fe) = &body.final_expr {
                    pipes += count_pipe(fe);
                }
            }
        }
    }
    assert_eq!(pipes, 0, "HLIR must contain no pipe operators");
}

#[test]
fn mixed_numeric_arithmetic_rejected() {
    let src = "pub abstraction f of lambda(a: Int64, b: Float64) -> Float64 { a + b }\n";
    let s = run(src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_MISMATCH"),
        "{:?}",
        error_codes(&s.types)
    );
}

#[test]
fn generic_identity_preserves_nominal_type() {
    let src = format!(
        "{SEMANTIC_PRELUDE}\npub abstraction identity[T] of lambda(x: T) -> T {{ x }}\npub abstraction f of lambda(u: UserId) -> UserId {{ identity(u) }}\n"
    );
    let s = run(&src);
    assert!(
        error_codes(&s.types).is_empty(),
        "{:?}",
        s.types
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
}

#[test]
fn conformance_missing_is_error() {
    let src = "
pub abstraction Comparable[T] of interface {
    compare: lambda(lhs: T, rhs: T) -> Ordering,
}
pub abstraction NotOrdered of struct { value: Int64, }
pub abstraction min_of[T: Comparable[T]] of lambda(xs: [T]) -> Result[T, EmptyError]
    requires xs.length > 0
{
    Ok(xs[0])
}
pub abstraction f of lambda() -> Result[NotOrdered, EmptyError] {
    min_of([NotOrdered which { value: 1 }])
}
";
    let s = run(src);
    assert!(
        error_codes(&s.types).contains(&"HAPL_TYPE_CONFORMANCE_MISSING"),
        "{:?}",
        s.types
            .iter()
            .map(|d| (d.code, d.message.clone()))
            .collect::<Vec<_>>()
    );
}
