// Type checking & inference (spec §3), ported from check.rs at
// 31fdee4. Runs after resolve; nominal identity is rigid in
// unification. Tables live in Cx (nomdefs/values/expr_types/mimpls);
// Chk (ty.goose) holds transient state. Diagnostics append to
// cx.diags in Rust pipeline order (check_program appends after
// resolve diags).
//
// Substitution uses Cx subst frame stacks (see ty.goose): push frame,
// substitute, pop. Expected-type sentinel: -1 = None.

import std;
import cx;
import diag;
import ty;
import lexer;

fn chk_name(cx: Cx&, sym: i64) -> u8[:] {
    if sym < 0 || sym >= cx.sym_off.len { return "<name>"; }
    return sym_text(cx, sym);
}

fn chk_err(cx: Cx&, code: u8[:], msg: u8[:], file: i64, start: i64, end: i64) {
    let idx = diag_error(cx, code, msg);
    diag_span(cx, idx, file, start, end);
}

fn chk_err_mismatch(cx: Cx&, chk: Chk&, expected: i64, found: i64, file: i64, start: i64, end: i64, ctx: u8[:]) {
    var exp: u8[>..] = [];
    ty_name(cx, chk, expected, exp);
    var fnd: u8[>..] = [];
    ty_name(cx, chk, found, fnd);
    var msg: u8[>..] = [];
    format(msg, "type mismatch (", ctx, "): expected ", exp, ", found ", fnd);
    let idx = diag_error(cx, "HAPL_TYPE_MISMATCH", msg);
    diag_span(cx, idx, file, start, end);
    diag_expected_found(cx, idx, exp, fnd);
}

fn def_name_is(cx: Cx&, id: i64, expected: u8[:]) -> bool {
    if id < 0 || id >= cx.nomdefs.len { return false; }
    return sym_text(cx, cx.nomdefs[id].name) == expected;
}

recursive fn unify_ctx(cx: Cx&, chk: Chk&, expected: i64, found: i64, file: i64, start: i64, end: i64, ctx: u8[:]) -> bool {
    let e = prune_ty(cx, chk, expected);
    let f = prune_ty(cx, chk, found);
    let ek = cx.ctys[e].kind;
    let fk = cx.ctys[f].kind;
    if ek == CT_ERROR || fk == CT_ERROR { return true; }
    if ek == CT_NOTHING || fk == CT_NOTHING { return true; }
    // Variable binding (either side).
    if ek == CT_VAR || fk == CT_VAR {
        var v = -1;
        var t = -1;
        if ek == CT_VAR {
            v = cx.ctys[e].a;
            t = f;
        } else {
            v = cx.ctys[f].a;
            t = e;
        }
        if cx.ctys[t].kind == CT_VAR && cx.ctys[t].a == v { return true; }
        if occurs_ty(cx, chk, v, t) {
            var ctx2: u8[>..] = [];
            format(ctx2, ctx, " (occurs check)");
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx2);
            return false;
        }
        if chk.numf[v] && !cty_is_numeric(cx, t) && cx.ctys[t].kind != CT_VAR {
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
            return false;
        }
        if chk.floatf[v] && cx.ctys[t].kind != CT_FLOAT && cx.ctys[t].kind != CT_VAR {
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
            return false;
        }
        if cx.ctys[t].kind == CT_VAR {
            let v2 = cx.ctys[t].a;
            if chk.numf[v] { chk.numf[v2] = true; }
            if chk.floatf[v] { chk.floatf[v2] = true; }
        }
        chk.subst[v] = t;
        return true;
    }
    if ek == CT_FN && fk == CT_FN {
        let te = cx.ctys[e];
        let tf = cx.ctys[f];
        if te.kidn != tf.kidn {
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
            return false;
        }
        var ok = true;
        var ca = te.kid0;
        var cb = tf.kid0;
        while ca >= 0 {
            if !unify_ctx(cx, chk, cx.kids[ca].v, cx.kids[cb].v, file, start, end, ctx) { ok = false; }
            ca = cx.kids[ca].next;
            cb = cx.kids[cb].next;
        }
        if !unify_ctx(cx, chk, te.a, tf.a, file, start, end, ctx) { ok = false; }
        return ok;
    }
    if ek == CT_TUPLE && fk == CT_TUPLE {
        let te = cx.ctys[e];
        let tf = cx.ctys[f];
        if te.kidn != tf.kidn {
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
            return false;
        }
        var ok = true;
        var ca = te.kid0;
        var cb = tf.kid0;
        while ca >= 0 {
            if !unify_ctx(cx, chk, cx.kids[ca].v, cx.kids[cb].v, file, start, end, ctx) { ok = false; }
            ca = cx.kids[ca].next;
            cb = cx.kids[cb].next;
        }
        return ok;
    }
    if (ek == CT_SLICE && fk == CT_SLICE) || (ek == CT_INOUT && fk == CT_INOUT) {
        return unify_ctx(cx, chk, cx.ctys[e].a, cx.ctys[f].a, file, start, end, ctx);
    }
    if (ek == CT_SLICE && fk == CT_ARRAY) || (ek == CT_ARRAY && fk == CT_SLICE) {
        let ea = if ek == CT_SLICE { cx.ctys[e].a } else { cx.ctys[f].a };
        let eb = if ek == CT_SLICE { cx.ctys[f].a } else { cx.ctys[e].a };
        return unify_ctx(cx, chk, ea, eb, file, start, end, ctx);
    }
    if (ek == CT_SLICE && fk == CT_NOMINAL) || (ek == CT_NOMINAL && fk == CT_SLICE) {
        let nom = if ek == CT_NOMINAL { e } else { f };
        let tn = cx.ctys[nom];
        if def_name_is(cx, tn.a, "Vec") && tn.kidn == 1 {
            let elem = cx.kids[tn.kid0].v;
            let sl = if ek == CT_SLICE { cx.ctys[e].a } else { cx.ctys[f].a };
            return unify_ctx(cx, chk, sl, elem, file, start, end, ctx);
        }
        chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
        return false;
    }
    if ek == CT_ARRAY && fk == CT_ARRAY {
        let na = cx.ctys[e].b;
        let nb = cx.ctys[f].b;
        if na >= 0 && nb >= 0 && na != nb {
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
            return false;
        }
        return unify_ctx(cx, chk, cx.ctys[e].a, cx.ctys[f].a, file, start, end, ctx);
    }
    if ek == CT_PTR && fk == CT_PTR {
        if cx.ctys[e].a != cx.ctys[f].a {
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
            return false;
        }
        return unify_ctx(cx, chk, cx.ctys[e].b, cx.ctys[f].b, file, start, end, ctx);
    }
    if ek == CT_NOMINAL && fk == CT_NOMINAL {
        let te = cx.ctys[e];
        let tf = cx.ctys[f];
        if te.a != tf.a || te.kidn != tf.kidn {
            chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
            return false;
        }
        var ok = true;
        var ca = te.kid0;
        var cb = tf.kid0;
        while ca >= 0 {
            if !unify_ctx(cx, chk, cx.kids[ca].v, cx.kids[cb].v, file, start, end, ctx) { ok = false; }
            ca = cx.kids[ca].next;
            cb = cx.kids[cb].next;
        }
        return ok;
    }
    if ek == CT_PARAM && fk == CT_PARAM && cx.ctys[e].a == cx.ctys[f].a {
        return true;
    }
    if ty_struct_eq(cx, e, f) { return true; }
    chk_err_mismatch(cx, chk, expected, found, file, start, end, ctx);
    return false;
}

fn unify_ty(cx: Cx&, chk: Chk&, expected: i64, found: i64, file: i64, start: i64, end: i64) -> bool {
    return unify_ctx(cx, chk, expected, found, file, start, end, "type mismatch");
}

