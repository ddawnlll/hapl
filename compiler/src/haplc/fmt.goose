// Canonical formatter (spec §7.2), ported from fmt.rs at 31fdee4.
// AST -> deterministic source text appended into one builder (the
// Rust String-returning recursion becomes direct appends; output is
// byte-identical). Comments are re-inserted at item/statement
// boundaries by byte offset; comments strictly inside expressions
// relocate to the next boundary (documented v1 limitation).
// Formatting is idempotent: fmt(fmt(x)) == fmt(x) (tested).

import std;
import cx;
import lexer;

root struct Fmt {
    out:  u8[>..] = [],
    cidx: i64     = 0,
}

fn fmt_indent(out: u8[>..]&, n: i64) {
    var i = 0;
    while i < n {
        out.append("    ");
        i += 1;
    }
}

fn fmt_name(cx: Cx&, sym: i64) -> u8[:] {
    let s = sym_text(cx, sym);
    if s.len == 0 && sym >= 0 { return "<name>"; }
    if sym < 0 { return "<name>"; }
    return s;
}

fn fmt_comments_before(cx: Cx&, fs: Fmt&, before: i64, indent: i64) {
    while fs.cidx < cx.comments.len && cx.comments[fs.cidx].start < before {
        fmt_indent(fs.out, indent);
        let c = cx.comments[fs.cidx];
        fs.out.append(arena_slice(c.off, c.len));
        fs.out.push('\n');
        fs.cidx += 1;
    }
}

// cgen::c_string clone (Rust cgen.rs:963): byte-wise, octal escapes.
fn fmt_c_string(out: u8[>..]&, s: u8[:]) {
    out.push('"');
    for c in s {
        if c == '"' { out.append("\\\""); }
        else if c == '\\' { out.append("\\\\"); }
        else if c == '\n' { out.append("\\n"); }
        else if c == '\r' { out.append("\\r"); }
        else if c == '\t' { out.append("\\t"); }
        else if c >= 0x20 && c <= 0x7E { out.push(c); }
        else {
            out.push('\\');
            out.push('0' + ((c >> 6) & 7));
            out.push('0' + ((c >> 3) & 7));
            out.push('0' + (c & 7));
        }
    }
    out.push('"');
}

fn fmt_escape_interp_text(out: u8[>..]&, t: u8[:]) {
    for c in t {
        if c == '"' { out.append("\\\""); }
        else if c == '\\' { out.append("\\\\"); }
        else if c == '\n' { out.append("\\n"); }
        else if c == '\r' { out.append("\\r"); }
        else if c == '\t' { out.append("\\t"); }
        else if c == '{' { out.append("{{"); }
        else if c == '}' { out.append("}}"); }
        else if c >= 0x20 && c <= 0x7E { out.push(c); }
        else {
            out.push('\\');
            out.push('0' + ((c >> 6) & 7));
            out.push('0' + ((c >> 3) & 7));
            out.push('0' + (c & 7));
        }
    }
}

fn contract_kind_name(kind: i64) -> u8[:] {
    if kind == CK_REQUIRES { return "requires"; }
    if kind == CK_ENSURES { return "ensures"; }
    if kind == CK_INVARIANT { return "invariant"; }
    if kind == CK_ALLOCATION_FREE { return "allocation_free"; }
    if kind == CK_ALLOC_BUDGET { return "alloc_budget"; }
    if kind == CK_STACK_BUDGET { return "stack_budget"; }
    return "handle_budget";
}

fn assign_op_str(op: i64) -> u8[:] {
    if op == AO_EQ { return "="; }
    if op == AO_ADDEQ { return "+="; }
    if op == AO_SUBEQ { return "-="; }
    if op == AO_MULEQ { return "*="; }
    if op == AO_DIVEQ { return "/="; }
    return "%=";
}

fn fmt_params(cx: Cx&, fs: Fmt&, p0: i64, pn: i64, ind: i64) {
    var i = p0;
    var first = true;
    while i < p0 + pn {
        let p = cx.params[i];
        if !first { fs.out.append(", "); }
        first = false;
        if p.inout { fs.out.append("inout "); }
        fs.out.append(fmt_name(cx, p.name));
        if p.ty >= 0 {
            fs.out.append(": ");
            fmt_ty(cx, p.ty, fs.out);
        }
        i += 1;
    }
}

