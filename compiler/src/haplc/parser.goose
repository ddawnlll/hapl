// Recoverable recursive-descent / precedence-climbing parser
// (spec/02), ported from parser.rs at 31fdee4. Never panics on
// invalid input: errors become diagnostics with recovery at
// item/statement boundaries. String interpolations are sub-parsed
// with span-correct offsets. Node handles are arena indices; -1 is
// the None result. Diagnostics append directly to cx.diags in the
// same order Rust concatenates lex-then-parse diagnostics.
//
// Child lists are linked lists (head index + count, `next` fields):
// contiguous ranges would corrupt when a nested parse appends its
// own children between a parent's children. Heads/tails are scalar
// locals, which Goose allows across recursive calls (§7.8).

import std;
import cx;
import diag;
import lexer;

struct Ps {
    pos:     i64 = 0,    // absolute index into cx.toks
    limit:   i64 = 0,    // exclusive; EOF token at limit-1
    file:    i64 = 0,
    next_id: i64 = 0,
    depth:   i64 = 0,
}

fn ps_peek_tok(cx: Cx&, ps: Ps&) -> Tok {
    var idx = ps.pos;
    if idx > ps.limit - 1 { idx = ps.limit - 1; }
    if idx < 0 { idx = 0; }
    return cx.toks[idx];
}

fn ps_peek_kind(cx: Cx&, ps: Ps&) -> i64 {
    return ps_peek_tok(cx, ps).kind;
}

fn ps_peek_at(cx: Cx&, ps: Ps&, ahead: i64) -> i64 {
    var idx = ps.pos + ahead;
    if idx > ps.limit - 1 { idx = ps.limit - 1; }
    return cx.toks[idx].kind;
}

fn ps_bump(cx: Cx&, ps: Ps&) -> Tok {
    let t = ps_peek_tok(cx, ps);
    if ps.pos < ps.limit - 1 { ps.pos += 1; }
    return t;
}

fn ps_eat(cx: Cx&, ps: Ps&, kind: i64) -> bool {
    if ps_peek_kind(cx, ps) == kind {
        ps_bump(cx, ps);
        return true;
    }
    return false;
}

fn ps_at_eof(cx: Cx&, ps: Ps&) -> bool {
    return ps_peek_kind(cx, ps) == TK_EOF;
}

fn ps_err_expected(cx: Cx&, ps: Ps&, expected: u8[:]) {
    let tok = ps_peek_tok(cx, ps);
    var msg: u8[>..] = [];
    format(msg, "expected ", expected, ", found ", tok_describe(tok.kind));
    let idx = diag_error(cx, "HAPL_PARSE_EXPECTED", msg);
    diag_span(cx, idx, tok.file, tok.start, tok.end);
    diag_child(cx, idx, "help: this failed production was skipped; parsing continues at the next declaration or statement");
}

// Returns (found, token).
fn ps_expect(cx: Cx&, ps: Ps&, kind: i64, what: u8[:]) -> bool, Tok {
    if ps_peek_kind(cx, ps) == kind {
        return true, ps_bump(cx, ps);
    }
    ps_err_expected(cx, ps, what);
    return false, ps_peek_tok(cx, ps);
}

// Returns (found, sym, name_start, name_end).
fn ps_expect_ident(cx: Cx&, ps: Ps&, what: u8[:]) -> bool, i64, i64, i64 {
    let t = ps_peek_tok(cx, ps);
    if t.kind == TK_IDENT {
        ps_bump(cx, ps);
        return true, t.a, t.start, t.end;
    }
    ps_err_expected(cx, ps, what);
    return false, -1, t.start, t.end;
}

fn ps_at_contextual(cx: Cx&, ps: Ps&, word: u8[:]) -> bool {
    let t = ps_peek_tok(cx, ps);
    if t.kind == TK_IDENT {
        return sym_text(cx, t.a) == word;
    }
    return false;
}

fn ps_eat_contextual(cx: Cx&, ps: Ps&, word: u8[:]) -> bool {
    if ps_at_contextual(cx, ps, word) {
        ps_bump(cx, ps);
        return true;
    }
    return false;
}

fn ps_mk_expr(cx: Cx&, ps: Ps&, file: i64, start: i64, end: i64, kind: i64) -> i64 {
    let idx = cx.exprs.len;
    cx.exprs.push(Expr { id: ps.next_id, file: file, start: start, end: end, kind: kind, a: -1, b: 0, c: -1, d: 0, e: 0, kid0: -1, kidn: 0 });
    ps.next_id += 1;
    return idx;
}

// Append v to a cx.kids linked list; head/tail are scalar locals in
// the caller (updated through refs). Returns the new node index.
fn kid_add(cx: Cx&, head: i64&, tail: i64&, v: i64) -> i64 {
    cx.kids.push(Kid { v: v, next: -1 });
    let idx = cx.kids.len - 1;
    if head < 0 { head = idx; }
    if tail >= 0 { cx.kids[tail].next = idx; }
    tail = idx;
    return idx;
}

fn ps_sync_item(cx: Cx&, ps: Ps&) {
    ps.depth = 0;
    loop {
        let k = ps_peek_kind(cx, ps);
        if k == TK_EOF || k == TK_PUB || k == TK_ABSTRACTION || k == TK_FROM || k == TK_STATIC_ASSERT {
            return;
        }
        ps_bump(cx, ps);
    }
}

fn ps_sync_stmt(cx: Cx&, ps: Ps&) {
    ps.depth = 0;
    let start_pos = ps.pos;
    loop {
        let k = ps_peek_kind(cx, ps);
        if k == TK_EOF || k == TK_RBRACE { return; }
        if ps.pos > start_pos && ps_peek_tok(cx, ps).nl { return; }
        ps_bump(cx, ps);
        if ps.pos == start_pos {
            ps_bump(cx, ps);
            return;
        }
    }
}

// Returns (found, path_off, path_len).
fn ps_expect_string_text(cx: Cx&, ps: Ps&, what: u8[:]) -> bool, i64, i64 {
    let t = ps_peek_tok(cx, ps);
    if t.kind == TK_STRLIT {
        ps_bump(cx, ps);
        var text: u8[>..] = [];
        var i = 0;
        while i < t.b {
            let part = cx.parts[t.a + i];
            if part.is_expr {
                ps_err_expected(cx, ps, what);
                return false, 0, 0;
            }
            text.append(arena_slice(part.off, part.len));
            i += 1;
        }
        let off, len = arena_put(text);
        return true, off, len;
    }
    ps_err_expected(cx, ps, what);
    return false, 0, 0;
}

// Parse a whole token stream in [base, limit) into cx.items.
// Returns next free ExprId.
fn parse_program(cx: Cx&, ps: Ps&) -> i64 {
    while !ps_at_eof(cx, ps) {
        let before = ps.pos;
        let ok = ps_parse_item(cx, ps);
        if !ok {
            ps_sync_item(cx, ps);
            if ps.pos == before && !ps_at_eof(cx, ps) {
                ps_bump(cx, ps);
            }
        }
    }
    return ps.next_id;
}

fn ps_parse_item(cx: Cx&, ps: Ps&) -> bool {
    let k = ps_peek_kind(cx, ps);
    if k == TK_FROM {
        return ps_parse_import(cx, ps);
    }
    if k == TK_STATIC_ASSERT {
        let kw = ps_bump(cx, ps);
        let expr = ps_parse_expr(cx, ps);
        if expr < 0 { return false; }
        let okc, _ct = ps_expect(cx, ps, TK_COMMA, "',' after static_assert condition");
        if !okc { return false; }
        let okm, moff, mlen = ps_expect_string_text(cx, ps, "static_assert message string");
        if !okm { return false; }
        cx.items.push(Item { kind: 2, file: kw.file, start: kw.start, end: ps_peek_tok(cx, ps).start, a: expr, b: moff, c: mlen });
        return true;
    }
    if k == TK_PUB || k == TK_ABSTRACTION {
        return ps_parse_decl(cx, ps);
    }
    if k == TK_IDENT && ps_at_contextual(cx, ps, "thread_local") {
        return ps_parse_decl(cx, ps);
    }
    ps_err_expected(cx, ps, "a declaration ('abstraction …'), import ('from … use …'), or 'static_assert'");
    return false;
}

fn ps_parse_import(cx: Cx&, ps: Ps&) -> bool {
    let from_tok = ps_bump(cx, ps);
    let okp, poff, plen = ps_expect_string_text(cx, ps, "import path string after 'from'");
    if !okp { return false; }
    let oku, _ut = ps_expect(cx, ps, TK_USE, "'use' after import path");
    if !oku { return false; }
    let name0 = cx.impnames.len;
    loop {
        let ok1, sym, ns, ne = ps_expect_ident(cx, ps, "imported name");
        if !ok1 { return false; }
        var bound = sym;
        if ps_eat(cx, ps, TK_AS) {
            let ok2, asym, _as2, _ae2 = ps_expect_ident(cx, ps, "alias after 'as'");
            if !ok2 { return false; }
            bound = asym;
        }
        cx.impnames.push(ImpName { bound: bound, orig: sym, ostart: ns, oend: ne });
        if !ps_eat(cx, ps, TK_COMMA) { break; }
    }
    let idx = cx.imports.len;
    cx.imports.push(ImportDecl {
        file:     from_tok.file, start: from_tok.start, end: ps_peek_tok(cx, ps).start,
        path_off: poff, path_len: plen, resolved: -1,
        name0:    name0, namen: cx.impnames.len - name0,
    });
    cx.items.push(Item { kind: 0, file: from_tok.file, start: from_tok.start, end: cx.imports[idx].end, a: idx, b: 0, c: 0 });
    return true;
}