recursive fn default_unresolved(cx: Cx&, chk: Chk&, ty: i64) {
    let p = prune_ty(cx, chk, ty);
    let t = cx.ctys[p];
    if t.kind == CT_VAR {
        let v = t.a;
        if chk.numf[v] {
            chk.subst[v] = cty_int64(cx);
        } else if chk.floatf[v] {
            chk.subst[v] = cty_float64(cx);
        } else {
            chk.subst[v] = cty_error(cx);
        }
        return;
    }
    if t.kind == CT_FN {
        var cur = t.kid0;
        while cur >= 0 {
            default_unresolved(cx, chk, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        default_unresolved(cx, chk, t.a);
        return;
    }
    if t.kind == CT_TUPLE || t.kind == CT_NOMINAL {
        var cur = t.kid0;
        while cur >= 0 {
            default_unresolved(cx, chk, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if t.kind == CT_SLICE || t.kind == CT_INOUT || t.kind == CT_ARRAY {
        default_unresolved(cx, chk, t.a);
        return;
    }
    if t.kind == CT_PTR {
        default_unresolved(cx, chk, t.b);
    }
}

fn find_or_create_imported(cx: Cx&, chk: Chk&, name: i64, file: i64, start: i64, end: i64) -> i64 {
    let got = chk.def_by_name.get(name);
    if got { return got; }
    let id = cx.nomdefs.len;
    cx.nomdefs.push(NomDef {
        name:         name, par0: -1, parn: 0, kind: NK_IMPORTED,
        file:         file, start: start, end: end,
        defined_here: false, module_file: -1, conf0: 0, confn: 0,
        a:            -1, b: 0, c: 0, d: 0,
    });
    chk.def_by_name.insert(name, id);
    return id;
}

fn special_symbols(cx: Cx&, chk: Chk&) {
    chk.sp_result = sym_intern(cx, "Result");
    chk.sp_optional = sym_intern(cx, "Optional");
    chk.sp_ordering = sym_intern(cx, "Ordering");
    chk.sp_validation_error = sym_intern(cx, "ValidationError");
    chk.sp_cstring = sym_intern(cx, "CString");
    chk.sp_vec = sym_intern(cx, "Vec");
    chk.sp_t = sym_intern(cx, "T");
    chk.sp_e = sym_intern(cx, "E");
    chk.sp_ok = sym_intern(cx, "Ok");
    chk.sp_err = sym_intern(cx, "Err");
    chk.sp_some = sym_intern(cx, "Some");
    chk.sp_none = sym_intern(cx, "None");
    chk.sp_less = sym_intern(cx, "Less");
    chk.sp_equal = sym_intern(cx, "Equal");
    chk.sp_greater = sym_intern(cx, "Greater");
}

fn nom_push_variant(cx: Cx&, name: i64, payload: i64, a: i64, b: i64) {
    cx.nomvariants.push(NomVariant { name: name, payload: payload, a: a, b: b });
}

fn seed_builtins(cx: Cx&, chk: Chk&, dummy_file: i64, dummy_start: i64, dummy_end: i64) {
    // Result[T, E]
    chk.result_def = cx.nomdefs.len;
    var khead = -1;
    var ktail = -1;
    kid_add(cx, khead, ktail, chk.sp_t);
    kid_add(cx, khead, ktail, chk.sp_e);
    cx.nomdefs.push(NomDef {
        name:         chk.sp_result, par0: khead, parn: 2, kind: NK_BUILTIN_ENUM,
        file:         dummy_file, start: dummy_start, end: dummy_end,
        defined_here: false, module_file: -1, conf0: 0, confn: 0,
        a:            cx.nomvariants.len, b: 2, c: 0, d: 0,
    });
    {
        var h1 = -1;
        var t1 = -1;
        let pt = cty_mk(cx, CT_PARAM, chk.sp_t, 0);
        kid_add(cx, h1, t1, pt);
        nom_push_variant(cx, chk.sp_ok, 1, h1, 1);
    }
    {
        var h2 = -1;
        var t2 = -1;
        let pe = cty_mk(cx, CT_PARAM, chk.sp_e, 0);
        kid_add(cx, h2, t2, pe);
        nom_push_variant(cx, chk.sp_err, 1, h2, 1);
    }
    chk.def_by_name.insert(chk.sp_result, chk.result_def);
    // Optional[T]
    chk.optional_def = cx.nomdefs.len;
    var oh = -1;
    var ot = -1;
    kid_add(cx, oh, ot, chk.sp_t);
    cx.nomdefs.push(NomDef {
        name:         chk.sp_optional, par0: oh, parn: 1, kind: NK_BUILTIN_ENUM,
        file:         dummy_file, start: dummy_start, end: dummy_end,
        defined_here: false, module_file: -1, conf0: 0, confn: 0,
        a:            cx.nomvariants.len, b: 2, c: 0, d: 0,
    });
    {
        var h3 = -1;
        var t3 = -1;
        let pt2 = cty_mk(cx, CT_PARAM, chk.sp_t, 0);
        kid_add(cx, h3, t3, pt2);
        nom_push_variant(cx, chk.sp_some, 1, h3, 1);
    }
    nom_push_variant(cx, chk.sp_none, 0, -1, 0);
    chk.def_by_name.insert(chk.sp_optional, chk.optional_def);
    // Ordering
    let ord_id = cx.nomdefs.len;
    cx.nomdefs.push(NomDef {
        name:         chk.sp_ordering, par0: -1, parn: 0, kind: NK_BUILTIN_ENUM,
        file:         dummy_file, start: dummy_start, end: dummy_end,
        defined_here: false, module_file: -1, conf0: 0, confn: 0,
        a:            cx.nomvariants.len, b: 3, c: 0, d: 0,
    });
    nom_push_variant(cx, chk.sp_less, 0, -1, 0);
    nom_push_variant(cx, chk.sp_equal, 0, -1, 0);
    nom_push_variant(cx, chk.sp_greater, 0, -1, 0);
    chk.def_by_name.insert(chk.sp_ordering, ord_id);
    // ValidationError / CString stubs
    chk.validation_error_def = cx.nomdefs.len;
    cx.nomdefs.push(NomDef {
        name:         chk.sp_validation_error, par0: -1, parn: 0, kind: NK_IMPORTED,
        file:         dummy_file, start: dummy_start, end: dummy_end,
        defined_here: false, module_file: -1, conf0: 0, confn: 0,
        a:            -1, b: 0, c: 0, d: 0,
    });
    chk.def_by_name.insert(chk.sp_validation_error, chk.validation_error_def);
    chk.cstring_def = cx.nomdefs.len;
    cx.nomdefs.push(NomDef {
        name:         chk.sp_cstring, par0: -1, parn: 0, kind: NK_IMPORTED,
        file:         dummy_file, start: dummy_start, end: dummy_end,
        defined_here: false, module_file: -1, conf0: 0, confn: 0,
        a:            -1, b: 0, c: 0, d: 0,
    });
    chk.def_by_name.insert(chk.sp_cstring, chk.cstring_def);
    chk.vec_def = find_or_create_imported(cx, chk, chk.sp_vec, dummy_file, dummy_start, dummy_end);
}

fn result_type(cx: Cx&, chk: Chk&, ok: i64, err: i64) -> i64 {
    var khead = -1;
    var ktail = -1;
    kid_add(cx, khead, ktail, ok);
    kid_add(cx, khead, ktail, err);
    let idx = cty_mk(cx, CT_NOMINAL, chk.result_def, 0);
    cx.ctys[idx].kid0 = khead;
    cx.ctys[idx].kidn = 2;
    return idx;
}

fn tp_contains(chk: Chk&, sym: i64) -> bool {
    var i = 0;
    while i < chk.tp_syms.len {
        if chk.tp_syms[i] == sym { return true; }
        i += 1;
    }
    return false;
}

recursive fn resolve_type_expr(cx: Cx&, chk: Chk&, te: i64) -> i64 {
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
        if n == "Self" {
            if chk.current_self >= 0 {
                let def = cx.nomdefs[chk.current_self];
                var khead = -1;
                var ktail = -1;
                var kn = 0;
                var cur = def.par0;
                while cur >= 0 {
                    let p = cty_mk(cx, CT_PARAM, cx.kids[cur].v, 0);
                    kid_add(cx, khead, ktail, p);
                    kn += 1;
                    cur = cx.kids[cur].next;
                }
                let idx = cty_mk(cx, CT_NOMINAL, chk.current_self, 0);
                cx.ctys[idx].kid0 = khead;
                cx.ctys[idx].kidn = kn;
                return idx;
            }
        }
        if tp_contains(chk, t.a) {
            return cty_mk(cx, CT_PARAM, t.a, 0);
        }
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let a = resolve_type_expr(cx, chk, cx.kids[cur].v);
            kid_add(cx, khead, ktail, a);
            kn += 1;
            cur = cx.kids[cur].next;
        }
        let id = find_or_create_imported(cx, chk, t.a, t.file, t.start, t.end);
        let idx = cty_mk(cx, CT_NOMINAL, id, 0);
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if t.kind == TY_FN {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let p = resolve_type_expr(cx, chk, cx.fnpts[cur].ty);
            kid_add(cx, khead, ktail, p);
            kn += 1;
            cur = cx.fnpts[cur].next;
        }
        let r = resolve_type_expr(cx, chk, t.a);
        let idx = cty_mk(cx, CT_FN, r, 0);
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if t.kind == TY_TUPLE {
        if t.kidn == 0 { return cty_void(cx); }
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let p = resolve_type_expr(cx, chk, cx.kids[cur].v);
            kid_add(cx, khead, ktail, p);
            kn += 1;
            cur = cx.kids[cur].next;
        }
        let idx = cty_mk(cx, CT_TUPLE, -1, 0);
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if t.kind == TY_SLICE {
        return cty_mk(cx, CT_SLICE, resolve_type_expr(cx, chk, t.a), 0);
    }
    if t.kind == TY_ARRAY {
        let et = resolve_type_expr(cx, chk, t.a);
        var n = -1;
        let len_expr = cx.exprs[t.b];
        if len_expr.kind == EK_INTLIT {
            let v, ok = parse_u64_lit_clean(arena_slice(len_expr.a, len_expr.b));
            if ok { n = v; }
        }
        return cty_mk(cx, CT_ARRAY, et, n);
    }
    if t.kind == TY_POINTER {
        return cty_mk(cx, CT_PTR, t.a, resolve_type_expr(cx, chk, t.b));
    }
    // TY_INOUT
    return cty_mk(cx, CT_INOUT, resolve_type_expr(cx, chk, t.a), 0);
}

fn parse_u64_lit_clean(raw: u8[:]) -> i64, bool {
    var out: u8[>..] = [];
    for c in raw {
        if c != '_' { out.push(c); }
    }
    return parse_u64_lit(out);
}

// Generic params of a decl as BoundEnt range; returns (start, count).
// Bound resolution mirrors generic_params_of (Named bounds only).
fn generic_params_of(cx: Cx&, chk: Chk&, decl: i64) -> i64, i64 {
    let d = cx.decls[decl];
    let start0 = cx.bounds.len;
    var i = d.tp0;
    while i < d.tp0 + d.tpn {
        let tp = cx.tparams[i];
        var iface = -1;
        var arg0 = -1;
        var argn = 0;
        if tp.bound >= 0 {
            let bt = cx.tys[tp.bound];
            if bt.kind == TY_NAMED {
                iface = bt.a;
                let resolved = resolve_type_expr(cx, chk, tp.bound);
                if cx.ctys[resolved].kind == CT_NOMINAL {
                    arg0 = cx.ctys[resolved].kid0;
                    argn = cx.ctys[resolved].kidn;
                }
            }
        }
        cx.bounds.push(BoundEnt { param: tp.name, iface: iface, arg0: arg0, argn: argn });
        i += 1;
    }
    return start0, cx.bounds.len - start0;
}

fn sig_type(cx: Cx&, chk: Chk&, sig: i64) -> i64 {
    let s = cx.sigs[sig];
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var i = s.param0;
    while i < s.param0 + s.paramn {
        let p = cx.params[i];
        var pt = -1;
        if p.ty >= 0 {
            pt = resolve_type_expr(cx, chk, p.ty);
        } else {
            pt = fresh_var(cx, chk);
        }
        if p.inout { pt = cty_mk(cx, CT_INOUT, pt, 0); }
        kid_add(cx, khead, ktail, pt);
        kn += 1;
        i += 1;
    }
    let r = resolve_type_expr(cx, chk, s.ret);
    let idx = cty_mk(cx, CT_FN, r, 0);
    cx.ctys[idx].kid0 = khead;
    cx.ctys[idx].kidn = kn;
    return idx;
}

recursive fn const_eval_int_impl(cx: Cx&, chk: Chk&, e: i64) -> i64, bool {
    let x = cx.exprs[e];
    if x.kind == EK_INTLIT {
        return parse_i128_strict(arena_slice(x.a, x.b));
    }
    if x.kind == EK_BOOLLIT {
        if x.a == 1 { return 1, true; }
        return 0, true;
    }
    if x.kind == EK_UNOP {
        let v, ok = const_eval_int_impl(cx, chk, x.b);
        if !ok { return 0, false; }
        if x.a == UO_NEG { return -v, true; }
        if v == 0 { return 1, true; }
        return 0, true;
    }
    if x.kind == EK_BINOP {
        if x.a == BO_PIPE { return 0, false; }
        let l, lok = const_eval_int_impl(cx, chk, x.b);
        if !lok { return 0, false; }
        let r, rok = const_eval_int_impl(cx, chk, x.c);
        if !rok { return 0, false; }
        if x.a == BO_ADD { return l + r, true; }
        if x.a == BO_SUB { return l - r, true; }
        if x.a == BO_MUL { return l * r, true; }
        if x.a == BO_DIV {
            if r == 0 { return 0, false; }
            return l / r, true;
        }
        if x.a == BO_MOD {
            if r == 0 { return 0, false; }
            return l % r, true;
        }
        if x.a == BO_EQ { return bool_i64(l == r), true; }
        if x.a == BO_NOTEQ { return bool_i64(l != r), true; }
        if x.a == BO_LT { return bool_i64(l < r), true; }
        if x.a == BO_LTEQ { return bool_i64(l <= r), true; }
        if x.a == BO_GT { return bool_i64(l > r), true; }
        if x.a == BO_GTEQ { return bool_i64(l >= r), true; }
        if x.a == BO_AND { return bool_i64(l != 0 && r != 0), true; }
        if x.a == BO_OR { return bool_i64(l != 0 || r != 0), true; }
        return 0, false;
    }
    if x.kind == EK_CALL {
        let callee = cx.exprs[x.a];
        if callee.kind != EK_IDENT { return 0, false; }
        let name = sym_text(cx, callee.a);
        if name != "sizeof" && name != "alignof" && name != "offsetof" { return 0, false; }
        if x.kidn < 1 { return 0, false; }
        let arg0 = cx.callargs[x.kid0].expr;
        let aty = cx.expr_types.get(cx.exprs[arg0].id);
        if !aty { return 0, false; }
        let base_ty = prune_ty(cx, chk, aty);
        if contains_param_or_var(cx, base_ty) { return 0, false; }
        if name == "sizeof" {
            let sz, _al = layout_of(cx, base_ty);
            return sz, true;
        }
        if name == "alignof" {
            let _sz, al = layout_of(cx, base_ty);
            return al, true;
        }
        if x.kidn < 2 { return 0, false; }
        var a1 = x.kid0;
        var steps = 1;
        while steps > 0 {
            a1 = cx.callargs[a1].next;
            steps -= 1;
        }
        let m = cx.exprs[cx.callargs[a1].expr];
        if m.kind != EK_MEMBER { return 0, false; }
        let off = field_offset(cx, base_ty, sym_text(cx, m.b));
        if off < 0 { return 0, false; }
        return off, true;
    }
    return 0, false;
}

fn bool_i64(b: bool) -> i64 {
    if b { return 1; }
    return 0;
}

fn parse_i128_strict(raw: u8[:]) -> i64, bool {
    // Rust i128::from_str: optional sign, digits only ('_' rejected).
    var neg = false;
    var i = 0;
    if i < raw.len && (raw[i] == '-' || raw[i] == '+') {
        neg = raw[i] == '-';
        i += 1;
    }
    if i >= raw.len { return 0, false; }
    var v: i64 = 0;
    while i < raw.len {
        let c = raw[i];
        if c < '0' || c > '9' { return 0, false; }
        v = v * 10 + (c - '0');
        i += 1;
    }
    if neg { v = -v; }
    return v, true;
}

fn const_eval_bool(cx: Cx&, chk: Chk&, e: i64) -> bool, bool {
    let v, ok = const_eval_int_impl(cx, chk, e);
    if !ok { return false, false; }
    return v != 0, true;
}

// ---- registration + program checking ----

fn tp_clear(chk: Chk&) {
    while chk.tp_syms.len > 0 { chk.tp_syms.pop(); }
}

fn tp_set_decl_params(cx: Cx&, chk: Chk&, decl: i64) {
    tp_clear(chk);
    let d = cx.decls[decl];
    var i = d.tp0;
    while i < d.tp0 + d.tpn {
        chk.tp_syms.push(cx.tparams[i].name);
        i += 1;
    }
}

fn scope_push(chk: Chk&) {
    chk.scope_marks.push(chk.scope_syms.len);
}

fn scope_pop(chk: Chk&) {
    let m = chk.scope_marks.pop();
    while chk.scope_syms.len > m {
        chk.scope_syms.pop();
        chk.scope_tys.pop();
    }
}

fn bind_name(chk: Chk&, sym: i64, ty: i64) {
    if chk.scope_marks.len > 0 {
        chk.scope_syms.push(sym);
        chk.scope_tys.push(ty);
    }
}

fn lookup_local(chk: Chk&, sym: i64) -> i64 {
    var i = chk.scope_syms.len - 1;
    while i >= 0 {
        if chk.scope_syms[i] == sym { return chk.scope_tys[i]; }
        i -= 1;
    }
    return -1;
}

// Snapshot current bounds dict into cx.bounds appends; returns range.
fn bounds_snapshot(cx: Cx&, chk: Chk&) -> i64, i64 {
    let start0 = cx.bounds.len;
    chk.bounds.each() { k, v => cx.bounds.push(BoundEnt { param: k, iface: v.iface, arg0: v.arg0, argn: v.argn }); };
    return start0, cx.bounds.len - start0;
}

fn bounds_install(cx: Cx&, chk: Chk&, start0: i64, count: i64) {
    chk.bounds.clear();
    var i = start0;
    while i < start0 + count {
        let b = cx.bounds[i];
        if b.iface >= 0 {
            chk.bounds.insert(b.param, BoundInfo { iface: b.iface, arg0: b.arg0, argn: b.argn });
        }
        i += 1;
    }
}

fn check_program(cx: Cx&, chk: Chk&) {
    // dummy span: first decl's span, else (0,0,0)
    var dummy_file = 0;
    var dummy_start = 0;
    var dummy_end = 0;
    var ii = 0;
    while ii < cx.items.len {
        if cx.items[ii].kind == 1 {
            let d = cx.decls[cx.items[ii].a];
            dummy_file = d.file;
            dummy_start = d.start;
            dummy_end = d.end;
            break;
        }
        ii += 1;
    }
    seed_builtins(cx, chk, dummy_file, dummy_start, dummy_end);
    // Pass 1: register nominal def names.
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            if !chk.def_by_name.get(d.name) {
                let id = cx.nomdefs.len;
                chk.def_by_name.insert(d.name, id);
                var khead = -1;
                var ktail = -1;
                var kn = 0;
                var j = d.tp0;
                while j < d.tp0 + d.tpn {
                    kid_add(cx, khead, ktail, cx.tparams[j].name);
                    kn += 1;
                    j += 1;
                }
                cx.nomdefs.push(NomDef {
                    name:         d.name, par0: khead, parn: kn, kind: NK_IMPORTED,
                    file:         d.file, start: d.nstart, end: d.nend,
                    defined_here: true, module_file: d.file, conf0: 0, confn: 0,
                    a:            -1, b: 0, c: 0, d: 0,
                });
            }
        }
        ii += 1;
    }
    // Pass 2: resolve nominal kinds + value signatures.
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind != 1 { ii += 1; continue; }
        let decl = item.a;
        let d = cx.decls[decl];
        tp_set_decl_params(cx, chk, decl);
        let got_self = chk.def_by_name.get(d.name);
        var self_id = -1;
        if got_self { self_id = got_self; }
        chk.current_self = self_id;
        if d.rhs == RHS_OPAQUE {
            let repr_ty = resolve_type_expr(cx, chk, d.a);
            let op_start = cx.opsigs.len;
            var j = d.b;
            while j < d.b + d.c {
                let op = cx.ops[j];
                let oty = resolve_type_expr(cx, chk, op.ty);
                if cx.ctys[oty].kind == CT_FN {
                    cx.opsigs.push(OpSig {
                        op_off: op.op_off, op_len: op.op_len,
                        par0:   cx.ctys[oty].kid0, parn: cx.ctys[oty].kidn,
                        ret:    cx.ctys[oty].a, has_custom: op.impl_expr >= 0,
                        file:   op.file, start: op.start, end: op.end,
                    });
                } else {
                    var msg: u8[>..] = [];
                    format(msg, "operator '", arena_slice(op.op_off, op.op_len), "' entry must have a function type (args) -> Ret");
                    chk_err(cx, "HAPL_TYPE_BAD_OPERATOR_SIG", msg, op.file, op.start, op.end);
                }
                j += 1;
            }
            var has_contracts = false;
            var cc = d.d;
            while cc < d.d + d.e {
                let ck = cx.contracts[cc].kind;
                if ck == CK_ENSURES || ck == CK_INVARIANT { has_contracts = true; }
                cc += 1;
            }
            if self_id >= 0 {
                var oi = op_start;
                while oi < cx.opsigs.len {
                    let os = cx.opsigs[oi];
                    cx.rtops.push(RtOp { owner: self_id, op_off: os.op_off, op_len: os.op_len, par0: os.par0, parn: os.parn, ret: os.ret });
                    oi += 1;
                }
                cx.nomdefs[self_id].kind = NK_OPAQUE;
                cx.nomdefs[self_id].a = repr_ty;
                cx.nomdefs[self_id].b = op_start;
                cx.nomdefs[self_id].c = cx.opsigs.len - op_start;
                if has_contracts { cx.nomdefs[self_id].d = 1; }
                else { cx.nomdefs[self_id].d = 0; }
            }
        } else if d.rhs == RHS_STRUCT {
            let f_start = cx.nomfields.len;
            var j = d.a;
            while j < d.a + d.b {
                let f = cx.fdecls[j];
                let rt = resolve_type_expr(cx, chk, f.ty);
                cx.nomfields.push(NomField { name: f.name, ty: rt });
                j += 1;
            }
            if self_id >= 0 {
                cx.nomdefs[self_id].kind = NK_STRUCT;
                cx.nomdefs[self_id].a = f_start;
                cx.nomdefs[self_id].b = cx.nomfields.len - f_start;
            }
        } else if d.rhs == RHS_ENUM {
            let v_start = cx.nomvariants.len;
            var j = d.a;
            while j < d.a + d.b {
                let v = cx.variants[j];
                if v.payload == 1 {
                    var khead = -1;
                    var ktail = -1;
                    var kn = 0;
                    var cur = v.a;
                    while cur >= 0 {
                        let rt = resolve_type_expr(cx, chk, cx.kids[cur].v);
                        kid_add(cx, khead, ktail, rt);
                        kn += 1;
                        cur = cx.kids[cur].next;
                    }
                    cx.nomvariants.push(NomVariant { name: v.name, payload: 1, a: khead, b: kn });
                } else if v.payload == 2 {
                    let f_start = cx.nomfields.len;
                    var fj = v.a;
                    while fj < v.a + v.b {
                        let f = cx.fdecls[fj];
                        let rt = resolve_type_expr(cx, chk, f.ty);
                        cx.nomfields.push(NomField { name: f.name, ty: rt });
                        fj += 1;
                    }
                    cx.nomvariants.push(NomVariant { name: v.name, payload: 2, a: f_start, b: cx.nomfields.len - f_start });
                } else {
                    cx.nomvariants.push(NomVariant { name: v.name, payload: 0, a: -1, b: 0 });
                }
                j += 1;
            }
            if self_id >= 0 {
                cx.nomdefs[self_id].kind = NK_ENUM;
                cx.nomdefs[self_id].a = v_start;
                cx.nomdefs[self_id].b = cx.nomvariants.len - v_start;
            }
        } else if d.rhs == RHS_INTERFACE {
            let m_start = cx.nommethods.len;
            var j = d.a;
            while j < d.a + d.b {
                let m = cx.mdecls[j];
                let rt = resolve_type_expr(cx, chk, m.ty);
                cx.nommethods.push(NomMethod { name: m.name, ty: rt });
                j += 1;
            }
            if self_id >= 0 {
                cx.nomdefs[self_id].kind = NK_INTERFACE;
                cx.nomdefs[self_id].a = m_start;
                cx.nomdefs[self_id].b = cx.nommethods.len - m_start;
            }
        } else if d.rhs == RHS_FUNCTION {
            let fty = sig_type(cx, chk, d.a);
            let gp0, gpn = generic_params_of(cx, chk, decl);
            cx.values.insert(d.name, ValueSig { ty: fty, gp0: gp0, gpn: gpn });
        } else if d.rhs == RHS_EXTERN {
            let fty = sig_type(cx, chk, d.c);
            let gp0, gpn = generic_params_of(cx, chk, decl);
            cx.values.insert(d.name, ValueSig { ty: fty, gp0: gp0, gpn: gpn });
        } else if d.rhs == RHS_VALUE {
            let vty = resolve_type_expr(cx, chk, d.a);
            let gp0, gpn = generic_params_of(cx, chk, decl);
            cx.values.insert(d.name, ValueSig { ty: vty, gp0: gp0, gpn: gpn });
        }
        // conformances + method impls for this type
        if self_id >= 0 {
            let conf_start = cx.confs.len;
            var conf_count = 0;
            var cur = d.conf0;
            while cur >= 0 {
                let ct = cx.kids[cur].v;
                let ct_ty = cx.tys[ct];
                let resolved = resolve_type_expr(cx, chk, ct);
                if cx.ctys[resolved].kind == CT_NOMINAL {
                    let iface_id = cx.ctys[resolved].a;
                    var is_iface = false;
                    if iface_id >= 0 && iface_id < cx.nomdefs.len {
                        let ik = cx.nomdefs[iface_id].kind;
                        if ik == NK_INTERFACE || ik == NK_IMPORTED { is_iface = true; }
                    }
                    if is_iface {
                        var dup = false;
                        var cj = conf_start;
                        while cj < conf_start + conf_count {
                            if cx.confs[cj].def_id == iface_id { dup = true; }
                            cj += 1;
                        }
                        if !dup {
                            cx.confs.push(ConfEnt { def_id: iface_id, arg0: cx.ctys[resolved].kid0, argn: cx.ctys[resolved].kidn });
                            conf_count += 1;
                        }
                    } else {
                        var msg: u8[>..] = [];
                        var tn:  u8[>..] = [];
                        ty_name(cx, chk, resolved, tn);
                        format(msg, "'", tn, "' is not an interface type");
                        chk_err(cx, "HAPL_TYPE_CONFORMANCE_NOT_INTERFACE", msg, ct_ty.file, ct_ty.start, ct_ty.end);
                    }
                } else {
                    chk_err(cx, "HAPL_TYPE_CONFORMANCE_NOT_INTERFACE", "conformance target must be an interface type", ct_ty.file, ct_ty.start, ct_ty.end);
                }
                cur = cx.kids[cur].next;
            }
            cx.nomdefs[self_id].conf0 = conf_start;
            cx.nomdefs[self_id].confn = conf_count;
            var j = d.meth0;
            while j < d.meth0 + d.methn {
                let m = cx.methods[j];
                var khead = -1;
                var ktail = -1;
                var kn = 0;
                var pi = m.param0;
                while pi < m.param0 + m.paramn {
                    let prm = cx.params[pi];
                    var pt = -1;
                    if prm.ty >= 0 {
                        pt = resolve_type_expr(cx, chk, prm.ty);
                    } else {
                        pt = fresh_var(cx, chk);
                    }
                    if prm.inout { pt = cty_mk(cx, CT_INOUT, pt, 0); }
                    kid_add(cx, khead, ktail, pt);
                    kn += 1;
                    pi += 1;
                }
                var ret_t = -1;
                if m.ret >= 0 {
                    ret_t = resolve_type_expr(cx, chk, m.ret);
                } else {
                    ret_t = fresh_var(cx, chk);
                }
                let sig = cty_mk(cx, CT_FN, ret_t, 0);
                cx.ctys[sig].kid0 = khead;
                cx.ctys[sig].kidn = kn;
                cx.mimpls.push(MImpl { def_id: self_id, name: m.name, sig: sig, file: d.file, start: m.nstart, end: m.nend });
                j += 1;
            }
        }
        tp_clear(chk);
        chk.current_self = -1;
        ii += 1;
    }
    // Pass 3: bodies / initializers / static asserts.
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            check_decl_body(cx, chk, item.a);
        } else if item.kind == 2 {
            let e = cx.exprs[item.a];
            let bool_ty = cty_bool(cx);
            let t = check_expr(cx, chk, item.a, bool_ty);
            unify_ty(cx, chk, bool_ty, t, e.file, e.start, e.end);
            let bv, bok = const_eval_bool(cx, chk, item.a);
            if bok && !bv {
                var msg: u8[>..] = [];
                format(msg, "static_assert failed: ", arena_slice(item.b, item.c));
                chk_err(cx, "HAPL_STATIC_ASSERT_FAILED", msg, e.file, e.start, e.end);
            }
        }
        ii += 1;
    }
}