fn fmt_contract(cx: Cx&, fs: Fmt&, c: i64, ind: i64) {
    let con = cx.contracts[c];
    format(fs.out, contract_kind_name(con.kind), " ");
    fmt_expr(cx, fs, con.expr, 0, ind);
    if con.msg_has {
        fs.out.append(" else ");
        fmt_c_string(fs.out, arena_slice(con.msg_off, con.msg_len));
    }
}

fn fmt_fn_sig(cx: Cx&, fs: Fmt&, sig: i64, ind: i64) {
    let s = cx.sigs[sig];
    fs.out.append("lambda(");
    fmt_params(cx, fs, s.param0, s.paramn, ind);
    fs.out.append(") -> ");
    fmt_ty(cx, s.ret, fs.out);
}

fn fmt_decl(cx: Cx&, fs: Fmt&, decl: i64, ind: i64) {
    let d = cx.decls[decl];
    fmt_indent(fs.out, ind);
    if d.thread_local { fs.out.append("thread_local "); }
    if d.is_pub { fs.out.append("pub "); }
    format(fs.out, "abstraction ", fmt_name(cx, d.name));
    if d.tpn > 0 {
        fs.out.push('[');
        var i = d.tp0;
        var first = true;
        while i < d.tp0 + d.tpn {
            let tp = cx.tparams[i];
            if !first { fs.out.append(", "); }
            first = false;
            fs.out.append(fmt_name(cx, tp.name));
            if tp.bound >= 0 {
                fs.out.append(": ");
                fmt_ty(cx, tp.bound, fs.out);
            }
            i += 1;
        }
        fs.out.push(']');
    }
    fs.out.append(" of ");
    if d.rhs == RHS_OPAQUE {
        fmt_ty(cx, d.a, fs.out);
        fs.out.append(" opaque");
        if d.c > 0 {
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fs.out.append("operators {");
            var j = d.b;
            while j < d.b + d.c {
                let op = cx.ops[j];
                fs.out.push('\n');
                fmt_indent(fs.out, ind + 2);
                format(fs.out, arena_slice(op.op_off, op.op_len), " : ");
                fmt_ty(cx, op.ty, fs.out);
                if op.impl_expr >= 0 {
                    fs.out.append(" = ");
                    fmt_expr(cx, fs, op.impl_expr, 0, ind + 2);
                }
                fs.out.push(',');
                j += 1;
            }
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fs.out.push('}');
        }
        var cc = d.d;
        while cc < d.d + d.e {
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fmt_contract(cx, fs, cc, ind + 1);
            cc += 1;
        }
    } else if d.rhs == RHS_STRUCT {
        if d.c == 1 { fs.out.append("struct repr(C) {"); }
        else { fs.out.append("struct {"); }
        var j = d.a;
        while j < d.a + d.b {
            let f = cx.fdecls[j];
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fs.out.append(fmt_name(cx, f.name));
            fs.out.append(": ");
            fmt_ty(cx, f.ty, fs.out);
            fs.out.push(',');
            j += 1;
        }
        fs.out.push('\n');
        fmt_indent(fs.out, ind);
        fs.out.push('}');
        var cc = d.d;
        while cc < d.d + d.e {
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fmt_contract(cx, fs, cc, ind + 1);
            cc += 1;
        }
    } else if d.rhs == RHS_ENUM {
        fs.out.append("enum {");
        var j = d.a;
        while j < d.a + d.b {
            let v = cx.variants[j];
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fs.out.append(fmt_name(cx, v.name));
            if v.payload == 1 {
                fs.out.push('(');
                var cur = v.a;
                var first = true;
                while cur >= 0 {
                    if !first { fs.out.append(", "); }
                    first = false;
                    fmt_ty(cx, cx.kids[cur].v, fs.out);
                    cur = cx.kids[cur].next;
                }
                fs.out.push(')');
            } else if v.payload == 2 {
                fs.out.append(" struct { ");
                var fj = v.a;
                var first = true;
                while fj < v.a + v.b {
                    let f = cx.fdecls[fj];
                    if !first { fs.out.append(", "); }
                    first = false;
                    fs.out.append(fmt_name(cx, f.name));
                    fs.out.append(": ");
                    fmt_ty(cx, f.ty, fs.out);
                    fj += 1;
                }
                fs.out.append(" }");
            }
            fs.out.push(',');
            j += 1;
        }
        fs.out.push('\n');
        fmt_indent(fs.out, ind);
        fs.out.push('}');
        var cc = d.d;
        while cc < d.d + d.e {
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fmt_contract(cx, fs, cc, ind + 1);
            cc += 1;
        }
    } else if d.rhs == RHS_INTERFACE {
        fs.out.append("interface {");
        var j = d.a;
        while j < d.a + d.b {
            let m = cx.mdecls[j];
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fs.out.append(fmt_name(cx, m.name));
            fs.out.append(": ");
            fmt_ty(cx, m.ty, fs.out);
            fs.out.push(',');
            j += 1;
        }
        fs.out.push('\n');
        fmt_indent(fs.out, ind);
        fs.out.push('}');
    } else if d.rhs == RHS_FUNCTION {
        fmt_fn_sig(cx, fs, d.a, ind);
        var cc = d.b;
        while cc < d.b + d.c {
            fs.out.push('\n');
            fmt_indent(fs.out, ind + 1);
            fmt_contract(cx, fs, cc, ind + 1);
            cc += 1;
        }
        fs.out.push(' ');
        fmt_block_flush(cx, fs, d.d, ind);
    } else if d.rhs == RHS_EXTERN {
        fs.out.append("extern ");
        fmt_c_string(fs.out, arena_slice(d.a, d.b));
        fs.out.push(' ');
        fmt_fn_sig(cx, fs, d.c, ind);
    } else if d.rhs == RHS_VALUE {
        fmt_ty(cx, d.a, fs.out);
        fs.out.append(" = ");
        fmt_expr(cx, fs, d.b, 0, ind);
    }
}