fn ps_parse_decl(cx: Cx&, ps: Ps&) -> bool {
    let start_tok = ps_peek_tok(cx, ps);
    let thread_local = ps_eat_contextual(cx, ps, "thread_local");
    let is_pub = ps_eat(cx, ps, TK_PUB);
    let oka, _at = ps_expect(cx, ps, TK_ABSTRACTION, "'abstraction'");
    if !oka { return false; }
    let okn, name, nstart, nend = ps_expect_ident(cx, ps, "declaration name after 'abstraction'");
    if !okn { return false; }
    let tp0 = cx.tparams.len;
    if ps_eat(cx, ps, TK_LBRACKET) {
        loop {
            let okp, pname, ps_, pe = ps_expect_ident(cx, ps, "type parameter name");
            if !okp { return false; }
            var bound = -1;
            if ps_eat(cx, ps, TK_COLON) {
                bound = ps_parse_type(cx, ps);
                if bound < 0 { return false; }
            }
            cx.tparams.push(TypeParam { name: pname, start: ps_, end: pe, bound: bound });
            if !ps_eat(cx, ps, TK_COMMA) { break; }
            if ps_peek_kind(cx, ps) == TK_RBRACKET { break; }
        }
        let okrb, _rbt = ps_expect(cx, ps, TK_RBRACKET, "']' after type parameters");
        if !okrb { return false; }
    }
    let okof, _ot = ps_expect(cx, ps, TK_OF, "'of' after declaration name");
    if !okof { return false; }
    var d = Decl {
        file:   start_tok.file, start: start_tok.start, end: 0,
        is_pub: is_pub, thread_local: thread_local,
        name:   name, nstart: nstart, nend: nend, rhs: 0,
        tp0:    tp0, tpn: cx.tparams.len - tp0,
        conf0:  -1, cfn: 0, meth0: 0, methn: 0,
        a:      -1, b: 0, c: -1, d: 0, e: 0,
    };
    let okrhs = ps_parse_decl_rhs(cx, ps, d);
    if !okrhs { return false; }
    var chead = -1;
    var ctail = -1;
    var cn2 = 0;
    let meth0 = cx.methods.len;
    var methn = 0;
    loop {
        if ps_eat_contextual(cx, ps, "conforms") {
            let t = ps_parse_type(cx, ps);
            if t < 0 { return false; }
            kid_add(cx, chead, ctail, t);
            cn2 += 1;
        } else if ps_at_contextual(cx, ps, "methods") {
            ps_bump(cx, ps);
            let okb, _bt = ps_expect(cx, ps, TK_LBRACE, "'{' after 'methods'");
            if !okb { return false; }
            while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
                let before = ps.pos;
                let okm, mname, mns, mne = ps_expect_ident(cx, ps, "method name");
                if !okm { return false; }
                let okc2, _ct2 = ps_expect(cx, ps, TK_COLON, "':' after method name");
                if !okc2 { return false; }
                let okl, _lt = ps_expect(cx, ps, TK_LAMBDA, "'lambda' in method implementation");
                if !okl { return false; }
                let pr0, prn, okpr = ps_parse_params(cx, ps);
                if !okpr { return false; }
                var ret = -1;
                if ps_eat(cx, ps, TK_ARROW) {
                    ret = ps_parse_type(cx, ps);
                    if ret < 0 { return false; }
                }
                var body_block = -1;
                var body_expr = -1;
                if ps_peek_kind(cx, ps) == TK_LBRACE {
                    body_block = ps_parse_block(cx, ps);
                    if body_block < 0 { return false; }
                } else if ps_eat(cx, ps, TK_COLON) {
                    body_expr = ps_parse_expr(cx, ps);
                    if body_expr < 0 { return false; }
                } else {
                    ps_err_expected(cx, ps, "block or ':' expression body for method");
                    return false;
                }
                cx.methods.push(MethodImpl {
                    name:       mname, nstart: mns, nend: mne,
                    param0:     pr0, paramn: prn, ret: ret,
                    body_block: body_block, body_expr: body_expr,
                });
                methn += 1;
                ps_eat(cx, ps, TK_COMMA);
                if ps.pos == before { ps_bump(cx, ps); }
            }
            let okrb2, _rbt2 = ps_expect(cx, ps, TK_RBRACE, "'}' after methods block");
            if !okrb2 { return false; }
        } else {
            break;
        }
    }
    d.end = ps_peek_tok(cx, ps).start;
    d.conf0 = chead;
    d.cfn = cn2;
    d.meth0 = meth0;
    d.methn = methn;
    let idx = cx.decls.len;
    cx.decls.push(d);
    cx.items.push(Item { kind: 1, file: start_tok.file, start: start_tok.start, end: d.end, a: idx, b: 0, c: 0 });
    return true;
}

// Parse contracts while the kind is in the allow bitmask (bit k =
// ContractKind k). Appends to cx.contracts; returns (start, count).
// Ranges are safe here: expression parsing never appends contracts.
fn ps_parse_contracts(cx: Cx&, ps: Ps&, allow_mask: i64) -> i64, i64 {
    let start0 = cx.contracts.len;
    loop {
        var kind = -1;
        let k = ps_peek_kind(cx, ps);
        if k == TK_REQUIRES { kind = CK_REQUIRES; }
        else if k == TK_ENSURES { kind = CK_ENSURES; }
        else if k == TK_INVARIANT { kind = CK_INVARIANT; }
        else if k == TK_IDENT {
            let w = sym_text(cx, ps_peek_tok(cx, ps).a);
            if w == "allocation_free" { kind = CK_ALLOCATION_FREE; }
            else if w == "stack_budget" { kind = CK_STACK_BUDGET; }
            else if w == "handle_budget" { kind = CK_HANDLE_BUDGET; }
            else if w == "alloc_budget" { kind = CK_ALLOC_BUDGET; }
        }
        if kind < 0 { break; }
        if (allow_mask & (1 << kind)) == 0 { break; }
        let kw = ps_bump(cx, ps);
        var expr = -1;
        if kind == CK_ALLOCATION_FREE {
            expr = ps_mk_expr(cx, ps, kw.file, kw.start, kw.end, EK_BOOLLIT);
            cx.exprs[expr].a = 1;
        } else if kind == CK_ALLOC_BUDGET || kind == CK_STACK_BUDGET || kind == CK_HANDLE_BUDGET {
            if !ps_eat(cx, ps, TK_COLON) {
                ps_err_expected(cx, ps, "':' after budget clause name");
                break;
            }
            expr = ps_parse_expr(cx, ps);
            if expr < 0 { break; }
        } else {
            expr = ps_parse_expr(cx, ps);
            if expr < 0 { break; }
        }
        var msg_off = 0;
        var msg_len = 0;
        var msg_has = false;
        if ps_peek_kind(cx, ps) == TK_ELSE {
            ps_bump(cx, ps);
            let okm, moff, mlen = ps_expect_string_text(cx, ps, "contract message string after 'else'");
            if okm {
                msg_off = moff;
                msg_len = mlen;
                msg_has = true;
            }
        }
        cx.contracts.push(Contract {
            kind: kind, file: kw.file, start: kw.start, end: cx.exprs[expr].end,
            expr: expr, msg_off: msg_off, msg_len: msg_len, msg_has: msg_has,
        });
    }
    return start0, cx.contracts.len - start0;
}

fn allow_mask3(a: i64, b: i64, c: i64) -> i64 {
    return (1 << a) | (1 << b) | (1 << c);
}

fn allow_mask6(a: i64, b: i64, c: i64, d: i64, e: i64, f: i64) -> i64 {
    return (1 << a) | (1 << b) | (1 << c) | (1 << d) | (1 << e) | (1 << f);
}

// Optional repr(C) after `struct`. Returns (found, ok).
fn ps_parse_repr_c(cx: Cx&, ps: Ps&) -> bool, bool {
    if !ps_at_contextual(cx, ps, "repr") { return false, true; }
    ps_bump(cx, ps);
    let ok1, _t1 = ps_expect(cx, ps, TK_LPAREN, "'(' after 'repr'");
    if !ok1 { return false, false; }
    if !ps_at_contextual(cx, ps, "C") {
        ps_err_expected(cx, ps, "'C' inside repr(…)");
        return false, false;
    }
    ps_bump(cx, ps);
    let ok2, _t2 = ps_expect(cx, ps, TK_RPAREN, "')' after repr(C");
    if !ok2 { return false, false; }
    return true, true;
}

// Append a field list {f: T, ...} to cx.fdecls; returns (start,count,ok).
// Ranges are safe: type parsing never appends field decls.
fn ps_parse_field_list(cx: Cx&, ps: Ps&) -> i64, i64, bool {
    let ok0, _t0 = ps_expect(cx, ps, TK_LBRACE, "'{' to open field list");
    if !ok0 { return 0, 0, false; }
    let start0 = cx.fdecls.len;
    while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
        let before = ps.pos;
        let ok1, fname, fns, fne = ps_expect_ident(cx, ps, "field name");
        if !ok1 { break; }
        let ok2, _t2 = ps_expect(cx, ps, TK_COLON, "':' after field name");
        if !ok2 { break; }
        let ty = ps_parse_type(cx, ps);
        if ty < 0 { break; }
        cx.fdecls.push(FieldDecl { name: fname, nstart: fns, nend: fne, ty: ty });
        ps_eat(cx, ps, TK_COMMA);
        if ps.pos == before { ps_bump(cx, ps); }
    }
    let ok3, _t3 = ps_expect(cx, ps, TK_RBRACE, "'}' after field list");
    if !ok3 { return start0, cx.fdecls.len - start0, false; }
    return start0, cx.fdecls.len - start0, true;
}

// Parse (params) into cx.params; returns (start,count,ok). Ranges are
// safe: param types never append params.
fn ps_parse_params(cx: Cx&, ps: Ps&) -> i64, i64, bool {
    let ok0, _t0 = ps_expect(cx, ps, TK_LPAREN, "'(' starting parameter list");
    if !ok0 { return 0, 0, false; }
    let start0 = cx.params.len;
    if ps_peek_kind(cx, ps) == TK_RPAREN {
        ps_bump(cx, ps);
        return start0, 0, true;
    }
    loop {
        let inout = ps_eat(cx, ps, TK_INOUT);
        let ok1, pname, pns, pne = ps_expect_ident(cx, ps, "parameter name");
        if !ok1 { return start0, cx.params.len - start0, false; }
        var ty = -1;
        if ps_eat(cx, ps, TK_COLON) {
            ty = ps_parse_type(cx, ps);
            if ty < 0 { return start0, cx.params.len - start0, false; }
        }
        cx.params.push(Param { name: pname, nstart: pns, nend: pne, inout: inout, ty: ty });
        if !ps_eat(cx, ps, TK_COMMA) { break; }
        if ps_peek_kind(cx, ps) == TK_RPAREN { break; }
    }
    let ok2, _t2 = ps_expect(cx, ps, TK_RPAREN, "')' after parameters");
    if !ok2 { return start0, cx.params.len - start0, false; }
    return start0, cx.params.len - start0, true;
}

// lambda(params) -> Ret
fn ps_parse_fn_sig(cx: Cx&, ps: Ps&) -> bool, i64 {
    let okl, kwts = ps_expect(cx, ps, TK_LAMBDA, "'lambda'");
    if !okl { return false, -1; }
    let pr0, prn, okp = ps_parse_params(cx, ps);
    if !okp { return false, -1; }
    let oka, _at = ps_expect(cx, ps, TK_ARROW, "'->' result type in function signature");
    if !oka { return false, -1; }
    let ret = ps_parse_type(cx, ps);
    if ret < 0 { return false, -1; }
    let idx = cx.sigs.len;
    cx.sigs.push(FnSig { file: kwts.file, start: kwts.start, end: cx.tys[ret].end, param0: pr0, paramn: prn, ret: ret });
    return true, idx;
}

