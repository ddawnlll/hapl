// Lint passes (spec §7.1), ported from lint.rs at 31fdee4: unused
// bindings/imports, shadowing, naming conventions, and
// region-loop growth warnings. All lints are warnings
// (HAPL_LINT_*). Diagnostics append to cx.diags as warnings;
// lint_program returns the appended range.

import std;
import cx;
import diag;
import ty;
import lexer;

root struct LN {
    b_syms:      i64[>..]  = [],
    b_used:      bool[>..] = [],
    b_files:     i64[>..]  = [],
    b_starts:    i64[>..]  = [],
    b_ends:      i64[>..]  = [],
    marks:       i64[>..]  = [],
    in_loop:     bool      = false,
    in_region:   bool      = false,
    loop_warned: bool      = false,
    c_syms:      i64[>..]  = [],
    c_files:     i64[>..]  = [],
    c_starts:    i64[>..]  = [],
    c_ends:      i64[>..]  = [],
}

fn ln_warn(cx: Cx&, code: u8[:], msg: u8[:], file: i64, start: i64, end: i64) {
    let idx = diag_new(cx, SEV_WARNING, code, msg);
    diag_span(cx, idx, file, start, end);
}

fn rune_is_lower_approx(r: i64) -> bool {
    if r >= 'a' && r <= 'z' { return true; }
    if r >= 0xE0 && r <= 0xFF && r != 0xF7 { return true; }
    if r >= 0x3B1 && r <= 0x3C1 { return true; }
    if r >= 0x3C3 && r <= 0x3CB { return true; }
    if r >= 0x430 && r <= 0x44F { return true; }
    if r >= 0x450 && r <= 0x45F { return true; }
    return false;
}

fn ln_scope_push(ln: LN&) {
    ln.marks.push(ln.b_syms.len);
}

fn ln_mark_used(ln: LN&, sym: i64) {
    var i = ln.b_syms.len - 1;
    while i >= 0 {
        if ln.b_syms[i] == sym {
            ln.b_used[i] = true;
            return;
        }
        i -= 1;
    }
}

fn ln_bind(cx: Cx&, ln: LN&, sym: i64, file: i64, start: i64, end: i64) {
    var shadowed = false;
    var i = 0;
    while i < ln.b_syms.len {
        if ln.b_syms[i] == sym { shadowed = true; }
        i += 1;
    }
    if shadowed {
        var msg: u8[>..] = [];
        format(msg, "binding '", sym_text(cx, sym), "' shadows an outer binding of the same name");
        ln_warn(cx, "HAPL_LINT_SHADOWING", msg, file, start, end);
    }
    ln.b_syms.push(sym);
    ln.b_used.push(false);
    ln.b_files.push(file);
    ln.b_starts.push(start);
    ln.b_ends.push(end);
}

fn ln_pop_scope(cx: Cx&, ln: LN&) {
    let mark = ln.marks.pop();
    // collect indices [mark..len) sorted by span start (then creation)
    var idxs: i64[>..] = [];
    var i = mark;
    while i < ln.b_syms.len {
        idxs.push(i);
        i += 1;
    }
    sort(idxs) { a, b => ln_binder_less(ln, a, b) };
    var oi = 0;
    while oi < idxs.len {
        let bi = idxs[oi];
        if !ln.b_used[bi] {
            let nm = sym_text(cx, ln.b_syms[bi]);
            if nm != "_" {
                var msg: u8[>..] = [];
                format(msg, "unused binding '", nm, "'");
                ln_warn(cx, "HAPL_LINT_UNUSED_BINDING", msg, ln.b_files[bi], ln.b_starts[bi], ln.b_ends[bi]);
            }
        }
        oi += 1;
    }
    while ln.b_syms.len > mark {
        ln.b_syms.pop();
        ln.b_used.pop();
        ln.b_files.pop();
        ln.b_starts.pop();
        ln.b_ends.pop();
    }
}

fn ln_binder_less(ln: LN&, a: i64, b: i64) -> bool {
    if ln.b_starts[a] != ln.b_starts[b] { return ln.b_starts[a] < ln.b_starts[b]; }
    return a < b;
}

recursive fn ln_collect_binders(cx: Cx&, ln: LN&, pat: i64) {
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        ln.c_syms.push(p.a);
        ln.c_files.push(p.file);
        ln.c_starts.push(p.start);
        ln.c_ends.push(p.end);
    } else if p.kind == PK_VARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            ln_collect_binders(cx, ln, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            ln_collect_binders(cx, ln, cx.patflds[cur].pat);
            cur = cx.patflds[cur].next;
        }
    } else if p.kind == PK_TUPLE || p.kind == PK_ARRAY || p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            ln_collect_binders(cx, ln, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_RANGE {
        ln_collect_binders(cx, ln, p.a);
        ln_collect_binders(cx, ln, p.b);
    }
}