fn fmt_item(cx: Cx&, fs: Fmt&, item: i64, ind: i64) {
    let it = cx.items[item];
    if it.kind == 0 {
        let imp = cx.imports[it.a];
        fmt_indent(fs.out, ind);
        fs.out.append("from ");
        fmt_c_string(fs.out, arena_slice(imp.path_off, imp.path_len));
        fs.out.append(" use ");
        var j = imp.name0;
        var first = true;
        while j < imp.name0 + imp.namen {
            let nm = cx.impnames[j];
            if !first { fs.out.append(", "); }
            first = false;
            if nm.bound == nm.orig {
                fs.out.append(fmt_name(cx, nm.orig));
            } else {
                format(fs.out, fmt_name(cx, nm.orig), " as ", fmt_name(cx, nm.bound));
            }
            j += 1;
        }
    } else if it.kind == 2 {
        fmt_indent(fs.out, ind);
        fs.out.append("static_assert ");
        fmt_expr(cx, fs, it.a, 0, ind);
        fs.out.append(", ");
        fmt_c_string(fs.out, arena_slice(it.b, it.c));
    } else {
        fmt_decl(cx, fs, it.a, ind);
    }
}

// Block with comment flushing (function bodies), mirroring fmt.rs block().
fn fmt_block_flush(cx: Cx&, fs: Fmt&, blk: i64, ind: i64) {
    let b = cx.blocks[blk];
    fs.out.push('{');
    if b.stmtn == 0 && b.final_expr < 0 {
        fs.out.push('}');
        return;
    }
    fs.out.push('\n');
    var cur = b.stmt0;
    while cur >= 0 {
        fmt_comments_before(cx, fs, cx.stmts[cur].start, ind + 1);
        fmt_stmt(cx, fs, cur, ind + 1);
        fs.out.push('\n');
        cur = cx.stmts[cur].next;
    }
    if b.final_expr >= 0 {
        fmt_comments_before(cx, fs, cx.exprs[b.final_expr].start, ind + 1);
        fmt_indent(fs.out, ind + 1);
        fmt_expr(cx, fs, b.final_expr, 0, ind + 1);
        fs.out.push('\n');
    }
    fmt_indent(fs.out, ind);
    fs.out.push('}');
}

