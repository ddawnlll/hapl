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
import haplc.check;
import haplc.ty;
import haplc.hlir;
import haplc.contracts;
import haplc.memory;
import haplc.allocfree;
import haplc.stackuse;
import haplc.lint;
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

fn semantic_prelude() -> u8[>..] {
    var s: u8[>..] = [];
    s.append("pub abstraction UserId of UInt64 opaque\n");
    s.append("pub abstraction OrderId of UInt64 opaque\n");
    s.append("pub abstraction Seconds of Int64 opaque\n");
    s.append("    operators {\n");
    s.append("        + : (Seconds, Seconds) -> Seconds,\n");
    s.append("        - : (Seconds, Seconds) -> Seconds,\n");
    s.append("        * : (Seconds, Int64) -> Seconds,\n");
    s.append("    }\n");
    s.append("pub abstraction Milliseconds of Int64 opaque\n");
    s.append("pub abstraction Celsius of Float64 opaque\n");
    s.append("    operators {\n");
    s.append("        + : (Celsius, Celsius) -> Celsius,\n");
    s.append("    }\n");
    s.append("pub abstraction Fahrenheit of Float64 opaque\n");
    s.append("    operators {\n");
    s.append("        + : (Fahrenheit, Fahrenheit) -> Fahrenheit,\n");
    s.append("    }\n");
    return s;
}

fn has_error_in(cx: Cx&, lo: i64, hi: i64) -> bool {
    var i = lo;
    while i < hi {
        if cx.diags[i].sev == SEV_ERROR { return true; }
        i += 1;
    }
    return false;
}

// Mirrors Rust Stages::run (frontend -> types gating). Returns types range.
fn types_run(cx: Cx&, src: u8[:]) -> i64, i64 {
    let f = src_add(cx, "t.hapl", src);
    lex_and_parse_file(cx, f, 0);
    let _rlo, _rhi = resolve_program(cx);
    if has_error_in(cx, 0, cx.diags.len) {
        return cx.diags.len, cx.diags.len;
    }
    var chk = Chk {};
    special_symbols(cx, chk);
    typecheck_program(cx, chk);
    return _rhi, cx.diags.len;
}

fn expect_types_code(cx: Cx&, lo: i64, hi: i64, code: u8[:], name: u8[:]) {
    expect(count_code(cx, lo, hi, code) >= 1, name);
}

fn test_corpus_types_clean(cx: Cx&) {
    let names = ["a1-semantic-domain.hapl", "a2-contracts-generics.hapl", "a3-resource-memory.hapl", "a4-cli-app.hapl"];
    var i = 0;
    while i < 4 {
        var text: u8[>..] = [];
        var path: u8[>..] = [];
        path.append("../../spec/corpus/");
        path.append(names[i]);
        guard read_file(path, text) else { expect(false, "corpus readable (types)"); return; };
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let _tlo, thi = types_run(cx2, text);
        expect(!has_error_in(cx2, 0, thi), names[i]);
        i += 1;
    }
}

fn with_prelude(cx: Cx&, suffix: u8[:]) -> i64, i64 {
    var src: u8[>..] = [];
    src.append(semantic_prelude());
    src.append("\n");
    src.append(suffix);
    return types_run(cx, src);
}

fn test_user_id_order(cx: Cx&) {
    let lo, hi = with_prelude(cx, "pub abstraction f of lambda(a: UserId) -> OrderId { a }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_MISMATCH", "user_id mismatch");
}

fn test_celsius_fahrenheit(cx: Cx&) {
    let lo, hi = with_prelude(cx, "pub abstraction f of lambda(a: Celsius, b: Fahrenheit) -> Celsius { a + b }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_MISMATCH", "celsius+fahrenheit mismatch");
}

fn test_seconds_times_seconds(cx: Cx&) {
    let lo, hi = with_prelude(cx, "pub abstraction f of lambda(a: Seconds, b: Seconds) -> Seconds { a * b }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_MISMATCH", "seconds*seconds mismatch");
}

fn test_bare_literal_opaque(cx: Cx&) {
    let lo, hi = with_prelude(cx, "pub abstraction f of lambda() -> Seconds { 42 }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_MISMATCH", "bare literal mismatch");
}

