// Memory analysis over HLIR (spec §5, ADR-0004), ported from
// memory.rs at 31fdee4. Binder DefIds + ident resolution table,
// mutability/inout place checks, textual last-use move/copy with
// branch-path compatibility, closure region/mutable-capture escape
// checks, and slice escapes. Tables live in Cx (binders/uses/
// captures/resolutions); MW holds walker state. Diagnostics append
// to cx.diags; analyze_memory returns the appended range.

import std;
import cx;
import diag;
import ty;
import lexer;

const UK_CONSUMING:  i64 = 0;
const UK_READING:    i64 = 1;
const UK_WRITING:    i64 = 2;
const UK_PROJECTING: i64 = 3;

const UD_MOVE:    i64 = 0;
const UD_COPY:    i64 = 1;
const UD_READ:    i64 = 2;
const UD_WRITE:   i64 = 3;
const UD_PROJECT: i64 = 4;

const MCTX_CONSUME:   i64 = 0;
const MCTX_READ:      i64 = 1;
const MCTX_PROJECT:   i64 = 2;
const MCTX_WRITEROOT: i64 = 3;
const MCTX_BINDLOCAL: i64 = 4;

root struct MW {
    next_def:     i64                  = 0,
    scope_syms:   i64[>..]             = [],
    scope_defs:   i64[>..]             = [],
    scope_marks:  i64[>..]             = [],
    region_depth: i64                  = 0,
    loop_depth:   i64                  = 0,
    branch:       i64[>..]             = [],
    slice_base:   dictionary<i64, i64> = dictionary<i64, i64> {},
    ret_defs:     i64[>..]             = [],
    ret_files:    i64[>..]             = [],
    ret_starts:   i64[>..]             = [],
    ret_ends:     i64[>..]             = [],
    region_final: i64[>..]             = [],
    tp_syms:      i64[>..]             = [],
    bind_syms:    i64[>..]             = [],
    bind_files:   i64[>..]             = [],
    bind_starts:  i64[>..]             = [],
    bind_ends:    i64[>..]             = [],
    pat_tys:      i64[>..]             = [],
}

fn mw_err(cx: Cx&, code: u8[:], msg: u8[:], file: i64, start: i64, end: i64) {
    let idx = diag_error(cx, code, msg);
    diag_span(cx, idx, file, start, end);
}

fn mw_scope_push(mw: MW&) {
    mw.scope_marks.push(mw.scope_syms.len);
}

fn mw_scope_pop(mw: MW&) {
    let m = mw.scope_marks.pop();
    while mw.scope_syms.len > m {
        mw.scope_syms.pop();
        mw.scope_defs.pop();
    }
}

fn mw_lookup(mw: MW&, sym: i64) -> i64 {
    var i = mw.scope_syms.len - 1;
    while i >= 0 {
        if mw.scope_syms[i] == sym { return mw.scope_defs[i]; }
        i -= 1;
    }
    return -1;
}

fn mw_new_binder(cx: Cx&, mw: MW&, name: i64, file: i64, start: i64, end: i64, ty: i64, mutable: bool, is_param: bool, param_inout: bool) -> i64 {
    let def = mw.next_def;
    mw.next_def += 1;
    cx.binders.push(BinderRec {
        def:          def, name: name, file: file, start: start, end: end, ty: ty,
        mutable:      mutable, is_param: is_param, param_inout: param_inout,
        region_depth: mw.region_depth, loop_depth: mw.loop_depth,
        scope_depth:  mw.scope_marks.len,
    });
    if mw.scope_marks.len > 0 {
        mw.scope_syms.push(name);
        mw.scope_defs.push(def);
    }
    return def;
}

fn mw_binder_ty(cx: Cx&, def: i64) -> i64 {
    if def < 0 || def >= cx.binders.len { return -1; }
    return cx.binders[def].ty;
}

fn mw_record_use(cx: Cx&, mw: MW&, expr: i64, def: i64, kind: i64) {
    let x = cx.exprs[expr];
    cx.resolutions.insert(x.id, def);
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var bi = 0;
    while bi < mw.branch.len {
        kid_add(cx, khead, ktail, mw.branch[bi]);
        kn += 1;
        bi += 1;
    }
    cx.uses.push(UseRec {
        expr_id:      x.id, def: def, file: x.file, start: x.start, end: x.end,
        kind:         kind, decision: UD_READ, loop_depth: mw.loop_depth,
        region_depth: mw.region_depth, br0: khead, brn: kn,
    });
}