fn check_decl_body(cx: Cx&, chk: Chk&, decl: i64) {
    let d = cx.decls[decl];
    if d.thread_local && d.rhs != RHS_VALUE {
        chk_err(cx, "HAPL_TLS_BAD_DECLARATION", "thread_local is only supported on value declarations in v1", d.file, d.start, d.end);
    }
    let saved_module = chk.current_module;
    chk.current_module = d.file;
    tp_set_decl_params(cx, chk, decl);
    let snap0, snapn = bounds_snapshot(cx, chk);
    let gp0, gpn = generic_params_of(cx, chk, decl);
    bounds_install(cx, chk, gp0, gpn);
    if d.rhs == RHS_FUNCTION {
        var sig_ty = -1;
        let got = cx.values.get(d.name);
        if got { sig_ty = got.ty; }
        else { sig_ty = cty_error(cx); }
        var par_head = -1;
        var parn = 0;
        var ret_ty = -1;
        if sig_ty >= 0 && cx.ctys[sig_ty].kind == CT_FN {
            par_head = cx.ctys[sig_ty].kid0;
            parn = cx.ctys[sig_ty].kidn;
            ret_ty = cx.ctys[sig_ty].a;
        } else {
            ret_ty = cty_error(cx);
        }
        let sig = cx.sigs[d.a];
        scope_push(chk);
        var ci = 0;
        var cur = par_head;
        var pi = sig.param0;
        while ci < parn && pi < sig.param0 + sig.paramn {
            bind_name(chk, cx.params[pi].name, strip_inout(cx, cx.kids[cur].v));
            ci += 1;
            cur = cx.kids[cur].next;
            pi += 1;
        }
        chk.fn_ret.push(ret_ty);
        let body_ty = check_block(cx, chk, d.d, ret_ty);
        chk.fn_ret.pop();
        let b = cx.blocks[d.d];
        unify_ctx(cx, chk, ret_ty, body_ty, b.file, b.start, b.end, "function return type");
        default_unresolved(cx, chk, sig_ty);
        scope_pop(chk);
    } else if d.rhs == RHS_VALUE {
        var declared = -1;
        let got2 = cx.values.get(d.name);
        if got2 { declared = got2.ty; }
        else { declared = cty_error(cx); }
        let ve = cx.exprs[d.b];
        let t = check_expr(cx, chk, d.b, declared);
        unify_ctx(cx, chk, declared, t, ve.file, ve.start, ve.end, "value declaration type");
        default_unresolved(cx, chk, declared);
    } else if d.rhs == RHS_OPAQUE {
        var j = d.b;
        while j < d.b + d.c {
            let op = cx.ops[j];
            if op.impl_expr >= 0 {
                let sig = resolve_type_expr(cx, chk, op.ty);
                let ie = cx.exprs[op.impl_expr];
                let t = check_expr(cx, chk, op.impl_expr, sig);
                unify_ctx(cx, chk, sig, t, ie.file, ie.start, ie.end, "operator implementation type");
            }
            j += 1;
        }
    }
    // method bodies declared on this type
    var got_def = -1;
    {
        let gd = chk.def_by_name.get(d.name);
        if gd { got_def = gd; }
    }
    if got_def >= 0 {
        var j = d.meth0;
        while j < d.meth0 + d.methn {
            let m = cx.methods[j];
            var msig = -1;
            var mi = 0;
            while mi < cx.mimpls.len {
                if cx.mimpls[mi].def_id == got_def && cx.mimpls[mi].name == m.name {
                    msig = cx.mimpls[mi].sig;
                    break;
                }
                mi += 1;
            }
            if msig >= 0 && cx.ctys[msig].kind == CT_FN {
                let par_head = cx.ctys[msig].kid0;
                let parn = cx.ctys[msig].kidn;
                let ret_ty = cx.ctys[msig].a;
                scope_push(chk);
                var ci = 0;
                var cur = par_head;
                var pi = m.param0;
                while ci < parn && pi < m.param0 + m.paramn {
                    bind_name(chk, cx.params[pi].name, strip_inout(cx, cx.kids[cur].v));
                    ci += 1;
                    cur = cx.kids[cur].next;
                    pi += 1;
                }
                chk.fn_ret.push(ret_ty);
                if m.body_expr >= 0 {
                    let be = cx.exprs[m.body_expr];
                    let bt = check_expr(cx, chk, m.body_expr, ret_ty);
                    unify_ctx(cx, chk, ret_ty, bt, be.file, be.start, be.end, "method return type");
                } else if m.body_block >= 0 {
                    let bt = check_block(cx, chk, m.body_block, ret_ty);
                    let b = cx.blocks[m.body_block];
                    unify_ctx(cx, chk, ret_ty, bt, b.file, b.start, b.end, "method return type");
                }
                chk.fn_ret.pop();
                scope_pop(chk);
            }
            j += 1;
        }
    }
    bounds_install(cx, chk, snap0, snapn);
    tp_clear(chk);
    chk.current_module = saved_module;
}

recursive fn check_block(cx: Cx&, chk: Chk&, blk: i64, expected: i64) -> i64 {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        check_stmt(cx, chk, cur);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 {
        return check_expr(cx, chk, fe, expected);
    }
    var has_return = false;
    var c2 = cx.blocks[blk].stmt0;
    while c2 >= 0 {
        if cx.stmts[c2].kind == ST_RETURN { has_return = true; }
        c2 = cx.stmts[c2].next;
    }
    if has_return { return cty_nothing(cx); }
    return cty_void(cx);
}

recursive fn check_block_scoped(cx: Cx&, chk: Chk&, blk: i64, expected: i64) -> i64 {
    scope_push(chk);
    let t = check_block(cx, chk, blk, expected);
    scope_pop(chk);
    return t;
}

recursive fn check_stmt(cx: Cx&, chk: Chk&, stmt: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        var ann = -1;
        if s.c >= 0 { ann = resolve_type_expr(cx, chk, s.c); }
        let ve = cx.exprs[s.d];
        let vt = check_expr(cx, chk, s.d, ann);
        if ann >= 0 {
            unify_ctx(cx, chk, ann, vt, ve.file, ve.start, ve.end, "bind annotation");
            check_pattern(cx, chk, s.b, ann);
        } else {
            check_pattern(cx, chk, s.b, vt);
        }
        return;
    }
    if s.kind == ST_ASSIGN {
        let tt = check_expr(cx, chk, s.a, -1);
        let ve = cx.exprs[s.c];
        let te = cx.exprs[s.a];
        let vt = check_expr(cx, chk, s.c, tt);
        if s.b != AO_EQ {
            var binop = BO_ADD;
            if s.b == AO_ADDEQ { binop = BO_ADD; }
            else if s.b == AO_SUBEQ { binop = BO_SUB; }
            else if s.b == AO_MULEQ { binop = BO_MUL; }
            else if s.b == AO_DIVEQ { binop = BO_DIV; }
            else if s.b == AO_MODEQ { binop = BO_MOD; }
            let found = check_binop_types(cx, chk, binop, tt, vt, te.file, te.start, te.end);
            unify_ctx(cx, chk, tt, found, te.file, te.start, te.end, "assignment result");
        } else {
            unify_ctx(cx, chk, tt, vt, ve.file, ve.start, ve.end, "assignment type");
        }
        return;
    }
    if s.kind == ST_RETURN {
        var expected = -1;
        if chk.fn_ret.len > 0 { expected = chk.fn_ret[chk.fn_ret.len - 1]; }
        if s.a >= 0 {
            let ve = cx.exprs[s.a];
            let t = check_expr(cx, chk, s.a, expected);
            if expected >= 0 {
                unify_ctx(cx, chk, expected, t, ve.file, ve.start, ve.end, "return type");
            }
        } else if expected >= 0 {
            let void_ty = cty_void(cx);
            unify_ctx(cx, chk, expected, void_ty, s.file, s.start, s.end, "return type");
        }
        return;
    }
    if s.kind == ST_BREAK {
        if chk.loop_depth == 0 {
            chk_err(cx, "HAPL_TYPE_BREAK_OUTSIDE_LOOP", "'break' outside a loop", s.file, s.start, s.end);
        }
        return;
    }
    if s.kind == ST_CONTINUE {
        if chk.loop_depth == 0 {
            chk_err(cx, "HAPL_TYPE_CONTINUE_OUTSIDE_LOOP", "'continue' outside a loop", s.file, s.start, s.end);
        }
        return;
    }
    // ST_EXPR
    check_expr(cx, chk, s.a, -1);
}

recursive fn check_pattern(cx: Cx&, chk: Chk&, pat: i64, scrut_in: i64) {
    let scrut = prune_ty(cx, chk, scrut_in);
    let p = cx.pats[pat];
    if p.kind == PK_WILDCARD { return; }
    if p.kind == PK_BINDER {
        bind_name(chk, p.a, scrut);
        return;
    }
    if p.kind == PK_INTLIT {
        let v = fresh_numeric_var(cx, chk);
        unify_ctx(cx, chk, scrut, v, p.file, p.start, p.end, "integer pattern");
        return;
    }
    if p.kind == PK_FLOATLIT {
        let v = fresh_float_var(cx, chk);
        unify_ctx(cx, chk, scrut, v, p.file, p.start, p.end, "float pattern");
        return;
    }
    if p.kind == PK_STRLIT {
        let st = cty_str(cx);
        unify_ctx(cx, chk, scrut, st, p.file, p.start, p.end, "string pattern");
        return;
    }
    if p.kind == PK_CHARLIT {
        let ct = cty_char(cx);
        unify_ctx(cx, chk, scrut, ct, p.file, p.start, p.end, "char pattern");
        return;
    }
    if p.kind == PK_BOOLLIT {
        let bt = cty_bool(cx);
        unify_ctx(cx, chk, scrut, bt, p.file, p.start, p.end, "bool pattern");
        return;
    }
    if p.kind == PK_VARIANT {
        let sk = cx.ctys[scrut].kind;
        if sk == CT_ERROR {
            var cur = p.kid0;
            let et = cty_error(cx);
            while cur >= 0 {
                check_pattern(cx, chk, cx.kids[cur].v, et);
                cur = cx.kids[cur].next;
            }
            return;
        }
        if sk != CT_NOMINAL {
            {
                var msg: u8[>..] = [];
                var tn:  u8[>..] = [];
                ty_name(cx, chk, scrut, tn);
                format(msg, "pattern '", sym_text(cx, p.a), "' requires an enum scrutinee, found ", tn);
                chk_err(cx, "HAPL_TYPE_PATTERN_NOT_ENUM", msg, p.file, p.b, p.c);
            }
            var cur2 = p.kid0;
            let et2 = cty_error(cx);
            while cur2 >= 0 {
                check_pattern(cx, chk, cx.kids[cur2].v, et2);
                cur2 = cx.kids[cur2].next;
            }
            return;
        }
        let def_id = cx.ctys[scrut].a;
        let def = cx.nomdefs[def_id];
        if def.kind != NK_ENUM && def.kind != NK_BUILTIN_ENUM {
            {
                var msg2: u8[>..] = [];
                var tn2:  u8[>..] = [];
                ty_name(cx, chk, scrut, tn2);
                format(msg2, "'", tn2, "' is not an enum type");
                chk_err(cx, "HAPL_TYPE_PATTERN_NOT_ENUM", msg2, p.file, p.b, p.c);
            }
            var cur3 = p.kid0;
            let et3 = cty_error(cx);
            while cur3 >= 0 {
                check_pattern(cx, chk, cx.kids[cur3].v, et3);
                cur3 = cx.kids[cur3].next;
            }
            return;
        }
        var var_idx = -1;
        var j = def.a;
        while j < def.a + def.b {
            if cx.nomvariants[j].name == p.a {
                var_idx = j;
                break;
            }
            j += 1;
        }
        if var_idx < 0 {
            {
                var msg3: u8[>..] = [];
                var tn3:  u8[>..] = [];
                ty_name(cx, chk, scrut, tn3);
                format(msg3, "type '", tn3, "' has no variant '", sym_text(cx, p.a), "'");
                chk_err(cx, "HAPL_TYPE_UNKNOWN_VARIANT", msg3, p.file, p.b, p.c);
            }
            var cur4 = p.kid0;
            let et4 = cty_error(cx);
            while cur4 >= 0 {
                check_pattern(cx, chk, cx.kids[cur4].v, et4);
                cur4 = cx.kids[cur4].next;
            }
            return;
        }
        let v = cx.nomvariants[var_idx];
        let saved = subst_frame_nominal(cx, def_id, cx.ctys[scrut].kid0);
        if v.payload == 0 {
            if p.kidn > 0 {
                var msg4: u8[>..] = [];
                format(msg4, "variant '", sym_text(cx, p.a), "' takes no payload");
                chk_err(cx, "HAPL_TYPE_VARIANT_ARITY", msg4, p.file, p.b, p.c);
            }
        } else if v.payload == 1 {
            if v.b != p.kidn {
                var msg5: u8[>..] = [];
                format(msg5, "variant '", sym_text(cx, p.a), "' expects ", v.b, " payload(s), found ", p.kidn);
                chk_err(cx, "HAPL_TYPE_VARIANT_ARITY", msg5, p.file, p.b, p.c);
            }
            var pa = p.kid0;
            var ta = v.a;
            while pa >= 0 && ta >= 0 {
                let pt = substitute_params(cx, cx.kids[ta].v);
                check_pattern(cx, chk, cx.kids[pa].v, pt);
                pa = cx.kids[pa].next;
                ta = cx.kids[ta].next;
            }
        } else {
            var msg6: u8[>..] = [];
            format(msg6, "variant '", sym_text(cx, p.a), "' has a struct payload; use a struct pattern");
            chk_err(cx, "HAPL_TYPE_VARIANT_SHAPE", msg6, p.file, p.b, p.c);
        }
        subst_pop_to(cx, saved);
        return;
    }
    if p.kind == PK_STRUCTVARIANT {
        let sk2 = cx.ctys[scrut].kind;
        if sk2 != CT_NOMINAL {
            var msg: u8[>..] = [];
            format(msg, "struct pattern '", sym_text(cx, p.a), "' requires an enum scrutinee");
            chk_err(cx, "HAPL_TYPE_PATTERN_NOT_ENUM", msg, p.file, p.b, p.c);
            return;
        }
        let def_id2 = cx.ctys[scrut].a;
        let def2 = cx.nomdefs[def_id2];
        var payload_fields = -1;
        var payload_count = 0;
        var is_enum = def2.kind == NK_ENUM || def2.kind == NK_BUILTIN_ENUM;
        if is_enum {
            var j = def2.a;
            while j < def2.a + def2.b {
                let v = cx.nomvariants[j];
                if v.name == p.a && v.payload == 2 {
                    payload_fields = v.a;
                    payload_count = v.b;
                }
                j += 1;
            }
        }
        if payload_fields >= 0 {
            let saved2 = subst_frame_nominal(cx, def_id2, cx.ctys[scrut].kid0);
            var cur = p.kid0;
            while cur >= 0 {
                let f = cx.patflds[cur];
                var found_ty = -1;
                var fj = payload_fields;
                while fj < payload_fields + payload_count {
                    if cx.nomfields[fj].name == f.name {
                        found_ty = cx.nomfields[fj].ty;
                        break;
                    }
                    fj += 1;
                }
                if found_ty >= 0 {
                    let st = substitute_params(cx, found_ty);
                    check_pattern(cx, chk, f.pat, st);
                } else {
                    var msg2: u8[>..] = [];
                    format(msg2, "variant '", sym_text(cx, p.a), "' has no field '", sym_text(cx, f.name), "'");
                    chk_err(cx, "HAPL_TYPE_UNKNOWN_FIELD", msg2, p.file, f.nstart, f.nend);
                }
                cur = f.next;
            }
            subst_pop_to(cx, saved2);
        } else {
            var msg3: u8[>..] = [];
            var tn3:  u8[>..] = [];
            ty_name(cx, chk, scrut, tn3);
            format(msg3, "'", sym_text(cx, p.a), "' is not a struct variant of '", tn3, "'");
            chk_err(cx, "HAPL_TYPE_UNKNOWN_VARIANT", msg3, p.file, p.b, p.c);
        }
        return;
    }
    if p.kind == PK_TUPLE {
        let sk3 = cx.ctys[scrut].kind;
        if sk3 == CT_TUPLE {
            let st = cx.ctys[scrut];
            if st.kidn != p.kidn {
                var khead = -1;
                var ktail = -1;
                var i = 0;
                while i < p.kidn {
                    kid_add(cx, khead, ktail, cty_error(cx));
                    i += 1;
                }
                let etup = cty_mk(cx, CT_TUPLE, -1, 0);
                cx.ctys[etup].kid0 = khead;
                cx.ctys[etup].kidn = p.kidn;
                chk_err_mismatch(cx, chk, scrut, etup, p.file, p.start, p.end, "tuple pattern arity");
            }
            var pa = p.kid0;
            var ta = st.kid0;
            while pa >= 0 && ta >= 0 {
                check_pattern(cx, chk, cx.kids[pa].v, cx.kids[ta].v);
                pa = cx.kids[pa].next;
                ta = cx.kids[ta].next;
            }
        } else if sk3 == CT_ERROR {
            var cur = p.kid0;
            let et = cty_error(cx);
            while cur >= 0 {
                check_pattern(cx, chk, cx.kids[cur].v, et);
                cur = cx.kids[cur].next;
            }
        } else {
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, scrut, tn);
            format(msg, "tuple pattern against non-tuple type ", tn);
            chk_err(cx, "HAPL_TYPE_PATTERN_SHAPE", msg, p.file, p.start, p.end);
        }
        return;
    }
    if p.kind == PK_ARRAY {
        let sk4 = cx.ctys[scrut].kind;
        var elem = -1;
        if sk4 == CT_SLICE || sk4 == CT_ARRAY {
            elem = cx.ctys[scrut].a;
        } else if sk4 == CT_NOMINAL && def_name_is(cx, cx.ctys[scrut].a, "Vec") && cx.ctys[scrut].kidn > 0 {
            elem = cx.kids[cx.ctys[scrut].kid0].v;
        } else if sk4 == CT_ERROR {
            elem = cty_error(cx);
        } else {
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, scrut, tn);
            format(msg, "array pattern against ", tn);
            chk_err(cx, "HAPL_TYPE_PATTERN_SHAPE", msg, p.file, p.start, p.end);
            elem = cty_error(cx);
        }
        var cur = p.kid0;
        while cur >= 0 {
            check_pattern(cx, chk, cx.kids[cur].v, elem);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            check_pattern(cx, chk, cx.kids[cur].v, scrut);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if p.kind == PK_RANGE {
        check_pattern(cx, chk, p.a, scrut);
        check_pattern(cx, chk, p.b, scrut);
        return;
    }
}

// ---- expressions ----

recursive fn check_expr(cx: Cx&, chk: Chk&, expr: i64, expected: i64) -> i64 {
    let t = check_expr_inner(cx, chk, expr, expected);
    let pruned = prune_ty(cx, chk, t);
    cx.expr_types.insert(cx.exprs[expr].id, pruned);
    return pruned;
}

fn arg_expr_at(cx: Cx&, head: i64, idx: i64) -> i64 {
    var cur = head;
    var i = 0;
    while i < idx {
        cur = cx.callargs[cur].next;
        i += 1;
    }
    return cx.callargs[cur].expr;
}

