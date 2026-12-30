// Ported frontend tests (Rust: span/interner/lexer/diagnostic unit
// tests + tests/frontend.rs lexer goldens), run against the Goose
// haplc package. Each test gets a fresh Cx (arenas reset). Exit 0 iff
// all tests pass. Run: goose build frontend_test.goose && ./frontend_test

import std;
import haplc from "../src/haplc";
import haplc.lexer;
import haplc.diag;
import haplc.parser;
import haplc.resolve;
import os;

var failures: i64 = 0;
var total:    i64 = 0;

fn expect(cond: bool, name: u8[:]) -> bool {
    total += 1;
    if !cond {
        failures += 1;
        print("FAIL: ", name);
    }
    return cond;
}

fn fresh(cx: Cx&) {
    cx_reset_arenas();
}

fn test_span(cx: Cx&) {
    expect(span_line_col(cx, 0, 0) == 0, "span empty line_col");
    let f = src_add(cx, "a.hapl", "abc\nde\nfghi");
    expect(f == 0, "span first file id");
    let l1, c1 = span_line_col(cx, f, 0);
    let l2, c2 = span_line_col(cx, f, 3);
    let l3, c3 = span_line_col(cx, f, 4);
    let l4, c4 = span_line_col(cx, f, 6);
    let l5, c5 = span_line_col(cx, f, 7);
    let l6, c6 = span_line_col(cx, f, 999);
    expect(l1 == 1 && c1 == 1, "line_col(0)");
    expect(l2 == 1 && c2 == 4, "line_col(3) at newline");
    expect(l3 == 2 && c3 == 1, "line_col(4)");
    expect(l4 == 2 && c4 == 3, "line_col(6)");
    expect(l5 == 3 && c5 == 1, "line_col(7)");
    expect(l6 == 3 && c6 == 5, "line_col clamps to EOF");
    expect(span_line_start(cx, f, 1) == 0, "line_start(1)");
    expect(span_line_start(cx, f, 2) == 4, "line_start(2)");
    expect(span_line_start(cx, f, 3) == 7, "line_start(3)");
    expect(span_line_start(cx, f, 4) == -1, "line_start(4) none");
    expect(span_line_start(cx, f, 0) == -1, "line_start(0) none");
    let g = src_add(cx, "b.hapl", "x");
    expect(g == 1, "source map sequential ids");
}

fn test_interner(cx: Cx&) {
    let a = sym_intern(cx, "Celsius");
    let b = sym_intern(cx, "Fahrenheit");
    let a2 = sym_intern(cx, "Celsius");
    expect(a == a2 && a != b, "intern idempotent distinct");
    expect(cx.sym_off.len == 2, "intern len 2");
    expect(sym_text(cx, a) == "Celsius", "resolve a");
    expect(sym_text(cx, b) == "Fahrenheit", "resolve b");
    expect(sym_lookup(cx, "Nope") == -1, "lookup missing");
    expect(sym_text(cx, 99) == "", "resolve oob empty (Goose convention)");
}

fn lex_only(cx: Cx&, src: u8[:]) -> i64 {
    let f = src_add(cx, "t.hapl", src);
    return lex_tokenize(cx, cx.srcs[f], f, 0, true);
}

fn test_tokenizes_declaration(cx: Cx&) {
    let first = lex_only(cx, "pub abstraction main of lambda() -> Int32 { 0 }");
    expect(cx.diags.len == 0, "declaration lex clean");
    expect(tok_describe(cx.toks[first].kind) == "'pub'", "tok0 pub");
    expect(tok_describe(cx.toks[first + 1].kind) == "'abstraction'", "tok1 abstraction");
    var saw_arrow = false;
    var last = "";
    var i = first;
    while i < cx.toks.len {
        if tok_describe(cx.toks[i].kind) == "'->'" { saw_arrow = true; }
        last = tok_describe(cx.toks[i].kind);
        i += 1;
    }
    expect(saw_arrow, "tok arrow present");
    expect(last == "end of file", "tok last eof");
}