fn ln_bind_pattern(cx: Cx&, ln: LN&, pat: i64, is_param: bool) {
    ln.c_syms.clear();
    ln.c_files.clear();
    ln.c_starts.clear();
    ln.c_ends.clear();
    ln_collect_binders(cx, ln, pat);
    var i = 0;
    while i < ln.c_syms.len {
        if is_param {
            ln_mark_used(ln, ln.c_syms[i]);
        }
        ln_bind(cx, ln, ln.c_syms[i], ln.c_files[i], ln.c_starts[i], ln.c_ends[i]);
        i += 1;
    }
    ln.c_syms.clear();
    ln.c_files.clear();
    ln.c_starts.clear();
    ln.c_ends.clear();
}

fn ln_alloc_check(cx: Cx&, ln: LN&, e: i64) {
    if !ln.in_loop || ln.in_region || ln.loop_warned { return; }
    let x = cx.exprs[e];
    var allocy = false;
    if x.kind == EK_CALL {
        let cal = cx.exprs[x.a];
        if cal.kind == EK_IDENT {
            let n = sym_text(cx, cal.a);
            if n == "vec_new" || n == "vec_push" || n == "read_file" || n == "string_from_bytes" || n == "str_from_bytes" {
                allocy = true;
            }
        } else if cal.kind == EK_MEMBER {
            let n2 = sym_text(cx, cal.b);
            if n2 == "push" || n2 == "to_bytes" || n2 == "to_cstring" {
                allocy = true;
            }
        }
    } else if x.kind == EK_BINOP && x.a == BO_ADD {
        allocy = true;
    }
    if allocy {
        ln.loop_warned = true;
        ln_warn(cx, "HAPL_LINT_REGION_LOOP_GROWTH", "allocation inside a loop without an inner `region` block may grow memory until the enclosing region exits", x.file, x.start, x.end);
    }
}

recursive fn ln_block_scoped(cx: Cx&, ln: LN&, blk: i64) {
    ln_scope_push(ln);
    ln_block(cx, ln, blk);
    ln_pop_scope(cx, ln);
}

recursive fn ln_stmt(cx: Cx&, ln: LN&, stmt: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        ln_expr(cx, ln, s.d);
        ln_bind_pattern(cx, ln, s.b, false);
    } else if s.kind == ST_ASSIGN {
        ln_expr(cx, ln, s.a);
        ln_expr(cx, ln, s.c);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { ln_expr(cx, ln, s.a); }
    } else if s.kind == ST_EXPR {
        ln_expr(cx, ln, s.a);
    }
}

recursive fn ln_block(cx: Cx&, ln: LN&, blk: i64) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        ln_stmt(cx, ln, cur);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { ln_expr(cx, ln, fe); }
}