recursive fn mw_resolve_ann(cx: Cx&, mw: MW&, te: i64) -> i64 {
    let t = cx.tys[te];
    if t.kind == TY_NAMED {
        let n = sym_text(cx, t.a);
        let ik = int_kind_from_name(n);
        if ik >= 0 { return cty_int(cx, ik); }
        if n == "Float32" { return cty_float(cx, 0); }
        if n == "Float64" { return cty_float(cx, 1); }
        if n == "Bool" { return cty_bool(cx); }
        if n == "Char" { return cty_char(cx); }
        if n == "String" { return cty_str(cx); }
        if n == "Void" { return cty_void(cx); }
        if n == "Nothing" { return cty_nothing(cx); }
        var i = 0;
        while i < mw.tp_syms.len {
            if mw.tp_syms[i] == t.a { return cty_mk(cx, CT_PARAM, t.a, 0); }
            i += 1;
        }
        var di = 0;
        while di < cx.nomdefs.len {
            if cx.nomdefs[di].name == t.a {
                var khead = -1;
                var ktail = -1;
                var kn = 0;
                var cur = t.kid0;
                while cur >= 0 {
                    let a = mw_resolve_ann(cx, mw, cx.kids[cur].v);
                    kid_add(cx, khead, ktail, a);
                    kn += 1;
                    cur = cx.kids[cur].next;
                }
                let idx = cty_mk(cx, CT_NOMINAL, di, 0);
                cx.ctys[idx].kid0 = khead;
                cx.ctys[idx].kidn = kn;
                return idx;
            }
            di += 1;
        }
        return cty_error(cx);
    }
    if t.kind == TY_FN {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let p = mw_resolve_ann(cx, mw, cx.fnpts[cur].ty);
            kid_add(cx, khead, ktail, p);
            kn += 1;
            cur = cx.fnpts[cur].next;
        }
        let r = mw_resolve_ann(cx, mw, t.a);
        let idx = cty_mk(cx, CT_FN, r, 0);
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if t.kind == TY_TUPLE {
        if t.kidn == 0 { return cty_void(cx); }
        var khead2 = -1;
        var ktail2 = -1;
        var kn2 = 0;
        var cur2 = t.kid0;
        while cur2 >= 0 {
            let p2 = mw_resolve_ann(cx, mw, cx.kids[cur2].v);
            kid_add(cx, khead2, ktail2, p2);
            kn2 += 1;
            cur2 = cx.kids[cur2].next;
        }
        let idx2 = cty_mk(cx, CT_TUPLE, -1, 0);
        cx.ctys[idx2].kid0 = khead2;
        cx.ctys[idx2].kidn = kn2;
        return idx2;
    }
    if t.kind == TY_SLICE {
        return cty_mk(cx, CT_SLICE, mw_resolve_ann(cx, mw, t.a), 0);
    }
    if t.kind == TY_ARRAY {
        let et = mw_resolve_ann(cx, mw, t.a);
        return cty_mk(cx, CT_ARRAY, et, -1);
    }
    if t.kind == TY_POINTER {
        return cty_mk(cx, CT_PTR, t.a, mw_resolve_ann(cx, mw, t.b));
    }
    return cty_mk(cx, CT_INOUT, mw_resolve_ann(cx, mw, t.a), 0);
}

fn mw_type_of_expr(cx: Cx&, e: i64) -> i64 {
    let got = cx.expr_types.get(cx.exprs[e].id);
    if got { return got; }
    return -1;
}

recursive fn mw_collect_binders(cx: Cx&, mw: MW&, pat: i64) {
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        mw.bind_syms.push(p.a);
        mw.bind_files.push(p.file);
        mw.bind_starts.push(p.start);
        mw.bind_ends.push(p.end);
    } else if p.kind == PK_VARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            mw_collect_binders(cx, mw, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            mw_collect_binders(cx, mw, cx.patflds[cur].pat);
            cur = cx.patflds[cur].next;
        }
    } else if p.kind == PK_TUPLE || p.kind == PK_ARRAY || p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            mw_collect_binders(cx, mw, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_RANGE {
        mw_collect_binders(cx, mw, p.a);
        mw_collect_binders(cx, mw, p.b);
    }
}

fn mw_variant_payload_types(cx: Cx&, mw: MW&, name: i64, scrut_ty: i64) -> bool, i64, i64 {
    var def_id = -1;
    var args_head = -1;
    if scrut_ty >= 0 && cx.ctys[scrut_ty].kind == CT_NOMINAL {
        def_id = cx.ctys[scrut_ty].a;
        args_head = cx.ctys[scrut_ty].kid0;
    } else {
        var di = 0;
        while di < cx.nomdefs.len {
            let d = cx.nomdefs[di];
            if d.kind == NK_ENUM || d.kind == NK_BUILTIN_ENUM {
                var j = d.a;
                var has = false;
                while j < d.a + d.b {
                    if cx.nomvariants[j].name == name { has = true; }
                    j += 1;
                }
                if has {
                    def_id = di;
                    break;
                }
            }
            di += 1;
        }
        if def_id < 0 { return false, -1, 0; }
    }
    if def_id < 0 || def_id >= cx.nomdefs.len { return false, -1, 0; }
    let def = cx.nomdefs[def_id];
    if def.kind != NK_ENUM && def.kind != NK_BUILTIN_ENUM { return false, -1, 0; }
    let saved = subst_frame_nominal(cx, def_id, args_head);
    var j = def.a;
    var found = false;
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    while j < def.a + def.b {
        let v = cx.nomvariants[j];
        if v.name == name {
            found = true;
            if v.payload == 1 {
                var cur = v.a;
                while cur >= 0 {
                    let st = substitute_params(cx, cx.kids[cur].v);
                    kid_add(cx, khead, ktail, st);
                    kn += 1;
                    cur = cx.kids[cur].next;
                }
            } else if v.payload == 2 {
                var fj = v.a;
                while fj < v.a + v.b {
                    let st2 = substitute_params(cx, cx.nomfields[fj].ty);
                    kid_add(cx, khead, ktail, st2);
                    kn += 1;
                    fj += 1;
                }
            }
            break;
        }
        j += 1;
    }
    subst_pop_to(cx, saved);
    if !found { return false, -1, 0; }
    return true, khead, kn;
}