fn test_make_without_invariant(cx: Cx&) {
    let lo, hi = with_prelude(cx, "pub abstraction f of lambda(x: Int64) -> Seconds { Seconds.make(x) }\n");
    expect(!has_error_in(cx, lo, hi), "make without invariant clean");
}

fn test_make_with_invariant(cx: Cx&) {
    let lo, hi = types_run(cx, "pub abstraction Temperature of Float64 opaque\n    ensures self >= -273.15\npub abstraction f of lambda(x: Float64) -> Temperature { Temperature.make(x) }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_MISMATCH", "make with invariant returns Result mismatch");
}

fn test_nonexhaustive(cx: Cx&) {
    let lo, hi = types_run(cx, "pub abstraction f of lambda(r: Result[Int64, String]) -> Int64 {\n    match r {\n        Ok(v) => v,\n    }\n}\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_NONEXHAUSTIVE_MATCH", "nonexhaustive match");
}

fn test_missing_field(cx: Cx&) {
    let lo, hi = types_run(cx, "pub abstraction P of struct { x: Int64, y: Int64, }\npub abstraction f of lambda() -> P { P which { x: 1 } }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_MISSING_FIELD", "missing field");
}

fn test_unknown_field_update(cx: Cx&) {
    let lo, hi = types_run(cx, "pub abstraction P of struct { x: Int64, }\npub abstraction f of lambda(p: P) -> P { p with { z: 1 } }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_UNKNOWN_FIELD", "unknown field update");
}

fn test_raw_private(cx: Cx&) {
    let lo, hi = types_run(cx, "from \"elsewhere\" use External\npub abstraction f of lambda(x: External) -> Int64 { x.raw }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_RAW_PRIVATE", "raw private");
}

fn test_mixed_numeric(cx: Cx&) {
    let lo, hi = types_run(cx, "pub abstraction f of lambda(a: Int64, b: Float64) -> Float64 { a + b }\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_MISMATCH", "mixed numeric mismatch");
}

fn test_generic_identity(cx: Cx&) {
    let lo, hi = with_prelude(cx, "pub abstraction identity[T] of lambda(x: T) -> T { x }\npub abstraction f of lambda(u: UserId) -> UserId { identity(u) }\n");
    expect(!has_error_in(cx, lo, hi), "generic identity clean");
}

fn test_conformance_missing(cx: Cx&) {
    let lo, hi = types_run(cx, "pub abstraction Comparable[T] of interface {\n    compare: lambda(lhs: T, rhs: T) -> Ordering,\n}\npub abstraction NotOrdered of struct { value: Int64, }\npub abstraction min_of[T: Comparable[T]] of lambda(xs: [T]) -> Result[T, EmptyError]\n    requires xs.length > 0\n{\n    Ok(xs[0])\n}\npub abstraction f of lambda() -> Result[NotOrdered, EmptyError] {\n    min_of([NotOrdered which { value: 1 }])\n}\n");
    expect_types_code(cx, lo, hi, "HAPL_TYPE_CONFORMANCE_MISSING", "conformance missing");
}

fn test_hlir_pipes(cx: Cx&) {
    let src = "pub abstraction inc of lambda(x: Int64) -> Int64 { x + 1 }\npub abstraction main of lambda() -> Int64 { 41 |> inc }\n";
    let f = src_add(cx, "t.hapl", src);
    lex_and_parse_file(cx, f, 0);
    let _rlo, _rhi = resolve_program(cx);
    var chk = Chk {};
    special_symbols(cx, chk);
    typecheck_program(cx, chk);
    expect(!has_error_in(cx, 0, cx.diags.len), "pipe program checks clean");
    hlir_lower(cx);
    var pipes = 0;
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            if d.rhs == RHS_FUNCTION {
                let fe = cx.blocks[d.d].final_expr;
                if fe >= 0 { pipes += hlir_count_pipes(cx, fe); }
            }
        }
        ii += 1;
    }
    expect(pipes == 0, "hlir has no pipes");
    // main (second decl) final expr is now a Call with fresh id, first arg 41.
    let d2 = cx.decls[1];
    let fe2 = cx.blocks[d2.d].final_expr;
    expect(cx.exprs[fe2].kind == EK_CALL, "pipe became call");
    expect(cx.exprs[fe2].id >= 1073741824, "pipe fresh hlir id");
    let a0 = cx.callargs[cx.exprs[fe2].kid0].expr;
    expect(cx.exprs[a0].kind == EK_INTLIT, "pipe first arg is left operand");
}