fn ps_parse_sugar_sig(cx: Cx&, ps: Ps&) -> bool, i64 {
    let start_tok = ps_peek_tok(cx, ps);
    let pr0, prn, okp = ps_parse_params(cx, ps);
    if !okp { return false, -1; }
    let oka, _at = ps_expect(cx, ps, TK_ARROW, "'->' result type in function signature");
    if !oka { return false, -1; }
    let ret = ps_parse_type(cx, ps);
    if ret < 0 { return false, -1; }
    let idx = cx.sigs.len;
    cx.sigs.push(FnSig { file: start_tok.file, start: start_tok.start, end: cx.tys[ret].end, param0: pr0, paramn: prn, ret: ret });
    return true, idx;
}

fn ps_parse_operator_entry(cx: Cx&, ps: Ps&) -> bool {
    let optok = ps_bump(cx, ps);
    let spelling = tok_op_spelling(optok.kind);
    if spelling.len == 0 {
        ps_err_expected(cx, ps, "operator symbol in operators table");
        return false;
    }
    let okc, _ct = ps_expect(cx, ps, TK_COLON, "':' after operator");
    if !okc { return false; }
    let ty = ps_parse_type(cx, ps);
    if ty < 0 { return false; }
    var impl_expr = -1;
    if ps_eat(cx, ps, TK_ASSIGN) {
        impl_expr = ps_parse_expr(cx, ps);
        if impl_expr < 0 { return false; }
    }
    ps_eat(cx, ps, TK_COMMA);
    let off, len = arena_put(spelling);
    cx.ops.push(OpEntry { op_off: off, op_len: len, file: optok.file, start: optok.start, end: optok.end, ty: ty, impl_expr: impl_expr });
    return true;
}

fn ps_parse_operators_block(cx: Cx&, ps: Ps&) -> bool, i64, i64 {
    let ok0, _t0 = ps_expect(cx, ps, TK_LBRACE, "'{' after 'operators'");
    if !ok0 { return false, 0, 0; }
    let start0 = cx.ops.len;
    while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
        let before = ps.pos;
        let ok = ps_parse_operator_entry(cx, ps);
        if !ok {
            while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF && ps_peek_kind(cx, ps) != TK_COMMA {
                ps_bump(cx, ps);
            }
            ps_eat(cx, ps, TK_COMMA);
        }
        if ps.pos == before { ps_bump(cx, ps); }
    }
    let ok1, _t1 = ps_expect(cx, ps, TK_RBRACE, "'}' after operators block");
    if !ok1 { return false, start0, cx.ops.len - start0; }
    return true, start0, cx.ops.len - start0;
}

fn ps_parse_variant(cx: Cx&, ps: Ps&) -> bool {
    let okn, name, nns, nne = ps_expect_ident(cx, ps, "enum variant name");
    if !okn { return false; }
    var payload = 0;
    var a = -1;
    var b = 0;
    if ps_peek_kind(cx, ps) == TK_LPAREN {
        ps_bump(cx, ps);
        payload = 1;
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        if ps_peek_kind(cx, ps) != TK_RPAREN {
            loop {
                let t = ps_parse_type(cx, ps);
                if t < 0 { return false; }
                kid_add(cx, khead, ktail, t);
                kn += 1;
                if !ps_eat(cx, ps, TK_COMMA) { break; }
            }
        }
        a = khead;
        b = kn;
        let okp, _pt = ps_expect(cx, ps, TK_RPAREN, "')' after variant payload types");
        if !okp { return false; }
    } else if ps_peek_kind(cx, ps) == TK_STRUCT {
        ps_bump(cx, ps);
        payload = 2;
        let f0, fn2, okf = ps_parse_field_list(cx, ps);
        if !okf { return false; }
        a = f0;
        b = fn2;
    }
    cx.variants.push(VariantDecl { name: name, nstart: nns, nend: nne, payload: payload, a: a, b: b });
    return true;
}

// Fill d's rhs fields; returns false on parse failure.
fn ps_parse_decl_rhs(cx: Cx&, ps: Ps&, d: Decl&) -> bool {
    let k = ps_peek_kind(cx, ps);
    if k == TK_STRUCT {
        ps_bump(cx, ps);
        let repr_c, okr = ps_parse_repr_c(cx, ps);
        if !okr { return false; }
        let f0, fn2, okf = ps_parse_field_list(cx, ps);
        if !okf { return false; }
        let c0, cn = ps_parse_contracts(cx, ps, allow_mask3(CK_ENSURES, CK_INVARIANT, CK_REQUIRES));
        d.rhs = RHS_STRUCT;
        d.a = f0;
        d.b = fn2;
        if repr_c { d.c = 1; }
        d.d = c0;
        d.e = cn;
        return true;
    }
    if k == TK_ENUM {
        ps_bump(cx, ps);
        let ok0, _t0 = ps_expect(cx, ps, TK_LBRACE, "'{' after 'enum'");
        if !ok0 { return false; }
        let v0 = cx.variants.len;
        while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
            let before = ps.pos;
            let okv = ps_parse_variant(cx, ps);
            if !okv {
                while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
                    ps_bump(cx, ps);
                }
            }
            ps_eat(cx, ps, TK_COMMA);
            if ps.pos == before { ps_bump(cx, ps); }
        }
        let ok1, _t1 = ps_expect(cx, ps, TK_RBRACE, "'}' after enum variants");
        if !ok1 { return false; }
        let c0, cn = ps_parse_contracts(cx, ps, allow_mask3(CK_ENSURES, CK_INVARIANT, CK_REQUIRES));
        d.rhs = RHS_ENUM;
        d.a = v0;
        d.b = cx.variants.len - v0;
        d.d = c0;
        d.e = cn;
        return true;
    }
    if k == TK_INTERFACE {
        ps_bump(cx, ps);
        let ok0, _t0 = ps_expect(cx, ps, TK_LBRACE, "'{' after 'interface'");
        if !ok0 { return false; }
        let m0 = cx.mdecls.len;
        while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
            let before = ps.pos;
            let ok1, mname, mns, mne = ps_expect_ident(cx, ps, "interface method name");
            if !ok1 { break; }
            let ok2, _t2 = ps_expect(cx, ps, TK_COLON, "':' after method name");
            if !ok2 { break; }
            let ty = ps_parse_type(cx, ps);
            if ty < 0 { break; }
            cx.mdecls.push(MethodDecl { name: mname, nstart: mns, nend: mne, ty: ty });
            ps_eat(cx, ps, TK_COMMA);
            if ps.pos == before { ps_bump(cx, ps); }
        }
        let ok3, _t3 = ps_expect(cx, ps, TK_RBRACE, "'}' after interface methods");
        if !ok3 { return false; }
        d.rhs = RHS_INTERFACE;
        d.a = m0;
        d.b = cx.mdecls.len - m0;
        return true;
    }
    if k == TK_LAMBDA || k == TK_LPAREN {
        var sig_ok = false;
        var sig = -1;
        if k == TK_LAMBDA {
            sig_ok, sig = ps_parse_fn_sig(cx, ps);
        } else {
            sig_ok, sig = ps_parse_sugar_sig(cx, ps);
        }
        if !sig_ok { return false; }
        let c0, cn = ps_parse_contracts(cx, ps, allow_mask6(CK_REQUIRES, CK_ENSURES, CK_ALLOCATION_FREE, CK_ALLOC_BUDGET, CK_STACK_BUDGET, CK_HANDLE_BUDGET));
        let body = ps_parse_block(cx, ps);
        if body < 0 { return false; }
        d.rhs = RHS_FUNCTION;
        d.a = sig;
        d.b = c0;
        d.c = cn;
        d.d = body;
        return true;
    }
    if k == TK_EXTERN {
        ps_bump(cx, ps);
        let oks, soff, slen = ps_expect_string_text(cx, ps, "extern symbol string");
        if !oks { return false; }
        let sig_ok, sig = ps_parse_fn_sig(cx, ps);
        if !sig_ok { return false; }
        d.rhs = RHS_EXTERN;
        d.a = soff;
        d.b = slen;
        d.c = sig;
        return true;
    }
    // opaque or value decl
    let ty = ps_parse_type(cx, ps);
    if ty < 0 { return false; }
    if ps_eat(cx, ps, TK_OPAQUEKW) {
        var op0 = 0;
        var opn = 0;
        var c0 = cx.contracts.len;
        var cn = 0;
        loop {
            if ps_at_contextual(cx, ps, "operators") {
                ps_bump(cx, ps);
                let oko, o0, on2 = ps_parse_operators_block(cx, ps);
                if !oko { return false; }
                op0 = o0;
                opn = on2;
            } else if ps_peek_kind(cx, ps) == TK_REQUIRES || ps_peek_kind(cx, ps) == TK_ENSURES || ps_peek_kind(cx, ps) == TK_INVARIANT {
                let s0, n2 = ps_parse_contracts(cx, ps, allow_mask3(CK_ENSURES, CK_INVARIANT, CK_REQUIRES));
                if cn == 0 { c0 = s0; }
                cn += n2;
            } else {
                break;
            }
        }
        d.rhs = RHS_OPAQUE;
        d.a = ty;
        d.b = op0;
        d.c = opn;
        d.d = c0;
        d.e = cn;
        return true;
    }
    let oke, _et = ps_expect(cx, ps, TK_ASSIGN, "'=' in value declaration (or 'opaque' after the representation type for a semantic type)");
    if !oke { return false; }
    let value = ps_parse_expr(cx, ps);
    if value < 0 { return false; }
    d.rhs = RHS_VALUE;
    d.a = ty;
    d.b = value;
    return true;
}

fn ps_mk_ty(cx: Cx&, file: i64, start: i64, end: i64, kind: i64) -> i64 {
    let idx = cx.tys.len;
    cx.tys.push(Ty { file: file, start: start, end: end, kind: kind, a: -1, b: 0, c: 0, kid0: -1, kidn: 0 });
    return idx;
}