fn test_numbers_and_ranges(cx: Cx&) {
    let first = lex_only(cx, "1..=10 0xFF 1_000 2.5e-3");
    expect(cx.diags.len == 0, "numbers lex clean");
    var saw_dd = false;
    var saw_float = false;
    var i = first;
    while i < cx.toks.len {
        if cx.toks[i].kind == TK_DOTDOTEQ { saw_dd = true; }
        if cx.toks[i].kind == TK_FLOATLIT { saw_float = true; }
        i += 1;
    }
    expect(saw_dd, "numbers ..= token");
    expect(saw_float, "numbers float token");
}

fn test_string_interp_parts(cx: Cx&) {
    let first = lex_only(cx, "\"hi {name} and {x + 1}!\"");
    expect(cx.diags.len == 0, "interp lex clean");
    let t = cx.toks[first];
    expect(t.kind == TK_STRLIT, "interp token is string");
    expect(t.b == 5, "interp parts count 5");
    expect(cx.parts[t.a + 1].is_expr, "interp part[1] is expr");
    expect(cx.parts[t.a].is_expr == false, "interp part[0] text");
}

fn diag_code(cx: Cx&, idx: i64) -> u8[:] {
    let d = cx.diags[idx];
    return arena_slice(d.code_off, d.code_len);
}

fn test_unterminated_string(cx: Cx&) {
    lex_only(cx, "\"abc");
    var found = false;
    var i = 0;
    while i < cx.diags.len {
        if diag_code(cx, i) == "HAPL_LEX_UNTERMINATED_STRING" { found = true; }
        i += 1;
    }
    expect(found, "unterminated string diag");
}

fn test_invalid_suffix(cx: Cx&) {
    lex_only(cx, "42s");
    var found = false;
    var i = 0;
    while i < cx.diags.len {
        if diag_code(cx, i) == "HAPL_LEX_INVALID_NUMBER_SUFFIX" { found = true; }
        i += 1;
    }
    expect(found, "invalid suffix diag");
}

fn test_comments(cx: Cx&) {
    lex_only(cx, "# hello\n## doc\n42 # trailing");
    expect(cx.comments.len == 3, "comments count 3");
    if cx.comments.len == 3 {
        expect(cx.comments[1].is_doc, "comment[1] is doc");
        expect(arena_slice(cx.comments[0].off, cx.comments[0].len) == "# hello", "comment[0] text");
        expect(arena_slice(cx.comments[2].off, cx.comments[2].len) == "# trailing", "comment[2] text");
    }
    var saw_int = false;
    var i = 0;
    while i < cx.toks.len {
        if cx.toks[i].kind == TK_INTLIT { saw_int = true; }
        i += 1;
    }
    expect(saw_int, "comments int token present");
}

fn test_spans(cx: Cx&) {
    let first = lex_only(cx, "ab cd");
    let t2 = cx.toks[first + 1];
    expect(t2.start == 3 && t2.end == 5, "token byte span 3..5");
}

fn test_golden_token_stream(cx: Cx&) {
    let first = lex_only(cx, "pub abstraction x of Int64 = 1 + 2");
    expect(cx.diags.len == 0, "golden lex clean");
    let want = ["'pub'", "'abstraction'", "identifier", "'of'", "identifier", "'='", "integer literal", "'+'", "integer literal", "end of file"];
    var i = 0;
    while i < 10 {
        let got = tok_describe(cx.toks[first + i].kind);
        if !expect(got == want[i], cmd_name(i)) { print("  want ", want[i], " got ", got); }
        i += 1;
    }
}

fn cmd_name(i: i64) -> u8[>..] {
    var s: u8[>..] = [];
    format(s, "golden token ", i);
    return s;
}

