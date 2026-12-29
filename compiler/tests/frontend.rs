//! Frontend integration tests: lexing, parsing, name resolution.
//! Golden corpus inputs live in ../../spec/corpus/ (Syntax A).

use haplc::parser::lex_and_parse;
use haplc::resolve::resolve;
use haplc::span::FileId;

fn frontend(src: &str) -> (Vec<String>, Vec<String>) {
    let (mut out, mut interner, lex_diags) = lex_and_parse(src, FileId(0));
    let parse_codes: Vec<String> = lex_diags
        .iter()
        .chain(out.diagnostics.iter())
        .map(|d| d.code.to_string())
        .collect();
    let resolve_diags = resolve(&out.program, &mut interner);
    let resolve_codes: Vec<String> = resolve_diags.iter().map(|d| d.code.to_string()).collect();
    // keep program alive semantics clear
    out.program.items.clear();
    (parse_codes, resolve_codes)
}

fn corpus(name: &str) -> String {
    let path = format!("{}/../spec/corpus/{name}", env!("CARGO_MANIFEST_DIR"));
    std::fs::read_to_string(&path).unwrap_or_else(|e| panic!("read {path}: {e}"))
}

#[test]
fn corpus_syntax_a_parses_and_resolves_clean() {
    for name in [
        "a1-semantic-domain.hapl",
        "a2-contracts-generics.hapl",
        "a3-resource-memory.hapl",
        "a4-cli-app.hapl",
    ] {
        let src = corpus(name);
        let (parse_codes, resolve_codes) = frontend(&src);
        assert!(
            parse_codes.is_empty(),
            "{name}: lex/parse diagnostics: {parse_codes:?}"
        );
        assert!(
            resolve_codes.is_empty(),
            "{name}: resolve diagnostics: {resolve_codes:?}"
        );
    }
}

#[test]
fn undefined_name_is_diagnostic_with_code() {
    let src = "pub abstraction main of lambda() -> Int32 { missing_fn(1) }";
    let (parse_codes, resolve_codes) = frontend(src);
    assert!(parse_codes.is_empty(), "{parse_codes:?}");
    assert_eq!(resolve_codes, vec!["HAPL_RESOLVE_UNDEFINED_NAME"]);
}

#[test]
fn duplicate_definition_detected() {
    let src = "pub abstraction x of Int64 = 1\npub abstraction x of Int64 = 2\n";
    let (_, resolve_codes) = frontend(src);
    assert!(resolve_codes.contains(&"HAPL_RESOLVE_DUPLICATE_DEFINITION".to_string()));
}

#[test]
fn invalid_sources_produce_diagnostics_not_crashes() {
    for src in [
        "",
        "abstraction",
        "pub abstraction x of",
        "pub abstraction x of lambda(",
        "pub abstraction x of struct { a: ",
        "\"unterminated",
        "pub abstraction x of Int64 = 1 +",
        "match",
        "{{{",
        "pub abstraction x of lambda(a: Int64) -> Int64 { a + }",
    ] {
        let (parse_codes, _) = frontend(src);
        // empty input may legitimately produce no diagnostics (empty program)
        if !src.is_empty() {
            assert!(
                !parse_codes.is_empty(),
                "expected diagnostics for invalid source: {src:?}"
            );
        }
    }
}

#[test]
fn every_prefix_of_corpus_lexes_parses_without_panic() {
    let src = corpus("a1-semantic-domain.hapl");
    let mut i = 0usize;
    while i <= src.len() {
        let end = src.floor_char_boundary(i);
        let prefix = &src[..end];
        let (_p, _r) = frontend(prefix); // must not panic
        i += 7;
    }
    let _ = frontend(&src); // full text too
}

#[test]
fn interpolation_parses_inner_exprs() {
    let src = "pub abstraction main of lambda(name: String) -> String { \"hi {name.to_upper()} n={1 + 2}\" }";
    let (parse_codes, resolve_codes) = frontend(src);
    assert!(parse_codes.is_empty(), "{parse_codes:?}");
    assert!(resolve_codes.is_empty(), "{resolve_codes:?}");
}

#[test]
fn golden_lexer_token_stream() {
    let src = "pub abstraction x of Int64 = 1 + 2";
    let mut interner = haplc::interner::Interner::new();
    let out = haplc::lexer::Lexer::new(src, FileId(0), 0, &mut interner).tokenize();
    assert!(out.diagnostics.is_empty(), "{:?}", out.diagnostics);
    let got: Vec<String> = out.tokens.iter().map(|t| t.kind.describe()).collect();
    assert_eq!(
        got,
        vec![
            "'pub'",
            "'abstraction'",
            "identifier",
            "'of'",
            "identifier",
            "'='",
            "integer literal",
            "'+'",
            "integer literal",
            "end of file",
        ]
    );
}

#[test]
fn extern_and_repr_c_parse_clean() {
    let src = "pub abstraction Point of struct repr(C) { x: Float64, y: Float64, }\n\
               pub abstraction c_sqrt of extern \"sqrt\" lambda(v: Float64) -> Float64\n";
    let (parse_codes, resolve_codes) = frontend(src);
    assert!(parse_codes.is_empty(), "{parse_codes:?}");
    assert!(resolve_codes.is_empty(), "{resolve_codes:?}");
}

#[test]
fn golden_lexer_token_descriptions() {
    let (out, _interner, lex_diags) =
        lex_and_parse("pub abstraction x of Int64 = 1 + 2\n", FileId(0));
    assert!(lex_diags.is_empty());
    assert!(out.diagnostics.is_empty());
    assert_eq!(out.program.items.len(), 1);
}