// Block without comment flushing (blocks inside expressions).
recursive fn fmt_block_pure(cx: Cx&, fs: Fmt&, blk: i64, ind: i64) {
    let b = cx.blocks[blk];
    if b.stmtn == 0 && b.final_expr < 0 {
        fs.out.append("{}");
        return;
    }
    fs.out.append("{\n");
    var cur = b.stmt0;
    while cur >= 0 {
        fmt_stmt(cx, fs, cur, ind + 1);
        fs.out.push('\n');
        cur = cx.stmts[cur].next;
    }
    if b.final_expr >= 0 {
        fmt_indent(fs.out, ind + 1);
        fmt_expr(cx, fs, b.final_expr, 0, ind + 1);
        fs.out.push('\n');
    }
    fmt_indent(fs.out, ind);
    fs.out.push('}');
}

recursive fn fmt_stmt(cx: Cx&, fs: Fmt&, stmt: i64, ind: i64) {
    let s = cx.stmts[stmt];
    fmt_indent(fs.out, ind);
    if s.kind == ST_BIND {
        fs.out.append("bind ");
        if s.a == 1 { fs.out.append("mut "); }
        fmt_pattern(cx, s.b, fs.out);
        if s.c >= 0 {
            fs.out.append(": ");
            fmt_ty(cx, s.c, fs.out);
        }
        fs.out.append(" = ");
        fmt_expr(cx, fs, s.d, 0, ind);
    } else if s.kind == ST_ASSIGN {
        fmt_expr(cx, fs, s.a, 0, ind);
        format(fs.out, " ", assign_op_str(s.b), " ");
        fmt_expr(cx, fs, s.c, 0, ind);
    } else if s.kind == ST_RETURN {
        fs.out.append("return");
        if s.a >= 0 {
            fs.out.push(' ');
            fmt_expr(cx, fs, s.a, 0, ind);
        }
    } else if s.kind == ST_BREAK {
        fs.out.append("break");
    } else if s.kind == ST_CONTINUE {
        fs.out.append("continue");
    } else {
        fmt_expr(cx, fs, s.a, 0, ind);
    }
}