recursive fn ps_parse_type(cx: Cx&, ps: Ps&) -> i64 {
    let tok = ps_peek_tok(cx, ps);
    let k = tok.kind;
    if k == TK_STAR {
        ps_bump(cx, ps);
        var mutable = false;
        if ps_eat(cx, ps, TK_MUT) {
            mutable = true;
        } else if ps_at_contextual(cx, ps, "const") {
            ps_bump(cx, ps);
        } else {
            ps_err_expected(cx, ps, "'const' or 'mut' after '*'");
            return -1;
        }
        let inner = ps_parse_type(cx, ps);
        if inner < 0 { return -1; }
        let idx = ps_mk_ty(cx, tok.file, tok.start, cx.tys[inner].end, TY_POINTER);
        cx.tys[idx].a = if mutable { 1 } else { 0 };
        cx.tys[idx].b = inner;
        return idx;
    }
    if k == TK_INOUT {
        ps_bump(cx, ps);
        let inner = ps_parse_type(cx, ps);
        if inner < 0 { return -1; }
        let idx = ps_mk_ty(cx, tok.file, tok.start, cx.tys[inner].end, TY_INOUT);
        cx.tys[idx].a = inner;
        return idx;
    }
    if k == TK_LAMBDA {
        ps_bump(cx, ps);
        let ok0, _t0 = ps_expect(cx, ps, TK_LPAREN, "'(' in function type");
        if !ok0 { return -1; }
        var fhead = -1;
        var ftail = -1;
        var fn2 = 0;
        if ps_peek_kind(cx, ps) != TK_RPAREN {
            loop {
                let fp = ps_parse_fn_param_type(cx, ps);
                if fp < 0 { return -1; }
                if fhead < 0 { fhead = fp; }
                if ftail >= 0 { cx.fnpts[ftail].next = fp; }
                ftail = fp;
                fn2 += 1;
                if !ps_eat(cx, ps, TK_COMMA) { break; }
                if ps_peek_kind(cx, ps) == TK_RPAREN { break; }
            }
        }
        let ok1, _t1 = ps_expect(cx, ps, TK_RPAREN, "')' in function type");
        if !ok1 { return -1; }
        let ok2, _t2 = ps_expect(cx, ps, TK_ARROW, "'->' result in function type");
        if !ok2 { return -1; }
        let ret = ps_parse_type(cx, ps);
        if ret < 0 { return -1; }
        let idx = ps_mk_ty(cx, tok.file, tok.start, cx.tys[ret].end, TY_FN);
        cx.tys[idx].a = ret;
        cx.tys[idx].kid0 = fhead;
        cx.tys[idx].kidn = fn2;
        return idx;
    }
    if k == TK_LBRACKET {
        ps_bump(cx, ps);
        let elem = ps_parse_type(cx, ps);
        if elem < 0 { return -1; }
        if ps_eat(cx, ps, TK_SEMI) {
            let len = ps_parse_expr(cx, ps);
            if len < 0 { return -1; }
            let okb, rbt = ps_expect(cx, ps, TK_RBRACKET, "']' after array length");
            if !okb { return -1; }
            let idx = ps_mk_ty(cx, tok.file, tok.start, rbt.end, TY_ARRAY);
            cx.tys[idx].a = elem;
            cx.tys[idx].b = len;
            return idx;
        }
        let okb, rbt = ps_expect(cx, ps, TK_RBRACKET, "']' after slice element type");
        if !okb { return -1; }
        let idx = ps_mk_ty(cx, tok.file, tok.start, rbt.end, TY_SLICE);
        cx.tys[idx].a = elem;
        return idx;
    }
    if k == TK_LPAREN {
        ps_bump(cx, ps);
        if ps_peek_kind(cx, ps) == TK_RPAREN {
            let end_tok = ps_bump(cx, ps);
            if ps_eat(cx, ps, TK_ARROW) {
                let ret = ps_parse_type(cx, ps);
                if ret < 0 { return -1; }
                let idx = ps_mk_ty(cx, tok.file, tok.start, cx.tys[ret].end, TY_FN);
                cx.tys[idx].a = ret;
                cx.tys[idx].kid0 = -1;
                cx.tys[idx].kidn = 0;
                return idx;
            }
            return ps_mk_ty(cx, tok.file, tok.start, end_tok.end, TY_TUPLE);
        }
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        let first = ps_parse_type(cx, ps);
        if first < 0 { return -1; }
        kid_add(cx, khead, ktail, first);
        kn += 1;
        while ps_eat(cx, ps, TK_COMMA) {
            if ps_peek_kind(cx, ps) == TK_RPAREN || ps_peek_kind(cx, ps) == TK_ARROW { break; }
            let t = ps_parse_type(cx, ps);
            if t < 0 { return -1; }
            kid_add(cx, khead, ktail, t);
            kn += 1;
        }
        let okp, rp = ps_expect(cx, ps, TK_RPAREN, "')' after parenthesised type");
        if !okp { return -1; }
        if ps_eat(cx, ps, TK_ARROW) {
            // bare function type (A, B) -> R: convert kids to FnPts.
            var fhead = -1;
            var ftail = -1;
            var fn2 = 0;
            var cur = khead;
            while cur >= 0 {
                let ty_idx = cx.kids[cur].v;
                let fidx = cx.fnpts.len;
                cx.fnpts.push(FnPt { next: -1, name: -1, ty: ty_idx });
                if fhead < 0 { fhead = fidx; }
                if ftail >= 0 { cx.fnpts[ftail].next = fidx; }
                ftail = fidx;
                fn2 += 1;
                cur = cx.kids[cur].next;
            }
            let ret = ps_parse_type(cx, ps);
            if ret < 0 { return -1; }
            let idx = ps_mk_ty(cx, tok.file, tok.start, cx.tys[ret].end, TY_FN);
            cx.tys[idx].a = ret;
            cx.tys[idx].kid0 = fhead;
            cx.tys[idx].kidn = fn2;
            return idx;
        }
        if kn == 1 {
            cx.tys[first].start = tok.start;
            return first;
        }
        let idx = ps_mk_ty(cx, tok.file, tok.start, rp.end, TY_TUPLE);
        cx.tys[idx].kid0 = khead;
        cx.tys[idx].kidn = kn;
        return idx;
    }
    if k == TK_IDENT {
        let okn, name, nns, nne = ps_expect_ident(cx, ps, "type name");
        if !okn { return -1; }
        var end = nne;
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        if ps_eat(cx, ps, TK_LBRACKET) {
            loop {
                let a = ps_parse_type(cx, ps);
                if a < 0 { return -1; }
                kid_add(cx, khead, ktail, a);
                kn += 1;
                if !ps_eat(cx, ps, TK_COMMA) { break; }
                if ps_peek_kind(cx, ps) == TK_RBRACKET { break; }
            }
            let okb, rbt = ps_expect(cx, ps, TK_RBRACKET, "']' after type arguments");
            if !okb { return -1; }
            end = rbt.end;
        }
        let idx = ps_mk_ty(cx, tok.file, nns, end, TY_NAMED);
        cx.tys[idx].a = name;
        cx.tys[idx].b = nns;
        cx.tys[idx].c = nne;
        cx.tys[idx].kid0 = khead;
        cx.tys[idx].kidn = kn;
        return idx;
    }
    ps_err_expected(cx, ps, "a type");
    return -1;
}

recursive fn ps_parse_fn_param_type(cx: Cx&, ps: Ps&) -> i64 {
    let t = ps_peek_tok(cx, ps);
    if t.kind == TK_IDENT && ps_peek_at(cx, ps, 1) == TK_COLON {
        let name = t.a;
        ps_bump(cx, ps);
        ps_bump(cx, ps);
        let ty = ps_parse_type(cx, ps);
        if ty < 0 { return -1; }
        let idx = cx.fnpts.len;
        cx.fnpts.push(FnPt { next: -1, name: name, ty: ty });
        return idx;
    }
    let ty = ps_parse_type(cx, ps);
    if ty < 0 { return -1; }
    let idx = cx.fnpts.len;
    cx.fnpts.push(FnPt { next: -1, name: -1, ty: ty });
    return idx;
}

fn ps_mk_block(cx: Cx&, file: i64, start: i64, end: i64, stmt_head: i64, stmtn: i64, final_expr: i64) -> i64 {
    let idx = cx.blocks.len;
    cx.blocks.push(Block { file: file, start: start, end: end, stmt0: stmt_head, stmtn: stmtn, final_expr: final_expr });
    return idx;
}

recursive fn ps_parse_block(cx: Cx&, ps: Ps&) -> i64 {
    let oko, open = ps_expect(cx, ps, TK_LBRACE, "'{' starting block");
    if !oko { return -1; }
    var shead = -1;
    var stail = -1;
    var sn = 0;
    loop {
        while ps_eat(cx, ps, TK_SEMI) {}
        if ps_peek_kind(cx, ps) == TK_RBRACE {
            let close = ps_bump(cx, ps);
            return ps_mk_block(cx, open.file, open.start, close.end, shead, sn, -1);
        }
        if ps_at_eof(cx, ps) {
            ps_err_expected(cx, ps, "'}' closing block");
            return ps_mk_block(cx, open.file, open.start, ps_peek_tok(cx, ps).end, shead, sn, -1);
        }
        let before = ps.pos;
        let k = ps_peek_kind(cx, ps);
        if k == TK_BIND || k == TK_RETURN || k == TK_BREAK || k == TK_CONTINUE {
            let s = ps_parse_stmt(cx, ps);
            if s >= 0 {
                if shead < 0 { shead = s; }
                if stail >= 0 { cx.stmts[stail].next = s; }
                stail = s;
                sn += 1;
            } else { ps_sync_stmt(cx, ps); }
        } else {
            let expr = ps_parse_expr(cx, ps);
            if expr >= 0 {
                let e = cx.exprs[expr];
                if e.kind == EK_ASSIGN {
                    let sidx = cx.stmts.len;
                    cx.stmts.push(Stmt { next: -1, kind: ST_ASSIGN, file: e.file, start: e.start, end: e.end, a: e.a, b: e.b, c: e.c, d: 0 });
                    if shead < 0 { shead = sidx; }
                    if stail >= 0 { cx.stmts[stail].next = sidx; }
                    stail = sidx;
                    sn += 1;
                    if ps.pos == before { ps_bump(cx, ps); }
                    continue;
                }
                if ps_peek_kind(cx, ps) == TK_RBRACE {
                    let close_end = ps_peek_tok(cx, ps).end;
                    ps_bump(cx, ps);
                    return ps_mk_block(cx, open.file, open.start, close_end, shead, sn, expr);
                }
                if ps_peek_kind(cx, ps) == TK_SEMI || ps_peek_tok(cx, ps).nl {
                    let sidx = cx.stmts.len;
                    cx.stmts.push(Stmt { next: -1, kind: ST_EXPR, file: e.file, start: e.start, end: e.end, a: expr, b: 0, c: -1, d: 0 });
                    if shead < 0 { shead = sidx; }
                    if stail >= 0 { cx.stmts[stail].next = sidx; }
                    stail = sidx;
                    sn += 1;
                    if ps.pos == before { ps_bump(cx, ps); }
                    continue;
                }
                ps_err_expected(cx, ps, "statement separator (newline or ';')");
                let sidx = cx.stmts.len;
                cx.stmts.push(Stmt { next: -1, kind: ST_EXPR, file: e.file, start: e.start, end: e.end, a: expr, b: 0, c: -1, d: 0 });
                if shead < 0 { shead = sidx; }
                if stail >= 0 { cx.stmts[stail].next = sidx; }
                stail = sidx;
                sn += 1;
                ps_sync_stmt(cx, ps);
            } else {
                ps_sync_stmt(cx, ps);
            }
        }
        if ps.pos == before { ps_bump(cx, ps); }
    }
}

