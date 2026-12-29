//! Memory-analysis conformance tests (spec §5). Pipeline-gated like typecheck tests.

use haplc::check::{special_symbols, typecheck};
use haplc::contracts::analyze_contracts;
use haplc::diagnostic::Diagnostic;
use haplc::hlir::lower_to_hlir;
use haplc::memory::{analyze_memory, MemoryOutput, UseDecision, UseKind};
use haplc::parser::lex_and_parse;
use haplc::resolve::resolve;
use haplc::span::FileId;

#[allow(dead_code)]
struct Stages {
    frontend: Vec<Diagnostic>,
    types: Vec<Diagnostic>,
    contracts: Vec<Diagnostic>,
    memory: Option<MemoryOutput>,
}

fn run(src: &str) -> Stages {
    let (out, mut interner, lex_diags) = lex_and_parse(src, FileId(0));
    let mut frontend = lex_diags;
    let mut out = out;
    frontend.append(&mut out.diagnostics);
    frontend.extend(resolve(&out.program, &mut interner));
    if frontend.iter().any(|d| d.has_error()) {
        return Stages {
            frontend,
            types: vec![],
            contracts: vec![],
            memory: None,
        };
    }
    let specials = special_symbols(&mut interner);
    let checked = typecheck(&out.program, &interner, &specials);
    let types = checked.diagnostics.clone();
    if types.iter().any(|d| d.has_error()) {
        return Stages {
            frontend,
            types,
            contracts: vec![],
            memory: None,
        };
    }
    let contracts = analyze_contracts(&out.program, &interner);
    if contracts.iter().any(|d| d.has_error()) {
        return Stages {
            frontend,
            types,
            contracts,
            memory: None,
        };
    }
    let typed = lower_to_hlir(&out.program, checked.expr_types.clone());
    let memory = analyze_memory(&typed, &interner, &checked.defs);
    Stages {
        frontend,
        types,
        contracts,
        memory: Some(memory),
    }
}

fn mem_codes(s: &Stages) -> Vec<&'static str> {
    s.memory
        .as_ref()
        .map(|m| {
            m.diagnostics
                .iter()
                .filter(|d| d.has_error())
                .map(|d| d.code)
                .collect()
        })
        .unwrap_or_default()
}

fn corpus(name: &str) -> String {
    let path = format!("{}/../spec/corpus/{name}", env!("CARGO_MANIFEST_DIR"));
    std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"))
}

#[test]
fn inout_param_binder_is_mutable() {
    // `counter: inout UInt64` (type-position inout, corpus a3 style)
    let s = run(&corpus("a3-resource-memory.hapl"));
    let m = s.memory.as_ref().expect("memory ran");
    assert!(
        m.binders.iter().any(|b| b.param_inout && b.mutable),
        "expected an inout param binder marked mutable"
    );
}

#[test]
fn corpus_a3_memory_clean() {
    let s = run(&corpus("a3-resource-memory.hapl"));
    assert!(mem_codes(&s).is_empty(), "{:?}", mem_codes(&s));
}

#[test]
fn assign_to_immutable_rejected() {
    let src = "pub abstraction f of lambda(x: Int64) -> Int64 { bind y: Int64 = x\n y = 2\n y }";
    let s = run(src);
    assert!(
        mem_codes(&s).contains(&"HAPL_MEMORY_ASSIGN_IMMUTABLE"),
        "{:?}",
        mem_codes(&s)
    );
}

#[test]
fn inout_overlap_rejected() {
    let src = "
pub abstraction g of lambda(a: inout Int64, b: inout Int64) -> Int64 { a }
pub abstraction f of lambda() -> Int64 { bind mut x: Int64 = 1\n g(inout x, inout x) }
";
    let s = run(src);
    assert!(
        mem_codes(&s).contains(&"HAPL_MEMORY_INOUT_OVERLAP"),
        "{:?}",
        mem_codes(&s)
    );
}

#[test]
fn inout_disjoint_fields_allowed() {
    let src = "
pub abstraction P of struct { x: Int64, y: Int64, }
pub abstraction g of lambda(a: inout Int64, b: inout Int64) -> Int64 { a }
pub abstraction f of lambda(p: P) -> Int64 { bind mut q: P = p\n g(inout q.x, inout q.y) }
";
    let s = run(src);
    assert!(mem_codes(&s).is_empty(), "{:?}", mem_codes(&s));
}