recursive fn mw_pattern_types_rec(cx: Cx&, mw: MW&, pat: i64, scrut_ty: i64) {
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        mw.pat_tys.push(scrut_ty);
        return;
    }
    if p.kind == PK_VARIANT {
        if p.kidn > 0 {
            let found, phead, _pn = mw_variant_payload_types(cx, mw, p.a, scrut_ty);
            var cur = p.kid0;
            var pi = 0;
            var pcur = phead;
            while cur >= 0 {
                var pt = -1;
                if found && pcur >= 0 {
                    // payload index pi into kids list
                    var pp = phead;
                    var steps = pi;
                    while steps > 0 && pp >= 0 {
                        pp = cx.kids[pp].next;
                        steps -= 1;
                    }
                    if pp >= 0 { pt = cx.kids[pp].v; }
                    pcur = cx.kids[pcur].next;
                }
                mw_pattern_types_rec(cx, mw, cx.kids[cur].v, pt);
                cur = cx.kids[cur].next;
                pi += 1;
            }
        }
        return;
    }
    if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            mw_pattern_types_rec(cx, mw, cx.patflds[cur].pat, -1);
            cur = cx.patflds[cur].next;
        }
        return;
    }
    if p.kind == PK_TUPLE {
        var cur = p.kid0;
        var i = 0;
        while cur >= 0 {
            var et = scrut_ty;
            if scrut_ty >= 0 && cx.ctys[scrut_ty].kind == CT_TUPLE {
                var tc = cx.ctys[scrut_ty].kid0;
                var steps = i;
                while steps > 0 && tc >= 0 {
                    tc = cx.kids[tc].next;
                    steps -= 1;
                }
                if tc >= 0 { et = cx.kids[tc].v; }
            }
            mw_pattern_types_rec(cx, mw, cx.kids[cur].v, et);
            cur = cx.kids[cur].next;
            i += 1;
        }
        return;
    }
    if p.kind == PK_ARRAY {
        var elem = -1;
        if scrut_ty >= 0 && (cx.ctys[scrut_ty].kind == CT_SLICE || cx.ctys[scrut_ty].kind == CT_ARRAY) {
            elem = cx.ctys[scrut_ty].a;
        }
        var cur = p.kid0;
        while cur >= 0 {
            mw_pattern_types_rec(cx, mw, cx.kids[cur].v, elem);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if p.kind == PK_OR {
        if p.kid0 >= 0 {
            mw_pattern_types_rec(cx, mw, cx.kids[p.kid0].v, scrut_ty);
        }
        return;
    }
    if p.kind == PK_RANGE {
        mw_pattern_types_rec(cx, mw, p.a, scrut_ty);
        mw_pattern_types_rec(cx, mw, p.b, scrut_ty);
        return;
    }
}

fn mw_pattern_types(cx: Cx&, mw: MW&, pat: i64, scrut_ty: i64) {
    mw.pat_tys.clear();
    mw_pattern_types_rec(cx, mw, pat, scrut_ty);
}

fn mw_bind_pattern(cx: Cx&, mw: MW&, pat: i64, scrut_ty: i64, mutable: bool) {
    mw_pattern_types(cx, mw, pat, scrut_ty);
    mw.bind_syms.clear();
    mw.bind_files.clear();
    mw.bind_starts.clear();
    mw.bind_ends.clear();
    mw_collect_binders(cx, mw, pat);
    // pat_tys aligns with binders in textual order (binder indices).
    // NOTE: pattern_types pushes one entry per binder in the same
    // textual traversal order as collect_binders for Binder/leaf
    // positions; variant/tuple/array/or/range recurse identically.
    var i = 0;
    while i < mw.bind_syms.len {
        var bty = -1;
        if i < mw.pat_tys.len { bty = mw.pat_tys[i]; }
        mw_new_binder(cx, mw, mw.bind_syms[i], mw.bind_files[i], mw.bind_starts[i], mw.bind_ends[i], bty, mutable, false, false);
        i += 1;
    }
    mw.bind_syms.clear();
    mw.bind_files.clear();
    mw.bind_starts.clear();
    mw.bind_ends.clear();
}

recursive fn mw_root_def(cx: Cx&, mw: MW&, e: i64) -> i64 {
    let x = cx.exprs[e];
    if x.kind == EK_IDENT { return mw_lookup(mw, x.a); }
    if x.kind == EK_MEMBER { return mw_root_def(cx, mw, x.a); }
    if x.kind == EK_INDEX { return mw_root_def(cx, mw, x.a); }
    return -1;
}

fn mw_check_assign_target(cx: Cx&, mw: MW&, target: i64) {
    let def = mw_root_def(cx, mw, target);
    if def >= 0 && def < cx.binders.len {
        let b = cx.binders[def];
        if !b.mutable && !b.param_inout {
            var msg: u8[>..] = [];
            let te = cx.exprs[target];
            format(msg, "cannot assign to immutable binding '", sym_text(cx, b.name), "'");
            mw_err(cx, "HAPL_MEMORY_ASSIGN_IMMUTABLE", msg, te.file, te.start, te.end);
        }
    }
}

recursive fn mw_place_path(cx: Cx&, mw: MW&, e: i64) -> bool, i64, i64 {
    let x = cx.exprs[e];
    if x.kind == EK_IDENT {
        if mw_lookup(mw, x.a) < 0 { return false, -1, 0; }
        var khead = -1;
        var ktail = -1;
        kid_add(cx, khead, ktail, x.a * 2);
        return true, khead, 1;
    }
    if x.kind == EK_MEMBER {
        let found, head, n = mw_place_path(cx, mw, x.a);
        if !found { return false, -1, 0; }
        var cur = head;
        while cx.kids[cur].next >= 0 { cur = cx.kids[cur].next; }
        cx.kids.push(Kid { v: x.b * 2 + 1, next: -1 });
        cx.kids[cur].next = cx.kids.len - 1;
        return true, head, n + 1;
    }
    if x.kind == EK_INDEX {
        let found2, head2, n2 = mw_place_path(cx, mw, x.a);
        if !found2 { return false, -1, 0; }
        var cur2 = head2;
        while cx.kids[cur2].next >= 0 { cur2 = cx.kids[cur2].next; }
        cx.kids.push(Kid { v: -1, next: -1 });
        cx.kids[cur2].next = cx.kids.len - 1;
        return true, head2, n2 + 1;
    }
    return false, -1, 0;
}

fn mw_paths_overlap(cx: Cx&, a_head: i64, a_n: i64, b_head: i64, b_n: i64) -> bool {
    var n = a_n;
    if b_n < n { n = b_n; }
    var ca = a_head;
    var cb = b_head;
    var i = 0;
    while i < n {
        if cx.kids[ca].v != cx.kids[cb].v { return false; }
        ca = cx.kids[ca].next;
        cb = cx.kids[cb].next;
        i += 1;
    }
    return true;
}

fn mw_check_inout_args(cx: Cx&, mw: MW&, ahead: i64) {
    var p_heads:  i64[>..] = [];
    var p_counts: i64[>..] = [];
    var cur = ahead;
    while cur >= 0 {
        let a = cx.callargs[cur];
        if a.inout {
            let found, head, n = mw_place_path(cx, mw, a.expr);
            let ae = cx.exprs[a.expr];
            if !found {
                mw_err(cx, "HAPL_MEMORY_INOUT_NOT_PLACE", "'inout' argument must be a place (a variable, field, or index expression)", ae.file, ae.start, ae.end);
            } else {
                let root_def = mw_root_def(cx, mw, a.expr);
                if root_def >= 0 && root_def < cx.binders.len {
                    let b = cx.binders[root_def];
                    if !b.mutable && !b.param_inout {
                        var msg: u8[>..] = [];
                        format(msg, "cannot project 'inout' from immutable binding '", sym_text(cx, b.name), "'");
                        mw_err(cx, "HAPL_MEMORY_INOUT_IMMUTABLE", msg, ae.file, ae.start, ae.end);
                    }
                }
                var pi = 0;
                while pi < p_heads.len {
                    if mw_paths_overlap(cx, p_heads[pi], p_counts[pi], head, n) {
                        mw_err(cx, "HAPL_MEMORY_INOUT_OVERLAP", "overlapping 'inout' projections in one call: the same (or a containing) place is projected twice", ae.file, ae.start, ae.end);
                    }
                    pi += 1;
                }
                p_heads.push(head);
                p_counts.push(n);
            }
        }
        cur = a.next;
    }
}

recursive fn mw_walk_block_scoped(cx: Cx&, mw: MW&, blk: i64, final_ctx: i64) {
    mw_scope_push(mw);
    mw_walk_block(cx, mw, blk, final_ctx, false);
    mw_scope_pop(mw);
}

recursive fn mw_walk_block(cx: Cx&, mw: MW&, blk: i64, final_ctx: i64, is_fn_body: bool) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        mw_walk_stmt(cx, mw, cur);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 {
        if is_fn_body {
            let fe_x = cx.exprs[fe];
            if fe_x.kind == EK_IDENT {
                let def = mw_lookup(mw, fe_x.a);
                if def >= 0 {
                    mw.ret_defs.push(def);
                    mw.ret_files.push(fe_x.file);
                    mw.ret_starts.push(fe_x.start);
                    mw.ret_ends.push(fe_x.end);
                }
            }
        }
        mw_walk_expr(cx, mw, fe, final_ctx);
    }
}