fn contracts_run(cx: Cx&, src: u8[:]) -> i64, i64 {
    let f = src_add(cx, "t.hapl", src);
    lex_and_parse_file(cx, f, 0);
    let _rlo, _rhi = resolve_program(cx);
    if has_error_in(cx, 0, cx.diags.len) {
        return cx.diags.len, cx.diags.len;
    }
    var chk = Chk {};
    special_symbols(cx, chk);
    typecheck_program(cx, chk);
    if has_error_in(cx, _rhi, cx.diags.len) {
        return cx.diags.len, cx.diags.len;
    }
    let clo, chi = analyze_contracts(cx, false);
    return clo, chi;
}

fn test_corpus_contracts_clean(cx: Cx&) {
    let names = ["a1-semantic-domain.hapl", "a2-contracts-generics.hapl", "a3-resource-memory.hapl", "a4-cli-app.hapl"];
    var i = 0;
    while i < 4 {
        var text: u8[>..] = [];
        var path: u8[>..] = [];
        path.append("../../spec/corpus/");
        path.append(names[i]);
        guard read_file(path, text) else { expect(false, "corpus readable (contracts)"); return; };
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let _clo, chi = contracts_run(cx2, text);
        expect(!has_error_in(cx2, _clo, chi), names[i]);
        i += 1;
    }
}

fn test_a2_unknowns(cx: Cx&) {
    var text: u8[>..] = [];
    guard read_file("../../spec/corpus/a2-contracts-generics.hapl", text) else { expect(false, "a2 readable"); return; };
    let lo, hi = contracts_run(cx, text);
    var warns = 0;
    var all_warning_unknown = true;
    var i = lo;
    while i < hi {
        if diag_code(cx, i) == "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK" {
            warns += 1;
            let d = cx.diags[i];
            if d.sev != SEV_WARNING || !d.contract_has || d.contract_state != CS_UNKNOWN {
                all_warning_unknown = false;
            }
        }
        i += 1;
    }
    expect(warns == 2, "a2 exactly 2 unknown contract warnings");
    expect(all_warning_unknown, "a2 unknowns are warning+unknown state");
}

fn test_contract_disproven_call(cx: Cx&) {
    let src = "pub abstraction divide of lambda(a: Int64, b: Int64) -> Int64\n    requires b != 0\n{\n    a / b\n}\npub abstraction main of lambda() -> Int64 { divide(10, 0) }\n";
    let _tlo, thi = types_run(cx, src);
    expect(!has_error_in(cx, _tlo, thi), "disproven-call types clean");
    var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
    let lo, hi = contracts_run(cx2, src);
    expect(count_code(cx2, lo, hi, "HAPL_CONTRACT_DISPROVEN") >= 1, "contract disproven at call");
    var i = lo;
    var state_ok = true;
    while i < hi {
        if diag_code(cx2, i) == "HAPL_CONTRACT_DISPROVEN" {
            if !cx2.diags[i].contract_has || cx2.diags[i].contract_state != CS_DISPROVEN {
                state_ok = false;
            }
        }
        i += 1;
    }
    expect(state_ok, "disproven state recorded");
}

fn test_contract_impure(cx: Cx&) {
    let src = "pub abstraction check of lambda(x: Int64) -> Bool { x > 0 }\npub abstraction f of lambda(a: Int64) -> Int64\n    requires check(a)\n{\n    a\n}\n";
    let lo, hi = contracts_run(cx, src);
    expect(count_code(cx, lo, hi, "HAPL_CONTRACT_MALFORMED") >= 1, "impure call malformed");
}

fn test_contract_proven_const(cx: Cx&) {
    let src = "pub abstraction divide of lambda(a: Int64, b: Int64) -> Int64\n    requires b != 0\n    ensures result == a / b\n{\n    a / b\n}\npub abstraction main of lambda() -> Int64 { divide(10, 2) }\n";
    let lo, hi = contracts_run(cx, src);
    expect(count_code(cx, lo, hi, "HAPL_CONTRACT_DISPROVEN") == 0, "proven-const no disproven");
    expect(count_code(cx, lo, hi, "HAPL_CONTRACT_MALFORMED") == 0, "proven-const no malformed");
    var unknown_requires = 0;
    var i = lo;
    while i < hi {
        let d = cx.diags[i];
        if diag_code(cx, i) == "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK" && d.contract_has &&
           arena_slice(d.contract_kind_off, d.contract_kind_len) == "requires" {
            unknown_requires += 1;
        }
        i += 1;
    }
    expect(unknown_requires == 0, "requires with b=2 proven");
}