recursive fn ln_expr(cx: Cx&, ln: LN&, e: i64) {
    ln_alloc_check(cx, ln, e);
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_IDENT {
        ln_mark_used(ln, x.a);
        return;
    }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { ln_expr(cx, ln, part.expr); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY {
        var cur = x.kid0;
        while cur >= 0 {
            ln_expr(cx, ln, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        ln_scope_push(ln);
        var i = x.a;
        while i < x.a + x.b {
            let p = cx.params[i];
            ln_bind(cx, ln, p.name, x.file, p.nstart, p.nend);
            i += 1;
        }
        if x.e >= 0 {
            ln_expr(cx, ln, x.e);
        } else if x.d >= 0 {
            ln_block(cx, ln, x.d);
        }
        ln_pop_scope(cx, ln);
        return;
    }
    if k == EK_IF {
        ln_expr(cx, ln, x.a);
        ln_block_scoped(cx, ln, x.b);
        if x.c >= 0 { ln_expr(cx, ln, x.c); }
        return;
    }
    if k == EK_MATCH {
        ln_expr(cx, ln, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            ln_scope_push(ln);
            ln_bind_pattern(cx, ln, arm.pattern, false);
            if arm.guard_expr >= 0 { ln_expr(cx, ln, arm.guard_expr); }
            ln_expr(cx, ln, arm.expr);
            ln_pop_scope(cx, ln);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        ln_expr(cx, ln, x.a);
        let prev_loop = ln.in_loop;
        let prev_warned = ln.loop_warned;
        ln.in_loop = true;
        ln_block_scoped(cx, ln, x.b);
        ln.in_loop = prev_loop;
        ln.loop_warned = prev_warned;
        return;
    }
    if k == EK_FOR {
        ln_expr(cx, ln, x.b);
        let prev_loop = ln.in_loop;
        let prev_warned = ln.loop_warned;
        ln.in_loop = true;
        ln_scope_push(ln);
        ln_bind_pattern(cx, ln, x.a, false);
        ln_block(cx, ln, x.c);
        ln_pop_scope(cx, ln);
        ln.in_loop = prev_loop;
        ln.loop_warned = prev_warned;
        return;
    }
    if k == EK_REGION {
        let prev_region = ln.in_region;
        ln.in_region = true;
        ln_block_scoped(cx, ln, x.a);
        ln.in_region = prev_region;
        return;
    }
    if k == EK_UNSAFE || k == EK_BLOCK {
        ln_block_scoped(cx, ln, x.a);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        ln_expr(cx, ln, x.a);
        return;
    }
    if k == EK_CALL {
        ln_expr(cx, ln, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            ln_expr(cx, ln, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if k == EK_INDEX {
        ln_expr(cx, ln, x.a);
        ln_expr(cx, ln, x.b);
        return;
    }
    if k == EK_SLICERANGE {
        ln_expr(cx, ln, x.a);
        ln_expr(cx, ln, x.b);
        ln_expr(cx, ln, x.c);
        return;
    }
    if k == EK_MEMBER {
        ln_expr(cx, ln, x.a);
        return;
    }
    if k == EK_WITH {
        ln_expr(cx, ln, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            ln_expr(cx, ln, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            ln_expr(cx, ln, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        ln_expr(cx, ln, x.b);
        return;
    }
    if k == EK_BINOP {
        ln_expr(cx, ln, x.b);
        ln_expr(cx, ln, x.c);
        return;
    }
    if k == EK_ASSIGN {
        ln_expr(cx, ln, x.a);
        ln_expr(cx, ln, x.c);
        return;
    }
    // VecLit and literals: Rust lint walks nothing here.
}

fn ln_decl(cx: Cx&, ln: LN&, decl: i64) {
    let d = cx.decls[decl];
    if d.rhs == RHS_FUNCTION {
        ln_scope_push(ln);
        let sig = cx.sigs[d.a];
        var i = sig.param0;
        while i < sig.param0 + sig.paramn {
            let p = cx.params[i];
            ln_bind(cx, ln, p.name, d.file, p.nstart, p.nend);
            i += 1;
        }
        var cc = d.b;
        while cc < d.b + d.c {
            ln_expr(cx, ln, cx.contracts[cc].expr);
            cc += 1;
        }
        ln_block(cx, ln, d.d);
        ln_pop_scope(cx, ln);
    } else if d.rhs == RHS_VALUE {
        ln_expr(cx, ln, d.b);
    } else if d.rhs == RHS_OPAQUE {
        var j = d.b;
        while j < d.b + d.c {
            if cx.ops[j].impl_expr >= 0 {
                ln_expr(cx, ln, cx.ops[j].impl_expr);
            }
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            ln_expr(cx, ln, cx.contracts[cc].expr);
            cc += 1;
        }
    } else if d.rhs == RHS_STRUCT || d.rhs == RHS_ENUM {
        var cc = d.d;
        while cc < d.d + d.e {
            ln_expr(cx, ln, cx.contracts[cc].expr);
            cc += 1;
        }
    }
}

// ---- used-names collector (for unused-import warnings) ----

fn used_add(used: dictionary<i64, bool>&, sym: i64) {
    used.insert(sym, true);
}

recursive fn used_walk_expr(cx: Cx&, used: dictionary<i64, bool>&, e: i64) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_IDENT {
        used_add(used, x.a);
        return;
    }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { used_walk_expr(cx, used, part.expr); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY {
        var cur = x.kid0;
        while cur >= 0 {
            used_walk_expr(cx, used, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        if x.e >= 0 {
            used_walk_expr(cx, used, x.e);
        } else if x.d >= 0 {
            used_walk_block(cx, used, x.d);
        }
        return;
    }
    if k == EK_IF {
        used_walk_expr(cx, used, x.a);
        used_walk_block(cx, used, x.b);
        if x.c >= 0 { used_walk_expr(cx, used, x.c); }
        return;
    }
    if k == EK_MATCH {
        used_walk_expr(cx, used, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            if arm.guard_expr >= 0 { used_walk_expr(cx, used, arm.guard_expr); }
            used_walk_expr(cx, used, arm.expr);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        used_walk_expr(cx, used, x.a);
        used_walk_block(cx, used, x.b);
        return;
    }
    if k == EK_FOR {
        used_walk_expr(cx, used, x.b);
        used_walk_block(cx, used, x.c);
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        used_walk_block(cx, used, x.a);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        used_walk_expr(cx, used, x.a);
        return;
    }
    if k == EK_CALL {
        used_walk_expr(cx, used, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            used_walk_expr(cx, used, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if k == EK_INDEX {
        used_walk_expr(cx, used, x.a);
        used_walk_expr(cx, used, x.b);
        return;
    }
    if k == EK_SLICERANGE {
        used_walk_expr(cx, used, x.a);
        used_walk_expr(cx, used, x.b);
        used_walk_expr(cx, used, x.c);
        return;
    }
    if k == EK_MEMBER {
        used_walk_expr(cx, used, x.a);
        return;
    }
    if k == EK_WITH {
        used_walk_expr(cx, used, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            used_walk_expr(cx, used, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        used_add(used, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            used_walk_expr(cx, used, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        used_walk_expr(cx, used, x.b);
        return;
    }
    if k == EK_BINOP {
        used_walk_expr(cx, used, x.b);
        used_walk_expr(cx, used, x.c);
        return;
    }
    if k == EK_ASSIGN {
        used_walk_expr(cx, used, x.a);
        used_walk_expr(cx, used, x.c);
        return;
    }
}

recursive fn used_walk_block(cx: Cx&, used: dictionary<i64, bool>&, blk: i64) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        let s = cx.stmts[cur];
        if s.kind == ST_BIND {
            used_walk_expr(cx, used, s.d);
        } else if s.kind == ST_ASSIGN {
            used_walk_expr(cx, used, s.a);
            used_walk_expr(cx, used, s.c);
        } else if s.kind == ST_RETURN {
            if s.a >= 0 { used_walk_expr(cx, used, s.a); }
        } else if s.kind == ST_EXPR {
            used_walk_expr(cx, used, s.a);
        }
        cur = s.next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { used_walk_expr(cx, used, fe); }
}

recursive fn used_walk_type(cx: Cx&, used: dictionary<i64, bool>&, ty: i64) {
    let t = cx.tys[ty];
    if t.kind == TY_NAMED {
        used_add(used, t.a);
        var cur = t.kid0;
        while cur >= 0 {
            used_walk_type(cx, used, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if t.kind == TY_FN {
        var cur = t.kid0;
        while cur >= 0 {
            used_walk_type(cx, used, cx.fnpts[cur].ty);
            cur = cx.fnpts[cur].next;
        }
        used_walk_type(cx, used, t.a);
        return;
    }
    if t.kind == TY_TUPLE {
        var cur = t.kid0;
        while cur >= 0 {
            used_walk_type(cx, used, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if t.kind == TY_SLICE || t.kind == TY_INOUT {
        used_walk_type(cx, used, t.a);
        return;
    }
    if t.kind == TY_ARRAY {
        used_walk_type(cx, used, t.a);
        used_walk_expr(cx, used, t.b);
        return;
    }
    if t.kind == TY_POINTER {
        used_walk_type(cx, used, t.b);
    }
}

fn lint_program(cx: Cx&) -> i64, i64 {
    var ln = LN {};
    let lo = cx.diags.len;
    // naming conventions on top-level declarations
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            let name = sym_text(cx, d.name);
            let is_type_decl = d.rhs == RHS_OPAQUE || d.rhs == RHS_STRUCT ||
                d.rhs == RHS_ENUM || d.rhs == RHS_INTERFACE;
            if is_type_decl {
                var ok = false;
                if name.len > 0 {
                    let r, _rl = utf8_at(name, 0);
                    ok = r >= 0 && rune_is_upper_approx(r) && !contains_byte(name, '_');
                }
                if !ok {
                    var msg: u8[>..] = [];
                    format(msg, "type name '", name, "' should be UpperCamelCase without underscores");
                    ln_warn(cx, "HAPL_LINT_NAMING", msg, d.file, d.nstart, d.nend);
                }
            } else {
                var ok2 = false;
                if name.len > 0 {
                    let r2, _rl2 = utf8_at(name, 0);
                    var first_ok = false;
                    if r2 >= 0 && (rune_is_lower_approx(r2) || r2 == '_') {
                        first_ok = true;
                    }
                    var has_upper = false;
                    var ci = 0;
                    while ci < name.len {
                        let rr, rrl = utf8_at(name, ci);
                        if rr < 0 { break; }
                        if rune_is_upper_approx(rr) { has_upper = true; }
                        ci += rrl;
                    }
                    ok2 = first_ok && !has_upper;
                }
                if !ok2 {
                    var msg2: u8[>..] = [];
                    format(msg2, "value name '", name, "' should be snake_case");
                    ln_warn(cx, "HAPL_LINT_NAMING", msg2, d.file, d.nstart, d.nend);
                }
            }
        }
        ii += 1;
    }
    // unused imports
    var used: dictionary<i64, bool> = dictionary<i64, bool> {};
    collect_used_names(cx, used);
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 0 {
            let imp = cx.imports[item.a];
            var j = imp.name0;
            while j < imp.name0 + imp.namen {
                let nm = cx.impnames[j];
                if !used.get(nm.bound) {
                    var msg: u8[>..] = [];
                    format(msg, "imported name '", sym_text(cx, nm.bound), "' is never used");
                    ln_warn(cx, "HAPL_LINT_UNUSED_IMPORT", msg, item.file, nm.ostart, nm.oend);
                }
                j += 1;
            }
        }
        ii += 1;
    }
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            ln_decl(cx, ln, item.a);
        } else if item.kind == 2 {
            ln_expr(cx, ln, item.a);
        }
        ii += 1;
    }
    return lo, cx.diags.len;
}

fn contains_byte(s: u8[:], b: u8) -> bool {
    var i = 0;
    while i < s.len {
        if s[i] == b { return true; }
        i += 1;
    }
    return false;
}

fn collect_used_names(cx: Cx&, used: dictionary<i64, bool>&) {
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            if d.rhs == RHS_FUNCTION {
                let sig = cx.sigs[d.a];
                var pi = sig.param0;
                while pi < sig.param0 + sig.paramn {
                    if cx.params[pi].ty >= 0 {
                        used_walk_type(cx, used, cx.params[pi].ty);
                    }
                    pi += 1;
                }
                used_walk_type(cx, used, sig.ret);
                var cc = d.b;
                while cc < d.b + d.c {
                    used_walk_expr(cx, used, cx.contracts[cc].expr);
                    cc += 1;
                }
                used_walk_block(cx, used, d.d);
            } else if d.rhs == RHS_VALUE {
                used_walk_type(cx, used, d.a);
                used_walk_expr(cx, used, d.b);
            } else if d.rhs == RHS_OPAQUE {
                used_walk_type(cx, used, d.a);
                var j = d.b;
                while j < d.b + d.c {
                    used_walk_type(cx, used, cx.ops[j].ty);
                    if cx.ops[j].impl_expr >= 0 {
                        used_walk_expr(cx, used, cx.ops[j].impl_expr);
                    }
                    j += 1;
                }
                var cc = d.d;
                while cc < d.d + d.e {
                    used_walk_expr(cx, used, cx.contracts[cc].expr);
                    cc += 1;
                }
            } else if d.rhs == RHS_STRUCT {
                var j = d.a;
                while j < d.a + d.b {
                    used_walk_type(cx, used, cx.fdecls[j].ty);
                    j += 1;
                }
                var cc = d.d;
                while cc < d.d + d.e {
                    used_walk_expr(cx, used, cx.contracts[cc].expr);
                    cc += 1;
                }
            } else if d.rhs == RHS_ENUM {
                var j = d.a;
                while j < d.a + d.b {
                    let v = cx.variants[j];
                    if v.payload == 1 {
                        var cur = v.a;
                        while cur >= 0 {
                            used_walk_type(cx, used, cx.kids[cur].v);
                            cur = cx.kids[cur].next;
                        }
                    } else if v.payload == 2 {
                        var fj = v.a;
                        while fj < v.a + v.b {
                            used_walk_type(cx, used, cx.fdecls[fj].ty);
                            fj += 1;
                        }
                    }
                    j += 1;
                }
                var cc = d.d;
                while cc < d.d + d.e {
                    used_walk_expr(cx, used, cx.contracts[cc].expr);
                    cc += 1;
                }
            } else if d.rhs == RHS_INTERFACE {
                var j = d.a;
                while j < d.a + d.b {
                    used_walk_type(cx, used, cx.mdecls[j].ty);
                    j += 1;
                }
            } else if d.rhs == RHS_EXTERN {
                let sig2 = cx.sigs[d.c];
                var pi2 = sig2.param0;
                while pi2 < sig2.param0 + sig2.paramn {
                    if cx.params[pi2].ty >= 0 {
                        used_walk_type(cx, used, cx.params[pi2].ty);
                    }
                    pi2 += 1;
                }
                used_walk_type(cx, used, sig2.ret);
            }
        } else if item.kind == 2 {
            used_walk_expr(cx, used, item.a);
        }
        ii += 1;
    }
}