recursive fn check_expr_inner(cx: Cx&, chk: Chk&, expr: i64, expected: i64) -> i64 {
    let x = cx.exprs[expr];
    let k = x.kind;
    if k == EK_INTLIT { return fresh_numeric_var(cx, chk); }
    if k == EK_FLOATLIT { return fresh_float_var(cx, chk); }
    if k == EK_STRLIT { return cty_str(cx); }
    if k == EK_CHARLIT {
        let raw = arena_slice(x.a, x.b);
        var ok = false;
        if raw.len > 0 && raw[0] == '\\' {
            ok = raw.len == 2 || (raw.len >= 3 && raw[1] == 'u' && raw[2] == '{');
        } else {
            var cnt = 0;
            var i = 0;
            while i < raw.len {
                let r, rl = utf8_at(raw, i);
                if r < 0 { break; }
                cnt += 1;
                i += rl;
            }
            ok = cnt == 1;
        }
        if !ok {
            var msg: u8[>..] = [];
            format(msg, "invalid char literal '", raw, "'");
            chk_err(cx, "HAPL_TYPE_BAD_CHAR_LITERAL", msg, x.file, x.start, x.end);
        }
        return cty_char(cx);
    }
    if k == EK_BOOLLIT { return cty_bool(cx); }
    if k == EK_IDENT { return check_ident(cx, chk, x.a, x.file, x.start, x.end); }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr {
                let t = check_expr(cx, chk, part.expr, -1);
                let tk = cx.ctys[t].kind;
                let ok = tk == CT_STR || tk == CT_CHAR || tk == CT_BOOL ||
                    tk == CT_INT || tk == CT_FLOAT || tk == CT_VAR || tk == CT_ERROR;
                if !ok {
                    var msg: u8[>..] = [];
                    var tn:  u8[>..] = [];
                    ty_name(cx, chk, t, tn);
                    format(msg, "type ", tn, " cannot be interpolated into a string");
                    let pe = cx.exprs[part.expr];
                    chk_err(cx, "HAPL_TYPE_NOT_DISPLAY", msg, pe.file, pe.start, pe.end);
                }
            }
            cur = part.next;
        }
        return cty_str(cx);
    }
    if k == EK_TUPLE {
        if x.kidn == 0 { return cty_void(cx); }
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var exp_head = -1;
        var use_exp = false;
        if expected >= 0 {
            let ep = prune_ty(cx, chk, expected);
            if cx.ctys[ep].kind == CT_TUPLE && cx.ctys[ep].kidn == x.kidn {
                use_exp = true;
                exp_head = cx.ctys[ep].kid0;
            }
        }
        var cur = x.kid0;
        var ecur = exp_head;
        while cur >= 0 {
            var exp = -1;
            if use_exp && ecur >= 0 { exp = cx.kids[ecur].v; }
            let t = check_expr(cx, chk, cx.kids[cur].v, exp);
            kid_add(cx, khead, ktail, t);
            kn += 1;
            cur = cx.kids[cur].next;
            if ecur >= 0 { ecur = cx.kids[ecur].next; }
        }
        let idx = cty_mk(cx, CT_TUPLE, -1, 0);
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if k == EK_ARRAY {
        var elem_ty = -1;
        if expected >= 0 {
            let ep = prune_ty(cx, chk, expected);
            if cx.ctys[ep].kind == CT_ARRAY || cx.ctys[ep].kind == CT_SLICE {
                elem_ty = cx.ctys[ep].a;
            }
        }
        if elem_ty < 0 { elem_ty = fresh_var(cx, chk); }
        var cur = x.kid0;
        while cur >= 0 {
            let eidx = cx.kids[cur].v;
            let t = check_expr(cx, chk, eidx, elem_ty);
            let ee = cx.exprs[eidx];
            unify_ctx(cx, chk, elem_ty, t, ee.file, ee.start, ee.end, "array element type");
            elem_ty = prune_ty(cx, chk, elem_ty);
            cur = cx.kids[cur].next;
        }
        var arr_len = x.kidn;
        if expected >= 0 {
            let ep2 = prune_ty(cx, chk, expected);
            if cx.ctys[ep2].kind == CT_ARRAY { arr_len = cx.ctys[ep2].b; }
        }
        return cty_mk(cx, CT_ARRAY, elem_ty, arr_len);
    }
    if k == EK_VECLIT {
        var elem_ty = -1;
        if expected >= 0 {
            let ep = prune_ty(cx, chk, expected);
            if cx.ctys[ep].kind == CT_NOMINAL && def_name_is(cx, cx.ctys[ep].a, "Vec") && cx.ctys[ep].kidn > 0 {
                elem_ty = cx.kids[cx.ctys[ep].kid0].v;
            } else if cx.ctys[ep].kind == CT_SLICE {
                elem_ty = cx.ctys[ep].a;
            }
        }
        if elem_ty < 0 { elem_ty = fresh_var(cx, chk); }
        var cur = x.kid0;
        while cur >= 0 {
            let eidx = cx.kids[cur].v;
            let t = check_expr(cx, chk, eidx, elem_ty);
            let ee = cx.exprs[eidx];
            unify_ctx(cx, chk, elem_ty, t, ee.file, ee.start, ee.end, "vec element type");
            elem_ty = prune_ty(cx, chk, elem_ty);
            cur = cx.kids[cur].next;
        }
        var khead = -1;
        var ktail = -1;
        kid_add(cx, khead, ktail, elem_ty);
        let idx = cty_mk(cx, CT_NOMINAL, chk.vec_def, 0);
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = 1;
        return idx;
    }
    if k == EK_LAMBDA {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        scope_push(chk);
        var i = x.a;
        while i < x.a + x.b {
            let p = cx.params[i];
            var pt = -1;
            if p.ty >= 0 {
                pt = resolve_type_expr(cx, chk, p.ty);
            } else {
                pt = fresh_var(cx, chk);
            }
            var stored = pt;
            if p.inout { stored = cty_mk(cx, CT_INOUT, pt, 0); }
            kid_add(cx, khead, ktail, stored);
            kn += 1;
            bind_name(chk, p.name, strip_inout(cx, pt));
            i += 1;
        }
        var ret_ty = -1;
        if x.c >= 0 {
            ret_ty = resolve_type_expr(cx, chk, x.c);
        } else if expected >= 0 {
            let ep = prune_ty(cx, chk, expected);
            if cx.ctys[ep].kind == CT_FN {
                ret_ty = cx.ctys[ep].a;
            } else {
                ret_ty = fresh_var(cx, chk);
            }
        } else {
            ret_ty = fresh_var(cx, chk);
        }
        chk.fn_ret.push(ret_ty);
        if x.e >= 0 {
            let be = cx.exprs[x.e];
            let t = check_expr(cx, chk, x.e, ret_ty);
            unify_ctx(cx, chk, ret_ty, t, be.file, be.start, be.end, "lambda body type");
        } else if x.d >= 0 {
            let t = check_block(cx, chk, x.d, ret_ty);
            let b = cx.blocks[x.d];
            unify_ctx(cx, chk, ret_ty, t, b.file, b.start, b.end, "lambda body type");
        }
        chk.fn_ret.pop();
        scope_pop(chk);
        let idx = cty_mk(cx, CT_FN, ret_ty, 0);
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if k == EK_IF {
        let bool_ty = cty_bool(cx);
        let ce = cx.exprs[x.a];
        let ct = check_expr(cx, chk, x.a, bool_ty);
        unify_ctx(cx, chk, bool_ty, ct, ce.file, ce.start, ce.end, "if condition must be Bool");
        var result = expected;
        if result < 0 { result = fresh_var(cx, chk); }
        let tt = check_block_scoped(cx, chk, x.b, result);
        let tb = cx.blocks[x.b];
        unify_ctx(cx, chk, result, tt, tb.file, tb.start, tb.end, "if branch type");
        if x.c >= 0 {
            let et = check_expr(cx, chk, x.c, result);
            let ee = cx.exprs[x.c];
            unify_ctx(cx, chk, result, et, ee.file, ee.start, ee.end, "else branch type");
        } else if expected < 0 {
            return cty_void(cx);
        }
        return prune_ty(cx, chk, result);
    }
    if k == EK_MATCH {
        let st = check_expr(cx, chk, x.a, -1);
        var result = expected;
        if result < 0 { result = fresh_var(cx, chk); }
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            scope_push(chk);
            check_pattern(cx, chk, arm.pattern, st);
            if arm.guard_expr >= 0 {
                let bool_ty2 = cty_bool(cx);
                let ge = cx.exprs[arm.guard_expr];
                let gt = check_expr(cx, chk, arm.guard_expr, bool_ty2);
                unify_ctx(cx, chk, bool_ty2, gt, ge.file, ge.start, ge.end, "match guard must be Bool");
            }
            let at = check_expr(cx, chk, arm.expr, result);
            let ae = cx.exprs[arm.expr];
            unify_ctx(cx, chk, result, at, ae.file, ae.start, ae.end, "match arm type");
            scope_pop(chk);
            cur = arm.next;
        }
        check_exhaustiveness(cx, chk, st, x.kid0, x.file, x.start, x.end);
        return prune_ty(cx, chk, result);
    }
    if k == EK_WHILE {
        let bool_ty = cty_bool(cx);
        let ce = cx.exprs[x.a];
        let ct = check_expr(cx, chk, x.a, bool_ty);
        unify_ctx(cx, chk, bool_ty, ct, ce.file, ce.start, ce.end, "while condition must be Bool");
        chk.loop_depth += 1;
        let void_ty = cty_void(cx);
        check_block_scoped(cx, chk, x.b, void_ty);
        chk.loop_depth -= 1;
        return cty_void(cx);
    }
    if k == EK_FOR {
        let it_raw = check_expr(cx, chk, x.b, -1);
        let it = prune_ty(cx, chk, it_raw);
        let itk = cx.ctys[it].kind;
        var elem = -1;
        if itk == CT_SLICE || itk == CT_ARRAY {
            elem = cx.ctys[it].a;
        } else if itk == CT_NOMINAL && def_name_is(cx, cx.ctys[it].a, "Vec") && cx.ctys[it].kidn > 0 {
            elem = cx.kids[cx.ctys[it].kid0].v;
        } else if itk == CT_STR {
            elem = cty_char(cx);
        } else if itk == CT_ERROR {
            elem = cty_error(cx);
        } else {
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, it, tn);
            format(msg, "type ", tn, " is not iterable");
            let ie = cx.exprs[x.b];
            chk_err(cx, "HAPL_TYPE_NOT_ITERABLE", msg, ie.file, ie.start, ie.end);
            elem = cty_error(cx);
        }
        chk.loop_depth += 1;
        scope_push(chk);
        check_pattern(cx, chk, x.a, elem);
        let void_ty2 = cty_void(cx);
        check_block(cx, chk, x.c, void_ty2);
        scope_pop(chk);
        chk.loop_depth -= 1;
        return cty_void(cx);
    }
    if k == EK_REGION {
        return check_block_scoped(cx, chk, x.a, expected);
    }
    if k == EK_UNSAFE {
        chk.unsafe_depth += 1;
        let t = check_block_scoped(cx, chk, x.a, expected);
        chk.unsafe_depth -= 1;
        return t;
    }
    if k == EK_BLOCK {
        return check_block_scoped(cx, chk, x.a, expected);
    }
    if k == EK_COMPTIME {
        return check_expr(cx, chk, x.a, expected);
    }
    if k == EK_CALL {
        return check_call(cx, chk, expr, x.a, x.kid0, x.kidn, expected);
    }
    if k == EK_INDEX {
        let bt_raw = check_expr(cx, chk, x.a, -1);
        let bt = prune_ty(cx, chk, bt_raw);
        let usz = cty_usize(cx);
        let ie = cx.exprs[x.b];
        let it = check_expr(cx, chk, x.b, usz);
        unify_ctx(cx, chk, usz, it, ie.file, ie.start, ie.end, "index must be UIntSize");
        let bk = cx.ctys[bt].kind;
        if bk == CT_SLICE || bk == CT_ARRAY { return cx.ctys[bt].a; }
        if bk == CT_STR { return cty_char(cx); }
        if bk == CT_NOMINAL && def_name_is(cx, cx.ctys[bt].a, "Vec") && cx.ctys[bt].kidn > 0 {
            return cx.kids[cx.ctys[bt].kid0].v;
        }
        if bk == CT_ERROR { return cty_error(cx); }
        var msg: u8[>..] = [];
        var tn:  u8[>..] = [];
        ty_name(cx, chk, bt, tn);
        format(msg, "type ", tn, " cannot be indexed");
        let be = cx.exprs[x.a];
        chk_err(cx, "HAPL_TYPE_NOT_INDEXABLE", msg, be.file, be.start, be.end);
        return cty_error(cx);
    }
    if k == EK_SLICERANGE {
        let bt_raw = check_expr(cx, chk, x.a, -1);
        let bt = prune_ty(cx, chk, bt_raw);
        var bi = 0;
        while bi < 2 {
            var bidx = x.b;
            if bi == 1 { bidx = x.c; }
            let usz2 = cty_usize(cx);
            let be2 = cx.exprs[bidx];
            let t = check_expr(cx, chk, bidx, usz2);
            unify_ctx(cx, chk, usz2, t, be2.file, be2.start, be2.end, "slice bound must be UIntSize");
            bi += 1;
        }
        let bk2 = cx.ctys[bt].kind;
        if bk2 == CT_SLICE { return bt; }
        if bk2 == CT_ARRAY { return cty_mk(cx, CT_SLICE, cx.ctys[bt].a, 0); }
        if bk2 == CT_STR { return cty_str(cx); }
        if bk2 == CT_NOMINAL && def_name_is(cx, cx.ctys[bt].a, "Vec") && cx.ctys[bt].kidn > 0 {
            return cty_mk(cx, CT_SLICE, cx.kids[cx.ctys[bt].kid0].v, 0);
        }
        if bk2 == CT_ERROR { return cty_error(cx); }
        var msg: u8[>..] = [];
        var tn:  u8[>..] = [];
        ty_name(cx, chk, bt, tn);
        format(msg, "type ", tn, " cannot be sliced");
        let be3 = cx.exprs[x.a];
        chk_err(cx, "HAPL_TYPE_NOT_SLICEABLE", msg, be3.file, be3.start, be3.end);
        return cty_error(cx);
    }
    if k == EK_MEMBER {
        return check_member(cx, chk, expr);
    }
    if k == EK_TRY {
        let bt_raw = check_expr(cx, chk, x.a, -1);
        let bt = prune_ty(cx, chk, bt_raw);
        if chk.fn_ret.len > 0 {
            let ret = chk.fn_ret[chk.fn_ret.len - 1];
            let retp = prune_ty(cx, chk, ret);
            let rk = cx.ctys[retp].kind;
            var ok_ctx = rk == CT_VAR || rk == CT_ERROR || rk == CT_NOTHING;
            if rk == CT_NOMINAL {
                let rid = cx.ctys[retp].a;
                let rn = cx.ctys[retp].kidn;
                if (rid == chk.result_def && rn == 2) || (rid == chk.optional_def && rn == 1) {
                    ok_ctx = true;
                }
            }
            if !ok_ctx {
                var msg: u8[>..] = [];
                var tn:  u8[>..] = [];
                ty_name(cx, chk, retp, tn);
                format(msg, "'?' propagation requires the enclosing function to return Result or Optional, not ", tn);
                chk_err(cx, "HAPL_TYPE_TRY_IN_NON_RESULT_FN", msg, x.file, x.start, x.end);
            }
        }
        let bk3 = cx.ctys[bt].kind;
        if bk3 == CT_NOMINAL && cx.ctys[bt].a == chk.result_def && cx.ctys[bt].kidn == 2 {
            if chk.fn_ret.len > 0 {
                let ret2 = prune_ty(cx, chk, chk.fn_ret[chk.fn_ret.len - 1]);
                if cx.ctys[ret2].kind == CT_NOMINAL && cx.ctys[ret2].a == chk.result_def && cx.ctys[ret2].kidn == 2 {
                    let rargs = cx.ctys[ret2].kid0;
                    let err_t = cx.kids[cx.kids[cx.ctys[bt].kid0].next].v;
                    unify_ctx(cx, chk, cx.kids[cx.kids[rargs].next].v, err_t, x.file, x.start, x.end, "propagated error type");
                }
            }
            let k0 = cx.ctys[bt].kid0;
            return cx.kids[k0].v;
        }
        if bk3 == CT_NOMINAL && cx.ctys[bt].a == chk.optional_def && cx.ctys[bt].kidn == 1 {
            return cx.kids[cx.ctys[bt].kid0].v;
        }
        if bk3 == CT_ERROR { return cty_error(cx); }
        var msg2: u8[>..] = [];
        var tn2:  u8[>..] = [];
        ty_name(cx, chk, bt, tn2);
        format(msg2, "'?' requires Result or Optional, found ", tn2);
        chk_err(cx, "HAPL_TYPE_TRY_NON_RESULT", msg2, x.file, x.start, x.end);
        return cty_error(cx);
    }
    if k == EK_WITH {
        let bt_raw = check_expr(cx, chk, x.a, -1);
        let bt = prune_ty(cx, chk, bt_raw);
        let bk4 = cx.ctys[bt].kind;
        if bk4 == CT_ERROR { return cty_error(cx); }
        if bk4 != CT_NOMINAL {
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, bt, tn);
            format(msg, "'with' requires a struct value, found ", tn);
            chk_err(cx, "HAPL_TYPE_WITH_NON_STRUCT", msg, x.file, x.start, x.end);
            return cty_error(cx);
        }
        let def_id = cx.ctys[bt].a;
        let def = cx.nomdefs[def_id];
        var fstart = -1;
        var fcount = 0;
        if def.kind == NK_STRUCT {
            fstart = def.a;
            fcount = def.b;
        } else {
            var msg2: u8[>..] = [];
            var tn2:  u8[>..] = [];
            ty_name(cx, chk, bt, tn2);
            format(msg2, "'with' requires a struct value, found ", tn2);
            chk_err(cx, "HAPL_TYPE_WITH_NON_STRUCT", msg2, x.file, x.start, x.end);
        }
        let saved = subst_frame_nominal(cx, def_id, cx.ctys[bt].kid0);
        var cur = x.kid0;
        while cur >= 0 {
            let f = cx.finits[cur];
            var fty = -1;
            var fj = fstart;
            var found_f = false;
            while fcount > 0 && fj < fstart + fcount {
                if cx.nomfields[fj].name == f.name {
                    fty = cx.nomfields[fj].ty;
                    found_f = true;
                    break;
                }
                fj += 1;
            }
            let fe = cx.exprs[f.value];
            if found_f {
                let exp = substitute_params(cx, fty);
                let t = check_expr(cx, chk, f.value, exp);
                unify_ctx(cx, chk, exp, t, fe.file, fe.start, fe.end, "field type");
            } else {
                {
                    var msg3: u8[>..] = [];
                    var tn3:  u8[>..] = [];
                    ty_name(cx, chk, bt, tn3);
                    format(msg3, "type ", tn3, " has no field '", sym_text(cx, f.name), "'");
                    chk_err(cx, "HAPL_TYPE_UNKNOWN_FIELD", msg3, x.file, f.nstart, f.nend);
                }
                check_expr(cx, chk, f.value, -1);
            }
            cur = f.next;
        }
        subst_pop_to(cx, saved);
        return bt;
    }
    if k == EK_CONSTRUCT {
        return check_construct(cx, chk, expr);
    }
    if k == EK_UNOP {
        let t = check_expr(cx, chk, x.b, -1);
        let ee = cx.exprs[x.b];
        if x.a == UO_NOT {
            let bt2 = cty_bool(cx);
            unify_ctx(cx, chk, bt2, t, ee.file, ee.start, ee.end, "'!' operand must be Bool");
            return cty_bool(cx);
        }
        let pt = prune_ty(cx, chk, t);
        let pk = cx.ctys[pt].kind;
        if pk == CT_INT || pk == CT_FLOAT { return pt; }
        if pk == CT_VAR {
            let nv = fresh_numeric_var(cx, chk);
            unify_ctx(cx, chk, pt, nv, ee.file, ee.start, ee.end, "negation operand");
            return pt;
        }
        if pk == CT_ERROR { return cty_error(cx); }
        if pk == CT_NOMINAL {
            let t1 = pt;
            let found_op, _ph, _pn, ret_op = lookup_operator(cx, chk, cx.ctys[pt].a, "-", t1, t1, cx.ctys[pt].kid0);
            if found_op { return ret_op; }
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, pt, tn);
            format(msg, "cannot negate ", tn);
            chk_err(cx, "HAPL_TYPE_BAD_UNOPERAND", msg, ee.file, ee.start, ee.end);
            return cty_error(cx);
        }
        var msg2: u8[>..] = [];
        var tn2:  u8[>..] = [];
        ty_name(cx, chk, pt, tn2);
        format(msg2, "cannot negate ", tn2);
        chk_err(cx, "HAPL_TYPE_BAD_UNOPERAND", msg2, ee.file, ee.start, ee.end);
        return cty_error(cx);
    }
    if k == EK_BINOP {
        if x.a == BO_PIPE {
            return check_pipe(cx, chk, expr, x.b, x.c);
        }
        let lt = check_expr(cx, chk, x.b, -1);
        let rt = check_expr(cx, chk, x.c, lt);
        return check_binop_types(cx, chk, x.a, lt, rt, x.file, x.start, x.end);
    }
    if k == EK_ASSIGN {
        let tt = check_expr(cx, chk, x.a, -1);
        let ve = cx.exprs[x.c];
        let vt = check_expr(cx, chk, x.c, tt);
        if x.b != AO_EQ {
            var binop = BO_ADD;
            if x.b == AO_ADDEQ { binop = BO_ADD; }
            else if x.b == AO_SUBEQ { binop = BO_SUB; }
            else if x.b == AO_MULEQ { binop = BO_MUL; }
            else if x.b == AO_DIVEQ { binop = BO_DIV; }
            else if x.b == AO_MODEQ { binop = BO_MOD; }
            let res = check_binop_types(cx, chk, binop, tt, vt, x.file, x.start, x.end);
            unify_ctx(cx, chk, tt, res, x.file, x.start, x.end, "compound assignment result");
        } else {
            unify_ctx(cx, chk, tt, vt, ve.file, ve.start, ve.end, "assignment type");
        }
        return cty_void(cx);
    }
    return cty_error(cx);
}

fn variant_info(cx: Cx&, sym: i64) -> bool, i64, i64 {
    var di = 0;
    while di < cx.nomdefs.len {
        let def = cx.nomdefs[di];
        if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
            var j = def.a;
            while j < def.a + def.b {
                if cx.nomvariants[j].name == sym {
                    return true, di, j;
                }
                j += 1;
            }
        }
        di += 1;
    }
    return false, -1, -1;
}