fn test_temperature_not_disproven(cx: Cx&) {
    var text: u8[>..] = [];
    guard read_file("../../spec/corpus/a1-semantic-domain.hapl", text) else { expect(false, "a1 readable (temp)"); return; };
    let lo, hi = contracts_run(cx, text);
    expect(count_code(cx, lo, hi, "HAPL_CONTRACT_DISPROVEN") == 0, "temperature not disproven");
    expect(count_code(cx, lo, hi, "HAPL_CONTRACT_MALFORMED") == 0, "temperature not malformed");
}

fn memory_run(cx: Cx&, src: u8[:]) -> i64, i64 {
    let clo, chi = contracts_run(cx, src);
    if has_error_in(cx, 0, chi) {
        return cx.diags.len, cx.diags.len;
    }
    let _alo, _ahi = verify_allocation_free(cx);
    if has_error_in(cx, 0, cx.diags.len) {
        return cx.diags.len, cx.diags.len;
    }
    let _rlo, _rhi = verify_resource_budgets(cx);
    if has_error_in(cx, 0, cx.diags.len) {
        return cx.diags.len, cx.diags.len;
    }
    hlir_lower(cx);
    let mlo, mhi = analyze_memory(cx);
    return mlo, mhi;
}

fn alloc_run(cx: Cx&, src: u8[:]) -> i64, i64 {
    let clo, chi = contracts_run(cx, src);
    if has_error_in(cx, 0, chi) {
        return cx.diags.len, cx.diags.len;
    }
    let alo, ahi = verify_allocation_free(cx);
    return alo, ahi;
}

fn resources_run(cx: Cx&, src: u8[:]) -> i64, i64 {
    let alo, ahi = alloc_run(cx, src);
    if has_error_in(cx, 0, ahi) {
        return cx.diags.len, cx.diags.len;
    }
    let rlo, rhi = verify_resource_budgets(cx);
    return rlo, rhi;
}

fn test_memory_a3_binder(cx: Cx&) {
    var text: u8[>..] = [];
    guard read_file("../../spec/corpus/a3-resource-memory.hapl", text) else { expect(false, "a3 readable"); return; };
    var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
    let _lo, _hi = memory_run(cx2, text);
    var found = false;
    var i = 0;
    while i < cx2.binders.len {
        if cx2.binders[i].param_inout && cx2.binders[i].mutable { found = true; }
        i += 1;
    }
    expect(found, "a3 inout param binder mutable");
    expect(!has_error_in(cx2, _lo, _hi), "a3 memory clean");
}

fn test_assign_immutable(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction f of lambda(x: Int64) -> Int64 { bind y: Int64 = x\n y = 2\n y }");
    expect(count_code(cx, lo, hi, "HAPL_MEMORY_ASSIGN_IMMUTABLE") >= 1, "assign immutable rejected");
}

fn test_inout_overlap(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction g of lambda(a: inout Int64, b: inout Int64) -> Int64 { a }\npub abstraction f of lambda() -> Int64 { bind mut x: Int64 = 1\n g(inout x, inout x) }\n");
    expect(count_code(cx, lo, hi, "HAPL_MEMORY_INOUT_OVERLAP") >= 1, "inout overlap rejected");
}

fn test_inout_disjoint(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction P of struct { x: Int64, y: Int64, }\npub abstraction g of lambda(a: inout Int64, b: inout Int64) -> Int64 { a }\npub abstraction f of lambda(p: P) -> Int64 { bind mut q: P = p\n g(inout q.x, inout q.y) }\n");
    expect(!has_error_in(cx, lo, hi), "inout disjoint fields allowed");
}

fn test_inout_non_place(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction g of lambda(a: inout Int64) -> Int64 { a }\npub abstraction f of lambda() -> Int64 { g(inout 42) }\n");
    expect(count_code(cx, lo, hi, "HAPL_MEMORY_INOUT_NOT_PLACE") >= 1, "inout non-place rejected");
}

