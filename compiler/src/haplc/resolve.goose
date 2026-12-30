// Name resolution (spec §3.7), ported from resolve.rs at 31fdee4:
// top-level/import scope building, duplicate detection, module
// privacy, and undefined name/type/variant diagnostics with
// did-you-mean fixes. Scope stacks are flat symbol arrays with
// marks (presence-only, matching the Rust HashSet semantics).
// Diagnostics append to cx.diags; resolve_program returns the
// appended range.

import std;
import cx;
import diag;
import dictionary;

struct TopInfo {
    file:   i64  = 0,
    start:  i64  = 0,
    end:    i64  = 0,
    is_pub: bool = false,
}

const DK_LOCAL:       i64 = 0;
const DK_TOPLEVEL:    i64 = 1;
const DK_IMPORT:      i64 = 2;
const DK_BUILTIN:     i64 = 3;
const DK_TYPEPARAM:   i64 = 4;
const DK_ENUMVARIANT: i64 = 5;

root struct Res {
    top_level:       dictionary<i64, TopInfo>,
    imports:         dictionary<i64, TopInfo>,
    imports_by_file: dictionary<i64, i64>,
    decl_by_module:  dictionary<i64, TopInfo>,
    enum_variants:   dictionary<i64, bool>,
    scope_syms:      i64[>..] = [],
    scope_marks:     i64[>..] = [],
    tp_syms:         i64[>..] = [],
    tp_marks:        i64[>..] = [],
    // scratch for pattern_binders output (cleared per use)
    bind_syms:    i64[>..] = [],
    current_file: i64      = 0,
    self_sym:     i64      = -1,
    result_sym:   i64      = -1,
    old_sym:      i64      = -1,
}

fn module_key(file: i64, sym: i64) -> i64 {
    return file * 4294967296 + sym;
}

fn res_err(cx: Cx&, code: u8[:], msg: u8[:], file: i64, start: i64, end: i64) {
    let idx = diag_error(cx, code, msg);
    diag_span(cx, idx, file, start, end);
}

fn is_primitive_name(w: u8[:]) -> bool {
    let prims = ["Bool", "Char", "String", "Void", "Nothing", "Int8", "Int16", "Int32", "Int64", "UInt8",
        "UInt16", "UInt32", "UInt64", "ISize", "UIntSize", "Float32", "Float64"];
    var i = 0;
    while i < prims.len {
        if prims[i] == w { return true; }
        i += 1;
    }
    return false;
}

fn is_prelude_name(w: u8[:]) -> bool {
    let pre = ["Ok", "Err", "Some", "None", "Optional", "Result", "ValidationError", "AllocError",
        "Ordering", "EmptyError", "Vec", "vec_new", "addr_of", "addr_of_mut", "read_ptr", "write_ptr",
        "volatile_read", "volatile_write", "asm", "ptr_cast", "atomic_load", "atomic_store",
        "atomic_add", "atomic_compare_exchange", "atomic_thread_fence", "sizeof", "alignof",
        "offsetof", "compact_from_ptr", "compact_to_ptr", "compact_to_mut_ptr", "to_i64", "to_u64",
        "to_i32", "to_u32", "to_f64", "to_f32", "to_u8", "to_i8", "to_u16", "to_i16", "to_usize",
        "to_isize", "CString"];
    var i = 0;
    while i < pre.len {
        if pre[i] == w { return true; }
        i += 1;
    }
    return false;
}

fn res_is_builtin(cx: Cx&, r: Res&, sym: i64) -> bool {
    let w = sym_text(cx, sym);
    if w.len == 0 { return false; }
    return is_primitive_name(w) || is_prelude_name(w);
}

fn res_check_module_access(cx: Cx&, r: Res&, sym: i64, file: i64, start: i64, end: i64) {
    let info = r.top_level.get(sym);
    if info {
        if info.file != r.current_file {
            let imported = r.imports_by_file.get(module_key(r.current_file, sym));
            if !imported {
                var msg: u8[>..] = [];
                if info.is_pub {
                    format(msg, "'", sym_text(cx, sym), "' is not imported in this module (add `from ... use ", sym_text(cx, sym), "`)");
                } else {
                    format(msg, "'", sym_text(cx, sym), "' is private to its defining module");
                }
                res_err(cx, "HAPL_RESOLVE_MODULE_PRIVATE", msg, file, start, end);
            }
        }
    }
}