recursive fn fmt_ty(cx: Cx&, ty: i64, out: u8[>..]&) {
    let t = cx.tys[ty];
    if t.kind == TY_NAMED {
        out.append(fmt_name(cx, t.a));
        if t.kidn > 0 {
            out.push('[');
            var cur = t.kid0;
            var first = true;
            while cur >= 0 {
                if !first { out.append(", "); }
                first = false;
                fmt_ty(cx, cx.kids[cur].v, out);
                cur = cx.kids[cur].next;
            }
            out.push(']');
        }
    } else if t.kind == TY_FN {
        out.append("lambda(");
        var cur = t.kid0;
        var first = true;
        while cur >= 0 {
            let fp = cx.fnpts[cur];
            if !first { out.append(", "); }
            first = false;
            if fp.name >= 0 {
                out.append(fmt_name(cx, fp.name));
                out.append(": ");
            }
            fmt_ty(cx, fp.ty, out);
            cur = fp.next;
        }
        out.append(") -> ");
        fmt_ty(cx, t.a, out);
    } else if t.kind == TY_TUPLE {
        out.push('(');
        var cur = t.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            fmt_ty(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.push(')');
    } else if t.kind == TY_SLICE {
        out.push('[');
        fmt_ty(cx, t.a, out);
        out.push(']');
    } else if t.kind == TY_ARRAY {
        out.append("[");
        fmt_ty(cx, t.a, out);
        out.append("; ");
        fmt_len_expr(cx, t.b, out);
        out.push(']');
    } else if t.kind == TY_POINTER {
        if t.a == 1 { out.append("*mut "); }
        else { out.append("*const "); }
        fmt_ty(cx, t.b, out);
    } else if t.kind == TY_INOUT {
        out.append("inout ");
        fmt_ty(cx, t.a, out);
    }
}

fn fmt_len_expr(cx: Cx&, e: i64, out: u8[>..]&) {
    let x = cx.exprs[e];
    if x.kind == EK_INTLIT {
        out.append(arena_slice(x.a, x.b));
    } else if x.kind == EK_IDENT {
        out.append(fmt_name(cx, x.a));
    } else {
        out.append("<expr>");
    }
}

recursive fn fmt_pattern(cx: Cx&, pat: i64, out: u8[>..]&) {
    let p = cx.pats[pat];
    if p.kind == PK_WILDCARD {
        out.append("_");
    } else if p.kind == PK_BINDER {
        out.append(fmt_name(cx, p.a));
    } else if p.kind == PK_INTLIT || p.kind == PK_FLOATLIT {
        out.append(arena_slice(p.a, p.b));
    } else if p.kind == PK_STRLIT {
        fmt_c_string(out, arena_slice(p.a, p.b));
    } else if p.kind == PK_CHARLIT {
        out.push('\'');
        out.append(arena_slice(p.a, p.b));
        out.push('\'');
    } else if p.kind == PK_BOOLLIT {
        if p.a == 1 { out.append("true"); }
        else { out.append("false"); }
    } else if p.kind == PK_VARIANT {
        out.append(fmt_name(cx, p.a));
        if p.kidn > 0 {
            out.push('(');
            var cur = p.kid0;
            var first = true;
            while cur >= 0 {
                if !first { out.append(", "); }
                first = false;
                fmt_pattern(cx, cx.kids[cur].v, out);
                cur = cx.kids[cur].next;
            }
            out.push(')');
        }
    } else if p.kind == PK_STRUCTVARIANT {
        out.append(fmt_name(cx, p.a));
        out.append(" struct { ");
        var cur = p.kid0;
        var first = true;
        while cur >= 0 {
            let f = cx.patflds[cur];
            if !first { out.append(", "); }
            first = false;
            out.append(fmt_name(cx, f.name));
            out.append(": ");
            fmt_pattern(cx, f.pat, out);
            cur = f.next;
        }
        if p.d == 1 {
            if !first { out.append(", "); }
            out.append("..");
        }
        out.append(" }");
    } else if p.kind == PK_TUPLE {
        out.push('(');
        var cur = p.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            fmt_pattern(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.push(')');
    } else if p.kind == PK_ARRAY {
        out.push('[');
        var cur = p.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            fmt_pattern(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.push(']');
    } else if p.kind == PK_OR {
        var cur = p.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(" | "); }
            first = false;
            fmt_pattern(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_RANGE {
        fmt_pattern(cx, p.a, out);
        if p.c == 1 { out.append("..="); }
        else { out.append(".."); }
        fmt_pattern(cx, p.b, out);
    }
}

fn expr_prec(cx: Cx&, e: i64) -> i64 {
    let x = cx.exprs[e];
    if x.kind == EK_ASSIGN { return 1; }
    if x.kind == EK_BINOP {
        if x.a == BO_PIPE { return 2; }
        if x.a == BO_OR { return 3; }
        if x.a == BO_AND { return 4; }
        if x.a == BO_EQ || x.a == BO_NOTEQ { return 5; }
        if x.a == BO_LT || x.a == BO_LTEQ || x.a == BO_GT || x.a == BO_GTEQ { return 6; }
        if x.a == BO_ADD || x.a == BO_SUB { return 7; }
        return 8;
    }
    if x.kind == EK_UNOP { return 9; }
    if x.kind == EK_COMPTIME { return 9; }
    if x.kind == EK_CALL || x.kind == EK_INDEX || x.kind == EK_SLICERANGE ||
       x.kind == EK_MEMBER || x.kind == EK_TRY || x.kind == EK_WITH { return 10; }
    return 11;
}

fn binop_str(op: i64) -> u8[:] {
    if op == BO_PIPE { return "|>"; }
    if op == BO_OR { return "||"; }
    if op == BO_AND { return "&&"; }
    if op == BO_EQ { return "=="; }
    if op == BO_NOTEQ { return "!="; }
    if op == BO_LT { return "<"; }
    if op == BO_LTEQ { return "<="; }
    if op == BO_GT { return ">"; }
    if op == BO_GTEQ { return ">="; }
    if op == BO_ADD { return "+"; }
    if op == BO_SUB { return "-"; }
    if op == BO_MUL { return "*"; }
    if op == BO_DIV { return "/"; }
    return "%";
}

recursive fn fmt_expr(cx: Cx&, fs: Fmt&, e: i64, ctx_prec: i64, ind: i64) {
    let prec = expr_prec(cx, e);
    let wrap = prec < ctx_prec;
    if wrap { fs.out.push('('); }
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_INTLIT || k == EK_FLOATLIT {
        fs.out.append(arena_slice(x.a, x.b));
    } else if k == EK_STRLIT {
        fmt_c_string(fs.out, arena_slice(x.a, x.b));
    } else if k == EK_CHARLIT {
        fs.out.push('\'');
        fs.out.append(arena_slice(x.a, x.b));
        fs.out.push('\'');
    } else if k == EK_BOOLLIT {
        if x.a == 1 { fs.out.append("true"); }
        else { fs.out.append("false"); }
    } else if k == EK_IDENT {
        fs.out.append(fmt_name(cx, x.a));
    } else if k == EK_INTERP {
        fs.out.push('"');
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr {
                fs.out.push('{');
                fmt_expr(cx, fs, part.expr, 0, ind);
                fs.out.push('}');
            } else {
                fmt_escape_interp_text(fs.out, arena_slice(part.off, part.len));
            }
            cur = part.next;
        }
        fs.out.push('"');
    } else if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        if k == EK_VECLIT { fs.out.append("vec!"); }
        fs.out.push(if k == EK_ARRAY { '[' } else { '(' });
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            if !first { fs.out.append(", "); }
            first = false;
            fmt_expr(cx, fs, cx.kids[cur].v, 0, ind);
            cur = cx.kids[cur].next;
        }
        fs.out.push(if k == EK_ARRAY { ']' } else { ')' });
    } else if k == EK_LAMBDA {
        fs.out.append("lambda(");
        fmt_params(cx, fs, x.a, x.b, ind);
        fs.out.push(')');
        if x.c >= 0 {
            fs.out.append(" -> ");
            fmt_ty(cx, x.c, fs.out);
        }
        if x.e >= 0 {
            fs.out.append(": ");
            fmt_expr(cx, fs, x.e, 0, ind);
        } else if x.d >= 0 {
            fs.out.push(' ');
            fmt_block_pure(cx, fs, x.d, ind);
        }
    } else if k == EK_IF {
        fs.out.append("if ");
        fmt_expr(cx, fs, x.a, 0, ind);
        fs.out.push(' ');
        fmt_block_pure(cx, fs, x.b, ind);
        if x.c >= 0 {
            fs.out.append(" else ");
            fmt_expr(cx, fs, x.c, 0, ind);
        }
    } else if k == EK_MATCH {
        fs.out.append("match ");
        fmt_expr(cx, fs, x.a, 0, ind);
        fs.out.append(" {\n");
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            fmt_indent(fs.out, ind + 1);
            fmt_pattern(cx, arm.pattern, fs.out);
            if arm.guard_expr >= 0 {
                fs.out.append(" if ");
                fmt_expr(cx, fs, arm.guard_expr, 0, ind + 1);
            }
            fs.out.append(" => ");
            fmt_expr(cx, fs, arm.expr, 0, ind + 1);
            fs.out.append(",\n");
            cur = arm.next;
        }
        fmt_indent(fs.out, ind);
        fs.out.push('}');
    } else if k == EK_WHILE {
        fs.out.append("while ");
        fmt_expr(cx, fs, x.a, 0, ind);
        fs.out.push(' ');
        fmt_block_pure(cx, fs, x.b, ind);
    } else if k == EK_FOR {
        fs.out.append("for ");
        fmt_pattern(cx, x.a, fs.out);
        fs.out.append(" in ");
        fmt_expr(cx, fs, x.b, 0, ind);
        fs.out.push(' ');
        fmt_block_pure(cx, fs, x.c, ind);
    } else if k == EK_REGION {
        fs.out.append("region ");
        fmt_block_pure(cx, fs, x.a, ind);
    } else if k == EK_UNSAFE {
        fs.out.append("unsafe ");
        fmt_block_pure(cx, fs, x.a, ind);
    } else if k == EK_BLOCK {
        fmt_block_pure(cx, fs, x.a, ind);
    } else if k == EK_COMPTIME {
        fs.out.append("comptime ");
        fmt_expr(cx, fs, x.a, 9, ind);
    } else if k == EK_CALL {
        fmt_expr(cx, fs, x.a, 10, ind);
        fs.out.push('(');
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            let arg = cx.callargs[cur];
            if !first { fs.out.append(", "); }
            first = false;
            if arg.inout { fs.out.append("inout "); }
            fmt_expr(cx, fs, arg.expr, 0, ind);
            cur = arg.next;
        }
        fs.out.push(')');
    } else if k == EK_INDEX {
        fmt_expr(cx, fs, x.a, 10, ind);
        fs.out.push('[');
        fmt_expr(cx, fs, x.b, 0, ind);
        fs.out.push(']');
    } else if k == EK_SLICERANGE {
        fmt_expr(cx, fs, x.a, 10, ind);
        fs.out.append("[");
        fmt_expr(cx, fs, x.b, 0, ind);
        fs.out.append("..");
        fmt_expr(cx, fs, x.c, 0, ind);
        fs.out.push(']');
    } else if k == EK_MEMBER {
        fmt_expr(cx, fs, x.a, 10, ind);
        fs.out.push('.');
        fs.out.append(fmt_name(cx, x.b));
    } else if k == EK_TRY {
        fmt_expr(cx, fs, x.a, 10, ind);
        fs.out.push('?');
    } else if k == EK_WITH {
        fmt_expr(cx, fs, x.a, 10, ind);
        fs.out.append(" with { ");
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            let f = cx.finits[cur];
            if !first { fs.out.append(", "); }
            first = false;
            fs.out.append(fmt_name(cx, f.name));
            fs.out.append(": ");
            fmt_expr(cx, fs, f.value, 0, ind);
            cur = f.next;
        }
        fs.out.append(" }");
    } else if k == EK_CONSTRUCT {
        fs.out.append(fmt_name(cx, x.a));
        fs.out.append(" which { ");
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            let f = cx.finits[cur];
            if !first { fs.out.append(", "); }
            first = false;
            fs.out.append(fmt_name(cx, f.name));
            fs.out.append(": ");
            fmt_expr(cx, fs, f.value, 0, ind);
            cur = f.next;
        }
        fs.out.append(" }");
    } else if k == EK_UNOP {
        if x.a == UO_NEG { fs.out.push('-'); }
        else { fs.out.push('!'); }
        fmt_expr(cx, fs, x.b, 9, ind);
    } else if k == EK_BINOP {
        fmt_expr(cx, fs, x.b, prec, ind);
        format(fs.out, " ", binop_str(x.a), " ");
        fmt_expr(cx, fs, x.c, prec + 1, ind);
    } else if k == EK_ASSIGN {
        fmt_expr(cx, fs, x.a, 10, ind);
        format(fs.out, " ", assign_op_str(x.b), " ");
        fmt_expr(cx, fs, x.c, 1, ind);
    }
    if wrap { fs.out.push(')'); }
}

// Format items [lo,hi) of cx.items; comments sorted by byte start.
// Mirrors format_program (Rust) over the whole program when lo==0.
fn format_program(cx: Cx&, lo: i64, hi: i64) -> u8[>..] {
    sort(cx.comments) { a, b => a.start < b.start };
    var fs = Fmt {};
    var i = lo;
    while i < hi {
        fmt_comments_before(cx, fs, cx.items[i].start, 0);
        if i > lo { fs.out.push('\n'); }
        fmt_item(cx, fs, i, 0);
        fs.out.push('\n');
        i += 1;
    }
    fmt_comments_before(cx, fs, 4611686018427387904, 0);
    var end = fs.out.len;
    while end > 0 {
        let c = fs.out[end - 1];
        if c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == 0x0B || c == 0x0C {
            end -= 1;
        } else { break; }
    }
    var result: u8[>..] = [];
    result.append(fs.out[..end]);
    result.push('\n');
    return result;
}