// Appends the stmt to cx.stmts; returns its index or -1.
recursive fn ps_parse_stmt(cx: Cx&, ps: Ps&) -> i64 {
    let tok = ps_peek_tok(cx, ps);
    if tok.kind == TK_BIND {
        ps_bump(cx, ps);
        let mutable = ps_eat(cx, ps, TK_MUT);
        let pattern = ps_parse_pattern(cx, ps);
        if pattern < 0 { return -1; }
        var ty = -1;
        if ps_eat(cx, ps, TK_COLON) {
            ty = ps_parse_type(cx, ps);
            if ty < 0 { return -1; }
        }
        let oke, _et = ps_expect(cx, ps, TK_ASSIGN, "'=' in bind statement");
        if !oke { return -1; }
        let value = ps_parse_expr(cx, ps);
        if value < 0 { return -1; }
        let idx = cx.stmts.len;
        cx.stmts.push(Stmt {
            next: -1, kind: ST_BIND, file: tok.file, start: tok.start, end: cx.exprs[value].end,
            a:    if mutable { 1 } else { 0 }, b: pattern, c: ty, d: value,
        });
        return idx;
    }
    if tok.kind == TK_RETURN {
        ps_bump(cx, ps);
        var value = -1;
        let pk = ps_peek_kind(cx, ps);
        let no_value = pk == TK_RBRACE || pk == TK_SEMI || pk == TK_EOF || ps_peek_tok(cx, ps).nl;
        if !no_value {
            value = ps_parse_expr(cx, ps);
        }
        var end = tok.end;
        if value >= 0 { end = cx.exprs[value].end; }
        let idx = cx.stmts.len;
        cx.stmts.push(Stmt { next: -1, kind: ST_RETURN, file: tok.file, start: tok.start, end: end, a: value, b: 0, c: -1, d: 0 });
        return idx;
    }
    if tok.kind == TK_BREAK {
        ps_bump(cx, ps);
        let idx = cx.stmts.len;
        cx.stmts.push(Stmt { next: -1, kind: ST_BREAK, file: tok.file, start: tok.start, end: tok.end, a: -1, b: 0, c: -1, d: 0 });
        return idx;
    }
    if tok.kind == TK_CONTINUE {
        ps_bump(cx, ps);
        let idx = cx.stmts.len;
        cx.stmts.push(Stmt { next: -1, kind: ST_CONTINUE, file: tok.file, start: tok.start, end: tok.end, a: -1, b: 0, c: -1, d: 0 });
        return idx;
    }
    ps_err_expected(cx, ps, "statement");
    return -1;
}

fn ps_binop_of(kind: i64) -> i64, i64 {
    // (binop, precedence); all left-assoc in HAPL (right_assoc=false).
    if kind == TK_PIPEARROW { return BO_PIPE, 2; }
    if kind == TK_OROR { return BO_OR, 3; }
    if kind == TK_ANDAND { return BO_AND, 4; }
    if kind == TK_EQEQ { return BO_EQ, 5; }
    if kind == TK_NOTEQ { return BO_NOTEQ, 5; }
    if kind == TK_LT { return BO_LT, 6; }
    if kind == TK_LTEQ { return BO_LTEQ, 6; }
    if kind == TK_GT { return BO_GT, 6; }
    if kind == TK_GTEQ { return BO_GTEQ, 6; }
    if kind == TK_PLUS { return BO_ADD, 7; }
    if kind == TK_MINUS { return BO_SUB, 7; }
    if kind == TK_STAR { return BO_MUL, 8; }
    if kind == TK_SLASH { return BO_DIV, 8; }
    if kind == TK_PERCENT { return BO_MOD, 8; }
    return -1, 0;
}

fn ps_assignop_of(kind: i64) -> i64 {
    if kind == TK_ASSIGN { return AO_EQ; }
    if kind == TK_PLUSEQ { return AO_ADDEQ; }
    if kind == TK_MINUSEQ { return AO_SUBEQ; }
    if kind == TK_STAREQ { return AO_MULEQ; }
    if kind == TK_SLASHEQ { return AO_DIVEQ; }
    if kind == TK_PERCENTEQ { return AO_MODEQ; }
    return -1;
}

recursive fn ps_parse_expr(cx: Cx&, ps: Ps&) -> i64 {
    return ps_parse_binary(cx, ps, 1);
}

recursive fn ps_parse_binary(cx: Cx&, ps: Ps&, min_prec: i64) -> i64 {
    ps.depth += 1;
    if ps.depth > 256 {
        let tok = ps_peek_tok(cx, ps);
        let idx = diag_error(cx, "HAPL_PARSE_TOO_DEEP", "expression nesting too deep (limit 256); simplify the expression");
        diag_span(cx, idx, tok.file, tok.start, tok.end);
        ps.depth -= 1;
        return -1;
    }
    let r = ps_parse_binary_inner(cx, ps, min_prec);
    ps.depth -= 1;
    if ps.depth < 0 { ps.depth = 0; }
    return r;
}

recursive fn ps_parse_binary_inner(cx: Cx&, ps: Ps&, min_prec: i64) -> i64 {
    var left = ps_parse_unary(cx, ps);
    if left < 0 { return -1; }
    loop {
        if min_prec <= 1 {
            let aop = ps_assignop_of(ps_peek_kind(cx, ps));
            if aop >= 0 {
                ps_bump(cx, ps);
                let value = ps_parse_binary(cx, ps, 1);
                if value < 0 { return -1; }
                let lf = cx.exprs[left].file;
                let ls = cx.exprs[left].start;
                let idx = ps_mk_expr(cx, ps, lf, ls, cx.exprs[value].end, EK_ASSIGN);
                cx.exprs[idx].a = left;
                cx.exprs[idx].b = aop;
                cx.exprs[idx].c = value;
                left = idx;
                continue;
            }
        }
        let op, prec = ps_binop_of(ps_peek_kind(cx, ps));
        if op < 0 { break; }
        if prec < min_prec { break; }
        ps_bump(cx, ps);
        let rhs = ps_parse_binary(cx, ps, prec + 1);
        if rhs < 0 { return -1; }
        let lf = cx.exprs[left].file;
        let ls = cx.exprs[left].start;
        let idx = ps_mk_expr(cx, ps, lf, ls, cx.exprs[rhs].end, EK_BINOP);
        cx.exprs[idx].a = op;
        cx.exprs[idx].b = left;
        cx.exprs[idx].c = rhs;
        left = idx;
    }
    return left;
}

recursive fn ps_parse_unary(cx: Cx&, ps: Ps&) -> i64 {
    ps.depth += 1;
    if ps.depth > 512 {
        let tok = ps_peek_tok(cx, ps);
        let idx = diag_error(cx, "HAPL_PARSE_TOO_DEEP", "expression nesting too deep (limit 512); simplify the expression");
        diag_span(cx, idx, tok.file, tok.start, tok.end);
        ps.depth -= 1;
        return -1;
    }
    let r = ps_parse_unary_inner(cx, ps);
    ps.depth -= 1;
    if ps.depth < 0 { ps.depth = 0; }
    return r;
}

recursive fn ps_parse_unary_inner(cx: Cx&, ps: Ps&) -> i64 {
    let k = ps_peek_kind(cx, ps);
    if k == TK_MINUS || k == TK_BANG {
        let t = ps_bump(cx, ps);
        let e = ps_parse_unary(cx, ps);
        if e < 0 { return -1; }
        let idx = ps_mk_expr(cx, ps, t.file, t.start, cx.exprs[e].end, EK_UNOP);
        cx.exprs[idx].a = if k == TK_MINUS { UO_NEG } else { UO_NOT };
        cx.exprs[idx].b = e;
        return idx;
    }
    if k == TK_STAR {
        let t = ps_bump(cx, ps);
        let e = ps_parse_unary(cx, ps);
        if e < 0 { return -1; }
        let sym = sym_intern(cx, "read_ptr");
        let callee = ps_mk_expr(cx, ps, t.file, t.start, t.end, EK_IDENT);
        cx.exprs[callee].a = sym;
        let idx = ps_mk_expr(cx, ps, t.file, t.start, cx.exprs[e].end, EK_CALL);
        let aidx = cx.callargs.len;
        cx.callargs.push(CallArg { next: -1, expr: e, inout: false });
        cx.exprs[idx].a = callee;
        cx.exprs[idx].kid0 = aidx;
        cx.exprs[idx].kidn = 1;
        return idx;
    }
    if k == TK_AMP {
        let t = ps_bump(cx, ps);
        let mutable = ps_eat(cx, ps, TK_MUT);
        let e = ps_parse_unary(cx, ps);
        if e < 0 { return -1; }
        let sym = sym_intern(cx, if mutable { "addr_of_mut" } else { "addr_of" });
        let callee = ps_mk_expr(cx, ps, t.file, t.start, t.end, EK_IDENT);
        cx.exprs[callee].a = sym;
        let idx = ps_mk_expr(cx, ps, t.file, t.start, cx.exprs[e].end, EK_CALL);
        let aidx = cx.callargs.len;
        cx.callargs.push(CallArg { next: -1, expr: e, inout: false });
        cx.exprs[idx].a = callee;
        cx.exprs[idx].kid0 = aidx;
        cx.exprs[idx].kidn = 1;
        return idx;
    }
    return ps_parse_postfix(cx, ps);
}

// Append field inits {f: v, ...} to cx.finits; returns (ok,head,count).
recursive fn ps_parse_field_inits(cx: Cx&, ps: Ps&) -> bool, i64, i64 {
    let ok0, _t0 = ps_expect(cx, ps, TK_LBRACE, "'{' starting field initialisers");
    if !ok0 { return false, -1, 0; }
    var fhead = -1;
    var ftail = -1;
    var fn2 = 0;
    while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
        let before = ps.pos;
        let ok1, fname, fns, fne = ps_expect_ident(cx, ps, "field name");
        if !ok1 { break; }
        let ok2, _t2 = ps_expect(cx, ps, TK_COLON, "':' after field name");
        if !ok2 { break; }
        let value = ps_parse_expr(cx, ps);
        if value < 0 { break; }
        let fidx = cx.finits.len;
        cx.finits.push(FieldInit { next: -1, name: fname, nstart: fns, nend: fne, value: value });
        if fhead < 0 { fhead = fidx; }
        if ftail >= 0 { cx.finits[ftail].next = fidx; }
        ftail = fidx;
        fn2 += 1;
        ps_eat(cx, ps, TK_COMMA);
        if ps.pos == before { ps_bump(cx, ps); }
    }
    let ok3, _t3 = ps_expect(cx, ps, TK_RBRACE, "'}' after field initialisers");
    if !ok3 { return false, fhead, fn2; }
    return true, fhead, fn2;
}