recursive fn mw_walk_stmt(cx: Cx&, mw: MW&, stmt: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        if cx.exprs[s.d].kind == EK_LAMBDA {
            mw_walk_expr(cx, mw, s.d, MCTX_BINDLOCAL);
        } else {
            mw_walk_expr(cx, mw, s.d, MCTX_CONSUME);
        }
        var ann_ty = -1;
        if s.c >= 0 { ann_ty = mw_resolve_ann(cx, mw, s.c); }
        var val_ty = ann_ty;
        if val_ty < 0 { val_ty = mw_type_of_expr(cx, s.d); }
        let defs_before = mw.next_def;
        mw_bind_pattern(cx, mw, s.b, val_ty, s.a == 1);
        // slice-base tracking for direct binder-to-binder slices
        var di = defs_before;
        while di < mw.next_def {
            let bty = cx.binders[di].ty;
            if bty >= 0 && cx.ctys[bty].kind == CT_SLICE {
                let base_def = mw_root_def(cx, mw, s.d);
                if base_def >= 0 {
                    mw.slice_base.insert(di, base_def);
                }
            }
            di += 1;
        }
        return;
    }
    if s.kind == ST_ASSIGN {
        mw_check_assign_target(cx, mw, s.a);
        mw_walk_expr(cx, mw, s.a, MCTX_WRITEROOT);
        mw_walk_expr(cx, mw, s.c, MCTX_CONSUME);
        return;
    }
    if s.kind == ST_RETURN {
        if s.a >= 0 {
            let ve = cx.exprs[s.a];
            if ve.kind == EK_IDENT {
                let def = mw_lookup(mw, ve.a);
                if def >= 0 {
                    mw.ret_defs.push(def);
                    mw.ret_files.push(ve.file);
                    mw.ret_starts.push(ve.start);
                    mw.ret_ends.push(ve.end);
                }
            }
            mw_walk_expr(cx, mw, s.a, MCTX_CONSUME);
        }
        return;
    }
    if s.kind == ST_EXPR {
        mw_walk_expr(cx, mw, s.a, MCTX_READ);
    }
}