fn stack_contains(stack: i64[:], sym: i64) -> bool {
    var i = 0;
    while i < stack.len {
        if stack[i] == sym { return true; }
        i += 1;
    }
    return false;
}

fn res_lookup_value(cx: Cx&, r: Res&, sym: i64) -> i64 {
    if stack_contains(r.scope_syms, sym) { return DK_LOCAL; }
    if stack_contains(r.tp_syms, sym) { return DK_TYPEPARAM; }
    if r.top_level.get(sym) { return DK_TOPLEVEL; }
    if r.imports.get(sym) { return DK_IMPORT; }
    if r.enum_variants.get(sym) { return DK_ENUMVARIANT; }
    if res_is_builtin(cx, r, sym) { return DK_BUILTIN; }
    return -1;
}

fn res_lookup_type(cx: Cx&, r: Res&, sym: i64) -> i64 {
    if stack_contains(r.tp_syms, sym) { return DK_TYPEPARAM; }
    if r.top_level.get(sym) { return DK_TOPLEVEL; }
    if r.imports.get(sym) { return DK_IMPORT; }
    if res_is_builtin(cx, r, sym) { return DK_BUILTIN; }
    return -1;
}

fn edit_distance(a: u8[:], b: u8[:]) -> i64 {
    // Rune-wise Levenshtein (Rust iterates chars).
    var av: i64[>..] = [];
    var bv: i64[>..] = [];
    var i = 0;
    while i < a.len {
        let r, rl = utf8_at(a, i);
        if r < 0 { break; }
        av.push(r);
        i += rl;
    }
    i = 0;
    while i < b.len {
        let r, rl = utf8_at(b, i);
        if r < 0 { break; }
        bv.push(r);
        i += rl;
    }
    var prev: i64[>..] = [];
    var cur:  i64[>..] = [];
    var j = 0;
    while j <= bv.len { prev.push(j); j += 1; }
    while cur.len <= bv.len { cur.push(0); }
    var ii = 1;
    while ii <= av.len {
        cur[0] = ii;
        var jj = 1;
        while jj <= bv.len {
            let cost = if av[ii - 1] == bv[jj - 1] { 0 } else { 1 };
            var best = prev[jj] + 1;
            let via_ins = cur[jj - 1] + 1;
            if via_ins < best { best = via_ins; }
            let via_sub = prev[jj - 1] + cost;
            if via_sub < best { best = via_sub; }
            cur[jj] = best;
            jj += 1;
        }
        // swap prev/cur contents
        var t: i64[>..] = [];
        t.append(prev);
        prev.clear();
        prev.append(cur);
        cur.clear();
        cur.append(t);
        ii += 1;
    }
    return prev[bv.len];
}

fn slice_lt(a: u8[:], b: u8[:]) -> bool {
    let n = min(a.len, b.len);
    var i = 0;
    while i < n {
        if a[i] != b[i] { return a[i] < b[i]; }
        i += 1;
    }
    return a.len < b.len;
}