fn test_inout_immutable(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction g of lambda(a: inout Int64) -> Int64 { a }\npub abstraction f of lambda() -> Int64 { bind x: Int64 = 1\n g(inout x) }\n");
    expect(count_code(cx, lo, hi, "HAPL_MEMORY_INOUT_IMMUTABLE") >= 1, "inout immutable rejected");
}

fn test_last_use_move(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction f of lambda(x: String) -> String { bind a: String = x\n bind b: String = x\n b }");
    expect(!has_error_in(cx, lo, hi), "last-use program memory clean");
    var x_def = -1;
    var i = 0;
    while i < cx.binders.len {
        if cx.binders[i].is_param {
            x_def = cx.binders[i].def;
            break;
        }
        i += 1;
    }
    var decisions: i64[>..] = [];
    var ui = 0;
    while ui < cx.uses.len {
        if cx.uses[ui].def == x_def && cx.uses[ui].kind == UK_CONSUMING {
            decisions.push(cx.uses[ui].decision);
        }
        ui += 1;
    }
    expect(decisions.len == 2, "x has 2 consuming uses");
    if decisions.len == 2 {
        expect(decisions[0] == UD_COPY, "first use is Copy");
        expect(decisions[1] == UD_MOVE, "last use is Move");
    }
}

fn test_use_in_loop_copy(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction f of lambda(x: String, n: Int64) -> String {\n    bind mut i: Int64 = 0\n    while i < n {\n        bind t: String = x\n        i += 1\n    }\n    x\n}\n");
    expect(!has_error_in(cx, lo, hi), "loop-use program memory clean");
    var has_copy = false;
    var ui = 0;
    while ui < cx.uses.len {
        if cx.uses[ui].kind == UK_CONSUMING && cx.uses[ui].decision == UD_COPY {
            has_copy = true;
        }
        ui += 1;
    }
    expect(has_copy, "loop use of outer binder is Copy");
}

fn test_branch_no_false_move(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction f of lambda(x: String, c: Bool) -> String {\n    bind y: String = x\n    if c { y } else { x }\n}\n");
    expect(!has_error_in(cx, lo, hi), "branch-exclusive uses clean");
}

fn test_escaping_mutable_capture(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction f of lambda(counter: inout Int64) -> lambda() -> Int64 {\n    lambda() -> Int64 { counter }\n}\n");
    expect(count_code(cx, lo, hi, "HAPL_MEMORY_MUTABLE_CAPTURE_ESCAPES") >= 1, "escaping mutable capture rejected");
}

fn test_region_escape_lambda(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction f of lambda() -> lambda() -> Int64 {\n    region {\n        bind x: Int64 = 21\n        lambda() -> Int64 { x * 2 }\n    }\n}\n");
    expect(count_code(cx, lo, hi, "HAPL_MEMORY_REGION_ESCAPE") >= 1, "region escape lambda rejected");
}

fn test_slice_return_param(cx: Cx&) {
    let lo, hi = memory_run(cx, "pub abstraction f of lambda(xs: [Int64]) -> [Int64] { xs }");
    expect(!has_error_in(cx, lo, hi), "slice return of param allowed");
}

fn test_corpus_memory_clean(cx: Cx&) {
    let names = ["a1-semantic-domain.hapl", "a2-contracts-generics.hapl", "a4-cli-app.hapl"];
    var i = 0;
    while i < 3 {
        var text: u8[>..] = [];
        var path: u8[>..] = [];
        path.append("../../spec/corpus/");
        path.append(names[i]);
        guard read_file(path, text) else { expect(false, "corpus readable (memory)"); return; };
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = memory_run(cx2, text);
        expect(!has_error_in(cx2, lo, hi), names[i]);
        i += 1;
    }
}