recursive fn ps_parse_postfix(cx: Cx&, ps: Ps&) -> i64 {
    var expr = ps_parse_primary(cx, ps);
    if expr < 0 { return -1; }
    loop {
        let pk = ps_peek_kind(cx, ps);
        if (pk == TK_LPAREN || pk == TK_LBRACKET) && ps_peek_tok(cx, ps).nl {
            break;
        }
        if pk == TK_LPAREN {
            ps_bump(cx, ps);
            var ahead = -1;
            var atail = -1;
            var an = 0;
            if ps_peek_kind(cx, ps) != TK_RPAREN {
                loop {
                    let inout = ps_eat(cx, ps, TK_INOUT);
                    let e = ps_parse_expr(cx, ps);
                    if e < 0 { return -1; }
                    let aidx = cx.callargs.len;
                    cx.callargs.push(CallArg { next: -1, expr: e, inout: inout });
                    if ahead < 0 { ahead = aidx; }
                    if atail >= 0 { cx.callargs[atail].next = aidx; }
                    atail = aidx;
                    an += 1;
                    if !ps_eat(cx, ps, TK_COMMA) { break; }
                    if ps_peek_kind(cx, ps) == TK_RPAREN { break; }
                }
            }
            let okp, rp = ps_expect(cx, ps, TK_RPAREN, "')' after call arguments");
            if !okp { return -1; }
            let f = cx.exprs[expr].file;
            let s = cx.exprs[expr].start;
            let idx = ps_mk_expr(cx, ps, f, s, rp.end, EK_CALL);
            cx.exprs[idx].a = expr;
            cx.exprs[idx].kid0 = ahead;
            cx.exprs[idx].kidn = an;
            expr = idx;
            continue;
        }
        if pk == TK_LBRACKET {
            ps_bump(cx, ps);
            let first = ps_parse_expr(cx, ps);
            if first < 0 { return -1; }
            if ps_eat(cx, ps, TK_DOTDOT) {
                let hi = ps_parse_expr(cx, ps);
                if hi < 0 { return -1; }
                let okb, rb = ps_expect(cx, ps, TK_RBRACKET, "']' after slice range");
                if !okb { return -1; }
                let f = cx.exprs[expr].file;
                let s = cx.exprs[expr].start;
                let idx = ps_mk_expr(cx, ps, f, s, rb.end, EK_SLICERANGE);
                cx.exprs[idx].a = expr;
                cx.exprs[idx].b = first;
                cx.exprs[idx].c = hi;
                expr = idx;
                continue;
            }
            let okb, rb = ps_expect(cx, ps, TK_RBRACKET, "']' after index");
            if !okb { return -1; }
            let f = cx.exprs[expr].file;
            let s = cx.exprs[expr].start;
            let idx = ps_mk_expr(cx, ps, f, s, rb.end, EK_INDEX);
            cx.exprs[idx].a = expr;
            cx.exprs[idx].b = first;
            expr = idx;
            continue;
        }
        if pk == TK_DOT {
            ps_bump(cx, ps);
            let nt = ps_peek_tok(cx, ps);
            if nt.kind == TK_INTLIT {
                ps_bump(cx, ps);
                let sym = sym_intern(cx, arena_slice(nt.a, nt.b));
                let f = cx.exprs[expr].file;
                let s = cx.exprs[expr].start;
                let idx = ps_mk_expr(cx, ps, f, s, nt.end, EK_MEMBER);
                cx.exprs[idx].a = expr;
                cx.exprs[idx].b = sym;
                cx.exprs[idx].c = nt.start;
                cx.exprs[idx].d = nt.end;
                expr = idx;
                continue;
            }
            let ok1, mname, mns, mne = ps_expect_ident(cx, ps, "member name after '.'");
            if !ok1 { return -1; }
            let f = cx.exprs[expr].file;
            let s = cx.exprs[expr].start;
            let idx = ps_mk_expr(cx, ps, f, s, mne, EK_MEMBER);
            cx.exprs[idx].a = expr;
            cx.exprs[idx].b = mname;
            cx.exprs[idx].c = mns;
            cx.exprs[idx].d = mne;
            expr = idx;
            continue;
        }
        if pk == TK_QUESTION {
            let t = ps_bump(cx, ps);
            let f = cx.exprs[expr].file;
            let s = cx.exprs[expr].start;
            let idx = ps_mk_expr(cx, ps, f, s, t.end, EK_TRY);
            cx.exprs[idx].a = expr;
            expr = idx;
            continue;
        }
        if pk == TK_IDENT && ps_at_contextual(cx, ps, "with") {
            ps_bump(cx, ps);
            let okf, fhead, fn2 = ps_parse_field_inits(cx, ps);
            if !okf { return -1; }
            var end = cx.exprs[expr].end;
            if fn2 > 0 {
                var cur = fhead;
                while cx.finits[cur].next >= 0 { cur = cx.finits[cur].next; }
                end = cx.exprs[cx.finits[cur].value].end;
            }
            let f = cx.exprs[expr].file;
            let s = cx.exprs[expr].start;
            let idx = ps_mk_expr(cx, ps, f, s, end, EK_WITH);
            cx.exprs[idx].a = expr;
            cx.exprs[idx].kid0 = fhead;
            cx.exprs[idx].kidn = fn2;
            expr = idx;
            continue;
        }
        break;
    }
    return expr;
}

recursive fn ps_build_string_expr(cx: Cx&, ps: Ps&, span_tok: Tok, part0: i64, partn: i64) -> i64 {
    var phead = -1;
    var ptail = -1;
    var pn = 0;
    var has_expr = false;
    var i = 0;
    while i < partn {
        let part = cx.parts[part0 + i];
        if !part.is_expr {
            let pidx = cx.parts.len;
            cx.parts.push(StrPart { is_expr: false, off: part.off, len: part.len, file: span_tok.file, start: span_tok.start, end: span_tok.end, expr: -1, next: -1 });
            if phead < 0 { phead = pidx; }
            if ptail >= 0 { cx.parts[ptail].next = pidx; }
            ptail = pidx;
            pn += 1;
        } else {
            has_expr = true;
            let src = arena_slice(part.off, part.len);
            let base = lex_tokenize(cx, src, ps.file, part.start, false);
            var sub = Ps { pos: base, limit: cx.toks.len, file: ps.file, next_id: ps.next_id, depth: 0 };
            let e = ps_parse_expr(cx, sub);
            ps.next_id = sub.next_id;
            if e >= 0 {
                let pidx = cx.parts.len;
                cx.parts.push(StrPart { is_expr: true, off: part.off, len: part.len, file: part.file, start: part.start, end: part.end, expr: e, next: -1 });
                if phead < 0 { phead = pidx; }
                if ptail >= 0 { cx.parts[ptail].next = pidx; }
                ptail = pidx;
                pn += 1;
            }
        }
        i += 1;
    }
    if !has_expr {
        var text: u8[>..] = [];
        var cur = phead;
        while cur >= 0 {
            text.append(arena_slice(cx.parts[cur].off, cx.parts[cur].len));
            cur = cx.parts[cur].next;
        }
        let off, len = arena_put(text);
        let idx = ps_mk_expr(cx, ps, span_tok.file, span_tok.start, span_tok.end, EK_STRLIT);
        cx.exprs[idx].a = off;
        cx.exprs[idx].b = len;
        return idx;
    }
    let idx = ps_mk_expr(cx, ps, span_tok.file, span_tok.start, span_tok.end, EK_INTERP);
    cx.exprs[idx].a = phead;
    cx.exprs[idx].b = pn;
    return idx;
}