fn res_suggest_name(cx: Cx&, r: Res&, word: u8[:]) -> u8[:], bool {
    var cands: const u8[:][>..] = [];
    var i = 0;
    while i < r.scope_syms.len { cands.push(sym_text(cx, r.scope_syms[i])); i += 1; }
    while i < r.tp_syms.len { cands.push(sym_text(cx, r.tp_syms[i])); i += 1; }
    // dict keys via each()
    r.top_level.each() { k, _v => cands.push(sym_text(cx, k)); };
    r.imports.each() { k, _v => cands.push(sym_text(cx, k)); };
    r.enum_variants.each() { k, _v => cands.push(sym_text(cx, k)); };
    let prims = ["Bool", "Char", "String", "Void", "Nothing", "Int8", "Int16", "Int32", "Int64", "UInt8",
        "UInt16", "UInt32", "UInt64", "ISize", "UIntSize", "Float32", "Float64"];
    i = 0;
    while i < prims.len { cands.push(prims[i]); i += 1; }
    let pre = ["Ok", "Err", "Some", "None", "Optional", "Result", "ValidationError", "AllocError",
        "Ordering", "EmptyError", "Vec", "vec_new", "addr_of", "addr_of_mut", "read_ptr", "write_ptr",
        "volatile_read", "volatile_write", "asm", "ptr_cast", "atomic_load", "atomic_store",
        "atomic_add", "atomic_compare_exchange", "atomic_thread_fence", "sizeof", "alignof",
        "offsetof", "compact_from_ptr", "compact_to_ptr", "compact_to_mut_ptr", "to_i64", "to_u64",
        "to_i32", "to_u32", "to_f64", "to_f32", "to_u8", "to_i8", "to_u16", "to_i16", "to_usize",
        "to_isize", "CString"];
    i = 0;
    while i < pre.len { cands.push(pre[i]); i += 1; }
    sort(cands) { a, b => slice_lt(a, b) };
    // dedup adjacent + best selection (Rust logic).
    var best_d = -1;
    var best: const u8[:] = "";
    var have_best = false;
    var prev: const u8[:] = "";
    var have_prev = false;
    i = 0;
    while i < cands.len {
        let cand = cands[i];
        i += 1;
        if have_prev && cand == prev { continue; }
        prev = cand;
        have_prev = true;
        if cand == word { continue; }
        let d = edit_distance(word, cand);
        var thr = 2;
        if word.len <= 4 { thr = 1; }
        if d <= thr && (!have_best || d < best_d) {
            best_d = d;
            best = cand;
            have_best = true;
        }
    }
    return best, have_best;
}

fn res_undefined_diag(cx: Cx&, r: Res&, sym: i64, file: i64, start: i64, end: i64, is_type: bool) {
    let word = sym_text(cx, sym);
    var msg: u8[>..] = [];
    if is_type {
        format(msg, "undefined type '", word, "'");
    } else {
        format(msg, "undefined name '", word, "'");
    }
    let code = if is_type { "HAPL_RESOLVE_UNDEFINED_TYPE" } else { "HAPL_RESOLVE_UNDEFINED_NAME" };
    let idx = diag_error(cx, code, msg);
    diag_span(cx, idx, file, start, end);
    let sug, has = res_suggest_name(cx, r, word);
    if has {
        diag_fix(cx, idx, file, start, end, sug, FIX_MAYBE);
        var child: u8[>..] = [];
        format(child, "help: did you mean '", sug, "'?");
        diag_child(cx, idx, child);
    }
}

fn scope_push(r: Res&) {
    r.scope_marks.push(r.scope_syms.len);
}

fn scope_pop(r: Res&) {
    let m = r.scope_marks.pop();
    while r.scope_syms.len > m { r.scope_syms.pop(); }
}

fn tp_push(r: Res&) {
    r.tp_marks.push(r.tp_syms.len);
}

fn tp_pop(r: Res&) {
    let m = r.tp_marks.pop();
    while r.tp_syms.len > m { r.tp_syms.pop(); }
}

fn bind_local(r: Res&, sym: i64) {
    if r.scope_marks.len > 0 {
        r.scope_syms.push(sym);
    }
}

fn scope_current_contains(r: Res&, sym: i64) -> bool {
    if r.scope_marks.len == 0 { return false; }
    let mark = r.scope_marks[r.scope_marks.len - 1];
    var i = mark;
    while i < r.scope_syms.len {
        if r.scope_syms[i] == sym { return true; }
        i += 1;
    }
    return false;
}