fn mw_walk_lambda(cx: Cx&, mw: MW&, e: i64, ctx: i64) {
    let x = cx.exprs[e];
    var escapes = false;
    if ctx == MCTX_CONSUME { escapes = true; }
    let lambda_scope_depth = mw.scope_marks.len;
    let uses_before = cx.uses.len;
    mw_scope_push(mw);
    var i = x.a;
    while i < x.a + x.b {
        let p = cx.params[i];
        var ty = -1;
        if p.ty >= 0 { ty = mw_resolve_ann(cx, mw, p.ty); }
        var pinout = p.inout;
        if ty >= 0 && cx.ctys[ty].kind == CT_INOUT { pinout = true; }
        mw_new_binder(cx, mw, p.name, x.file, p.nstart, p.nend, ty, pinout, true, pinout);
        i += 1;
    }
    if x.e >= 0 {
        mw_walk_expr(cx, mw, x.e, MCTX_CONSUME);
    } else if x.d >= 0 {
        mw_walk_block(cx, mw, x.d, MCTX_CONSUME, false);
    }
    mw_scope_pop(mw);
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var ui = uses_before;
    while ui < cx.uses.len {
        let udef = cx.uses[ui].def;
        if udef >= 0 && udef < cx.binders.len {
            if cx.binders[udef].scope_depth <= lambda_scope_depth {
                var dup = false;
                var cur = khead;
                while cur >= 0 {
                    if cx.kids[cur].v == udef { dup = true; }
                    cur = cx.kids[cur].next;
                }
                if !dup {
                    kid_add(cx, khead, ktail, udef);
                    kn += 1;
                }
            }
        }
        ui += 1;
    }
    cx.captures.push(CapRec {
        lambda_id: x.id, file: x.file, start: x.start, end: x.end,
        cap0:      khead, capn: kn, escapes: escapes, region_depth: mw.region_depth,
    });
}