fn try_variant_value(cx: Cx&, chk: Chk&, sym: i64) -> bool, i64 {
    let found, def_id, var_idx = variant_info(cx, sym);
    if !found { return false, -1; }
    let def = cx.nomdefs[def_id];
    let saved = cx.subst_syms.len;
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var cur = def.par0;
    while cur >= 0 {
        let v = fresh_var(cx, chk);
        subst_push(cx, cx.kids[cur].v, v);
        kid_add(cx, khead, ktail, v);
        kn += 1;
        cur = cx.kids[cur].next;
    }
    let ret = cty_mk(cx, CT_NOMINAL, def_id, 0);
    cx.ctys[ret].kid0 = khead;
    cx.ctys[ret].kidn = kn;
    let v = cx.nomvariants[var_idx];
    if v.payload == 0 {
        subst_pop_to(cx, saved);
        return true, ret;
    }
    var phead = -1;
    var ptail = -1;
    var pn = 0;
    if v.payload == 1 {
        var c2 = v.a;
        while c2 >= 0 {
            let st = substitute_params(cx, cx.kids[c2].v);
            cx.kids.push(Kid { v: st, next: -1 });
            let nidx = cx.kids.len - 1;
            if phead < 0 { phead = nidx; }
            if ptail >= 0 { cx.kids[ptail].next = nidx; }
            ptail = nidx;
            pn += 1;
            c2 = cx.kids[c2].next;
        }
    } else {
        var fj = v.a;
        while fj < v.a + v.b {
            let st2 = substitute_params(cx, cx.nomfields[fj].ty);
            cx.kids.push(Kid { v: st2, next: -1 });
            let nidx2 = cx.kids.len - 1;
            if phead < 0 { phead = nidx2; }
            if ptail >= 0 { cx.kids[ptail].next = nidx2; }
            ptail = nidx2;
            pn += 1;
            fj += 1;
        }
    }
    let fn_ty = cty_mk(cx, CT_FN, ret, 0);
    cx.ctys[fn_ty].kid0 = phead;
    cx.ctys[fn_ty].kidn = pn;
    subst_pop_to(cx, saved);
    return true, fn_ty;
}

fn check_ident(cx: Cx&, chk: Chk&, sym: i64, file: i64, start: i64, end: i64) -> i64 {
    let loc = lookup_local(chk, sym);
    if loc >= 0 { return loc; }
    let fnd, vt = try_variant_value(cx, chk, sym);
    if fnd { return vt; }
    var sig_ty = -1;
    var sig_gp0 = 0;
    var sig_gpn = 0;
    {
        let sig = cx.values.get(sym);
        if sig {
            sig_ty = sig.ty;
            sig_gp0 = sig.gp0;
            sig_gpn = sig.gpn;
        }
    }
    if sig_ty >= 0 {
        if sig_gpn == 0 { return sig_ty; }
        let saved = cx.subst_syms.len;
        var gi = sig_gp0;
        while gi < sig_gp0 + sig_gpn {
            let v = fresh_var(cx, chk);
            subst_push(cx, cx.bounds[gi].param, v);
            gi += 1;
        }
        let ty = substitute_params(cx, sig_ty);
        subst_pop_to(cx, saved);
        return ty;
    }
    return cty_error(cx);
}

fn check_conformance(cx: Cx&, chk: Chk&, concrete: i64, iface_sym: i64, file: i64, start: i64, end: i64) {
    if concrete < 0 { return; }
    let ck = cx.ctys[concrete].kind;
    if ck == CT_VAR || ck == CT_ERROR { return; }
    if ck == CT_PARAM {
        let bi = chk.bounds.get(cx.ctys[concrete].a);
        var ok = false;
        if bi && bi.iface == iface_sym { ok = true; }
        if !ok {
            var msg: u8[>..] = [];
            format(msg, "type parameter '", sym_text(cx, cx.ctys[concrete].a), "' does not guarantee conformance to '", sym_text(cx, iface_sym), "'");
            chk_err(cx, "HAPL_TYPE_CONFORMANCE_MISSING", msg, file, start, end);
        }
        return;
    }
    if ck == CT_NOMINAL {
        let id = cx.ctys[concrete].a;
        var ok = false;
        let iid_get = chk.def_by_name.get(iface_sym);
        if iid_get {
            if id == iid_get { ok = true; }
            else if id >= 0 && id < cx.nomdefs.len {
                let def = cx.nomdefs[id];
                var j = def.conf0;
                while j < def.conf0 + def.confn {
                    if cx.confs[j].def_id == iid_get { ok = true; }
                    j += 1;
                }
            }
        }
        if !ok {
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, concrete, tn);
            format(msg, "type '", tn, "' does not conform to '", sym_text(cx, iface_sym), "'");
            chk_err(cx, "HAPL_TYPE_CONFORMANCE_MISSING", msg, file, start, end);
        }
        return;
    }
    if ck == CT_INT || ck == CT_FLOAT || ck == CT_BOOL || ck == CT_CHAR || ck == CT_STR {
        if sym_text(cx, iface_sym) != "Comparable" {
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, concrete, tn);
            format(msg, "type ", tn, " does not conform to '", sym_text(cx, iface_sym), "'");
            chk_err(cx, "HAPL_TYPE_CONFORMANCE_MISSING", msg, file, start, end);
        }
        return;
    }
    var msg2: u8[>..] = [];
    var tn2:  u8[>..] = [];
    ty_name(cx, chk, concrete, tn2);
    format(msg2, "type ", tn2, " cannot conform to '", sym_text(cx, iface_sym), "'");
    chk_err(cx, "HAPL_TYPE_CONFORMANCE_MISSING", msg2, file, start, end);
}

// ---- calls ----

recursive fn check_no_args(cx: Cx&, chk: Chk&, expr: i64, ahead: i64, argn: i64, mname: u8[:]) {
    if argn != 0 {
        var msg: u8[>..] = [];
        let x = cx.exprs[expr];
        format(msg, "method '", mname, "' expects no arguments, found ", argn);
        chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
    }
    var cur = ahead;
    while cur >= 0 {
        check_expr(cx, chk, cx.callargs[cur].expr, -1);
        cur = cx.callargs[cur].next;
    }
}

recursive fn apply_callable(cx: Cx&, chk: Chk&, expr: i64, ct_in: i64, sfile: i64, sstart: i64, send: i64, ahead: i64, argn: i64) -> i64 {
    let ct = prune_ty(cx, chk, ct_in);
    let x = cx.exprs[expr];
    let ck = cx.ctys[ct].kind;
    if ck == CT_FN {
        let t = cx.ctys[ct];
        if t.kidn != argn {
            var msg: u8[>..] = [];
            format(msg, "expected ", t.kidn, " argument(s), found ", argn);
            chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
        }
        var cur = ahead;
        var pcur = t.kid0;
        while cur >= 0 {
            let a = cx.callargs[cur];
            var exp = -1;
            if pcur >= 0 {
                exp = strip_inout(cx, cx.kids[pcur].v);
                pcur = cx.kids[pcur].next;
            }
            let ae = cx.exprs[a.expr];
            let at = check_expr(cx, chk, a.expr, exp);
            if exp >= 0 {
                unify_ctx(cx, chk, exp, at, ae.file, ae.start, ae.end, "argument type");
            }
            cur = a.next;
        }
        return t.a;
    }
    if ck == CT_ERROR {
        var cur2 = ahead;
        while cur2 >= 0 {
            check_expr(cx, chk, cx.callargs[cur2].expr, -1);
            cur2 = cx.callargs[cur2].next;
        }
        return cty_error(cx);
    }
    if ck == CT_PARAM {
        var cur3 = ahead;
        while cur3 >= 0 {
            check_expr(cx, chk, cx.callargs[cur3].expr, -1);
            cur3 = cx.callargs[cur3].next;
        }
        var msg: u8[>..] = [];
        format(msg, "type parameter '", sym_text(cx, cx.ctys[ct].a), "' is not callable directly (use a bounded method)");
        chk_err(cx, "HAPL_TYPE_NOT_CALLABLE", msg, sfile, sstart, send);
        return cty_error(cx);
    }
    var cur4 = ahead;
    while cur4 >= 0 {
        check_expr(cx, chk, cx.callargs[cur4].expr, -1);
        cur4 = cx.callargs[cur4].next;
    }
    var msg2: u8[>..] = [];
    var tn:   u8[>..] = [];
    ty_name(cx, chk, ct, tn);
    format(msg2, tn, " is not callable");
    chk_err(cx, "HAPL_TYPE_NOT_CALLABLE", msg2, sfile, sstart, send);
    return cty_error(cx);
}

recursive fn check_variant_call(cx: Cx&, chk: Chk&, expr: i64, def_id: i64, variant: i64, ahead: i64, argn: i64, sfile: i64, sstart: i64, send: i64) -> i64 {
    let x = cx.exprs[expr];
    let def = cx.nomdefs[def_id];
    var var_idx = -1;
    var j = def.a;
    while j < def.a + def.b {
        if cx.nomvariants[j].name == variant {
            var_idx = j;
            break;
        }
        j += 1;
    }
    if var_idx < 0 {
        {
            var msg: u8[>..] = [];
            format(msg, "type '", sym_text(cx, def.name), "' has no variant '", sym_text(cx, variant), "'");
            chk_err(cx, "HAPL_TYPE_UNKNOWN_VARIANT", msg, sfile, sstart, send);
        }
        var cur = ahead;
        while cur >= 0 {
            check_expr(cx, chk, cx.callargs[cur].expr, -1);
            cur = cx.callargs[cur].next;
        }
        return cty_error(cx);
    }
    let v = cx.nomvariants[var_idx];
    let saved = cx.subst_syms.len;
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var cur2 = def.par0;
    while cur2 >= 0 {
        let fv = fresh_var(cx, chk);
        subst_push(cx, cx.kids[cur2].v, fv);
        kid_add(cx, khead, ktail, fv);
        kn += 1;
        cur2 = cx.kids[cur2].next;
    }
    let ret = cty_mk(cx, CT_NOMINAL, def_id, 0);
    cx.ctys[ret].kid0 = khead;
    cx.ctys[ret].kidn = kn;
    // substituted payload types list (kids)
    var phead = -1;
    var ptail = -1;
    var pn = 0;
    if v.payload == 1 {
        var c3 = v.a;
        while c3 >= 0 {
            let st = substitute_params(cx, cx.kids[c3].v);
            cx.kids.push(Kid { v: st, next: -1 });
            let nidx = cx.kids.len - 1;
            if phead < 0 { phead = nidx; }
            if ptail >= 0 { cx.kids[ptail].next = nidx; }
            ptail = nidx;
            pn += 1;
            c3 = cx.kids[c3].next;
        }
    } else if v.payload == 2 {
        var fj = v.a;
        while fj < v.a + v.b {
            let st2 = substitute_params(cx, cx.nomfields[fj].ty);
            cx.kids.push(Kid { v: st2, next: -1 });
            let nidx2 = cx.kids.len - 1;
            if phead < 0 { phead = nidx2; }
            if ptail >= 0 { cx.kids[ptail].next = nidx2; }
            ptail = nidx2;
            pn += 1;
            fj += 1;
        }
    }
    subst_pop_to(cx, saved);
    if pn != argn {
        var msg2: u8[>..] = [];
        format(msg2, "variant '", sym_text(cx, variant), "' expects ", pn, " argument(s), found ", argn);
        chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg2, x.file, x.start, x.end);
    }
    var cur4 = ahead;
    var pcur = phead;
    while cur4 >= 0 {
        let a = cx.callargs[cur4];
        var exp = -1;
        if pcur >= 0 {
            exp = cx.kids[pcur].v;
            pcur = cx.kids[pcur].next;
        }
        let ae = cx.exprs[a.expr];
        let t = check_expr(cx, chk, a.expr, exp);
        if exp >= 0 {
            unify_ctx(cx, chk, exp, t, ae.file, ae.start, ae.end, "variant payload type");
        }
        cur4 = a.next;
    }
    return ret;
}