// Collect binder symbols of a pattern into r.bind_syms (textual order).
recursive fn pattern_binders(cx: Cx&, r: Res&, pat: i64) {
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        r.bind_syms.push(p.a);
    } else if p.kind == PK_VARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            pattern_binders(cx, r, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            pattern_binders(cx, r, cx.patflds[cur].pat);
            cur = cx.patflds[cur].next;
        }
    } else if p.kind == PK_TUPLE || p.kind == PK_ARRAY || p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            pattern_binders(cx, r, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_RANGE {
        pattern_binders(cx, r, p.a);
        pattern_binders(cx, r, p.b);
    }
}

fn bind_pattern_binders(cx: Cx&, r: Res&, pat: i64) {
    r.bind_syms.clear();
    pattern_binders(cx, r, pat);
    var i = 0;
    while i < r.bind_syms.len {
        bind_local(r, r.bind_syms[i]);
        i += 1;
    }
    r.bind_syms.clear();
}

recursive fn resolve_block_scoped(cx: Cx&, r: Res&, blk: i64) {
    scope_push(r);
    resolve_block(cx, r, blk);
    scope_pop(r);
}

recursive fn resolve_block(cx: Cx&, r: Res&, blk: i64) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        resolve_stmt(cx, r, cur);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { resolve_expr(cx, r, fe); }
}

recursive fn resolve_stmt(cx: Cx&, r: Res&, stmt: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        if s.c >= 0 { resolve_type(cx, r, s.c); }
        resolve_expr(cx, r, s.d);
        resolve_pattern(cx, r, s.b);
        bind_pattern_binders(cx, r, s.b);
    } else if s.kind == ST_ASSIGN {
        resolve_expr(cx, r, s.a);
        resolve_expr(cx, r, s.c);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { resolve_expr(cx, r, s.a); }
    } else if s.kind == ST_EXPR {
        resolve_expr(cx, r, s.a);
    }
}