fn test_diag_rendering(cx: Cx&) {
    let f = src_add(cx, "a.hapl", "x: Celsius\ny: Fahrenheit\n");
    let idx = diag_error(cx, "HAPL_TYPE_MISMATCH", "incompatible semantic types");
    diag_span(cx, idx, f, 12, 22);
    diag_related(cx, idx, f, 3, 10, "declared here");
    diag_expected_found(cx, idx, "Celsius", "Fahrenheit");
    diag_contract(cx, idx, "requires", "b != 0", CS_UNKNOWN);
    diag_fix(cx, idx, f, 12, 22, "celsius_to_fahrenheit(y)", FIX_MACHINE);
    diag_child(cx, idx, "help: convert explicitly");

    var doc: u8[>..] = [];
    render_json_range(cx, doc, 0, 1);
    expect(doc[..19] == "{\"schema\":1,\"diagno", "json doc prefix");
    var has_code = false;
    var has_state = false;
    var has_conf = false;
    var has_bytes = false;
    // substring checks on the rendered doc (test-only helper logic)
    var i = 0;
    while i + 18 < doc.len {
        let w = doc[i..i + 18];
        if w == "\"code\":\"HAPL_TYPE_" { has_code = true; }
        i += 1;
    }
    i = 0;
    while i < doc.len {
        if doc[i] == '[' && i + 6 < doc.len && doc[i + 1] == '1' && doc[i + 2] == '2' && doc[i + 3] == ',' && doc[i + 4] == '2' && doc[i + 5] == '2' { has_bytes = true; }
        i += 1;
    }
    has_state = contains(doc, "\"state\":\"unknown\"");
    has_conf = contains(doc, "\"confidence\":\"machine-applicable\"");
    expect(has_code, "json has code");
    expect(has_state, "json has contract state unknown");
    expect(has_conf, "json has fix confidence");
    expect(has_bytes, "json has bytes [12,22]");

    var human: u8[>..] = [];
    diag_human_into(cx, human, idx);
    expect(contains(human, "error[HAPL_TYPE_MISMATCH]"), "human prefix");
    expect(contains(human, "[unknown]"), "human unknown state");
    expect(contains(human, "expected Celsius, found Fahrenheit"), "human expected/found");
}

fn contains(hay: u8[:], needle: u8[:]) -> bool {
    if needle.len == 0 { return true; }
    var i = 0;
    while i + needle.len <= hay.len {
        if hay[i..i + needle.len] == needle { return true; }
        i += 1;
    }
    return false;
}

fn test_json_escaping(cx: Cx&) {
    var out: u8[>..] = [];
    json_str_into(out, "a\"b\\c\nd");
    expect(out == "\"a\\\"b\\\\c\\nd\"", "json escape basic");
    var out2: u8[>..] = [];
    var ctrl: u8[>..] = [];
    ctrl.push(1);
    json_str_into(out2, ctrl);
    expect(out2 == "\"\\u0001\"", "json escape control");
    var out3: u8[>..] = [];
    json_str_into(out3, "héllo");
    expect(out3 == "\"héllo\"", "json escape non-ascii passthrough");
}

fn test_empty_json_doc(cx: Cx&) {
    var out: u8[>..] = [];
    render_json_range(cx, out, 0, 0);
    expect(out == "{\"schema\":1,\"diagnostics\":[]}", "empty json doc");
}

fn parse_src(cx: Cx&, src: u8[:]) -> i64 {
    let f = src_add(cx, "t.hapl", src);
    let lo = cx.diags.len;
    lex_and_parse_file(cx, f, 0);
    return cx.diags.len - lo;
}

fn test_parse_corpus_clean(cx: Cx&) {
    let names = ["a1-semantic-domain.hapl", "a2-contracts-generics.hapl", "a3-resource-memory.hapl", "a4-cli-app.hapl"];
    var i = 0;
    while i < 4 {
        var text: u8[>..] = [];
        var path: u8[>..] = [];
        path.append("../../spec/corpus/");
        path.append(names[i]);
        guard read_file(path, text) else { expect(false, "corpus readable"); return; };
        let d0 = cx.diags.len;
        let f = src_add(cx, path, text);
        lex_and_parse_file(cx, f, 0);
        expect(cx.diags.len == d0, names[i]);
        i += 1;
    }
}