recursive fn check_method_call(cx: Cx&, chk: Chk&, expr: i64, base_ty: i64, name: i64, ns: i64, ne: i64, ahead: i64, argn: i64) -> bool, i64 {
    let x = cx.exprs[expr];
    let base_pruned = prune_ty(cx, chk, base_ty);
    let mname = sym_text(cx, name);
    let bk = cx.ctys[base_pruned].kind;
    if bk == CT_PARAM {
        let p = cx.ctys[base_pruned].a;
        var bi_iface = -1;
        var bi_arg0 = -1;
        var bi_argn = 0;
        {
            let bi = chk.bounds.get(p);
            if bi {
                bi_iface = bi.iface;
                bi_arg0 = bi.arg0;
                bi_argn = bi.argn;
            }
        }
        if bi_iface >= 0 {
            let iface_id_get = chk.def_by_name.get(bi_iface);
            if iface_id_get {
                let idef = cx.nomdefs[iface_id_get];
                if idef.kind == NK_INTERFACE {
                    var mj = idef.a;
                    while mj < idef.a + idef.b {
                        let mm = cx.nommethods[mj];
                        if mm.name == name {
                            let mty = mm.ty;
                            if cx.ctys[mty].kind == CT_FN {
                                let mt = cx.ctys[mty];
                                if mt.kidn == 0 {
                                    var msg: u8[>..] = [];
                                    format(msg, "interface method '", mname, "' has no receiver parameter");
                                    chk_err(cx, "HAPL_TYPE_BAD_METHOD_SIG", msg, x.file, ns, ne);
                                    return true, cty_error(cx);
                                }
                                if mt.kidn - 1 != argn {
                                    var msg2: u8[>..] = [];
                                    format(msg2, "method '", mname, "' expects ", mt.kidn - 1, " argument(s) besides the receiver, found ", argn);
                                    chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg2, x.file, x.start, x.end);
                                }
                                let saved = cx.subst_syms.len;
                                subst_push(cx, p, base_pruned);
                                // bound args substituted by {p: base}
                                var bhead = -1;
                                var btail = -1;
                                var bn = 0;
                                var bcur = bi_arg0;
                                while bcur >= 0 {
                                    let st = substitute_params(cx, cx.kids[bcur].v);
                                    cx.kids.push(Kid { v: st, next: -1 });
                                    let nidx = cx.kids.len - 1;
                                    if bhead < 0 { bhead = nidx; }
                                    if btail >= 0 { cx.kids[btail].next = nidx; }
                                    btail = nidx;
                                    bn += 1;
                                    bcur = cx.kids[bcur].next;
                                }
                                var ip = idef.par0;
                                var bc = bhead;
                                while ip >= 0 && bc >= 0 {
                                    subst_push(cx, cx.kids[ip].v, cx.kids[bc].v);
                                    ip = cx.kids[ip].next;
                                    bc = cx.kids[bc].next;
                                }
                                var cur = ahead;
                                var pcur = mt.kid0;
                                if pcur >= 0 { pcur = cx.kids[pcur].next; }
                                while cur >= 0 {
                                    let a = cx.callargs[cur];
                                    var exp = -1;
                                    if pcur >= 0 {
                                        exp = substitute_params(cx, cx.kids[pcur].v);
                                        pcur = cx.kids[pcur].next;
                                    }
                                    let ae = cx.exprs[a.expr];
                                    let t = check_expr(cx, chk, a.expr, exp);
                                    if exp >= 0 {
                                        unify_ctx(cx, chk, exp, t, ae.file, ae.start, ae.end, "method argument type");
                                    }
                                    cur = a.next;
                                }
                                let ret = substitute_params(cx, mt.a);
                                subst_pop_to(cx, saved);
                                return true, ret;
                            }
                        }
                        mj += 1;
                    }
                }
            }
        }
        var cur2 = ahead;
        while cur2 >= 0 {
            check_expr(cx, chk, cx.callargs[cur2].expr, -1);
            cur2 = cx.callargs[cur2].next;
        }
        var msg3: u8[>..] = [];
        format(msg3, "type parameter '", sym_text(cx, p), "' has no method '", mname, "' (no bound provides it)");
        chk_err(cx, "HAPL_TYPE_UNKNOWN_METHOD", msg3, x.file, ns, ne);
        return true, cty_error(cx);
    }
    if bk == CT_NOMINAL {
        let def_id = cx.ctys[base_pruned].a;
        var sig_found = -1;
        var mi = 0;
        while mi < cx.mimpls.len {
            if cx.mimpls[mi].def_id == def_id && cx.mimpls[mi].name == name {
                sig_found = cx.mimpls[mi].sig;
                break;
            }
            mi += 1;
        }
        if sig_found >= 0 && cx.ctys[sig_found].kind == CT_FN {
            let mt2 = cx.ctys[sig_found];
            if mt2.kidn == 0 {
                var msg: u8[>..] = [];
                format(msg, "method '", mname, "' has no receiver parameter");
                chk_err(cx, "HAPL_TYPE_BAD_METHOD_SIG", msg, x.file, ns, ne);
                return true, cty_error(cx);
            }
            let saved2 = subst_frame_nominal(cx, def_id, cx.ctys[base_pruned].kid0);
            let recv_raw = substitute_params(cx, cx.kids[mt2.kid0].v);
            let recv = strip_inout(cx, recv_raw);
            unify_ctx(cx, chk, recv, base_pruned, x.file, ns, ne, "method receiver type");
            if mt2.kidn - 1 != argn {
                var msg2: u8[>..] = [];
                format(msg2, "method '", mname, "' expects ", mt2.kidn - 1, " argument(s) besides the receiver, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg2, x.file, x.start, x.end);
            }
            var cur = ahead;
            var pcur = cx.kids[mt2.kid0].next;
            while cur >= 0 {
                let a = cx.callargs[cur];
                var exp = -1;
                if pcur >= 0 {
                    exp = strip_inout(cx, substitute_params(cx, cx.kids[pcur].v));
                    pcur = cx.kids[pcur].next;
                }
                let ae = cx.exprs[a.expr];
                let at = check_expr(cx, chk, a.expr, exp);
                if exp >= 0 {
                    unify_ctx(cx, chk, exp, at, ae.file, ae.start, ae.end, "method argument type");
                }
                cur = a.next;
            }
            let ret2 = substitute_params(cx, mt2.a);
            subst_pop_to(cx, saved2);
            return true, ret2;
        }
    }
    let is_str = bk == CT_STR;
    let is_int = bk == CT_INT;
    let is_float = bk == CT_FLOAT;
    let is_bool = bk == CT_BOOL;
    let is_char = bk == CT_CHAR;
    if mname == "to_string" && (is_int || is_float || is_bool || is_char || is_str) {
        check_no_args(cx, chk, expr, ahead, argn, "to_string");
        return true, cty_str(cx);
    }
    if (mname == "to_upper" || mname == "to_lower") && is_str {
        check_no_args(cx, chk, expr, ahead, argn, mname);
        return true, cty_str(cx);
    }
    if mname == "to_cstring" && is_str {
        check_no_args(cx, chk, expr, ahead, argn, "to_cstring");
        let idx = cty_mk(cx, CT_NOMINAL, chk.cstring_def, 0);
        return true, idx;
    }
    if mname == "to_bytes" && is_str {
        check_no_args(cx, chk, expr, ahead, argn, "to_bytes");
        let u8t = cty_int(cx, IK_U8);
        return true, cty_mk(cx, CT_SLICE, u8t, 0);
    }
    if mname == "push" {
        let is_vec = bk == CT_NOMINAL && def_name_is(cx, cx.ctys[base_pruned].a, "Vec");
        if is_vec {
            var elem = cty_error(cx);
            if cx.ctys[base_pruned].kidn > 0 {
                elem = cx.kids[cx.ctys[base_pruned].kid0].v;
            }
            if argn != 1 {
                var msg: u8[>..] = [];
                format(msg, "'push' expects 1 argument, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
            }
            var cur = ahead;
            while cur >= 0 {
                let a = cx.callargs[cur];
                let ae = cx.exprs[a.expr];
                let t = check_expr(cx, chk, a.expr, elem);
                unify_ctx(cx, chk, elem, t, ae.file, ae.start, ae.end, "push argument type");
                cur = a.next;
            }
            return true, cty_void(cx);
        }
        return false, -1;
    }
    if mname == "pop" {
        let is_vec2 = bk == CT_NOMINAL && def_name_is(cx, cx.ctys[base_pruned].a, "Vec");
        if is_vec2 {
            check_no_args(cx, chk, expr, ahead, argn, "pop");
            var elem2 = cty_error(cx);
            if cx.ctys[base_pruned].kidn > 0 {
                elem2 = cx.kids[cx.ctys[base_pruned].kid0].v;
            }
            var khead = -1;
            var ktail = -1;
            kid_add(cx, khead, ktail, elem2);
            let idx2 = cty_mk(cx, CT_NOMINAL, chk.optional_def, 0);
            cx.ctys[idx2].kid0 = khead;
            cx.ctys[idx2].kidn = 1;
            return true, idx2;
        }
        return false, -1;
    }
    if mname == "compare" && (is_int || is_float || is_bool || is_char || is_str) {
        if argn != 1 {
            var msg: u8[>..] = [];
            format(msg, "'compare' expects 1 argument, found ", argn);
            chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
        }
        var cur = ahead;
        while cur >= 0 {
            let a = cx.callargs[cur];
            let ae = cx.exprs[a.expr];
            let t = check_expr(cx, chk, a.expr, base_pruned);
            unify_ctx(cx, chk, base_pruned, t, ae.file, ae.start, ae.end, "compare argument type");
            cur = a.next;
        }
        let ord_get = chk.def_by_name.get(chk.sp_ordering);
        if ord_get {
            return true, cty_mk(cx, CT_NOMINAL, ord_get, 0);
        }
        return true, cty_error(cx);
    }
    if mname == "get" {
        var elem3 = -1;
        var has_elem = false;
        if bk == CT_SLICE || bk == CT_ARRAY {
            elem3 = cx.ctys[base_pruned].a;
            has_elem = true;
        } else if bk == CT_NOMINAL && def_name_is(cx, cx.ctys[base_pruned].a, "Vec") && cx.ctys[base_pruned].kidn > 0 {
            elem3 = cx.kids[cx.ctys[base_pruned].kid0].v;
            has_elem = true;
        }
        if has_elem {
            if argn != 1 {
                var msg: u8[>..] = [];
                format(msg, "'get' expects 1 argument, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
            }
            var cur = ahead;
            while cur >= 0 {
                let a = cx.callargs[cur];
                let ae = cx.exprs[a.expr];
                let usz = cty_usize(cx);
                let t = check_expr(cx, chk, a.expr, usz);
                unify_ctx(cx, chk, usz, t, ae.file, ae.start, ae.end, "index type");
                cur = a.next;
            }
            var khead2 = -1;
            var ktail2 = -1;
            kid_add(cx, khead2, ktail2, elem3);
            let idx3 = cty_mk(cx, CT_NOMINAL, chk.optional_def, 0);
            cx.ctys[idx3].kid0 = khead2;
            cx.ctys[idx3].kidn = 1;
            return true, idx3;
        }
        return false, -1;
    }
    return false, -1;
}

fn cons_new_order_check(cx: Cx&, chk: Chk&, expr: i64, ahead: i64, argn: i64, aname: u8[:]) -> bool {
    // Returns true if the ordering argument is valid (or error emitted).
    var order_name: const u8[:] = "";
    if argn > 0 {
        var cur = ahead;
        var last = ahead;
        while cx.callargs[cur].next >= 0 {
            cur = cx.callargs[cur].next;
            last = cur;
        }
        let le = cx.exprs[cx.callargs[last].expr];
        if le.kind == EK_MEMBER {
            order_name = sym_text(cx, le.b);
        } else if le.kind == EK_IDENT {
            order_name = sym_text(cx, le.a);
        }
    }
    if order_name != "Relaxed" && order_name != "Acquire" && order_name != "Release" &&
       order_name != "AcqRel" && order_name != "SeqCst" {
        let x = cx.exprs[expr];
        var sf = x.file;
        var ss = x.start;
        var se = x.end;
        if argn > 0 {
            var cur2 = ahead;
            var last2 = ahead;
            while cx.callargs[cur2].next >= 0 {
                cur2 = cx.callargs[cur2].next;
                last2 = cur2;
            }
            let le2 = cx.exprs[cx.callargs[last2].expr];
            sf = le2.file;
            ss = le2.start;
            se = le2.end;
        }
        var msg: u8[>..] = [];
        format(msg, "'", aname, "' requires a MemoryOrder ordering argument (Relaxed/Acquire/Release/AcqRel/SeqCst)");
        chk_err(cx, "HAPL_ATOMIC_BAD_ORDER", msg, sf, ss, se);
        return false;
    }
    return true;
}

recursive fn check_call(cx: Cx&, chk: Chk&, expr: i64, callee: i64, ahead: i64, argn: i64, expected: i64) -> i64 {
    let x = cx.exprs[expr];
    let cal = cx.exprs[callee];
    // Type.make(x) / Type.Variant(args) special forms
    if cal.kind == EK_MEMBER {
        let base = cal.a;
        let mname = cal.b;
        let name_is_make = sym_text(cx, mname) == "make";
        let be = cx.exprs[base];
        if name_is_make && be.kind == EK_IDENT {
            let got_def = chk.def_by_name.get(be.a);
            if got_def {
                let def = cx.nomdefs[got_def];
                if def.kind == NK_OPAQUE {
                    let saved = cx.subst_syms.len;
                    var khead = -1;
                    var ktail = -1;
                    var kn = 0;
                    var cur = def.par0;
                    while cur >= 0 {
                        let fv = fresh_var(cx, chk);
                        subst_push(cx, cx.kids[cur].v, fv);
                        kid_add(cx, khead, ktail, fv);
                        kn += 1;
                        cur = cx.kids[cur].next;
                    }
                    let nom = cty_mk(cx, CT_NOMINAL, got_def, 0);
                    cx.ctys[nom].kid0 = khead;
                    cx.ctys[nom].kidn = kn;
                    let exp_repr = substitute_params(cx, def.a);
                    subst_pop_to(cx, saved);
                    if argn != 1 {
                        var msg: u8[>..] = [];
                        format(msg, "'", sym_text(cx, be.a), "' constructor (", sym_text(cx, be.a), ".make) expects 1 argument, found ", argn);
                        chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                    }
                    var ci = 0;
                    var acur = ahead;
                    while acur >= 0 {
                        let a = cx.callargs[acur];
                        if ci == 0 {
                            let ae = cx.exprs[a.expr];
                            let t = check_expr(cx, chk, a.expr, exp_repr);
                            unify_ctx(cx, chk, exp_repr, t, ae.file, ae.start, ae.end, "constructor argument");
                        } else {
                            check_expr(cx, chk, a.expr, -1);
                        }
                        ci += 1;
                        acur = a.next;
                    }
                    if def.d == 1 {
                        let ve = cty_mk(cx, CT_NOMINAL, chk.validation_error_def, 0);
                        return result_type(cx, chk, nom, ve);
                    }
                    return nom;
                }
            }
        }
        if be.kind == EK_IDENT {
            var got_def2 = -1;
            {
                let go2 = chk.def_by_name.get(be.a);
                if go2 { got_def2 = go2; }
            }
            if got_def2 >= 0 {
                let def2 = cx.nomdefs[got_def2];
                if def2.kind == NK_ENUM || def2.kind == NK_BUILTIN_ENUM {
                    check_expr(cx, chk, base, -1);
                    return check_variant_call(cx, chk, expr, got_def2, mname, ahead, argn, be.file, be.start, be.end);
                }
            }
        }
    }
    // Bare variant constructor
    if cal.kind == EK_IDENT {
        if lookup_local(chk, cal.a) < 0 {
            let fnd, def_id, _vi = variant_info(cx, cal.a);
            if fnd {
                return check_variant_call(cx, chk, expr, def_id, cal.a, ahead, argn, cal.file, cal.start, cal.end);
            }
        }
    }
    // Layout intrinsics
    if cal.kind == EK_IDENT {
        let lname = sym_text(cx, cal.a);
        if lname == "sizeof" || lname == "alignof" || lname == "offsetof" {
            var want = 1;
            if lname == "offsetof" { want = 2; }
            if argn != want {
                var msg: u8[>..] = [];
                format(msg, "'", lname, "' expects ", want, " argument(s), found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                return cty_error(cx);
            }
            let a0e = arg_expr_at(cx, ahead, 0);
            let base_ty = check_expr(cx, chk, a0e, -1);
            let base_pruned = prune_ty(cx, chk, base_ty);
            if contains_param_or_var(cx, base_pruned) {
                var msg2: u8[>..] = [];
                let ae0 = cx.exprs[a0e];
                format(msg2, "'", lname, "' requires a concrete type without type parameters");
                chk_err(cx, "HAPL_LAYOUT_UNKNOWN_TYPE", msg2, ae0.file, ae0.start, ae0.end);
                return cty_error(cx);
            }
            if lname == "offsetof" {
                var valid = false;
                let a1e = arg_expr_at(cx, ahead, 1);
                let m1 = cx.exprs[a1e];
                if m1.kind == EK_MEMBER {
                    check_expr(cx, chk, a1e, -1);
                    let off = field_offset(cx, base_pruned, sym_text(cx, m1.b));
                    if off >= 0 { valid = true; }
                }
                if !valid {
                    chk_err(cx, "HAPL_LAYOUT_UNKNOWN_TYPE", "'offsetof' requires a field of the value's struct type as its second argument", m1.file, m1.start, m1.end);
                }
            }
            return cty_int(cx, IK_USIZE);
        }
    }
    if cal.kind == EK_IDENT {
        let aname = sym_text(cx, cal.a);
        let is_atomic = aname == "atomic_load" || aname == "atomic_store" || aname == "atomic_add" ||
            aname == "atomic_compare_exchange" || aname == "atomic_thread_fence" || aname == "ptr_cast";
        if is_atomic {
            if aname == "ptr_cast" {
                if argn != 1 {
                    var msg: u8[>..] = [];
                    format(msg, "'ptr_cast' expects 1 argument, found ", argn);
                    chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                    return cty_error(cx);
                }
                if chk.unsafe_depth == 0 {
                    chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", "'ptr_cast' requires an 'unsafe' block", cal.file, cal.start, cal.end);
                }
                let a0e2 = arg_expr_at(cx, ahead, 0);
                let t2 = check_expr(cx, chk, a0e2, -1);
                let t2p = prune_ty(cx, chk, t2);
                if cx.ctys[t2p].kind != CT_PTR {
                    let ae = cx.exprs[a0e2];
                    chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", "'ptr_cast' requires a raw pointer argument", ae.file, ae.start, ae.end);
                    return cty_error(cx);
                }
                var exp_pruned = -1;
                if expected >= 0 { exp_pruned = prune_ty(cx, chk, expected); }
                if exp_pruned >= 0 && cx.ctys[exp_pruned].kind == CT_PTR {
                    return exp_pruned;
                }
                chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", "'ptr_cast' requires a pointer target type from context (e.g. a bind annotation)", x.file, x.start, x.end);
                return cty_error(cx);
            }
            if !cons_new_order_check(cx, chk, expr, ahead, argn, aname) {
                return cty_error(cx);
            }
            if aname != "atomic_thread_fence" && chk.unsafe_depth == 0 {
                var msg3: u8[>..] = [];
                format(msg3, "'", aname, "' requires an 'unsafe' block");
                chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", msg3, cal.file, cal.start, cal.end);
            }
            if aname == "atomic_thread_fence" {
                if argn != 1 {
                    var msg4: u8[>..] = [];
                    format(msg4, "'atomic_thread_fence' expects 1 argument, found ", argn);
                    chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg4, x.file, x.start, x.end);
                }
                if argn > 0 {
                    check_expr(cx, chk, arg_expr_at(cx, ahead, 0), -1);
                }
                return cty_void(cx);
            }
            if aname == "atomic_load" {
                if argn != 2 {
                    var msg5: u8[>..] = [];
                    format(msg5, "'atomic_load' expects 2 arguments, found ", argn);
                    chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg5, x.file, x.start, x.end);
                    return cty_error(cx);
                }
                let a0l = arg_expr_at(cx, ahead, 0);
                let t3 = check_expr(cx, chk, a0l, -1);
                check_expr(cx, chk, arg_expr_at(cx, ahead, 1), -1);
                let pt3 = prune_ty(cx, chk, t3);
                if cx.ctys[pt3].kind == CT_PTR { return cx.ctys[pt3].b; }
                var msg6: u8[>..] = [];
                var tn6:  u8[>..] = [];
                ty_name(cx, chk, pt3, tn6);
                format(msg6, "'atomic_load' requires a raw pointer argument, found ", tn6);
                let ae3 = cx.exprs[a0l];
                chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", msg6, ae3.file, ae3.start, ae3.end);
                return cty_error(cx);
            }
            if aname == "atomic_store" {
                if argn != 3 {
                    var msg7: u8[>..] = [];
                    format(msg7, "'atomic_store' expects 3 arguments, found ", argn);
                    chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg7, x.file, x.start, x.end);
                    return cty_error(cx);
                }
                let a0s = arg_expr_at(cx, ahead, 0);
                let ts = check_expr(cx, chk, a0s, -1);
                let pts = prune_ty(cx, chk, ts);
                var inner_s = -1;
                if cx.ctys[pts].kind == CT_PTR && cx.ctys[pts].a == 1 {
                    inner_s = cx.ctys[pts].b;
                }
                if inner_s < 0 {
                    let ae = cx.exprs[a0s];
                    chk_err(cx, "HAPL_ATOMIC_BAD_OPERAND", "'atomic_store' requires a *mut pointer", ae.file, ae.start, ae.end);
                    return cty_error(cx);
                }
                let a1s = arg_expr_at(cx, ahead, 1);
                let vt2 = check_expr(cx, chk, a1s, inner_s);
                let ae1 = cx.exprs[a1s];
                unify_ctx(cx, chk, inner_s, vt2, ae1.file, ae1.start, ae1.end, "stored value type");
                check_expr(cx, chk, arg_expr_at(cx, ahead, 2), -1);
                return cty_void(cx);
            }
            if aname == "atomic_add" {
                if argn != 3 {
                    var msg8: u8[>..] = [];
                    format(msg8, "'atomic_add' expects 3 arguments, found ", argn);
                    chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg8, x.file, x.start, x.end);
                    return cty_error(cx);
                }
                let a0a = arg_expr_at(cx, ahead, 0);
                let ta = check_expr(cx, chk, a0a, -1);
                let pta = prune_ty(cx, chk, ta);
                var inner_a = -1;
                if cx.ctys[pta].kind == CT_PTR && cx.ctys[pta].a == 1 {
                    inner_a = cx.ctys[pta].b;
                }
                if inner_a < 0 {
                    let ae = cx.exprs[a0a];
                    chk_err(cx, "HAPL_ATOMIC_BAD_OPERAND", "'atomic_add' requires a *mut pointer", ae.file, ae.start, ae.end);
                    return cty_error(cx);
                }
                let inner_ap = prune_ty(cx, chk, inner_a);
                if cx.ctys[inner_ap].kind != CT_INT {
                    var msg9: u8[>..] = [];
                    var tn9:  u8[>..] = [];
                    ty_name(cx, chk, inner_a, tn9);
                    format(msg9, "'atomic_add' requires an integer target, found ", tn9);
                    let ae = cx.exprs[a0a];
                    chk_err(cx, "HAPL_ATOMIC_BAD_TYPE", msg9, ae.file, ae.start, ae.end);
                    return cty_error(cx);
                }
                let a1a = arg_expr_at(cx, ahead, 1);
                let vt3 = check_expr(cx, chk, a1a, inner_a);
                let ae1a = cx.exprs[a1a];
                unify_ctx(cx, chk, inner_a, vt3, ae1a.file, ae1a.start, ae1a.end, "atomic_add delta type");
                check_expr(cx, chk, arg_expr_at(cx, ahead, 2), -1);
                return inner_a;
            }
            // atomic_compare_exchange
            if argn != 4 {
                var msg10: u8[>..] = [];
                format(msg10, "'atomic_compare_exchange' expects 4 arguments, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg10, x.file, x.start, x.end);
                return cty_error(cx);
            }
            var a1c = ahead;
            if cx.callargs[a1c].next >= 0 { a1c = cx.callargs[a1c].next; }
            if !cx.callargs[a1c].inout {
                let ae = cx.exprs[cx.callargs[a1c].expr];
                chk_err(cx, "HAPL_ATOMIC_BAD_OPERAND", "'atomic_compare_exchange' expected value must be passed inout", ae.file, ae.start, ae.end);
                return cty_error(cx);
            }
            let a0c = arg_expr_at(cx, ahead, 0);
            let tc = check_expr(cx, chk, a0c, -1);
            let ptc = prune_ty(cx, chk, tc);
            var inner_c = -1;
            if cx.ctys[ptc].kind == CT_PTR && cx.ctys[ptc].a == 1 {
                inner_c = cx.ctys[ptc].b;
            }
            if inner_c < 0 {
                let ae = cx.exprs[a0c];
                chk_err(cx, "HAPL_ATOMIC_BAD_OPERAND", "'atomic_compare_exchange' requires a *mut pointer", ae.file, ae.start, ae.end);
                return cty_error(cx);
            }
            let a1ce = arg_expr_at(cx, ahead, 1);
            let et = check_expr(cx, chk, a1ce, inner_c);
            let ae1c = cx.exprs[a1ce];
            unify_ctx(cx, chk, inner_c, et, ae1c.file, ae1c.start, ae1c.end, "expected value type");
            let a2ce = arg_expr_at(cx, ahead, 2);
            let dt = check_expr(cx, chk, a2ce, inner_c);
            let ae2c = cx.exprs[a2ce];
            unify_ctx(cx, chk, inner_c, dt, ae2c.file, ae2c.start, ae2c.end, "desired value type");
            check_expr(cx, chk, arg_expr_at(cx, ahead, 3), -1);
            return cty_bool(cx);
        }
    }
    // Raw-pointer / volatile / asm intrinsics
    if cal.kind == EK_IDENT {
        let cname = sym_text(cx, cal.a);
        if cname == "addr_of" || cname == "addr_of_mut" {
            if argn != 1 {
                var msg: u8[>..] = [];
                format(msg, "'", cname, "' expects 1 argument, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                return cty_error(cx);
            }
            if cname == "addr_of_mut" && chk.unsafe_depth == 0 {
                chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", "'addr_of_mut' requires an 'unsafe' block", cal.file, cal.start, cal.end);
            }
            let a0e = arg_expr_at(cx, ahead, 0);
            let t = check_expr(cx, chk, a0e, -1);
            let ak = cx.exprs[a0e].kind;
            if ak != EK_IDENT && ak != EK_MEMBER && ak != EK_INDEX {
                var msg2: u8[>..] = [];
                let ae = cx.exprs[a0e];
                format(msg2, "'", cname, "' requires a place expression (local, field, or index)");
                chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", msg2, ae.file, ae.start, ae.end);
            }
            var mut_flag = 0;
            if cname == "addr_of_mut" { mut_flag = 1; }
            return cty_mk(cx, CT_PTR, mut_flag, prune_ty(cx, chk, t));
        }
        if cname == "read_ptr" || cname == "volatile_read" {
            if argn != 1 {
                var msg: u8[>..] = [];
                format(msg, "'", cname, "' expects 1 argument, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                return cty_error(cx);
            }
            if chk.unsafe_depth == 0 {
                var msg2: u8[>..] = [];
                format(msg2, "'", cname, "' requires an 'unsafe' block");
                chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", msg2, cal.file, cal.start, cal.end);
            }
            let a0e3 = arg_expr_at(cx, ahead, 0);
            let t3 = check_expr(cx, chk, a0e3, -1);
            let pt3 = prune_ty(cx, chk, t3);
            if cx.ctys[pt3].kind == CT_PTR { return cx.ctys[pt3].b; }
            var msg3: u8[>..] = [];
            var tn3:  u8[>..] = [];
            ty_name(cx, chk, pt3, tn3);
            format(msg3, "'", cname, "' requires a raw pointer argument, found ", tn3);
            let ae3 = cx.exprs[a0e3];
            chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", msg3, ae3.file, ae3.start, ae3.end);
            return cty_error(cx);
        }
        if cname == "write_ptr" || cname == "volatile_write" {
            if argn != 2 {
                var msg: u8[>..] = [];
                format(msg, "'", cname, "' expects 2 arguments, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                return cty_error(cx);
            }
            if chk.unsafe_depth == 0 {
                var msg2: u8[>..] = [];
                format(msg2, "'", cname, "' requires an 'unsafe' block");
                chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", msg2, cal.file, cal.start, cal.end);
            }
            let a0e4 = arg_expr_at(cx, ahead, 0);
            let t4 = check_expr(cx, chk, a0e4, -1);
            let pt4 = prune_ty(cx, chk, t4);
            var inner4 = -1;
            if cx.ctys[pt4].kind == CT_PTR && cx.ctys[pt4].a == 1 {
                inner4 = cx.ctys[pt4].b;
            } else if cx.ctys[pt4].kind == CT_PTR {
                var msg3: u8[>..] = [];
                format(msg3, "'", cname, "' requires a *mut pointer");
                let ae = cx.exprs[a0e4];
                chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", msg3, ae.file, ae.start, ae.end);
                return cty_error(cx);
            } else {
                var msg4: u8[>..] = [];
                var tn4:  u8[>..] = [];
                ty_name(cx, chk, pt4, tn4);
                format(msg4, "'", cname, "' requires a raw pointer argument, found ", tn4);
                let ae = cx.exprs[a0e4];
                chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", msg4, ae.file, ae.start, ae.end);
                return cty_error(cx);
            }
            let a1e4 = arg_expr_at(cx, ahead, 1);
            let vt4 = check_expr(cx, chk, a1e4, inner4);
            let ae1 = cx.exprs[a1e4];
            unify_ctx(cx, chk, inner4, vt4, ae1.file, ae1.start, ae1.end, "written value type");
            return cty_void(cx);
        }
        if cname == "compact_from_ptr" {
            if argn != 1 {
                var msg: u8[>..] = [];
                format(msg, "'compact_from_ptr' expects 1 argument, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                return cty_error(cx);
            }
            let a0e5 = arg_expr_at(cx, ahead, 0);
            let t5 = check_expr(cx, chk, a0e5, -1);
            let pt5 = prune_ty(cx, chk, t5);
            if cx.ctys[pt5].kind != CT_PTR {
                var msg2: u8[>..] = [];
                var tn5:  u8[>..] = [];
                ty_name(cx, chk, pt5, tn5);
                format(msg2, "'compact_from_ptr' requires a raw pointer argument, found ", tn5);
                let ae = cx.exprs[a0e5];
                chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", msg2, ae.file, ae.start, ae.end);
                return cty_error(cx);
            }
            let inner5 = cx.ctys[pt5].b;
            var cid = -1;
            var di = 0;
            while di < cx.nomdefs.len {
                if sym_text(cx, cx.nomdefs[di].name) == "CompactPtr" {
                    cid = di;
                    break;
                }
                di += 1;
            }
            if cid >= 0 {
                var khead = -1;
                var ktail = -1;
                kid_add(cx, khead, ktail, inner5);
                let idx5 = cty_mk(cx, CT_NOMINAL, cid, 0);
                cx.ctys[idx5].kid0 = khead;
                cx.ctys[idx5].kidn = 1;
                return idx5;
            }
            let ae5 = cx.exprs[a0e5];
            chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", "'compact_from_ptr' requires CompactPtr from std/core (import it)", ae5.file, ae5.start, ae5.end);
            return cty_error(cx);
        }
        if cname == "compact_to_ptr" || cname == "compact_to_mut_ptr" {
            if argn != 1 {
                var msg: u8[>..] = [];
                format(msg, "'", cname, "' expects 1 argument, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                return cty_error(cx);
            }
            if chk.unsafe_depth == 0 {
                var msg2: u8[>..] = [];
                format(msg2, "'", cname, "' requires an 'unsafe' block");
                chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", msg2, cal.file, cal.start, cal.end);
            }
            let a0e6 = arg_expr_at(cx, ahead, 0);
            let t6 = check_expr(cx, chk, a0e6, -1);
            let pt6 = prune_ty(cx, chk, t6);
            var inner6 = -1;
            if cx.ctys[pt6].kind == CT_NOMINAL && cx.ctys[pt6].kidn > 0 &&
               sym_text(cx, cx.nomdefs[cx.ctys[pt6].a].name) == "CompactPtr" {
                inner6 = cx.kids[cx.ctys[pt6].kid0].v;
            }
            if inner6 < 0 {
                var msg3: u8[>..] = [];
                format(msg3, "'", cname, "' requires a CompactPtr argument");
                let ae = cx.exprs[a0e6];
                chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", msg3, ae.file, ae.start, ae.end);
                return cty_error(cx);
            }
            var mf = 0;
            if cname == "compact_to_mut_ptr" { mf = 1; }
            return cty_mk(cx, CT_PTR, mf, inner6);
        }
        if cname == "asm" {
            if chk.unsafe_depth == 0 {
                chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", "'asm' requires an 'unsafe' block", cal.file, cal.start, cal.end);
            }
            if argn == 0 {
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", "'asm' expects at least a template argument", x.file, x.start, x.end);
                return cty_void(cx);
            }
            let a0e7 = arg_expr_at(cx, ahead, 0);
            if cx.exprs[a0e7].kind != EK_STRLIT {
                let ae = cx.exprs[a0e7];
                chk_err(cx, "HAPL_ASM_TEMPLATE_NOT_LITERAL", "'asm' template must be a string literal", ae.file, ae.start, ae.end);
            }
            var ci = 1;
            while ci < argn {
                let ae7 = arg_expr_at(cx, ahead, ci);
                let t7 = check_expr(cx, chk, ae7, -1);
                let pt7 = prune_ty(cx, chk, t7);
                let pk7 = cx.ctys[pt7].kind;
                let ok7 = pk7 == CT_INT || pk7 == CT_FLOAT || pk7 == CT_BOOL || pk7 == CT_CHAR ||
                    pk7 == CT_PTR || pk7 == CT_VAR || pk7 == CT_ERROR;
                if !ok7 {
                    var msg7: u8[>..] = [];
                    var tn7:  u8[>..] = [];
                    ty_name(cx, chk, pt7, tn7);
                    format(msg7, "'asm' operand has unsupported type ", tn7);
                    let ee7 = cx.exprs[ae7];
                    chk_err(cx, "HAPL_ASM_BAD_OPERAND", msg7, ee7.file, ee7.start, ee7.end);
                }
                ci += 1;
            }
            return cty_void(cx);
        }
        let target = conv_target_ty(cx, cname);
        if target >= 0 {
            if argn != 1 {
                var msg: u8[>..] = [];
                format(msg, "conversion '", cname, "' expects 1 argument, found ", argn);
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
            }
            var cur = ahead;
            while cur >= 0 {
                let a = cx.callargs[cur];
                let t8 = check_expr(cx, chk, a.expr, -1);
                let pt8 = prune_ty(cx, chk, t8);
                let pk8 = cx.ctys[pt8].kind;
                if !(cty_is_numeric(cx, pt8) || pk8 == CT_VAR || pk8 == CT_ERROR) {
                    var msg2: u8[>..] = [];
                    var tn8:  u8[>..] = [];
                    ty_name(cx, chk, pt8, tn8);
                    format(msg2, "conversion '", cname, "' requires a numeric argument, found ", tn8);
                    let ae8 = cx.exprs[a.expr];
                    chk_err(cx, "HAPL_TYPE_MISMATCH", msg2, ae8.file, ae8.start, ae8.end);
                }
                cur = a.next;
            }
            if expected >= 0 {
                unify_ctx(cx, chk, expected, target, x.file, x.start, x.end, "conversion result type");
            }
            return target;
        }
        if cname == "vec_new" && argn == 0 {
            let elem = fresh_var(cx, chk);
            var khead = -1;
            var ktail = -1;
            kid_add(cx, khead, ktail, elem);
            let ty = cty_mk(cx, CT_NOMINAL, chk.vec_def, 0);
            cx.ctys[ty].kid0 = khead;
            cx.ctys[ty].kidn = 1;
            if expected >= 0 {
                unify_ctx(cx, chk, expected, ty, x.file, x.start, x.end, "vec_new result type");
            }
            return ty;
        }
        if cname == "println" || cname == "print" {
            var cur = ahead;
            while cur >= 0 {
                check_expr(cx, chk, cx.callargs[cur].expr, -1);
                cur = cx.callargs[cur].next;
            }
            return cty_void(cx);
        }
        // Generic function call
        var sig_ty_g = -1;
        var sig_gp0 = 0;
        var sig_gpn = 0;
        {
            let sig = cx.values.get(cal.a);
            if sig {
                sig_ty_g = sig.ty;
                sig_gp0 = sig.gp0;
                sig_gpn = sig.gpn;
            }
        }
        if sig_ty_g >= 0 && sig_gpn > 0 {
            let saved = cx.subst_syms.len;
            var gi = sig_gp0;
            while gi < sig_gp0 + sig_gpn {
                let v = fresh_var(cx, chk);
                subst_push(cx, cx.bounds[gi].param, v);
                gi += 1;
            }
            let fty = substitute_params(cx, sig_ty_g);
            if cx.ctys[fty].kind == CT_FN {
                let ft = cx.ctys[fty];
                if ft.kidn != argn {
                    var msg: u8[>..] = [];
                    format(msg, "expected ", ft.kidn, " argument(s), found ", argn);
                    chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg, x.file, x.start, x.end);
                }
                var cur = ahead;
                var pcur = ft.kid0;
                while cur >= 0 {
                    let a = cx.callargs[cur];
                    var exp = -1;
                    if pcur >= 0 {
                        exp = strip_inout(cx, cx.kids[pcur].v);
                        pcur = cx.kids[pcur].next;
                    }
                    let ae = cx.exprs[a.expr];
                    let at = check_expr(cx, chk, a.expr, exp);
                    if exp >= 0 {
                        unify_ctx(cx, chk, exp, at, ae.file, ae.start, ae.end, "argument type");
                    }
                    cur = a.next;
                }
                var gj = sig_gp0;
                while gj < sig_gp0 + sig_gpn {
                    let b = cx.bounds[gj];
                    if b.iface >= 0 {
                        let concrete = subst_lookup(cx, b.param);
                        if concrete >= 0 {
                            let cp = prune_ty(cx, chk, concrete);
                            check_conformance(cx, chk, cp, b.iface, cal.file, cal.start, cal.end);
                        }
                    }
                    gj += 1;
                }
                let ret = ft.a;
                subst_pop_to(cx, saved);
                return ret;
            }
            subst_pop_to(cx, saved);
        }
    }
    // Method call dispatch
    if cal.kind == EK_MEMBER {
        let base_ty = check_expr(cx, chk, cal.a, -1);
        let fnd, rt = check_method_call(cx, chk, expr, base_ty, cal.b, cal.c, cal.d, ahead, argn);
        if fnd { return rt; }
        let mt = member_type(cx, chk, base_ty, cal.b, cal.file, cal.c, cal.d);
        return apply_callable(cx, chk, expr, mt, cal.file, cal.start, cal.end, ahead, argn);
    }
    let ct = check_expr(cx, chk, callee, -1);
    return apply_callable(cx, chk, expr, ct, cal.file, cal.start, cal.end, ahead, argn);
}

fn conv_target_ty(cx: Cx&, cname: u8[:]) -> i64 {
    if cname == "to_i64" { return cty_int(cx, IK_I64); }
    if cname == "to_u64" { return cty_int(cx, IK_U64); }
    if cname == "to_i32" { return cty_int(cx, IK_I32); }
    if cname == "to_u32" { return cty_int(cx, IK_U32); }
    if cname == "to_f64" { return cty_float(cx, 1); }
    if cname == "to_f32" { return cty_float(cx, 0); }
    if cname == "to_u8" { return cty_int(cx, IK_U8); }
    if cname == "to_i8" { return cty_int(cx, IK_I8); }
    if cname == "to_u16" { return cty_int(cx, IK_U16); }
    if cname == "to_i16" { return cty_int(cx, IK_I16); }
    if cname == "to_usize" { return cty_int(cx, IK_USIZE); }
    if cname == "to_isize" { return cty_int(cx, IK_ISIZE); }
    return -1;
}

// ---- members / construction ----

recursive fn member_type(cx: Cx&, chk: Chk&, base_ty: i64, name: i64, nfile: i64, ns: i64, ne: i64) -> i64 {
    let bt = prune_ty(cx, chk, base_ty);
    let bk = cx.ctys[bt].kind;
    if bk == CT_ERROR { return cty_error(cx); }
    if bk == CT_NOMINAL {
        let def_id = cx.ctys[bt].a;
        if def_id < 0 || def_id >= cx.nomdefs.len { return cty_error(cx); }
        let def = cx.nomdefs[def_id];
        let name_is_raw = sym_text(cx, name) == "raw";
        if name_is_raw && def.module_file != chk.current_module &&
           (def.kind == NK_OPAQUE || def.kind == NK_IMPORTED) {
            var msg: u8[>..] = [];
            format(msg, "'.raw' of '", sym_text(cx, def.name), "' is private to its defining module");
            chk_err(cx, "HAPL_TYPE_RAW_PRIVATE", msg, nfile, ns, ne);
            return cty_error(cx);
        }
        if def.kind == NK_STRUCT {
            var fj = def.a;
            while fj < def.a + def.b {
                if cx.nomfields[fj].name == name {
                    let saved = subst_frame_nominal(cx, def_id, cx.ctys[bt].kid0);
                    let rt = substitute_params(cx, cx.nomfields[fj].ty);
                    subst_pop_to(cx, saved);
                    return rt;
                }
                fj += 1;
            }
            var msg: u8[>..] = [];
            format(msg, "type '", sym_text(cx, def.name), "' has no field '", sym_text(cx, name), "'");
            chk_err(cx, "HAPL_TYPE_UNKNOWN_FIELD", msg, nfile, ns, ne);
            return cty_error(cx);
        }
        if def.kind == NK_OPAQUE {
            if name_is_raw {
                if def.module_file != chk.current_module {
                    var msg: u8[>..] = [];
                    format(msg, "'.raw' of '", sym_text(cx, def.name), "' is private to its defining module");
                    chk_err(cx, "HAPL_TYPE_RAW_PRIVATE", msg, nfile, ns, ne);
                    return cty_error(cx);
                }
                let saved2 = subst_frame_nominal(cx, def_id, cx.ctys[bt].kid0);
                let rt2 = substitute_params(cx, def.a);
                subst_pop_to(cx, saved2);
                return rt2;
            }
            var msg2: u8[>..] = [];
            format(msg2, "opaque type '", sym_text(cx, def.name), "' has no member '", sym_text(cx, name), "' outside its operator table");
            chk_err(cx, "HAPL_TYPE_UNKNOWN_MEMBER", msg2, nfile, ns, ne);
            return cty_error(cx);
        }
        if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
            var msg3: u8[>..] = [];
            format(msg3, "'", sym_text(cx, name), "' accessed on enum type '", sym_text(cx, def.name), "' is not a value (expected a variant)");
            chk_err(cx, "HAPL_TYPE_UNKNOWN_MEMBER", msg3, nfile, ns, ne);
            return cty_error(cx);
        }
        // Interface / Imported
        if sym_text(cx, name) == "length" && def_name_is(cx, def_id, "Vec") {
            return cty_usize(cx);
        }
        var msg4: u8[>..] = [];
        format(msg4, "type '", sym_text(cx, def.name), "' has no member '", sym_text(cx, name), "'");
        chk_err(cx, "HAPL_TYPE_UNKNOWN_MEMBER", msg4, nfile, ns, ne);
        return cty_error(cx);
    }
    if bk == CT_SLICE {
        let nm = sym_text(cx, name);
        if nm == "length" { return cty_usize(cx); }
        if nm == "ptr" {
            return cty_mk(cx, CT_PTR, 0, cx.ctys[bt].a);
        }
        var msg: u8[>..] = [];
        format(msg, "slice has no member '", nm, "'");
        chk_err(cx, "HAPL_TYPE_UNKNOWN_MEMBER", msg, nfile, ns, ne);
        return cty_error(cx);
    }
    if bk == CT_ARRAY || bk == CT_STR {
        if sym_text(cx, name) == "length" { return cty_usize(cx); }
        var msg: u8[>..] = [];
        var tn:  u8[>..] = [];
        ty_name(cx, chk, bt, tn);
        format(msg, "type ", tn, " has no member '", sym_text(cx, name), "'");
        chk_err(cx, "HAPL_TYPE_UNKNOWN_MEMBER", msg, nfile, ns, ne);
        return cty_error(cx);
    }
    if bk == CT_TUPLE {
        let nm2 = sym_text(cx, name);
        let idx = parse_usize_str(nm2);
        if idx >= 0 && idx < cx.ctys[bt].kidn {
            var cur = cx.ctys[bt].kid0;
            var i = 0;
            while i < idx {
                cur = cx.kids[cur].next;
                i += 1;
            }
            return cx.kids[cur].v;
        }
        var msg: u8[>..] = [];
        format(msg, "tuple has no component '", nm2, "'");
        chk_err(cx, "HAPL_TYPE_UNKNOWN_MEMBER", msg, nfile, ns, ne);
        return cty_error(cx);
    }
    if bk == CT_PTR {
        if chk.unsafe_depth == 0 {
            chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", "dereferencing a raw pointer requires an 'unsafe' block", nfile, ns, ne);
            return cty_error(cx);
        }
        return member_type(cx, chk, cx.ctys[bt].b, name, nfile, ns, ne);
    }
    var msg: u8[>..] = [];
    var tn:  u8[>..] = [];
    ty_name(cx, chk, bt, tn);
    format(msg, "type ", tn, " has no member '", sym_text(cx, name), "'");
    chk_err(cx, "HAPL_TYPE_UNKNOWN_MEMBER", msg, nfile, ns, ne);
    return cty_error(cx);
}

recursive fn check_member(cx: Cx&, chk: Chk&, expr: i64) -> i64 {
    let x = cx.exprs[expr];
    let base = cx.exprs[x.a];
    if base.kind == EK_IDENT && lookup_local(chk, base.a) < 0 {
        let got = chk.def_by_name.get(base.a);
        if got {
            let def = cx.nomdefs[got];
            if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
                var j = def.a;
                while j < def.a + def.b {
                    let v = cx.nomvariants[j];
                    if v.name == x.b {
                        if v.payload == 0 {
                            var khead = -1;
                            var ktail = -1;
                            var kn = 0;
                            var cur = def.par0;
                            while cur >= 0 {
                                kid_add(cx, khead, ktail, fresh_var(cx, chk));
                                kn += 1;
                                cur = cx.kids[cur].next;
                            }
                            let idx = cty_mk(cx, CT_NOMINAL, got, 0);
                            cx.ctys[idx].kid0 = khead;
                            cx.ctys[idx].kidn = kn;
                            return idx;
                        }
                        var msg: u8[>..] = [];
                        format(msg, "variant '", sym_text(cx, x.b), "' requires arguments (use '", sym_text(cx, base.a), "(…)')");
                        chk_err(cx, "HAPL_TYPE_VARIANT_NEEDS_ARGS", msg, x.file, x.c, x.d);
                        return cty_error(cx);
                    }
                    j += 1;
                }
                var msg2: u8[>..] = [];
                format(msg2, "type '", sym_text(cx, base.a), "' has no variant '", sym_text(cx, x.b), "'");
                chk_err(cx, "HAPL_TYPE_UNKNOWN_VARIANT", msg2, x.file, x.c, x.d);
                return cty_error(cx);
            }
        }
    }
    let bt = check_expr(cx, chk, x.a, -1);
    return member_type(cx, chk, bt, x.b, x.file, x.c, x.d);
}

fn stack_seen_contains(chk: Chk&, sym: i64) -> bool {
    var i = 0;
    while i < chk.seen_syms.len {
        if chk.seen_syms[i] == sym { return true; }
        i += 1;
    }
    return false;
}

recursive fn check_construct(cx: Cx&, chk: Chk&, expr: i64) -> i64 {
    let x = cx.exprs[expr];
    let type_name = x.a;
    var got = -1;
    {
        let go = chk.def_by_name.get(type_name);
        if go { got = go; }
    }
    if got < 0 {
        var cur = x.kid0;
        while cur >= 0 {
            check_expr(cx, chk, cx.finits[cur].value, -1);
            cur = cx.finits[cur].next;
        }
        return cty_error(cx);
    }
    let def = cx.nomdefs[got];
    if def.kind != NK_STRUCT {
        {
            var msg: u8[>..] = [];
            format(msg, "'", sym_text(cx, type_name), "' which {…}' requires a struct type, found '", sym_text(cx, def.name), "'");
            chk_err(cx, "HAPL_TYPE_CONSTRUCT_NON_STRUCT", msg, x.file, x.b, x.c);
        }
        var cur = x.kid0;
        while cur >= 0 {
            check_expr(cx, chk, cx.finits[cur].value, -1);
            cur = cx.finits[cur].next;
        }
        return cty_error(cx);
    }
    let saved = cx.subst_syms.len;
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var cur2 = def.par0;
    while cur2 >= 0 {
        let fv = fresh_var(cx, chk);
        subst_push(cx, cx.kids[cur2].v, fv);
        kid_add(cx, khead, ktail, fv);
        kn += 1;
        cur2 = cx.kids[cur2].next;
    }
    let seen_saved = chk.seen_syms.len;
    var cur = x.kid0;
    while cur >= 0 {
        let f = cx.finits[cur];
        var fty = -1;
        var found_f = false;
        var fj = def.a;
        while fj < def.a + def.b {
            if cx.nomfields[fj].name == f.name {
                fty = cx.nomfields[fj].ty;
                found_f = true;
                break;
            }
            fj += 1;
        }
        let fe = cx.exprs[f.value];
        if found_f {
            if stack_seen_contains(chk, f.name) {
                var msg: u8[>..] = [];
                format(msg, "field '", sym_text(cx, f.name), "' initialized twice");
                chk_err(cx, "HAPL_TYPE_DUPLICATE_FIELD", msg, x.file, f.nstart, f.nend);
            } else {
                chk.seen_syms.push(f.name);
            }
            let exp = substitute_params(cx, fty);
            let t = check_expr(cx, chk, f.value, exp);
            unify_ctx(cx, chk, exp, t, fe.file, fe.start, fe.end, "field type");
        } else {
            {
                var msg2: u8[>..] = [];
                format(msg2, "type '", sym_text(cx, type_name), "' has no field '", sym_text(cx, f.name), "'");
                chk_err(cx, "HAPL_TYPE_UNKNOWN_FIELD", msg2, x.file, f.nstart, f.nend);
            }
            check_expr(cx, chk, f.value, -1);
        }
        cur = f.next;
    }
    var fj2 = def.a;
    while fj2 < def.a + def.b {
        let fname = cx.nomfields[fj2].name;
        if !stack_seen_contains(chk, fname) {
            var msg3: u8[>..] = [];
            format(msg3, "construction of '", sym_text(cx, type_name), "' is missing field '", sym_text(cx, fname), "' (use 'which' for exhaustive construction)");
            chk_err(cx, "HAPL_TYPE_MISSING_FIELD", msg3, x.file, x.b, x.c);
        }
        fj2 += 1;
    }
    while chk.seen_syms.len > seen_saved { chk.seen_syms.pop(); }
    subst_pop_to(cx, saved);
    let idx = cty_mk(cx, CT_NOMINAL, got, 0);
    cx.ctys[idx].kid0 = khead;
    cx.ctys[idx].kidn = kn;
    return idx;
}

fn lookup_operator(cx: Cx&, chk: Chk&, def_id: i64, op: u8[:], t1: i64, t2: i64, def_args_head: i64) -> bool, i64, i64, i64 {
    let saved = subst_frame_nominal(cx, def_id, def_args_head);
    var fb_head = -1;
    var fb_ret = -1;
    var have_fb = false;
    var oi = 0;
    while oi < cx.rtops.len {
        let o = cx.rtops[oi];
        if o.owner == def_id && arena_slice(o.op_off, o.op_len) == op && o.parn == 2 {
            var phead = -1;
            var ptail = -1;
            var pn = 0;
            var srcs = o.par0;
            while srcs >= 0 {
                let st = substitute_params(cx, cx.kids[srcs].v);
                cx.kids.push(Kid { v: st, next: -1 });
                let nidx = cx.kids.len - 1;
                if phead < 0 { phead = nidx; }
                if ptail >= 0 { cx.kids[ptail].next = nidx; }
                ptail = nidx;
                pn += 1;
                srcs = cx.kids[srcs].next;
            }
            let ret = substitute_params(cx, o.ret);
            var exact = pn == 2;
            if exact {
                let pa = prune_ty(cx, chk, cx.kids[phead].v);
                let pb = prune_ty(cx, chk, cx.kids[cx.kids[phead].next].v);
                if !ty_struct_eq(cx, pa, prune_ty(cx, chk, t1)) { exact = false; }
                if !ty_struct_eq(cx, pb, prune_ty(cx, chk, t2)) { exact = false; }
            }
            if exact {
                subst_pop_to(cx, saved);
                return true, phead, pn, ret;
            }
            if !have_fb {
                fb_head = phead;
                fb_ret = ret;
                have_fb = true;
            }
        }
        oi += 1;
    }
    subst_pop_to(cx, saved);
    if have_fb {
        return true, fb_head, 2, fb_ret;
    }
    return false, -1, 0, -1;
}

fn binop_spelling(op: i64) -> u8[:] {
    if op == BO_ADD { return "+"; }
    if op == BO_SUB { return "-"; }
    if op == BO_MUL { return "*"; }
    if op == BO_DIV { return "/"; }
    if op == BO_MOD { return "%"; }
    if op == BO_EQ { return "=="; }
    if op == BO_NOTEQ { return "!="; }
    if op == BO_LT { return "<"; }
    if op == BO_LTEQ { return "<="; }
    if op == BO_GT { return ">"; }
    if op == BO_GTEQ { return ">="; }
    if op == BO_AND { return "&&"; }
    if op == BO_OR { return "||"; }
    return "|>";
}

fn check_binop_types(cx: Cx&, chk: Chk&, op: i64, lt_in: i64, rt_in: i64, file: i64, start: i64, end: i64) -> i64 {
    let lt = prune_ty(cx, chk, lt_in);
    let rt = prune_ty(cx, chk, rt_in);
    let lk = cx.ctys[lt].kind;
    if lk == CT_NOMINAL {
        let def_id = cx.ctys[lt].a;
        let op_str = binop_spelling(op);
        let found_op, par_head, parn, ret = lookup_operator(cx, chk, def_id, op_str, lt, rt, cx.ctys[lt].kid0);
        if found_op {
            var pcur = par_head;
            var args2 = 0;
            while pcur >= 0 && args2 < parn {
                var at = lt;
                if args2 == 1 { at = rt; }
                unify_ctx(cx, chk, cx.kids[pcur].v, at, file, start, end, "operator operand");
                pcur = cx.kids[pcur].next;
                args2 += 1;
            }
            return ret;
        }
        if op != BO_EQ && op != BO_NOTEQ {
            var msg: u8[>..] = [];
            var tn:  u8[>..] = [];
            ty_name(cx, chk, lt, tn);
            format(msg, "operator '", op_str, "' is not defined for type ", tn, " (not in its operator table)");
            chk_err(cx, "HAPL_TYPE_UNKNOWN_OPERATOR", msg, file, start, end);
            return cty_error(cx);
        }
    }
    if op == BO_AND || op == BO_OR {
        let bt = cty_bool(cx);
        unify_ctx(cx, chk, bt, lt, file, start, end, "logical operand");
        let bt2 = cty_bool(cx);
        unify_ctx(cx, chk, bt2, rt, file, start, end, "logical operand");
        return cty_bool(cx);
    }
    if op == BO_EQ || op == BO_NOTEQ {
        unify_ctx(cx, chk, lt, rt, file, start, end, "equality operands");
        return cty_bool(cx);
    }
    if op == BO_LT || op == BO_LTEQ || op == BO_GT || op == BO_GTEQ {
        if cty_is_numeric(cx, lt) || lk == CT_VAR || lk == CT_STR || lk == CT_CHAR {
            unify_ctx(cx, chk, lt, rt, file, start, end, "comparison operands");
            return cty_bool(cx);
        }
        if lk == CT_ERROR { return cty_bool(cx); }
        var msg: u8[>..] = [];
        var tn:  u8[>..] = [];
        ty_name(cx, chk, lt, tn);
        format(msg, "type ", tn, " is not ordered");
        chk_err(cx, "HAPL_TYPE_BAD_COMPARISON", msg, file, start, end);
        return cty_bool(cx);
    }
    // arithmetic
    let rk = cx.ctys[rt].kind;
    if lk == CT_STR && rk == CT_STR && op == BO_ADD {
        return cty_str(cx);
    }
    if lk == CT_PTR || rk == CT_PTR {
        if chk.unsafe_depth == 0 {
            chk_err(cx, "HAPL_TYPE_UNSAFE_REQUIRED", "pointer arithmetic requires an 'unsafe' block", file, start, end);
            return cty_error(cx);
        }
        let ptr_l = lk == CT_PTR;
        let ptr_r = rk == CT_PTR;
        if ptr_l && ptr_r {
            if op == BO_SUB { return cty_int(cx, IK_I64); }
            chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", "cannot add two raw pointers", file, start, end);
            return cty_error(cx);
        }
        if op == BO_MUL || op == BO_DIV || op == BO_MOD {
            chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", "pointer arithmetic supports only + and - with an integer", file, start, end);
            return cty_error(cx);
        }
        var pty = lt;
        var oty = rt;
        if !ptr_l {
            pty = rt;
            oty = lt;
        }
        let op_pruned = prune_ty(cx, chk, oty);
        let okk = cx.ctys[op_pruned].kind;
        if !(cty_is_numeric(cx, op_pruned) || okk == CT_VAR || okk == CT_ERROR) {
            chk_err(cx, "HAPL_TYPE_BAD_POINTER_OPERAND", "pointer arithmetic requires an integer operand", file, start, end);
            return cty_error(cx);
        }
        return prune_ty(cx, chk, pty);
    }
    if cty_is_numeric(cx, lt) || lk == CT_VAR || lk == CT_ERROR {
        unify_ctx(cx, chk, lt, rt, file, start, end, "arithmetic operands");
        let lt_p = prune_ty(cx, chk, lt);
        if cx.ctys[lt_p].kind == CT_VAR {
            let nv = fresh_numeric_var(cx, chk);
            unify_ctx(cx, chk, lt, nv, file, start, end, "arithmetic operands");
        }
        return prune_ty(cx, chk, lt);
    }
    var msg: u8[>..] = [];
    var tn:  u8[>..] = [];
    var tn2: u8[>..] = [];
    ty_name(cx, chk, lt, tn);
    ty_name(cx, chk, rt, tn2);
    format(msg, "arithmetic operator cannot be applied to ", tn, " and ", tn2);
    chk_err(cx, "HAPL_TYPE_BAD_ARITHMETIC", msg, file, start, end);
    return cty_error(cx);
}

recursive fn check_pipe(cx: Cx&, chk: Chk&, expr: i64, left: i64, right: i64) -> i64 {
    let x = cx.exprs[expr];
    let lt = check_expr(cx, chk, left, -1);
    let re = cx.exprs[right];
    if re.kind == EK_CALL {
        let ct_raw = check_expr(cx, chk, re.a, -1);
        let ct = prune_ty(cx, chk, ct_raw);
        if cx.ctys[ct].kind == CT_FN {
            let ft = cx.ctys[ct];
            if ft.kidn == 0 {
                chk_err(cx, "HAPL_TYPE_ARG_COUNT", "piped function expects at least the piped argument", x.file, x.start, x.end);
            }
            var exp0 = -1;
            if ft.kid0 >= 0 {
                exp0 = strip_inout(cx, cx.kids[ft.kid0].v);
            }
            let le = cx.exprs[left];
            if exp0 >= 0 {
                unify_ctx(cx, chk, exp0, lt, le.file, le.start, le.end, "piped argument type");
            }
            var cur = re.kid0;
            var pcur = ft.kid0;
            if pcur >= 0 { pcur = cx.kids[pcur].next; }
            while cur >= 0 {
                let a = cx.callargs[cur];
                var exp = -1;
                if pcur >= 0 {
                    exp = strip_inout(cx, cx.kids[pcur].v);
                    pcur = cx.kids[pcur].next;
                }
                let ae = cx.exprs[a.expr];
                let t = check_expr(cx, chk, a.expr, exp);
                if exp >= 0 {
                    unify_ctx(cx, chk, exp, t, ae.file, ae.start, ae.end, "pipe argument type");
                }
                cur = a.next;
            }
            return ft.a;
        }
        var msg: u8[>..] = [];
        var tn:  u8[>..] = [];
        ty_name(cx, chk, ct, tn);
        format(msg, tn, " is not callable in pipe");
        chk_err(cx, "HAPL_TYPE_NOT_CALLABLE", msg, re.file, re.start, re.end);
        return cty_error(cx);
    }
    let ct_raw2 = check_expr(cx, chk, right, -1);
    let ct2 = prune_ty(cx, chk, ct_raw2);
    let ck2 = cx.ctys[ct2].kind;
    if ck2 == CT_FN {
        let ft2 = cx.ctys[ct2];
        if ft2.kidn != 1 {
            var msg2: u8[>..] = [];
            format(msg2, "piped function must take exactly 1 argument here, it takes ", ft2.kidn);
            chk_err(cx, "HAPL_TYPE_ARG_COUNT", msg2, x.file, x.start, x.end);
        }
        if ft2.kid0 >= 0 {
            let e0 = strip_inout(cx, cx.kids[ft2.kid0].v);
            let le2 = cx.exprs[left];
            unify_ctx(cx, chk, e0, lt, le2.file, le2.start, le2.end, "piped argument type");
        }
        return ft2.a;
    }
    if ck2 == CT_ERROR { return cty_error(cx); }
    var msg3: u8[>..] = [];
    var tn3:  u8[>..] = [];
    ty_name(cx, chk, ct2, tn3);
    format(msg3, tn3, " is not callable in pipe");
    chk_err(cx, "HAPL_TYPE_NOT_CALLABLE", msg3, re.file, re.start, re.end);
    return cty_error(cx);
}

recursive fn collect_covered(cx: Cx&, chk: Chk&, pat: i64) {
    let p = cx.pats[pat];
    if p.kind == PK_VARIANT || p.kind == PK_STRUCTVARIANT {
        if !stack_seen_contains(chk, p.a) {
            chk.seen_syms.push(p.a);
        }
        return;
    }
    if p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            collect_covered(cx, chk, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    }
}

fn check_exhaustiveness(cx: Cx&, chk: Chk&, scrut_in: i64, arms_head: i64, file: i64, start: i64, end: i64) {
    let scrut = prune_ty(cx, chk, scrut_in);
    var cur = arms_head;
    while cur >= 0 {
        let arm = cx.arms[cur];
        if arm.guard_expr < 0 {
            let pk = cx.pats[arm.pattern].kind;
            if pk == PK_WILDCARD || pk == PK_BINDER { return; }
        }
        cur = arm.next;
    }
    let sk = cx.ctys[scrut].kind;
    if sk == CT_NOMINAL {
        let def_id = cx.ctys[scrut].a;
        if def_id < 0 || def_id >= cx.nomdefs.len { return; }
        let def = cx.nomdefs[def_id];
        if def.kind != NK_ENUM && def.kind != NK_BUILTIN_ENUM { return; }
        let saved = chk.seen_syms.len;
        var cur2 = arms_head;
        while cur2 >= 0 {
            let arm2 = cx.arms[cur2];
            if arm2.guard_expr < 0 {
                collect_covered(cx, chk, arm2.pattern);
            }
            cur2 = arm2.next;
        }
        var msg: u8[>..] = [];
        var tn:  u8[>..] = [];
        ty_name(cx, chk, scrut, tn);
        format(msg, "non-exhaustive match on ", tn, ": missing ");
        var any_missing = false;
        var first_m = true;
        var j = def.a;
        while j < def.a + def.b {
            let vn = cx.nomvariants[j].name;
            if !stack_seen_contains(chk, vn) {
                if !first_m { msg.append(", "); }
                first_m = false;
                any_missing = true;
                msg.append(sym_text(cx, vn));
            }
            j += 1;
        }
        while chk.seen_syms.len > saved { chk.seen_syms.pop(); }
        if any_missing {
            chk_err(cx, "HAPL_TYPE_NONEXHAUSTIVE_MATCH", msg, file, start, end);
        }
        return;
    }
    if sk == CT_BOOL {
        var t_cov = false;
        var f_cov = false;
        var cur3 = arms_head;
        while cur3 >= 0 {
            let arm3 = cx.arms[cur3];
            if arm3.guard_expr < 0 {
                let pk3 = cx.pats[arm3.pattern].kind;
                if pk3 == PK_BOOLLIT {
                    if cx.pats[arm3.pattern].a == 1 { t_cov = true; }
                    else { f_cov = true; }
                } else if pk3 == PK_OR {
                    var oc = cx.pats[arm3.pattern].kid0;
                    while oc >= 0 {
                        let op = cx.pats[cx.kids[oc].v];
                        if op.kind == PK_BOOLLIT {
                            if op.a == 1 { t_cov = true; }
                            else { f_cov = true; }
                        }
                        oc = cx.kids[oc].next;
                    }
                }
            }
            cur3 = arm3.next;
        }
        if !(t_cov && f_cov) {
            var msg:  u8[>..]     = [];
            var miss: const u8[:] = "true";
            if t_cov { miss = "false"; }
            format(msg, "non-exhaustive match on Bool: missing ", miss);
            chk_err(cx, "HAPL_TYPE_NONEXHAUSTIVE_MATCH", msg, file, start, end);
        }
    }
}

// Entry: check_program + final pruning/names (Rust typecheck()).
// Specials must be interned first via special_symbols(cx, chk).
fn typecheck_program(cx: Cx&, chk: Chk&) {
    check_program(cx, chk);
    var ids: i64[>..] = [];
    cx.expr_types.each() { k, _v => ids.push(k); };
    var i = 0;
    while i < ids.len {
        var tval = -1;
        {
            let t = cx.expr_types.get(ids[i]);
            if t { tval = t; }
        }
        if tval >= 0 { default_unresolved(cx, chk, tval); }
        i += 1;
    }
    i = 0;
    while i < ids.len {
        var tval2 = -1;
        {
            let t2 = cx.expr_types.get(ids[i]);
            if t2 { tval2 = t2; }
        }
        if tval2 >= 0 {
            let pruned = prune_ty(cx, chk, tval2);
            cx.expr_types.insert(ids[i], pruned);
        }
        i += 1;
    }
    i = 0;
    while i < ids.len {
        var tval3 = -1;
        {
            let t3 = cx.expr_types.get(ids[i]);
            if t3 { tval3 = t3; }
        }
        if tval3 >= 0 {
            var out: u8[>..] = [];
            ty_name(cx, chk, tval3, out);
            let off, len = arena_put(out);
            cx.type_names.insert(ids[i], StrRef { off: off, len: len });
        }
        i += 1;
    }
}