recursive fn ps_parse_primary(cx: Cx&, ps: Ps&) -> i64 {
    let tok = ps_peek_tok(cx, ps);
    let k = tok.kind;
    if k == TK_INTLIT || k == TK_FLOATLIT || k == TK_CHARLIT {
        ps_bump(cx, ps);
        var kind = EK_INTLIT;
        if k == TK_FLOATLIT { kind = EK_FLOATLIT; }
        if k == TK_CHARLIT { kind = EK_CHARLIT; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, tok.end, kind);
        cx.exprs[idx].a = tok.a;
        cx.exprs[idx].b = tok.b;
        return idx;
    }
    if k == TK_TRUE || k == TK_FALSE {
        ps_bump(cx, ps);
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, tok.end, EK_BOOLLIT);
        cx.exprs[idx].a = if k == TK_TRUE { 1 } else { 0 };
        return idx;
    }
    if k == TK_STRLIT {
        ps_bump(cx, ps);
        return ps_build_string_expr(cx, ps, tok, tok.a, tok.b);
    }
    if k == TK_IDENT {
        let sym = tok.a;
        let is_vec = sym_text(cx, sym) == "vec" && ps_peek_at(cx, ps, 1) == TK_BANG && ps_peek_at(cx, ps, 2) == TK_LBRACKET;
        if is_vec {
            ps_bump(cx, ps);
            ps_bump(cx, ps);
            ps_bump(cx, ps);
            var khead = -1;
            var ktail = -1;
            var kn = 0;
            if ps_peek_kind(cx, ps) != TK_RBRACKET {
                loop {
                    let e = ps_parse_expr(cx, ps);
                    if e < 0 { return -1; }
                    kid_add(cx, khead, ktail, e);
                    kn += 1;
                    if !ps_eat(cx, ps, TK_COMMA) { break; }
                    if ps_peek_kind(cx, ps) == TK_RBRACKET { break; }
                }
            }
            let okb, rb = ps_expect(cx, ps, TK_RBRACKET, "']' after vec literal");
            if !okb { return -1; }
            let idx = ps_mk_expr(cx, ps, tok.file, tok.start, rb.end, EK_VECLIT);
            cx.exprs[idx].kid0 = khead;
            cx.exprs[idx].kidn = kn;
            return idx;
        }
        var lookahead_which = false;
        if ps_peek_at(cx, ps, 1) == TK_IDENT {
            let t2 = cx.toks[ps.pos + 1];
            if sym_text(cx, t2.a) == "which" { lookahead_which = true; }
        }
        if lookahead_which && ps_peek_at(cx, ps, 2) == TK_LBRACE {
            let name_tok = ps_bump(cx, ps);
            ps_bump(cx, ps);
            let okf, fhead, fn2 = ps_parse_field_inits(cx, ps);
            if !okf { return -1; }
            var end = tok.end;
            if fn2 > 0 {
                var cur = fhead;
                while cx.finits[cur].next >= 0 { cur = cx.finits[cur].next; }
                end = cx.exprs[cx.finits[cur].value].end;
            }
            let idx = ps_mk_expr(cx, ps, tok.file, tok.start, end, EK_CONSTRUCT);
            cx.exprs[idx].a = sym;
            cx.exprs[idx].b = name_tok.start;
            cx.exprs[idx].c = name_tok.end;
            cx.exprs[idx].kid0 = fhead;
            cx.exprs[idx].kidn = fn2;
            return idx;
        }
        ps_bump(cx, ps);
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, tok.end, EK_IDENT);
        cx.exprs[idx].a = sym;
        return idx;
    }
    if k == TK_LPAREN {
        ps_bump(cx, ps);
        if ps_peek_kind(cx, ps) == TK_RPAREN {
            let end_tok = ps_bump(cx, ps);
            let idx = ps_mk_expr(cx, ps, tok.file, tok.start, end_tok.end, EK_TUPLE);
            cx.exprs[idx].kid0 = -1;
            cx.exprs[idx].kidn = 0;
            return idx;
        }
        let first = ps_parse_expr(cx, ps);
        if first < 0 { return -1; }
        if ps_eat(cx, ps, TK_COMMA) {
            var khead = -1;
            var ktail = -1;
            var kn = 0;
            kid_add(cx, khead, ktail, first);
            kn += 1;
            loop {
                if ps_peek_kind(cx, ps) == TK_RPAREN { break; }
                let e = ps_parse_expr(cx, ps);
                if e < 0 { return -1; }
                kid_add(cx, khead, ktail, e);
                kn += 1;
                if !ps_eat(cx, ps, TK_COMMA) { break; }
            }
            let okp, rp = ps_expect(cx, ps, TK_RPAREN, "')' after tuple");
            if !okp { return -1; }
            let idx = ps_mk_expr(cx, ps, tok.file, tok.start, rp.end, EK_TUPLE);
            cx.exprs[idx].kid0 = khead;
            cx.exprs[idx].kidn = kn;
            return idx;
        }
        let okp, rp = ps_expect(cx, ps, TK_RPAREN, "')' after grouped expression");
        if !okp { return -1; }
        cx.exprs[first].end = rp.end;
        return first;
    }
    if k == TK_LBRACKET {
        ps_bump(cx, ps);
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        if ps_peek_kind(cx, ps) != TK_RBRACKET {
            loop {
                let e = ps_parse_expr(cx, ps);
                if e < 0 { return -1; }
                kid_add(cx, khead, ktail, e);
                kn += 1;
                if !ps_eat(cx, ps, TK_COMMA) { break; }
                if ps_peek_kind(cx, ps) == TK_RBRACKET { break; }
            }
        }
        let okb, rb = ps_expect(cx, ps, TK_RBRACKET, "']' after array literal");
        if !okb { return -1; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, rb.end, EK_ARRAY);
        cx.exprs[idx].kid0 = khead;
        cx.exprs[idx].kidn = kn;
        return idx;
    }
    if k == TK_LBRACE {
        let b = ps_parse_block(cx, ps);
        if b < 0 { return -1; }
        let idx = ps_mk_expr(cx, ps, cx.blocks[b].file, cx.blocks[b].start, cx.blocks[b].end, EK_BLOCK);
        cx.exprs[idx].a = b;
        return idx;
    }
    if k == TK_LAMBDA {
        let sig_start = tok;
        ps_bump(cx, ps);
        let pr0, prn, okpr = ps_parse_params(cx, ps);
        if !okpr { return -1; }
        var ret = -1;
        if ps_eat(cx, ps, TK_ARROW) {
            ret = ps_parse_type(cx, ps);
            if ret < 0 { return -1; }
        }
        var body_block = -1;
        var body_expr = -1;
        if ps_peek_kind(cx, ps) == TK_LBRACE {
            body_block = ps_parse_block(cx, ps);
            if body_block < 0 { return -1; }
        } else if ps_eat(cx, ps, TK_COLON) {
            body_expr = ps_parse_expr(cx, ps);
            if body_expr < 0 { return -1; }
        } else {
            ps_err_expected(cx, ps, "':' expression or block body after lambda parameters");
            return -1;
        }
        var end = 0;
        if body_block >= 0 { end = cx.blocks[body_block].end; }
        if body_expr >= 0 { end = cx.exprs[body_expr].end; }
        let idx = ps_mk_expr(cx, ps, sig_start.file, sig_start.start, end, EK_LAMBDA);
        cx.exprs[idx].a = pr0;
        cx.exprs[idx].b = prn;
        cx.exprs[idx].c = ret;
        cx.exprs[idx].d = body_block;
        cx.exprs[idx].e = body_expr;
        return idx;
    }
    if k == TK_IF {
        ps_bump(cx, ps);
        let cond = ps_parse_expr(cx, ps);
        if cond < 0 { return -1; }
        let then_block = ps_parse_block(cx, ps);
        if then_block < 0 { return -1; }
        var else_expr = -1;
        if ps_eat(cx, ps, TK_ELSE) {
            if ps_peek_kind(cx, ps) == TK_IF {
                else_expr = ps_parse_primary(cx, ps);
                if else_expr < 0 { return -1; }
            } else {
                let b = ps_parse_block(cx, ps);
                if b < 0 { return -1; }
                else_expr = ps_mk_expr(cx, ps, cx.blocks[b].file, cx.blocks[b].start, cx.blocks[b].end, EK_BLOCK);
                cx.exprs[else_expr].a = b;
            }
        }
        var end = cx.blocks[then_block].end;
        if else_expr >= 0 { end = cx.exprs[else_expr].end; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, end, EK_IF);
        cx.exprs[idx].a = cond;
        cx.exprs[idx].b = then_block;
        cx.exprs[idx].c = else_expr;
        return idx;
    }
    if k == TK_MATCH {
        ps_bump(cx, ps);
        let scrut = ps_parse_expr(cx, ps);
        if scrut < 0 { return -1; }
        let ok0, _t0 = ps_expect(cx, ps, TK_LBRACE, "'{' starting match arms");
        if !ok0 { return -1; }
        var ahead = -1;
        var atail = -1;
        var an = 0;
        while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
            let before = ps.pos;
            let arm = ps_parse_match_arm(cx, ps);
            if arm < 0 {
                while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
                    ps_bump(cx, ps);
                }
                break;
            }
            if ahead < 0 { ahead = arm; }
            if atail >= 0 { cx.arms[atail].next = arm; }
            atail = arm;
            an += 1;
            ps_eat(cx, ps, TK_COMMA);
            if ps.pos == before { ps_bump(cx, ps); }
        }
        let ok1, rb = ps_expect(cx, ps, TK_RBRACE, "'}' closing match");
        if !ok1 { return -1; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, rb.end, EK_MATCH);
        cx.exprs[idx].a = scrut;
        cx.exprs[idx].kid0 = ahead;
        cx.exprs[idx].kidn = an;
        return idx;
    }
    if k == TK_WHILE {
        ps_bump(cx, ps);
        let cond = ps_parse_expr(cx, ps);
        if cond < 0 { return -1; }
        let body = ps_parse_block(cx, ps);
        if body < 0 { return -1; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, cx.blocks[body].end, EK_WHILE);
        cx.exprs[idx].a = cond;
        cx.exprs[idx].b = body;
        return idx;
    }
    if k == TK_FOR {
        ps_bump(cx, ps);
        let pattern = ps_parse_pattern(cx, ps);
        if pattern < 0 { return -1; }
        let ok0, _t0 = ps_expect(cx, ps, TK_IN, "'in' in for loop");
        if !ok0 { return -1; }
        let iter = ps_parse_expr(cx, ps);
        if iter < 0 { return -1; }
        let body = ps_parse_block(cx, ps);
        if body < 0 { return -1; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, cx.blocks[body].end, EK_FOR);
        cx.exprs[idx].a = pattern;
        cx.exprs[idx].b = iter;
        cx.exprs[idx].c = body;
        return idx;
    }
    if k == TK_REGION || k == TK_UNSAFE {
        ps_bump(cx, ps);
        let b = ps_parse_block(cx, ps);
        if b < 0 { return -1; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, cx.blocks[b].end, if k == TK_REGION { EK_REGION } else { EK_UNSAFE });
        cx.exprs[idx].a = b;
        return idx;
    }
    if k == TK_COMPTIME {
        ps_bump(cx, ps);
        let e = ps_parse_unary(cx, ps);
        if e < 0 { return -1; }
        let idx = ps_mk_expr(cx, ps, tok.file, tok.start, cx.exprs[e].end, EK_COMPTIME);
        cx.exprs[idx].a = e;
        return idx;
    }
    ps_err_expected(cx, ps, "an expression");
    return -1;
}

recursive fn ps_parse_match_arm(cx: Cx&, ps: Ps&) -> i64 {
    let start_tok = ps_peek_tok(cx, ps);
    let pattern = ps_parse_pattern(cx, ps);
    if pattern < 0 { return -1; }
    var guard_expr = -1;
    if ps_eat(cx, ps, TK_IF) {
        guard_expr = ps_parse_expr(cx, ps);
        if guard_expr < 0 { return -1; }
    }
    let ok0, _t0 = ps_expect(cx, ps, TK_FATARROW, "'=>' after match pattern");
    if !ok0 { return -1; }
    let expr = ps_parse_expr(cx, ps);
    if expr < 0 { return -1; }
    let idx = cx.arms.len;
    cx.arms.push(MatchArm {
        next:    -1,
        file:    start_tok.file, start: start_tok.start, end: cx.exprs[expr].end,
        pattern: pattern, guard_expr: guard_expr, expr: expr,
    });
    return idx;
}

fn rune_is_upper_approx(r: i64) -> bool {
    if r >= 'A' && r <= 'Z' { return true; }
    if r >= 0xC0 && r <= 0xDE && r != 0xD7 { return true; }
    if r >= 0x100 && r <= 0x148 { return r % 2 == 0; }
    if r >= 0x391 && r <= 0x3AB { return r != 0x3A2; }
    if r >= 0x400 && r <= 0x42F { return true; }
    return false;
}

fn sym_is_upper(cx: Cx&, sym: i64) -> bool {
    let s = sym_text(cx, sym);
    if s.len == 0 { return false; }
    let r, rl = utf8_at(s, 0);
    if rl == 0 { return false; }
    return r >= 0 && rune_is_upper_approx(r);
}

fn is_literal_pat(cx: Cx&, pat: i64) -> bool {
    let k = cx.pats[pat].kind;
    return k == PK_INTLIT || k == PK_FLOATLIT || k == PK_CHARLIT || k == PK_BOOLLIT;
}