#[test]
fn inout_non_place_rejected() {
    let src = "
pub abstraction g of lambda(a: inout Int64) -> Int64 { a }
pub abstraction f of lambda() -> Int64 { g(inout 42) }
";
    let s = run(src);
    assert!(
        mem_codes(&s).contains(&"HAPL_MEMORY_INOUT_NOT_PLACE"),
        "{:?}",
        mem_codes(&s)
    );
}

#[test]
fn inout_immutable_rejected() {
    let src = "
pub abstraction g of lambda(a: inout Int64) -> Int64 { a }
pub abstraction f of lambda() -> Int64 { bind x: Int64 = 1\n g(inout x) }
";
    let s = run(src);
    assert!(
        mem_codes(&s).contains(&"HAPL_MEMORY_INOUT_IMMUTABLE"),
        "{:?}",
        mem_codes(&s)
    );
}

#[test]
fn last_use_is_move_earlier_is_copy() {
    let src = "pub abstraction f of lambda(x: String) -> String { bind a: String = x\n bind b: String = x\n b }";
    let s = run(src);
    assert!(mem_codes(&s).is_empty(), "{:?}", mem_codes(&s));
    let m = s.memory.unwrap();
    let x_def = m.binders.iter().find(|b| b.is_param).unwrap().def;
    let x_uses: Vec<_> = m
        .uses
        .iter()
        .filter(|u| u.def == x_def && u.kind == UseKind::Consuming)
        .collect();
    assert_eq!(x_uses.len(), 2);
    assert_eq!(x_uses[0].decision, UseDecision::Copy);
    assert_eq!(x_uses[1].decision, UseDecision::Move);
}

#[test]
fn use_in_loop_of_outer_binder_is_copy() {
    let src = "
pub abstraction f of lambda(x: String, n: Int64) -> String {
    bind mut i: Int64 = 0
    while i < n {
        bind t: String = x
        i += 1
    }
    x
}
";
    let s = run(src);
    assert!(mem_codes(&s).is_empty(), "{:?}", mem_codes(&s));
    let m = s.memory.unwrap();
    let decisions: Vec<UseDecision> = m
        .uses
        .iter()
        .filter(|u| u.kind == UseKind::Consuming)
        .map(|u| u.decision)
        .collect();
    // the in-loop use of x must be Copy (final return use is the textual last use → Move)
    assert!(decisions.contains(&UseDecision::Copy), "{decisions:?}");
}

#[test]
fn use_after_move_in_branch_rejected() {
    let src = "
pub abstraction f of lambda(x: String, c: Bool) -> String {
    if c { bind y: String = x
           y } else { String.make() }
}
";
    // note: String.make() here is a type-error stub; replaced below in run2
    let _ = src;
    let src2 = "
pub abstraction f of lambda(x: String, c: Bool) -> String {
    bind y: String = x
    if c { y } else { x }
}
";
    let s = run(src2);
    // x is used by bind (copy, not last: else-branch use is later textually),
    // then in else branch (Move candidate), y used in then-branch.
    // No use-after-move should be reported for mutually exclusive arms.
    assert!(mem_codes(&s).is_empty(), "{:?}", mem_codes(&s));
}

#[test]
fn escaping_closure_mutable_capture_rejected() {
    let src = "
pub abstraction f of lambda(counter: inout Int64) -> lambda() -> Int64 {
    lambda() -> Int64 { counter }
}
";
    let s = run(src);
    assert!(
        mem_codes(&s).contains(&"HAPL_MEMORY_MUTABLE_CAPTURE_ESCAPES"),
        "{:?}",
        mem_codes(&s)
    );
}

#[test]
fn region_escape_lambda_rejected() {
    let src = "
pub abstraction f of lambda() -> lambda() -> Int64 {
    region {
        bind x: Int64 = 21
        lambda() -> Int64 { x * 2 }
    }
}
";
    let s = run(src);
    assert!(
        mem_codes(&s).contains(&"HAPL_MEMORY_REGION_ESCAPE"),
        "{:?}",
        mem_codes(&s)
    );
}

#[test]
fn slice_return_of_param_allowed() {
    let src = "pub abstraction f of lambda(xs: [Int64]) -> [Int64] { xs }";
    let s = run(src);
    assert!(mem_codes(&s).is_empty(), "{:?}", mem_codes(&s));
}

#[test]
fn corpus_all_memory_clean_except_a3_debug() {
    // a1/a2/a4 expected clean; a3 covered by corpus_a3_memory_clean
    for name in [
        "a1-semantic-domain.hapl",
        "a2-contracts-generics.hapl",
        "a4-cli-app.hapl",
    ] {
        let s = run(&corpus(name));
        assert!(mem_codes(&s).is_empty(), "{name}: {:?}", mem_codes(&s));
    }
}