fn test_alloc_clauses(cx: Cx&) {
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = alloc_run(cx2, "pub abstraction add_free of lambda(a: Int64, b: Int64) -> Int64\n    allocation_free\n{\n    a + b\n}\npub abstraction main of lambda() -> Int32 {\n    bind r: Int64 = add_free(1, 2)\n    0\n}\n");
        expect(!has_error_in(cx2, lo, hi), "alloc positive clean");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = alloc_run(cx2, "pub abstraction bad of lambda() -> Int64\n    allocation_free\n{\n    bind v: Vec[Int64] = vec![1, 2]\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n");
        expect(count_code(cx2, lo, hi, "HAPL_ALLOC_IN_ALLOCATION_FREE") >= 1, "alloc direct rejected");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = alloc_run(cx2, "pub abstraction helper of lambda() -> Vec[Int64] { vec![7] }\npub abstraction bad2 of lambda() -> Int64\n    allocation_free\n{\n    bind v: Vec[Int64] = helper()\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n");
        expect(count_code(cx2, lo, hi, "HAPL_ALLOC_IN_ALLOCATION_FREE") >= 1, "alloc indirect rejected");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = alloc_run(cx2, "pub abstraction within of lambda() -> Int64\n    alloc_budget: 2\n{\n    bind a: Vec[Int64] = vec![1]\n    bind b: Vec[Int64] = vec![2]\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n");
        expect(!has_error_in(cx2, lo, hi), "alloc budget pass clean");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = alloc_run(cx2, "pub abstraction over of lambda() -> Int64\n    alloc_budget: 1\n{\n    bind a: Vec[Int64] = vec![1]\n    bind b: Vec[Int64] = vec![2]\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n");
        expect(count_code(cx2, lo, hi, "HAPL_ALLOC_BUDGET_EXCEEDED") >= 1, "alloc budget exceeded rejected");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = alloc_run(cx2, "pub abstraction bothbad of lambda() -> Int64\n    allocation_free\n    alloc_budget: 0\n{\n    0\n}\npub abstraction main of lambda() -> Int32 { 0 }\n");
        expect(count_code(cx2, lo, hi, "HAPL_ALLOC_BAD_CLAUSE") >= 1, "conflicting clauses rejected");
    }
}

fn stack_prog(budget: i64) -> u8[>..] {
    var s: u8[>..] = [];
    s.append("pub abstraction leaf of lambda(a: Int64, b: Int64) -> Int64 {\n    bind x: Int64 = a\n    bind y: Int64 = b\n    x + y\n}\npub abstraction caller of lambda() -> Int64 {\n    bind r: Int64 = leaf(1, 2)\n    r\n}\npub abstraction main of lambda() -> Int32\n    stack_budget: ");
    format(s, budget);
    s.append("\n{\n    bind v: Int64 = caller()\n    0\n}\n");
    return s;
}

fn handle_prog(budget: i64) -> u8[>..] {
    var s: u8[>..] = [];
    s.append("from \"std/thread\" use spawn_int, join_int, ThreadHandle\npub abstraction worker of lambda() -> Int64 { 0 }\npub abstraction spawner of lambda() -> Int64\n    handle_budget: ");
    format(s, budget);
    s.append("\n{\n    bind a: ThreadHandle = spawn_int(worker)\n    bind b: ThreadHandle = spawn_int(worker)\n    join_int(a) + join_int(b)\n}\npub abstraction main of lambda() -> Int32 { 0 }\n");
    return s;
}

fn test_resource_budgets(cx: Cx&) {
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = resources_run(cx2, stack_prog(48));
        expect(!has_error_in(cx2, lo, hi), "stack budget 48 passes");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = resources_run(cx2, stack_prog(47));
        expect(count_code(cx2, lo, hi, "HAPL_STACK_BUDGET_EXCEEDED") >= 1, "stack budget 47 fails");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = resources_run(cx2, handle_prog(2));
        expect(!has_error_in(cx2, lo, hi), "handle budget 2 passes");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = resources_run(cx2, handle_prog(1));
        expect(count_code(cx2, lo, hi, "HAPL_HANDLE_BUDGET_EXCEEDED") >= 1, "handle budget 1 fails");
    }
    {
        var cx2 = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let lo, hi = resources_run(cx2, "pub abstraction main of lambda() -> Int32\n    stack_budget: \"x\"\n{\n    0\n}\n");
        expect(count_code(cx2, lo, hi, "HAPL_RESOURCE_BAD_CLAUSE") >= 1, "non-literal budget rejected");
    }
}