fn ps_mk_pat(cx: Cx&, file: i64, start: i64, end: i64, kind: i64) -> i64 {
    let idx = cx.pats.len;
    cx.pats.push(Pat { file: file, start: start, end: end, kind: kind, a: -1, b: 0, c: 0, d: 0, kid0: -1, kidn: 0 });
    return idx;
}

recursive fn ps_parse_pattern(cx: Cx&, ps: Ps&) -> i64 {
    let first = ps_parse_pattern_atom(cx, ps);
    if first < 0 { return -1; }
    if ps_peek_kind(cx, ps) == TK_PIPE {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        kid_add(cx, khead, ktail, first);
        kn += 1;
        while ps_eat(cx, ps, TK_PIPE) {
            let a = ps_parse_pattern_atom(cx, ps);
            if a < 0 { return -1; }
            kid_add(cx, khead, ktail, a);
            kn += 1;
        }
        var last = first;
        var cur = khead;
        while cur >= 0 {
            last = cx.kids[cur].v;
            cur = cx.kids[cur].next;
        }
        let idx = ps_mk_pat(cx, cx.pats[first].file, cx.pats[first].start, cx.pats[last].end, PK_OR);
        cx.pats[idx].kid0 = khead;
        cx.pats[idx].kidn = kn;
        return idx;
    }
    return first;
}

recursive fn ps_parse_pattern_atom(cx: Cx&, ps: Ps&) -> i64 {
    let tok = ps_peek_tok(cx, ps);
    var pat = -1;
    if tok.kind == TK_UNDERSCORE {
        ps_bump(cx, ps);
        pat = ps_mk_pat(cx, tok.file, tok.start, tok.end, PK_WILDCARD);
    } else if tok.kind == TK_INTLIT || tok.kind == TK_FLOATLIT || tok.kind == TK_CHARLIT {
        ps_bump(cx, ps);
        var kind = PK_INTLIT;
        if tok.kind == TK_FLOATLIT { kind = PK_FLOATLIT; }
        if tok.kind == TK_CHARLIT { kind = PK_CHARLIT; }
        pat = ps_mk_pat(cx, tok.file, tok.start, tok.end, kind);
        cx.pats[pat].a = tok.a;
        cx.pats[pat].b = tok.b;
    } else if tok.kind == TK_STRLIT {
        ps_bump(cx, ps);
        var text: u8[>..] = [];
        var i = 0;
        while i < tok.b {
            let part = cx.parts[tok.a + i];
            if !part.is_expr { text.append(arena_slice(part.off, part.len)); }
            i += 1;
        }
        let off, len = arena_put(text);
        pat = ps_mk_pat(cx, tok.file, tok.start, tok.end, PK_STRLIT);
        cx.pats[pat].a = off;
        cx.pats[pat].b = len;
    } else if tok.kind == TK_TRUE || tok.kind == TK_FALSE {
        ps_bump(cx, ps);
        pat = ps_mk_pat(cx, tok.file, tok.start, tok.end, PK_BOOLLIT);
        cx.pats[pat].a = if tok.kind == TK_TRUE { 1 } else { 0 };
    } else if tok.kind == TK_MINUS {
        ps_bump(cx, ps);
        let inner = ps_parse_pattern_atom(cx, ps);
        if inner < 0 { return -1; }
        let ik = cx.pats[inner].kind;
        if ik == PK_INTLIT || ik == PK_FLOATLIT {
            var neg: u8[>..] = [];
            neg.append("-");
            neg.append(arena_slice(cx.pats[inner].a, cx.pats[inner].b));
            let off, len = arena_put(neg);
            pat = ps_mk_pat(cx, tok.file, tok.start, cx.pats[inner].end, ik);
            cx.pats[pat].a = off;
            cx.pats[pat].b = len;
        } else {
            ps_err_expected(cx, ps, "numeric literal after '-' in pattern");
            return -1;
        }
    } else if tok.kind == TK_LPAREN {
        ps_bump(cx, ps);
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        let first = ps_parse_pattern(cx, ps);
        if first < 0 { return -1; }
        kid_add(cx, khead, ktail, first);
        kn += 1;
        while ps_eat(cx, ps, TK_COMMA) {
            if ps_peek_kind(cx, ps) == TK_RPAREN { break; }
            let p = ps_parse_pattern(cx, ps);
            if p < 0 { return -1; }
            kid_add(cx, khead, ktail, p);
            kn += 1;
        }
        let okp, rp = ps_expect(cx, ps, TK_RPAREN, "')' after pattern");
        if !okp { return -1; }
        if kn == 1 {
            pat = first;
            cx.pats[pat].end = rp.end;
        } else {
            pat = ps_mk_pat(cx, tok.file, tok.start, rp.end, PK_TUPLE);
            cx.pats[pat].kid0 = khead;
            cx.pats[pat].kidn = kn;
        }
    } else if tok.kind == TK_LBRACKET {
        ps_bump(cx, ps);
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        if ps_peek_kind(cx, ps) != TK_RBRACKET {
            loop {
                let p = ps_parse_pattern(cx, ps);
                if p < 0 { return -1; }
                kid_add(cx, khead, ktail, p);
                kn += 1;
                if !ps_eat(cx, ps, TK_COMMA) { break; }
                if ps_peek_kind(cx, ps) == TK_RBRACKET { break; }
            }
        }
        let okb, rb = ps_expect(cx, ps, TK_RBRACKET, "']' after array pattern");
        if !okb { return -1; }
        pat = ps_mk_pat(cx, tok.file, tok.start, rb.end, PK_ARRAY);
        cx.pats[pat].kid0 = khead;
        cx.pats[pat].kidn = kn;
    } else if tok.kind == TK_IDENT {
        var sym = tok.a;
        var vtok = tok;
        ps_bump(cx, ps);
        if ps_peek_kind(cx, ps) == TK_DOT && ps_peek_at(cx, ps, 1) == TK_IDENT {
            ps_bump(cx, ps); // .
            vtok = ps_bump(cx, ps);
            sym = vtok.a;
        }
        if ps_peek_kind(cx, ps) == TK_LPAREN {
            ps_bump(cx, ps);
            var khead = -1;
            var ktail = -1;
            var kn = 0;
            if ps_peek_kind(cx, ps) != TK_RPAREN {
                loop {
                    let p = ps_parse_pattern(cx, ps);
                    if p < 0 { return -1; }
                    kid_add(cx, khead, ktail, p);
                    kn += 1;
                    if !ps_eat(cx, ps, TK_COMMA) { break; }
                    if ps_peek_kind(cx, ps) == TK_RPAREN { break; }
                }
            }
            let okp, rp = ps_expect(cx, ps, TK_RPAREN, "')' after variant pattern arguments");
            if !okp { return -1; }
            pat = ps_mk_pat(cx, vtok.file, vtok.start, rp.end, PK_VARIANT);
            cx.pats[pat].a = sym;
            cx.pats[pat].b = vtok.start;
            cx.pats[pat].c = vtok.end;
            cx.pats[pat].kid0 = khead;
            cx.pats[pat].kidn = kn;
        } else if ps_peek_kind(cx, ps) == TK_STRUCT {
            ps_bump(cx, ps);
            let ok0, _t0 = ps_expect(cx, ps, TK_LBRACE, "'{' after 'struct' in pattern");
            if !ok0 { return -1; }
            var fhead = -1;
            var ftail = -1;
            var fn2 = 0;
            var rest = false;
            while ps_peek_kind(cx, ps) != TK_RBRACE && ps_peek_kind(cx, ps) != TK_EOF {
                if ps_peek_kind(cx, ps) == TK_DOTDOT {
                    ps_bump(cx, ps);
                    rest = true;
                    break;
                }
                let ok1, fname, fns, fne = ps_expect_ident(cx, ps, "field name in pattern");
                if !ok1 { break; }
                var fpat = -1;
                if ps_eat(cx, ps, TK_COLON) {
                    fpat = ps_parse_pattern(cx, ps);
                    if fpat < 0 { break; }
                } else {
                    fpat = ps_mk_pat(cx, vtok.file, fns, fne, PK_BINDER);
                    cx.pats[fpat].a = fname;
                }
                let fidx = cx.patflds.len;
                cx.patflds.push(PatFld { next: -1, name: fname, nstart: fns, nend: fne, pat: fpat });
                if fhead < 0 { fhead = fidx; }
                if ftail >= 0 { cx.patflds[ftail].next = fidx; }
                ftail = fidx;
                fn2 += 1;
                ps_eat(cx, ps, TK_COMMA);
            }
            let okb, rb = ps_expect(cx, ps, TK_RBRACE, "'}' after struct pattern");
            if !okb { return -1; }
            pat = ps_mk_pat(cx, vtok.file, vtok.start, rb.end, PK_STRUCTVARIANT);
            cx.pats[pat].a = sym;
            cx.pats[pat].b = vtok.start;
            cx.pats[pat].c = vtok.end;
            cx.pats[pat].d = if rest { 1 } else { 0 };
            cx.pats[pat].kid0 = fhead;
            cx.pats[pat].kidn = fn2;
        } else if sym_is_upper(cx, sym) {
            pat = ps_mk_pat(cx, vtok.file, vtok.start, vtok.end, PK_VARIANT);
            cx.pats[pat].a = sym;
            cx.pats[pat].b = vtok.start;
            cx.pats[pat].c = vtok.end;
            cx.pats[pat].kidn = 0;
        } else {
            pat = ps_mk_pat(cx, vtok.file, vtok.start, vtok.end, PK_BINDER);
            cx.pats[pat].a = sym;
        }
    } else {
        ps_err_expected(cx, ps, "a pattern");
        return -1;
    }
    let pk = ps_peek_kind(cx, ps);
    if (pk == TK_DOTDOT || pk == TK_DOTDOTEQ) && is_literal_pat(cx, pat) {
        let inclusive = pk == TK_DOTDOTEQ;
        ps_bump(cx, ps);
        let hi = ps_parse_pattern_atom(cx, ps);
        if hi < 0 { return -1; }
        let idx = ps_mk_pat(cx, cx.pats[pat].file, cx.pats[pat].start, cx.pats[hi].end, PK_RANGE);
        cx.pats[idx].a = pat;
        cx.pats[idx].b = hi;
        cx.pats[idx].c = if inclusive { 1 } else { 0 };
        return idx;
    }
    return pat;
}

// Lex + parse one already-loaded source file (FileId = file).
// Returns the next free ExprId (multi-file id offsets, loader).
fn lex_and_parse_file(cx: Cx&, file: i64, id_seed: i64) -> i64 {
    let text = cx.srcs[file];
    let first = lex_tokenize(cx, text, file, 0, true);
    var ps = Ps { pos: first, limit: cx.toks.len, file: file, next_id: id_seed, depth: 0 };
    let id_end = parse_program(cx, ps);
    return id_end;
}