recursive fn mw_walk_expr(cx: Cx&, mw: MW&, e: i64, ctx: i64) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_IDENT {
        let def = mw_lookup(mw, x.a);
        if def >= 0 {
            var kind = UK_READING;
            if ctx == MCTX_CONSUME || ctx == MCTX_BINDLOCAL { kind = UK_CONSUMING; }
            else if ctx == MCTX_PROJECT { kind = UK_PROJECTING; }
            else if ctx == MCTX_WRITEROOT { kind = UK_WRITING; }
            mw_record_use(cx, mw, e, def, kind);
        }
        return;
    }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { mw_walk_expr(cx, mw, part.expr, MCTX_READ); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            mw_walk_expr(cx, mw, cx.kids[cur].v, MCTX_CONSUME);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        mw_walk_lambda(cx, mw, e, ctx);
        return;
    }
    if k == EK_IF {
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        mw.branch.push(0);
        mw_walk_block_scoped(cx, mw, x.b, ctx);
        mw.branch.pop();
        if x.c >= 0 {
            mw.branch.push(1);
            mw_scope_push(mw);
            mw_walk_expr(cx, mw, x.c, ctx);
            mw_scope_pop(mw);
            mw.branch.pop();
        }
        return;
    }
    if k == EK_MATCH {
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        let scrut_ty = mw_type_of_expr(cx, x.a);
        var cur = x.kid0;
        var arm_idx = 0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            mw.branch.push(arm_idx + 2);
            mw_scope_push(mw);
            mw_bind_pattern(cx, mw, arm.pattern, scrut_ty, false);
            if arm.guard_expr >= 0 {
                mw_walk_expr(cx, mw, arm.guard_expr, MCTX_READ);
            }
            mw_walk_expr(cx, mw, arm.expr, ctx);
            mw_scope_pop(mw);
            mw.branch.pop();
            cur = arm.next;
            arm_idx += 1;
        }
        return;
    }
    if k == EK_WHILE {
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        mw.loop_depth += 1;
        mw_walk_block_scoped(cx, mw, x.b, MCTX_READ);
        mw.loop_depth -= 1;
        return;
    }
    if k == EK_FOR {
        let iter_ty = mw_type_of_expr(cx, x.b);
        mw_walk_expr(cx, mw, x.b, MCTX_READ);
        var elem_ty = -1;
        if iter_ty >= 0 && (cx.ctys[iter_ty].kind == CT_SLICE || cx.ctys[iter_ty].kind == CT_ARRAY) {
            elem_ty = cx.ctys[iter_ty].a;
        }
        mw.loop_depth += 1;
        mw_scope_push(mw);
        mw_bind_pattern(cx, mw, x.a, elem_ty, false);
        mw_walk_block(cx, mw, x.c, MCTX_READ, false);
        mw_scope_pop(mw);
        mw.loop_depth -= 1;
        return;
    }
    if k == EK_REGION {
        let fe = cx.blocks[x.a].final_expr;
        if fe >= 0 && cx.exprs[fe].kind == EK_LAMBDA {
            mw.region_final.push(cx.exprs[fe].id);
        }
        mw.region_depth += 1;
        mw_walk_block_scoped(cx, mw, x.a, ctx);
        mw.region_depth -= 1;
        return;
    }
    if k == EK_UNSAFE || k == EK_BLOCK {
        mw_walk_block_scoped(cx, mw, x.a, ctx);
        return;
    }
    if k == EK_COMPTIME {
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        return;
    }
    if k == EK_TRY {
        mw_walk_expr(cx, mw, x.a, ctx);
        return;
    }
    if k == EK_CALL {
        mw_check_inout_args(cx, mw, x.kid0);
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        var cur = x.kid0;
        while cur >= 0 {
            let a = cx.callargs[cur];
            if a.inout {
                mw_walk_expr(cx, mw, a.expr, MCTX_PROJECT);
            } else {
                mw_walk_expr(cx, mw, a.expr, MCTX_CONSUME);
            }
            cur = a.next;
        }
        return;
    }
    if k == EK_INDEX {
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        mw_walk_expr(cx, mw, x.b, MCTX_READ);
        return;
    }
    if k == EK_SLICERANGE {
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        mw_walk_expr(cx, mw, x.b, MCTX_READ);
        mw_walk_expr(cx, mw, x.c, MCTX_READ);
        return;
    }
    if k == EK_MEMBER {
        mw_walk_expr(cx, mw, x.a, MCTX_READ);
        return;
    }
    if k == EK_WITH {
        mw_walk_expr(cx, mw, x.a, ctx);
        var cur = x.kid0;
        while cur >= 0 {
            mw_walk_expr(cx, mw, cx.finits[cur].value, MCTX_CONSUME);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            mw_walk_expr(cx, mw, cx.finits[cur].value, MCTX_CONSUME);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        mw_walk_expr(cx, mw, x.b, MCTX_READ);
        return;
    }
    if k == EK_BINOP {
        mw_walk_expr(cx, mw, x.b, MCTX_READ);
        mw_walk_expr(cx, mw, x.c, MCTX_READ);
        return;
    }
    if k == EK_ASSIGN {
        mw_check_assign_target(cx, mw, x.a);
        mw_walk_expr(cx, mw, x.a, MCTX_WRITEROOT);
        mw_walk_expr(cx, mw, x.c, MCTX_CONSUME);
        return;
    }
}