recursive fn resolve_pattern(cx: Cx&, r: Res&, pat: i64) {
    let p = cx.pats[pat];
    if p.kind == PK_VARIANT {
        if res_lookup_value(cx, r, p.a) >= 0 {
            res_check_module_access(cx, r, p.a, p.file, p.b, p.c);
        }
        if res_lookup_value(cx, r, p.a) < 0 {
            var msg: u8[>..] = [];
            format(msg, "undefined variant '", sym_text(cx, p.a), "'");
            res_err(cx, "HAPL_RESOLVE_UNDEFINED_VARIANT", msg, p.file, p.b, p.c);
        }
        var cur = p.kid0;
        while cur >= 0 {
            resolve_pattern(cx, r, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            resolve_pattern(cx, r, cx.patflds[cur].pat);
            cur = cx.patflds[cur].next;
        }
    } else if p.kind == PK_TUPLE || p.kind == PK_ARRAY || p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            resolve_pattern(cx, r, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_RANGE {
        resolve_pattern(cx, r, p.a);
        resolve_pattern(cx, r, p.b);
    }
}

recursive fn resolve_type(cx: Cx&, r: Res&, ty: i64) {
    let t = cx.tys[ty];
    if t.kind == TY_NAMED {
        if res_lookup_type(cx, r, t.a) < 0 {
            res_undefined_diag(cx, r, t.a, t.file, t.b, t.c, true);
        } else {
            res_check_module_access(cx, r, t.a, t.file, t.b, t.c);
        }
        var cur = t.kid0;
        while cur >= 0 {
            resolve_type(cx, r, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if t.kind == TY_FN {
        var cur = t.kid0;
        while cur >= 0 {
            resolve_type(cx, r, cx.fnpts[cur].ty);
            cur = cx.fnpts[cur].next;
        }
        resolve_type(cx, r, t.a);
    } else if t.kind == TY_TUPLE {
        var cur = t.kid0;
        while cur >= 0 {
            resolve_type(cx, r, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if t.kind == TY_SLICE {
        resolve_type(cx, r, t.a);
    } else if t.kind == TY_POINTER {
        resolve_type(cx, r, t.b);
    } else if t.kind == TY_INOUT {
        resolve_type(cx, r, t.a);
    } else if t.kind == TY_ARRAY {
        resolve_type(cx, r, t.a);
        resolve_expr(cx, r, t.b);
    }
}

recursive fn resolve_expr(cx: Cx&, r: Res&, expr: i64) {
    let e = cx.exprs[expr];
    let k = e.kind;
    if k == EK_IDENT {
        if res_lookup_value(cx, r, e.a) < 0 {
            res_undefined_diag(cx, r, e.a, e.file, e.start, e.end, false);
        } else {
            res_check_module_access(cx, r, e.a, e.file, e.start, e.end);
        }
        return;
    }
    if k == EK_INTERP {
        var cur = e.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { resolve_expr(cx, r, part.expr); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = e.kid0;
        while cur >= 0 {
            resolve_expr(cx, r, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        if e.c >= 0 { resolve_type(cx, r, e.c); }
        var i = e.a;
        while i < e.a + e.b {
            if cx.params[i].ty >= 0 { resolve_type(cx, r, cx.params[i].ty); }
            i += 1;
        }
        scope_push(r);
        i = e.a;
        while i < e.a + e.b {
            bind_local(r, cx.params[i].name);
            i += 1;
        }
        if e.d >= 0 { resolve_block(cx, r, e.d); }
        if e.e >= 0 { resolve_expr(cx, r, e.e); }
        scope_pop(r);
        return;
    }
    if k == EK_IF {
        resolve_expr(cx, r, e.a);
        resolve_block_scoped(cx, r, e.b);
        if e.c >= 0 { resolve_expr(cx, r, e.c); }
        return;
    }
    if k == EK_MATCH {
        resolve_expr(cx, r, e.a);
        var cur = e.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            scope_push(r);
            resolve_pattern(cx, r, arm.pattern);
            bind_pattern_binders(cx, r, arm.pattern);
            if arm.guard_expr >= 0 { resolve_expr(cx, r, arm.guard_expr); }
            resolve_expr(cx, r, arm.expr);
            scope_pop(r);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        resolve_expr(cx, r, e.a);
        resolve_block_scoped(cx, r, e.b);
        return;
    }
    if k == EK_FOR {
        resolve_expr(cx, r, e.b);
        scope_push(r);
        resolve_pattern(cx, r, e.a);
        bind_pattern_binders(cx, r, e.a);
        resolve_block(cx, r, e.c);
        scope_pop(r);
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        resolve_block_scoped(cx, r, e.a);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        resolve_expr(cx, r, e.a);
        return;
    }
    if k == EK_CALL {
        resolve_expr(cx, r, e.a);
        var cur = e.kid0;
        while cur >= 0 {
            resolve_expr(cx, r, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if k == EK_INDEX {
        resolve_expr(cx, r, e.a);
        resolve_expr(cx, r, e.b);
        return;
    }
    if k == EK_SLICERANGE {
        resolve_expr(cx, r, e.a);
        resolve_expr(cx, r, e.b);
        resolve_expr(cx, r, e.c);
        return;
    }
    if k == EK_MEMBER {
        resolve_expr(cx, r, e.a);
        return;
    }
    if k == EK_WITH {
        resolve_expr(cx, r, e.a);
        var cur = e.kid0;
        while cur >= 0 {
            resolve_expr(cx, r, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        let found = res_lookup_type(cx, r, e.a) >= 0;
        if found {
            res_check_module_access(cx, r, e.a, e.file, e.b, e.c);
        }
        if !found {
            var msg: u8[>..] = [];
            format(msg, "undefined type '", sym_text(cx, e.a), "' in construction");
            res_err(cx, "HAPL_RESOLVE_UNDEFINED_TYPE", msg, e.file, e.b, e.c);
        }
        var cur = e.kid0;
        while cur >= 0 {
            resolve_expr(cx, r, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        resolve_expr(cx, r, e.b);
        return;
    }
    if k == EK_BINOP {
        resolve_expr(cx, r, e.b);
        resolve_expr(cx, r, e.c);
        return;
    }
    if k == EK_ASSIGN {
        resolve_expr(cx, r, e.a);
        resolve_expr(cx, r, e.c);
        return;
    }
    // literals: nothing
}

fn resolve_type_contract(cx: Cx&, r: Res&, c: i64) {
    let self_s = r.self_sym;
    scope_push(r);
    bind_local(r, self_s);
    resolve_expr(cx, r, cx.contracts[c].expr);
    scope_pop(r);
}

fn resolve_fn_sig_types(cx: Cx&, r: Res&, sig: i64) {
    let s = cx.sigs[sig];
    var i = s.param0;
    while i < s.param0 + s.paramn {
        if cx.params[i].ty >= 0 { resolve_type(cx, r, cx.params[i].ty); }
        i += 1;
    }
    resolve_type(cx, r, s.ret);
}

fn resolve_decl(cx: Cx&, r: Res&, decl: i64) {
    let d = cx.decls[decl];
    tp_push(r);
    var i = d.tp0;
    while i < d.tp0 + d.tpn {
        r.tp_syms.push(cx.tparams[i].name);
        i += 1;
    }
    i = d.tp0;
    while i < d.tp0 + d.tpn {
        if cx.tparams[i].bound >= 0 { resolve_type(cx, r, cx.tparams[i].bound); }
        i += 1;
    }
    if d.rhs == RHS_OPAQUE {
        resolve_type(cx, r, d.a);
        var j = d.b;
        while j < d.b + d.c {
            resolve_type(cx, r, cx.ops[j].ty);
            if cx.ops[j].impl_expr >= 0 { resolve_expr(cx, r, cx.ops[j].impl_expr); }
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            resolve_type_contract(cx, r, cc);
            cc += 1;
        }
    } else if d.rhs == RHS_STRUCT {
        var j = d.a;
        while j < d.a + d.b {
            resolve_type(cx, r, cx.fdecls[j].ty);
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            resolve_type_contract(cx, r, cc);
            cc += 1;
        }
    } else if d.rhs == RHS_ENUM {
        var j = d.a;
        while j < d.a + d.b {
            let v = cx.variants[j];
            if v.payload == 1 {
                var cur = v.a;
                while cur >= 0 {
                    resolve_type(cx, r, cx.kids[cur].v);
                    cur = cx.kids[cur].next;
                }
            } else if v.payload == 2 {
                var fj = v.a;
                while fj < v.a + v.b {
                    resolve_type(cx, r, cx.fdecls[fj].ty);
                    fj += 1;
                }
            }
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            resolve_type_contract(cx, r, cc);
            cc += 1;
        }
    } else if d.rhs == RHS_INTERFACE {
        var j = d.a;
        while j < d.a + d.b {
            resolve_type(cx, r, cx.mdecls[j].ty);
            j += 1;
        }
    } else if d.rhs == RHS_FUNCTION {
        resolve_fn_sig_types(cx, r, d.a);
        scope_push(r);
        var j = cx.sigs[d.a].param0;
        while j < cx.sigs[d.a].param0 + cx.sigs[d.a].paramn {
            bind_local(r, cx.params[j].name);
            j += 1;
        }
        var cc = d.b;
        while cc < d.b + d.c {
            let ckind = cx.contracts[cc].kind;
            if ckind == CK_REQUIRES {
                resolve_expr(cx, r, cx.contracts[cc].expr);
            } else if ckind == CK_ENSURES {
                let result_s = r.result_sym;
                let old_s = r.old_sym;
                let saved_len = r.scope_syms.len;
                let added_result = !scope_current_contains(r, result_s);
                if added_result { r.scope_syms.push(result_s); }
                let added_old = !scope_current_contains(r, old_s);
                if added_old { r.scope_syms.push(old_s); }
                resolve_expr(cx, r, cx.contracts[cc].expr);
                if added_old || added_result {
                    let target = saved_len;
                    if !added_result && added_old {
                        // only old was pushed (after result check): it sits at saved_len
                    }
                    while r.scope_syms.len > target { r.scope_syms.pop(); }
                    if added_result && !added_old {
                        // result pushed then popped above too (it was at saved_len) - ok
                    }
                }
            }
            cc += 1;
        }
        resolve_block(cx, r, d.d);
        scope_pop(r);
    } else if d.rhs == RHS_EXTERN {
        resolve_fn_sig_types(cx, r, d.c);
    } else if d.rhs == RHS_VALUE {
        resolve_type(cx, r, d.a);
        resolve_expr(cx, r, d.b);
    }
    tp_pop(r);
}

// Resolve all items in cx.items; returns (lo, hi) diagnostic range.
fn resolve_program(cx: Cx&) -> i64, i64 {
    let self_s = sym_intern(cx, "self");
    let result_s = sym_intern(cx, "result");
    let old_s = sym_intern(cx, "old");
    var r = Res {
        top_level:       dictionary<i64, TopInfo> {},
        imports:         dictionary<i64, TopInfo> {},
        imports_by_file: dictionary<i64, i64> {},
        decl_by_module:  dictionary<i64, TopInfo> {},
        enum_variants:   dictionary<i64, bool> {},
        self_sym:        self_s, result_sym: result_s, old_sym: old_s,
    };
    let lo = cx.diags.len;
    // Pass 1: collect top-level names, imports, enum variants.
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 0 {
            let imp = cx.imports[item.a];
            var j = imp.name0;
            while j < imp.name0 + imp.namen {
                let nm = cx.impnames[j];
                if !r.imports.get(nm.bound) {
                    r.imports.insert(nm.bound, TopInfo { file: imp.file, start: nm.ostart, end: nm.oend, is_pub: false });
                }
                let key = module_key(imp.file, nm.bound);
                if !r.imports_by_file.get(key) {
                    var target = imp.file;
                    if imp.resolved >= 0 { target = imp.resolved; }
                    r.imports_by_file.insert(key, target);
                }
                j += 1;
            }
        } else if item.kind == 1 {
            let d = cx.decls[item.a];
            if r.top_level.get(d.name) {
                var msg: u8[>..] = [];
                format(msg, "duplicate definition of '", sym_text(cx, d.name), "'");
                res_err(cx, "HAPL_RESOLVE_DUPLICATE_DEFINITION", msg, d.file, d.nstart, d.nend);
            } else {
                r.top_level.insert(d.name, TopInfo { file: d.file, start: d.nstart, end: d.nend, is_pub: d.is_pub });
                r.decl_by_module.insert(module_key(d.file, d.name), TopInfo { file: d.file, start: d.nstart, end: d.nend, is_pub: d.is_pub });
            }
            if d.rhs == RHS_ENUM {
                var j = d.a;
                while j < d.a + d.b {
                    r.enum_variants.insert(cx.variants[j].name, true);
                    j += 1;
                }
            }
        }
        ii += 1;
    }
    // Import validation.
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 0 {
            let imp = cx.imports[item.a];
            if imp.resolved >= 0 && imp.resolved != imp.file {
                var j = imp.name0;
                while j < imp.name0 + imp.namen {
                    let nm = cx.impnames[j];
                    let found = r.decl_by_module.get(module_key(imp.resolved, nm.orig));
                    if found {
                        if !found.is_pub {
                            var msg: u8[>..] = [];
                            format(msg, "'", sym_text(cx, nm.orig), "' is private to its defining module");
                            res_err(cx, "HAPL_RESOLVE_MODULE_PRIVATE", msg, imp.file, nm.ostart, nm.oend);
                        }
                    } else if !res_is_builtin(cx, r, nm.orig) {
                        var msg: u8[>..] = [];
                        format(msg, "module has no declaration '", sym_text(cx, nm.orig), "' to import");
                        res_err(cx, "HAPL_RESOLVE_IMPORT_NOT_FOUND", msg, imp.file, nm.ostart, nm.oend);
                    }
                    j += 1;
                }
            }
        }
        ii += 1;
    }
    // Pass 2: walk bodies.
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 2 {
            let prev = r.current_file;
            r.current_file = item.file;
            resolve_expr(cx, r, item.a);
            r.current_file = prev;
        } else if item.kind == 1 {
            let prev = r.current_file;
            r.current_file = item.file;
            resolve_decl(cx, r, item.a);
            r.current_file = prev;
        }
        ii += 1;
    }
    return lo, cx.diags.len;
}