fn test_invalid_sources(cx: Cx&) {
    let srcs = ["", "abstraction", "pub abstraction x of", "pub abstraction x of lambda(",
        "pub abstraction x of struct { a: ", "\"unterminated",
        "pub abstraction x of Int64 = 1 +", "match", "{{{",
        "pub abstraction x of lambda(a: Int64) -> Int64 { a + }"];
    var i = 0;
    while i < 10 {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let n = parse_src(cx2, srcs[i]);
        if srcs[i].len > 0 {
            expect(n > 0, "invalid source diagnosed");
        }
        i += 1;
    }
}

fn test_prefixes_no_panic(cx: Cx&) {
    var text: u8[>..] = [];
    guard read_file("../../spec/corpus/a1-semantic-domain.hapl", text) else { expect(false, "a1 readable"); return; };
    var i = 0;
    while i <= text.len {
        var end = i;
        while end > 0 && end < text.len && text[end] >= 0x80 && text[end] <= 0xBF { end -= 1; }
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let f = src_add(cx2, "a1.hapl", text[..end]);
        lex_and_parse_file(cx2, f, 0);
        i += 7;
    }
    var cx3 = Cx { sym_dict: dictionary<u8[:], i64> {} };
    let f3 = src_add(cx3, "a1.hapl", text);
    lex_and_parse_file(cx3, f3, 0);
    expect(true, "prefixes completed");
}

fn test_interp_parse(cx: Cx&) {
    let n = parse_src(cx, "pub abstraction main of lambda(name: String) -> String { \"hi {name.to_upper()} n={1 + 2}\" }");
    expect(n == 0, "interp parse clean");
}

fn test_golden_items(cx: Cx&) {
    let n = parse_src(cx, "pub abstraction x of Int64 = 1 + 2\n");
    expect(n == 0, "golden parse clean");
    expect(cx.items.len == 1, "golden one item");
    expect(cx.decls.len == 1, "golden one decl");
}

fn test_extern_repr_parse(cx: Cx&) {
    let n = parse_src(cx, "pub abstraction Point of struct repr(C) { x: Float64, y: Float64, }\npub abstraction c_sqrt of extern \"sqrt\" lambda(v: Float64) -> Float64\n");
    expect(n == 0, "extern/repr parse clean");
    expect(cx.decls.len == 2, "extern/repr two decls");
}

fn count_code(cx: Cx&, lo: i64, hi: i64, code: u8[:]) -> i64 {
    var n = 0;
    var i = lo;
    while i < hi {
        if diag_code(cx, i) == code { n += 1; }
        i += 1;
    }
    return n;
}

fn frontend_parse_resolve(cx: Cx&, src: u8[:]) -> i64, i64, i64 {
    // Returns (parse_diag_count, resolve_lo, resolve_hi); parse diags are [0,lo).
    let f = src_add(cx, "t.hapl", src);
    lex_and_parse_file(cx, f, 0);
    let lo = cx.diags.len;
    let rlo, rhi = resolve_program(cx);
    return lo, rlo, rhi;
}

fn test_resolve_corpus_clean(cx: Cx&) {
    let names = ["a1-semantic-domain.hapl", "a2-contracts-generics.hapl", "a3-resource-memory.hapl", "a4-cli-app.hapl"];
    var i = 0;
    while i < 4 {
        var text: u8[>..] = [];
        var path: u8[>..] = [];
        path.append("../../spec/corpus/");
        path.append(names[i]);
        guard read_file(path, text) else { expect(false, "corpus readable (resolve)"); return; };
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let plo2, rlo, rhi = frontend_parse_resolve(cx2, text);
        expect(plo2 == 0, names[i]);
        expect(rhi == rlo, "resolve clean");
        i += 1;
    }
}