fn mw_decl(cx: Cx&, mw: MW&, decl: i64) {
    let d = cx.decls[decl];
    let saved_tp_len = mw.tp_syms.len;
    var i = d.tp0;
    while i < d.tp0 + d.tpn {
        mw.tp_syms.push(cx.tparams[i].name);
        i += 1;
    }
    let saved_region = mw.region_depth;
    let saved_loop = mw.loop_depth;
    mw.region_depth = 0;
    mw.loop_depth = 0;
    if d.rhs == RHS_FUNCTION {
        let sig = cx.sigs[d.a];
        mw_scope_push(mw);
        var pi = sig.param0;
        while pi < sig.param0 + sig.paramn {
            let p = cx.params[pi];
            var ty = -1;
            if p.ty >= 0 { ty = mw_resolve_ann(cx, mw, p.ty); }
            var pinout = p.inout;
            if ty >= 0 && cx.ctys[ty].kind == CT_INOUT { pinout = true; }
            mw_new_binder(cx, mw, p.name, d.file, p.nstart, p.nend, ty, pinout, true, pinout);
            pi += 1;
        }
        var cc = d.b;
        while cc < d.b + d.c {
            mw_walk_expr(cx, mw, cx.contracts[cc].expr, MCTX_READ);
            cc += 1;
        }
        mw_walk_block(cx, mw, d.d, MCTX_CONSUME, true);
        mw_scope_pop(mw);
    } else if d.rhs == RHS_VALUE {
        mw_walk_expr(cx, mw, d.b, MCTX_CONSUME);
    } else if d.rhs == RHS_OPAQUE {
        var j = d.b;
        while j < d.b + d.c {
            if cx.ops[j].impl_expr >= 0 {
                mw_walk_expr(cx, mw, cx.ops[j].impl_expr, MCTX_CONSUME);
            }
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            mw_walk_expr(cx, mw, cx.contracts[cc].expr, MCTX_READ);
            cc += 1;
        }
    } else if d.rhs == RHS_STRUCT || d.rhs == RHS_ENUM {
        var cc = d.d;
        while cc < d.d + d.e {
            mw_walk_expr(cx, mw, cx.contracts[cc].expr, MCTX_READ);
            cc += 1;
        }
    }
    while mw.tp_syms.len > saved_tp_len { mw.tp_syms.pop(); }
    mw.region_depth = saved_region;
    mw.loop_depth = saved_loop;
}

fn mw_branch_compatible(cx: Cx&, a_head: i64, a_n: i64, b_head: i64, b_n: i64) -> bool {
    var n = a_n;
    if b_n < n { n = b_n; }
    var ca = a_head;
    var cb = b_head;
    var i = 0;
    while i < n {
        if cx.kids[ca].v != cx.kids[cb].v { return false; }
        ca = cx.kids[ca].next;
        cb = cx.kids[cb].next;
        i += 1;
    }
    return true;
}

fn mw_use_less(cx: Cx&, a: i64, b: i64) -> bool {
    let ua = cx.uses[a];
    let ub = cx.uses[b];
    if ua.start != ub.start { return ua.start < ub.start; }
    return ua.expr_id < ub.expr_id;
}