fn test_lint_unused_shadowing(cx: Cx&) {
    let f = src_add(cx, "l.hapl", "from \"std/io\" use println\npub abstraction main of lambda() -> Int32 {\n    bind unused_thing: Int64 = 42\n    bind x: Int64 = 1\n    bind x: Int64 = 2\n    println(x)\n    0\n}\n");
    lex_and_parse_file(cx, f, 0);
    let lo, hi = lint_program(cx);
    expect(count_code(cx, lo, hi, "HAPL_LINT_UNUSED_BINDING") >= 1, "lint unused binding");
    expect(count_code(cx, lo, hi, "HAPL_LINT_SHADOWING") >= 1, "lint shadowing");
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
    if which == 23 { test_corpus_types_clean(cx); }
    if which == 24 { test_user_id_order(cx); }
    if which == 25 { test_celsius_fahrenheit(cx); }
    if which == 26 { test_seconds_times_seconds(cx); }
    if which == 27 { test_bare_literal_opaque(cx); }
    if which == 28 { test_make_without_invariant(cx); }
    if which == 29 { test_make_with_invariant(cx); }
    if which == 30 { test_nonexhaustive(cx); }
    if which == 31 { test_missing_field(cx); }
    if which == 32 { test_unknown_field_update(cx); }
    if which == 33 { test_raw_private(cx); }
    if which == 34 { test_mixed_numeric(cx); }
    if which == 35 { test_generic_identity(cx); }
    if which == 36 { test_conformance_missing(cx); }
    if which == 37 { test_hlir_pipes(cx); }
    if which == 38 { test_corpus_contracts_clean(cx); }
    if which == 39 { test_a2_unknowns(cx); }
    if which == 40 { test_contract_disproven_call(cx); }
    if which == 41 { test_contract_impure(cx); }
    if which == 42 { test_contract_proven_const(cx); }
    if which == 43 { test_temperature_not_disproven(cx); }
    if which == 44 { test_memory_a3_binder(cx); }
    if which == 45 { test_assign_immutable(cx); }
    if which == 46 { test_inout_overlap(cx); }
    if which == 47 { test_inout_disjoint(cx); }
    if which == 48 { test_inout_non_place(cx); }
    if which == 49 { test_inout_immutable(cx); }
    if which == 50 { test_last_use_move(cx); }
    if which == 51 { test_use_in_loop_copy(cx); }
    if which == 52 { test_branch_no_false_move(cx); }
    if which == 53 { test_escaping_mutable_capture(cx); }
    if which == 54 { test_region_escape_lambda(cx); }
    if which == 55 { test_slice_return_param(cx); }
    if which == 56 { test_corpus_memory_clean(cx); }
    if which == 57 { test_alloc_clauses(cx); }
    if which == 58 { test_resource_budgets(cx); }
    if which == 59 { test_lint_unused_shadowing(cx); }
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
    run_one("corpus_types_clean", 23);
    run_one("user_id_order", 24);
    run_one("celsius_fahrenheit", 25);
    run_one("seconds_times_seconds", 26);
    run_one("bare_literal_opaque", 27);
    run_one("make_without_invariant", 28);
    run_one("make_with_invariant", 29);
    run_one("nonexhaustive", 30);
    run_one("missing_field", 31);
    run_one("unknown_field_update", 32);
    run_one("raw_private", 33);
    run_one("mixed_numeric", 34);
    run_one("generic_identity", 35);
    run_one("conformance_missing", 36);
    run_one("hlir_pipes", 37);
    run_one("corpus_contracts_clean", 38);
    run_one("a2_unknowns", 39);
    run_one("contract_disproven_call", 40);
    run_one("contract_impure", 41);
    run_one("contract_proven_const", 42);
    run_one("temperature_not_disproven", 43);
    run_one("memory_a3_binder", 44);
    run_one("assign_immutable", 45);
    run_one("inout_overlap", 46);
    run_one("inout_disjoint", 47);
    run_one("inout_non_place", 48);
    run_one("inout_immutable", 49);
    run_one("last_use_move", 50);
    run_one("use_in_loop_copy", 51);
    run_one("branch_no_false_move", 52);
    run_one("escaping_mutable_capture", 53);
    run_one("region_escape_lambda", 54);
    run_one("slice_return_param", 55);
    run_one("corpus_memory_clean", 56);
    run_one("alloc_clauses", 57);
    run_one("resource_budgets", 58);
    run_one("lint_unused_shadowing", 59);
    print("frontend_test: ", total - failures, "/", total, " checks passed");
    if failures > 0 { exit(1); }
}