fn test_undefined_name(cx: Cx&) {
    let plo, rlo, rhi = frontend_parse_resolve(cx, "pub abstraction main of lambda() -> Int32 { missing_fn(1) }");
    expect(plo == 0, "undefined-name parse clean");
    expect(rhi - rlo == 1, "undefined-name exactly one resolve diag");
    expect(count_code(cx, rlo, rhi, "HAPL_RESOLVE_UNDEFINED_NAME") == 1, "undefined-name code");
}

fn test_duplicate_definition(cx: Cx&) {
    let plo, rlo, rhi = frontend_parse_resolve(cx, "pub abstraction x of Int64 = 1\npub abstraction x of Int64 = 2\n");
    expect(count_code(cx, rlo, rhi, "HAPL_RESOLVE_DUPLICATE_DEFINITION") >= 1, "duplicate definition code");
}

fn test_interp_resolve(cx: Cx&) {
    let plo, rlo, rhi = frontend_parse_resolve(cx, "pub abstraction main of lambda(name: String) -> String { \"hi {name.to_upper()} n={1 + 2}\" }");
    expect(plo == 0, "interp parse clean (resolve)");
    expect(rhi == rlo, "interp resolve clean");
}

fn run_one(name: u8[:], which: i64) {
    var cx = Cx { sym_dict: dictionary<u8[:], i64> {} };
    cx_reset_arenas();
    if which == 0 { test_span(cx); }
    if which == 1 { test_interner(cx); }
    if which == 2 { test_tokenizes_declaration(cx); }
    if which == 3 { test_numbers_and_ranges(cx); }
    if which == 4 { test_string_interp_parts(cx); }
    if which == 5 { test_unterminated_string(cx); }
    if which == 6 { test_invalid_suffix(cx); }
    if which == 7 { test_comments(cx); }
    if which == 8 { test_spans(cx); }
    if which == 9 { test_golden_token_stream(cx); }
    if which == 10 { test_diag_rendering(cx); }
    if which == 11 { test_json_escaping(cx); }
    if which == 12 { test_empty_json_doc(cx); }
    if which == 13 { test_parse_corpus_clean(cx); }
    if which == 14 { test_invalid_sources(cx); }
    if which == 15 { test_prefixes_no_panic(cx); }
    if which == 16 { test_interp_parse(cx); }
    if which == 17 { test_golden_items(cx); }
    if which == 18 { test_extern_repr_parse(cx); }
    if which == 19 { test_resolve_corpus_clean(cx); }
    if which == 20 { test_undefined_name(cx); }
    if which == 21 { test_duplicate_definition(cx); }
    if which == 22 { test_interp_resolve(cx); }
    print("ran ", name);
}

fn main() {
    run_one("span", 0);
    run_one("interner", 1);
    run_one("tokenizes_declaration", 2);
    run_one("numbers_and_ranges", 3);
    run_one("string_interp_parts", 4);
    run_one("unterminated_string", 5);
    run_one("invalid_suffix", 6);
    run_one("comments", 7);
    run_one("spans", 8);
    run_one("golden_token_stream", 9);
    run_one("diag_rendering", 10);
    run_one("json_escaping", 11);
    run_one("empty_json_doc", 12);
    run_one("parse_corpus_clean", 13);
    run_one("invalid_sources", 14);
    run_one("prefixes_no_panic", 15);
    run_one("interp_parse", 16);
    run_one("golden_items", 17);
    run_one("extern_repr_parse", 18);
    run_one("resolve_corpus_clean", 19);
    run_one("undefined_name", 20);
    run_one("duplicate_definition", 21);
    run_one("interp_resolve", 22);
    print("frontend_test: ", total - failures, "/", total, " checks passed");
    if failures > 0 { exit(1); }
}