fn mw_finish(cx: Cx&, mw: MW&) {
    var order: i64[>..] = [];
    var oi = 0;
    while oi < cx.uses.len {
        order.push(oi);
        oi += 1;
    }
    sort(order) { a, b => mw_use_less(cx, a, b) };
    // moved uses: (def, use index) pairs in locals
    var moved_defs: i64[>..] = [];
    var moved_idx:  i64[>..] = [];
    var def = 0;
    while def < cx.binders.len {
        // collect this def's use indices in textual order
        var idxs: i64[>..] = [];
        var oi2 = 0;
        while oi2 < order.len {
            if cx.uses[order[oi2]].def == def { idxs.push(order[oi2]); }
            oi2 += 1;
        }
        if idxs.len > 0 {
            let binder_loop = cx.binders[def].loop_depth;
            var pos = 0;
            while pos < idxs.len {
                let ui = idxs[pos];
                let kind = cx.uses[ui].kind;
                if kind == UK_CONSUMING {
                    let is_last = pos == idxs.len - 1;
                    let in_deeper = cx.uses[ui].loop_depth > binder_loop;
                    if is_last && !in_deeper {
                        moved_defs.push(def);
                        moved_idx.push(ui);
                        cx.uses[ui].decision = UD_MOVE;
                    } else {
                        cx.uses[ui].decision = UD_COPY;
                    }
                } else if kind == UK_READING {
                    cx.uses[ui].decision = UD_READ;
                } else if kind == UK_WRITING {
                    cx.uses[ui].decision = UD_WRITE;
                } else {
                    cx.uses[ui].decision = UD_PROJECT;
                }
                pos += 1;
            }
        }
        def += 1;
    }
    // use-after-move
    var reported: dictionary<i64, bool> = dictionary<i64, bool> {};
    var mi = 0;
    while mi < moved_defs.len {
        let mdef = moved_defs[mi];
        let mui = moved_idx[mi];
        let mstart = cx.uses[mui].start;
        var done_def = false;
        var oi3 = 0;
        while oi3 < order.len && !done_def {
            let ui2 = order[oi3];
            if cx.uses[ui2].def == mdef && cx.uses[ui2].start > mstart {
                if mw_branch_compatible(cx, cx.uses[mui].br0, cx.uses[mui].brn, cx.uses[ui2].br0, cx.uses[ui2].brn) {
                    if !reported.get(mdef) {
                        reported.insert(mdef, true);
                        var msg: u8[>..] = [];
                        let bname = sym_text(cx, cx.binders[mdef].name);
                        format(msg, "value '", bname, "' was moved here and is used afterwards");
                        let u = cx.uses[ui2];
                        mw_err(cx, "HAPL_MEMORY_USE_AFTER_MOVE", msg, u.file, u.start, u.end);
                    }
                    done_def = true;
                }
            }
            oi3 += 1;
        }
        mi += 1;
    }
    // closure escapes
    var ci = 0;
    while ci < cx.captures.len {
        let cap = cx.captures[ci];
        var leaves = cap.escapes;
        var rf = 0;
        while rf < mw.region_final.len {
            if mw.region_final[rf] == cap.lambda_id { leaves = true; }
            rf += 1;
        }
        var cur = cap.cap0;
        while cur >= 0 {
            let cdef = cx.kids[cur].v;
            if cdef >= 0 && cdef < cx.binders.len {
                let b = cx.binders[cdef];
                if leaves && cap.region_depth > 0 && b.region_depth == cap.region_depth {
                    var msg: u8[>..] = [];
                    format(msg, "closure captures '", sym_text(cx, b.name), "' from its region and escapes that region");
                    mw_err(cx, "HAPL_MEMORY_REGION_ESCAPE", msg, cap.file, cap.start, cap.end);
                }
                if cap.escapes && (b.mutable || b.param_inout) {
                    var msg2: u8[>..] = [];
                    format(msg2, "escaping closure captures mutable binding '", sym_text(cx, b.name), "' by value; mutable capture is only allowed for non-escaping closures");
                    mw_err(cx, "HAPL_MEMORY_MUTABLE_CAPTURE_ESCAPES", msg2, cap.file, cap.start, cap.end);
                }
            }
            cur = cx.kids[cur].next;
        }
        ci += 1;
    }
    // slice escapes
    var ri = 0;
    while ri < mw.ret_defs.len {
        let rdef = mw.ret_defs[ri];
        if rdef >= 0 && rdef < cx.binders.len {
            let b = cx.binders[rdef];
            var is_slice = false;
            if b.ty >= 0 && cx.ctys[b.ty].kind == CT_SLICE { is_slice = true; }
            if is_slice {
                if b.region_depth > 0 {
                    var msg: u8[>..] = [];
                    format(msg, "slice '", sym_text(cx, b.name), "' created inside a region is returned out of it");
                    mw_err(cx, "HAPL_MEMORY_REGION_ESCAPE", msg, mw.ret_files[ri], mw.ret_starts[ri], mw.ret_ends[ri]);
                } else {
                    let base_get = mw.slice_base.get(rdef);
                    if base_get {
                        if base_get >= 0 && base_get < cx.binders.len {
                            let bb = cx.binders[base_get];
                            if !bb.is_param {
                                var msg2: u8[>..] = [];
                                format(msg2, "returned slice '", sym_text(cx, b.name), "' points into local '", sym_text(cx, bb.name), "', which does not outlive this function");
                                mw_err(cx, "HAPL_MEMORY_SLICE_ESCAPE", msg2, mw.ret_files[ri], mw.ret_starts[ri], mw.ret_ends[ri]);
                            }
                        }
                    }
                }
            }
        }
        ri += 1;
    }
}

fn analyze_memory(cx: Cx&) -> i64, i64 {
    var mw = MW {};
    let lo = cx.diags.len;
    var i = 0;
    while i < cx.items.len {
        let item = cx.items[i];
        if item.kind == 1 {
            mw_decl(cx, mw, item.a);
        } else if item.kind == 2 {
            mw_walk_expr(cx, mw, item.a, MCTX_READ);
        }
        i += 1;
    }
    mw_finish(cx, mw);
    return lo, cx.diags.len;
}
