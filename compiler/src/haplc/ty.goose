// Core type representation (spec §3), ported from ty.rs at 31fdee4.
// Nominal types are rigid: Nominal(def_id, args) never unifies with
// its representation. Inference variables carry numeric/float flags;
// unresolved numerics default at declaration boundaries. Error is the
// sole permissive recovery type.
//
// Types are arena indices into cx.ctys (CTy). Payloads by kind:
//   CT_INT      a = IntKind (IK_*)
//   CT_FLOAT    a = 0 F32, 1 F64
//   CT_FN       kids = params, a = return
//   CT_TUPLE    kids = elements
//   CT_SLICE    a = element
//   CT_ARRAY    a = element, b = length (-1 = unknown)
//   CT_NOMINAL  a = def id, kids = type arguments
//   CT_PARAM    a = Symbol
//   CT_VAR      a = inference variable id
//   CT_INOUT    a = inner
//   CT_PTR      a = mutable 0/1, b = inner
//
// Generic substitution uses frame stacks on Cx (subst_syms/subst_tys):
// push a frame, recurse, pop to the saved length. Dictionaries cannot
// be held across recursive calls in Goose (§7.8); the stacks can,
// because frames are pushed/popped around the recursion and lookups
// scan top-down (innermost binding wins, like a substitution map).

import std;
import cx;
import dictionary;

const CT_VOID:    i64 = 0;
const CT_NOTHING: i64 = 1;
const CT_BOOL:    i64 = 2;
const CT_CHAR:    i64 = 3;
const CT_STR:     i64 = 4;
const CT_INT:     i64 = 5;
const CT_FLOAT:   i64 = 6;
const CT_FN:      i64 = 7;
const CT_TUPLE:   i64 = 8;
const CT_SLICE:   i64 = 9;
const CT_ARRAY:   i64 = 10;
const CT_NOMINAL: i64 = 11;
const CT_PARAM:   i64 = 12;
const CT_VAR:     i64 = 13;
const CT_INOUT:   i64 = 14;
const CT_PTR:     i64 = 15;
const CT_ERROR:   i64 = 16;

const IK_I8:    i64 = 0;
const IK_I16:   i64 = 1;
const IK_I32:   i64 = 2;
const IK_I64:   i64 = 3;
const IK_U8:    i64 = 4;
const IK_U16:   i64 = 5;
const IK_U32:   i64 = 6;
const IK_U64:   i64 = 7;
const IK_ISIZE: i64 = 8;
const IK_USIZE: i64 = 9;

const NK_OPAQUE:       i64 = 0;
const NK_STRUCT:       i64 = 1;
const NK_ENUM:         i64 = 2;
const NK_INTERFACE:    i64 = 3;
const NK_BUILTIN_ENUM: i64 = 4;
const NK_IMPORTED:     i64 = 5;

struct BoundInfo {
    iface: i64 = -1,
    arg0:  i64 = -1,
    argn:  i64 = 0,
}

// Checker transient state (the Rust Checker struct minus tables that
// live in Cx: defs/values/expr_types/mimpls are persistent there).
root struct Chk {
    subst:                i64[>..]                   = [],
    numf:                 bool[>..]                  = [],
    floatf:               bool[>..]                  = [],
    next_var:             i64                        = 0,
    scope_syms:           i64[>..]                   = [],
    scope_tys:            i64[>..]                   = [],
    scope_marks:          i64[>..]                   = [],
    tp_syms:              i64[>..]                   = [],
    tp_marks:             i64[>..]                   = [],
    bounds:               dictionary<i64, BoundInfo> = dictionary<i64, BoundInfo> {},
    fn_ret:               i64[>..]                   = [],
    loop_depth:           i64                        = 0,
    unsafe_depth:         i64                        = 0,
    current_self:         i64                        = -1,
    current_module:       i64                        = -1,
    result_def:           i64                        = 0,
    optional_def:         i64                        = 0,
    validation_error_def: i64                        = 0,
    cstring_def:          i64                        = 0,
    vec_def:              i64                        = 0,
    sp_result:            i64                        = -1,
    sp_optional:          i64                        = -1,
    sp_ordering:          i64                        = -1,
    sp_validation_error:  i64                        = -1,
    sp_cstring:           i64                        = -1,
    sp_vec:               i64                        = -1,
    sp_t:                 i64                        = -1,
    sp_e:                 i64                        = -1,
    sp_ok:                i64                        = -1,
    sp_err:               i64                        = -1,
    sp_some:              i64                        = -1,
    sp_none:              i64                        = -1,
    sp_less:              i64                        = -1,
    sp_equal:             i64                        = -1,
    sp_greater:           i64                        = -1,
    def_by_name:          dictionary<i64, i64>       = dictionary<i64, i64> {},
    seen_syms:            i64[>..]                   = [],
}

fn int_kind_from_name(w: u8[:]) -> i64 {
    if w == "Int8" { return IK_I8; }
    if w == "Int16" { return IK_I16; }
    if w == "Int32" { return IK_I32; }
    if w == "Int64" { return IK_I64; }
    if w == "UInt8" { return IK_U8; }
    if w == "UInt16" { return IK_U16; }
    if w == "UInt32" { return IK_U32; }
    if w == "UInt64" { return IK_U64; }
    if w == "ISize" { return IK_ISIZE; }
    if w == "UIntSize" { return IK_USIZE; }
    return -1;
}

fn int_kind_name(k: i64) -> u8[:] {
    if k == IK_I8 { return "Int8"; }
    if k == IK_I16 { return "Int16"; }
    if k == IK_I32 { return "Int32"; }
    if k == IK_I64 { return "Int64"; }
    if k == IK_U8 { return "UInt8"; }
    if k == IK_U16 { return "UInt16"; }
    if k == IK_U32 { return "UInt32"; }
    if k == IK_U64 { return "UInt64"; }
    if k == IK_ISIZE { return "ISize"; }
    return "UIntSize";
}

fn int_kind_is_signed(k: i64) -> bool {
    return k == IK_I8 || k == IK_I16 || k == IK_I32 || k == IK_I64 || k == IK_ISIZE;
}

fn cty_mk(cx: Cx&, kind: i64, a: i64, b: i64) -> i64 {
    let idx = cx.ctys.len;
    cx.ctys.push(CTy { kind: kind, a: a, b: b, kid0: -1, kidn: 0 });
    return idx;
}

fn cty_void(cx: Cx&) -> i64 { return cty_mk(cx, CT_VOID, -1, 0); }
fn cty_nothing(cx: Cx&) -> i64 { return cty_mk(cx, CT_NOTHING, -1, 0); }
fn cty_bool(cx: Cx&) -> i64 { return cty_mk(cx, CT_BOOL, -1, 0); }
fn cty_char(cx: Cx&) -> i64 { return cty_mk(cx, CT_CHAR, -1, 0); }
fn cty_str(cx: Cx&) -> i64 { return cty_mk(cx, CT_STR, -1, 0); }
fn cty_error(cx: Cx&) -> i64 { return cty_mk(cx, CT_ERROR, -1, 0); }
fn cty_int(cx: Cx&, k: i64) -> i64 { return cty_mk(cx, CT_INT, k, 0); }
fn cty_float(cx: Cx&, f: i64) -> i64 { return cty_mk(cx, CT_FLOAT, f, 0); }
fn cty_int64(cx: Cx&) -> i64 { return cty_int(cx, IK_I64); }
fn cty_float64(cx: Cx&) -> i64 { return cty_float(cx, 1); }
fn cty_usize(cx: Cx&) -> i64 { return cty_int(cx, IK_USIZE); }

fn cty_is_numeric(cx: Cx&, ty: i64) -> bool {
    let k = cx.ctys[ty].kind;
    return k == CT_INT || k == CT_FLOAT;
}

fn cty_is_int(cx: Cx&, ty: i64) -> bool {
    return cx.ctys[ty].kind == CT_INT;
}

fn strip_inout(cx: Cx&, ty: i64) -> i64 {
    if cx.ctys[ty].kind == CT_INOUT { return cx.ctys[ty].a; }
    return ty;
}

fn fresh_var(cx: Cx&, chk: Chk&) -> i64 {
    let v = chk.next_var;
    chk.next_var += 1;
    chk.subst.push(-1);
    chk.numf.push(false);
    chk.floatf.push(false);
    return cty_mk(cx, CT_VAR, v, 0);
}

fn fresh_numeric_var(cx: Cx&, chk: Chk&) -> i64 {
    let v = chk.next_var;
    chk.next_var += 1;
    chk.subst.push(-1);
    chk.numf.push(true);
    chk.floatf.push(false);
    return cty_mk(cx, CT_VAR, v, 0);
}

fn fresh_float_var(cx: Cx&, chk: Chk&) -> i64 {
    let v = chk.next_var;
    chk.next_var += 1;
    chk.subst.push(-1);
    chk.numf.push(false);
    chk.floatf.push(true);
    return cty_mk(cx, CT_VAR, v, 0);
}

recursive fn prune_ty(cx: Cx&, chk: Chk&, ty: i64) -> i64 {
    let t = cx.ctys[ty];
    if t.kind == CT_VAR {
        if t.a >= 0 && t.a < chk.subst.len && chk.subst[t.a] >= 0 {
            return prune_ty(cx, chk, chk.subst[t.a]);
        }
        return ty;
    }
    if t.kind == CT_FN || t.kind == CT_TUPLE || t.kind == CT_NOMINAL {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let p = prune_ty(cx, chk, cx.kids[cur].v);
            cx.kids.push(Kid { v: p, next: -1 });
            let nidx = cx.kids.len - 1;
            if khead < 0 { khead = nidx; }
            if ktail >= 0 { cx.kids[ktail].next = nidx; }
            ktail = nidx;
            kn += 1;
            cur = cx.kids[cur].next;
        }
        var idx = -1;
        if t.kind == CT_FN {
            idx = cty_mk(cx, CT_FN, prune_ty(cx, chk, t.a), 0);
        } else if t.kind == CT_TUPLE {
            idx = cty_mk(cx, CT_TUPLE, -1, 0);
        } else {
            idx = cty_mk(cx, CT_NOMINAL, t.a, 0);
        }
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if t.kind == CT_SLICE || t.kind == CT_INOUT {
        return cty_mk(cx, t.kind, prune_ty(cx, chk, t.a), 0);
    }
    if t.kind == CT_ARRAY {
        return cty_mk(cx, CT_ARRAY, prune_ty(cx, chk, t.a), t.b);
    }
    if t.kind == CT_PTR {
        return cty_mk(cx, CT_PTR, t.a, prune_ty(cx, chk, t.b));
    }
    return ty;
}

recursive fn occurs_ty(cx: Cx&, chk: Chk&, v: i64, ty: i64) -> bool {
    let p = prune_ty(cx, chk, ty);
    let t = cx.ctys[p];
    if t.kind == CT_VAR { return t.a == v; }
    if t.kind == CT_FN || t.kind == CT_TUPLE || t.kind == CT_NOMINAL {
        var cur = t.kid0;
        while cur >= 0 {
            if occurs_ty(cx, chk, v, cx.kids[cur].v) { return true; }
            cur = cx.kids[cur].next;
        }
        if t.kind == CT_FN { return occurs_ty(cx, chk, v, t.a); }
        return false;
    }
    if t.kind == CT_SLICE || t.kind == CT_INOUT || t.kind == CT_ARRAY {
        return occurs_ty(cx, chk, v, t.a);
    }
    if t.kind == CT_PTR { return occurs_ty(cx, chk, v, t.b); }
    return false;
}

// Structural equality on (already pruned) types, mirroring derived Eq.
recursive fn ty_struct_eq(cx: Cx&, a: i64, b: i64) -> bool {
    let ta = cx.ctys[a];
    let tb = cx.ctys[b];
    if ta.kind != tb.kind { return false; }
    if ta.kind == CT_FN {
        if ta.kidn != tb.kidn { return false; }
        var ca = ta.kid0;
        var cb = tb.kid0;
        while ca >= 0 {
            if !ty_struct_eq(cx, cx.kids[ca].v, cx.kids[cb].v) { return false; }
            ca = cx.kids[ca].next;
            cb = cx.kids[cb].next;
        }
        return ty_struct_eq(cx, ta.a, tb.a);
    }
    if ta.kind == CT_TUPLE || ta.kind == CT_NOMINAL {
        if ta.a != tb.a { return false; }
        if ta.kidn != tb.kidn { return false; }
        var ca = ta.kid0;
        var cb = tb.kid0;
        while ca >= 0 {
            if !ty_struct_eq(cx, cx.kids[ca].v, cx.kids[cb].v) { return false; }
            ca = cx.kids[ca].next;
            cb = cx.kids[cb].next;
        }
        return true;
    }
    if ta.kind == CT_SLICE || ta.kind == CT_INOUT || ta.kind == CT_ARRAY {
        if ta.kind == CT_ARRAY && ta.b != tb.b { return false; }
        return ty_struct_eq(cx, ta.a, tb.a);
    }
    if ta.kind == CT_PTR {
        if ta.a != tb.a { return false; }
        return ty_struct_eq(cx, ta.b, tb.b);
    }
    return ta.a == tb.a && ta.b == tb.b;
}

// ---- substitution frames (on Cx stacks; see header) ----

fn subst_push(cx: Cx&, sym: i64, ty: i64) {
    cx.subst_syms.push(sym);
    cx.subst_tys.push(ty);
}

fn subst_lookup(cx: Cx&, sym: i64) -> i64 {
    var i = cx.subst_syms.len - 1;
    while i >= 0 {
        if cx.subst_syms[i] == sym { return cx.subst_tys[i]; }
        i -= 1;
    }
    return -1;
}

fn subst_pop_to(cx: Cx&, saved: i64) {
    while cx.subst_syms.len > saved {
        cx.subst_syms.pop();
        cx.subst_tys.pop();
    }
}

// Push frame mapping def's params to the given argument types (kids list).
// Returns saved stack length for subst_pop_to.
fn subst_frame_nominal(cx: Cx&, def_id: i64, arg_head: i64) -> i64 {
    let saved = cx.subst_syms.len;
    if def_id < 0 || def_id >= cx.nomdefs.len { return saved; }
    let def = cx.nomdefs[def_id];
    var cur = def.par0;
    var acur = arg_head;
    while cur >= 0 && acur >= 0 {
        subst_push(cx, cx.kids[cur].v, cx.kids[acur].v);
        cur = cx.kids[cur].next;
        acur = cx.kids[acur].next;
    }
    return saved;
}

// Substitute generic Params using the current subst stack.
recursive fn substitute_params(cx: Cx&, ty: i64) -> i64 {
    let t = cx.ctys[ty];
    if t.kind == CT_PARAM {
        let got = subst_lookup(cx, t.a);
        if got >= 0 { return got; }
        return ty;
    }
    if t.kind == CT_FN || t.kind == CT_TUPLE || t.kind == CT_NOMINAL {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let p = substitute_params(cx, cx.kids[cur].v);
            cx.kids.push(Kid { v: p, next: -1 });
            let nidx = cx.kids.len - 1;
            if khead < 0 { khead = nidx; }
            if ktail >= 0 { cx.kids[ktail].next = nidx; }
            ktail = nidx;
            kn += 1;
            cur = cx.kids[cur].next;
        }
        var idx = -1;
        if t.kind == CT_FN {
            idx = cty_mk(cx, CT_FN, substitute_params(cx, t.a), 0);
        } else if t.kind == CT_TUPLE {
            idx = cty_mk(cx, CT_TUPLE, -1, 0);
        } else {
            idx = cty_mk(cx, CT_NOMINAL, t.a, 0);
        }
        cx.ctys[idx].kid0 = khead;
        cx.ctys[idx].kidn = kn;
        return idx;
    }
    if t.kind == CT_SLICE || t.kind == CT_INOUT {
        return cty_mk(cx, t.kind, substitute_params(cx, t.a), 0);
    }
    if t.kind == CT_ARRAY {
        return cty_mk(cx, CT_ARRAY, substitute_params(cx, t.a), t.b);
    }
    if t.kind == CT_PTR {
        return cty_mk(cx, CT_PTR, t.a, substitute_params(cx, t.b));
    }
    return ty;
}

recursive fn contains_param_or_var(cx: Cx&, ty: i64) -> bool {
    let t = cx.ctys[ty];
    if t.kind == CT_PARAM || t.kind == CT_VAR { return true; }
    if t.kind == CT_FN || t.kind == CT_TUPLE || t.kind == CT_NOMINAL {
        var cur = t.kid0;
        while cur >= 0 {
            if contains_param_or_var(cx, cx.kids[cur].v) { return true; }
            cur = cx.kids[cur].next;
        }
        if t.kind == CT_FN { return contains_param_or_var(cx, t.a); }
        return false;
    }
    if t.kind == CT_SLICE || t.kind == CT_INOUT || t.kind == CT_ARRAY {
        return contains_param_or_var(cx, t.a);
    }
    if t.kind == CT_PTR { return contains_param_or_var(cx, t.b); }
    return false;
}

// Rendered type name (Rust Checker::type_name, which prunes first).
recursive fn ty_name(cx: Cx&, chk: Chk&, ty: i64, out: u8[>..]&) {
    let p = prune_ty(cx, chk, ty);
    let t = cx.ctys[p];
    if t.kind == CT_VOID { out.append("Void"); return; }
    if t.kind == CT_NOTHING { out.append("Nothing"); return; }
    if t.kind == CT_BOOL { out.append("Bool"); return; }
    if t.kind == CT_CHAR { out.append("Char"); return; }
    if t.kind == CT_STR { out.append("String"); return; }
    if t.kind == CT_INT { out.append(int_kind_name(t.a)); return; }
    if t.kind == CT_FLOAT {
        if t.a == 0 { out.append("Float32"); }
        else { out.append("Float64"); }
        return;
    }
    if t.kind == CT_FN {
        out.append("lambda(");
        var cur = t.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            ty_name(cx, chk, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.append(") -> ");
        ty_name(cx, chk, t.a, out);
        return;
    }
    if t.kind == CT_TUPLE {
        out.push('(');
        var cur = t.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            ty_name(cx, chk, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.push(')');
        return;
    }
    if t.kind == CT_SLICE {
        out.push('[');
        ty_name(cx, chk, t.a, out);
        out.push(']');
        return;
    }
    if t.kind == CT_ARRAY {
        out.push('[');
        ty_name(cx, chk, t.a, out);
        if t.b >= 0 { format(out, "; ", t.b); }
        else { out.append("; ?"); }
        out.push(']');
        return;
    }
    if t.kind == CT_NOMINAL {
        var base: const u8[:] = "<type>";
        if t.a >= 0 && t.a < cx.nomdefs.len {
            base = sym_text(cx, cx.nomdefs[t.a].name);
        }
        out.append(base);
        if t.kidn > 0 {
            out.push('[');
            var cur = t.kid0;
            var first = true;
            while cur >= 0 {
                if !first { out.append(", "); }
                first = false;
                ty_name(cx, chk, cx.kids[cur].v, out);
                cur = cx.kids[cur].next;
            }
            out.push(']');
        }
        return;
    }
    if t.kind == CT_PARAM {
        out.append(sym_text(cx, t.a));
        return;
    }
    if t.kind == CT_VAR {
        format(out, "?t", t.a);
        return;
    }
    if t.kind == CT_INOUT {
        out.append("inout ");
        ty_name(cx, chk, t.a, out);
        return;
    }
    if t.kind == CT_PTR {
        if t.a == 1 { out.append("*mut "); }
        else { out.append("*const "); }
        ty_name(cx, chk, t.b, out);
        return;
    }
    out.append("<error>");
}

fn ty_name_str(cx: Cx&, chk: Chk&, ty: i64) -> u8[>..] {
    var out: u8[>..] = [];
    ty_name(cx, chk, ty, out);
    return out;
}

// ---- target layout model (LP64 C17 ABI, documented in spec 8.2) ----

fn align_up(v: i64, a: i64) -> i64 {
    if a <= 1 { return v; }
    return ((v + a - 1) / a) * a;
}

recursive fn layout_rec(cx: Cx&, ty: i64) -> i64, i64 {
    let t = cx.ctys[ty];
    if t.kind == CT_PARAM {
        // Follow substitution links iteratively: a param can map to
        // itself (e.g. laying out Result[T, E] frames T->T), which
        // must terminate as the default pointer size instead of
        // recursing forever.
        var cur_ty = ty;
        var steps = 0;
        while steps < 64 {
            let ct = cx.ctys[cur_ty];
            if ct.kind != CT_PARAM { return layout_rec(cx, cur_ty); }
            let got = subst_lookup(cx, ct.a);
            if got < 0 || got == cur_ty { return 8, 8; }
            cur_ty = got;
            steps += 1;
        }
        return 8, 8;
    }
    if t.kind == CT_BOOL { return 1, 1; }
    if t.kind == CT_CHAR { return 4, 4; }
    if t.kind == CT_INT {
        if t.a == IK_I8 || t.a == IK_U8 { return 1, 1; }
        if t.a == IK_I16 || t.a == IK_U16 { return 2, 2; }
        if t.a == IK_I32 || t.a == IK_U32 { return 4, 4; }
        return 8, 8;
    }
    if t.kind == CT_FLOAT {
        if t.a == 0 { return 4, 4; }
        return 8, 8;
    }
    if t.kind == CT_STR { return 24, 8; }
    if t.kind == CT_SLICE { return 16, 8; }
    if t.kind == CT_PTR { return 8, 8; }
    if t.kind == CT_FN { return 16, 8; }
    if t.kind == CT_VOID { return 1, 1; }
    if t.kind == CT_INOUT { return 8, 8; }
    if t.kind == CT_ARRAY {
        let es, ea = layout_rec(cx, t.a);
        var n = t.b;
        if n < 0 { n = 0; }
        return es * n, ea;
    }
    if t.kind == CT_TUPLE {
        var offset = 0;
        var max_align = 1;
        var cur = t.kid0;
        while cur >= 0 {
            let sz, al = layout_rec(cx, cx.kids[cur].v);
            if al > max_align { max_align = al; }
            offset = align_up(offset, al) + sz;
            cur = cx.kids[cur].next;
        }
        return align_up(offset, max_align), max_align;
    }
    if t.kind == CT_NOMINAL {
        if t.a < 0 || t.a >= cx.nomdefs.len { return 8, 8; }
        // Recursive nominal reference (def already being laid out
        // higher in this walk): treat as a pointer, matching the
        // pointer-wrapped representation codegen emits for recursive
        // payloads. Without this guard layout_rec expands recursive
        // enums/structs forever (the oracle stack-overflow class).
        var li = 0;
        while li < cx.layout_stack.len {
            if cx.layout_stack[li] == t.a { return 8, 8; }
            li += 1;
        }
        cx.layout_stack.push(t.a);
        let def = cx.nomdefs[t.a];
        let saved = subst_frame_nominal(cx, t.a, t.kid0);
        var result_size = 8;
        var result_align = 8;
        if def.kind == NK_OPAQUE {
            let sz, al = layout_rec(cx, def.a);
            result_size = sz;
            result_align = al;
        } else if def.kind == NK_STRUCT {
            var offset = 0;
            var max_align = 1;
            var j = def.a;
            while j < def.a + def.b {
                let sz, al = layout_rec(cx, cx.nomfields[j].ty);
                if al > max_align { max_align = al; }
                offset = align_up(offset, al) + sz;
                j += 1;
            }
            result_size = align_up(offset, max_align);
            result_align = max_align;
        } else if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
            var max_size = 1;
            var max_align = 1;
            var j = def.a;
            while j < def.a + def.b {
                let sz, al = payload_layout_rec(cx, cx.nomvariants[j]);
                if sz > max_size { max_size = sz; }
                if al > max_align { max_align = al; }
                j += 1;
            }
            let union_align = if max_align > 1 { max_align } else { 1 };
            let union_size = if max_size > 1 { max_size } else { 1 };
            var struct_align = union_align;
            if struct_align < 4 { struct_align = 4; }
            let union_off = align_up(4, union_align);
            result_size = align_up(union_off + union_size, struct_align);
            result_align = struct_align;
        } else if def.kind == NK_INTERFACE {
            result_size = 16;
            result_align = 8;
        }
        subst_pop_to(cx, saved);
        cx.layout_stack.pop();
        return result_size, result_align;
    }
    if t.kind == CT_NOTHING { return 1, 1; }
    return 8, 8;
}

recursive fn payload_layout_rec(cx: Cx&, v: NomVariant) -> i64, i64 {
    if v.payload == 0 { return 1, 1; }
    if v.payload == 1 {
        if v.b == 1 {
            return layout_rec(cx, cx.kids[v.a].v);
        }
        var offset = 0;
        var max_align = 1;
        var cur = v.a;
        while cur >= 0 {
            let sz, al = layout_rec(cx, cx.kids[cur].v);
            if al > max_align { max_align = al; }
            offset = align_up(offset, al) + sz;
            cur = cx.kids[cur].next;
        }
        return align_up(offset, max_align), max_align;
    }
    var offset = 0;
    var max_align = 1;
    var j = v.a;
    while j < v.a + v.b {
        let sz, al = layout_rec(cx, cx.nomfields[j].ty);
        if al > max_align { max_align = al; }
        offset = align_up(offset, al) + sz;
        j += 1;
    }
    return align_up(offset, max_align), max_align;
}

fn layout_of(cx: Cx&, ty: i64) -> i64, i64 {
    return layout_rec(cx, ty);
}

fn parse_usize_str(s: u8[:]) -> i64 {
    // Rust usize::from_str: optional leading '+', then ASCII digits.
    var i = 0;
    if i < s.len && s[i] == '+' { i += 1; }
    if i >= s.len { return -1; }
    var v: i64 = 0;
    while i < s.len {
        let c = s[i];
        if c < '0' || c > '9' { return -1; }
        v = v * 10 + (c - '0');
        i += 1;
    }
    return v;
}

recursive fn field_offset_rec(cx: Cx&, ty: i64, field: u8[:]) -> i64 {
    let t = cx.ctys[ty];
    if t.kind == CT_PARAM {
        let got = subst_lookup(cx, t.a);
        if got >= 0 && got != ty { return field_offset_rec(cx, got, field); }
        return -1;
    }
    if t.kind == CT_NOMINAL {
        if t.a < 0 || t.a >= cx.nomdefs.len { return -1; }
        let def = cx.nomdefs[t.a];
        if def.kind == NK_STRUCT {
            let saved = subst_frame_nominal(cx, t.a, t.kid0);
            var offset = 0;
            var found = -1;
            var j = def.a;
            while j < def.a + def.b {
                let f = cx.nomfields[j];
                let sz, al = layout_rec(cx, f.ty);
                offset = align_up(offset, al);
                if sym_text(cx, f.name) == field {
                    found = offset;
                    break;
                }
                offset += sz;
                j += 1;
            }
            subst_pop_to(cx, saved);
            return found;
        }
        if def.kind == NK_OPAQUE {
            let saved = subst_frame_nominal(cx, t.a, t.kid0);
            let r = field_offset_rec(cx, def.a, field);
            subst_pop_to(cx, saved);
            return r;
        }
        return -1;
    }
    if t.kind == CT_TUPLE {
        let idx = parse_usize_str(field);
        if idx < 0 { return -1; }
        var offset = 0;
        var i = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let sz, al = layout_rec(cx, cx.kids[cur].v);
            offset = align_up(offset, al);
            if i == idx { return offset; }
            offset += sz;
            i += 1;
            cur = cx.kids[cur].next;
        }
        return -1;
    }
    return -1;
}

fn field_offset(cx: Cx&, ty: i64, field: u8[:]) -> i64 {
    return field_offset_rec(cx, ty, field);
}

// Parse an integer literal like Rust's parse::<i128>() after stripping
// '_'; returns (value, ok). Goose i64 is the working range (literals
// beyond i64 wrap differently than i128 — documented deviation risk).
fn parse_i128_lit(raw: u8[:]) -> i64, bool {
    var neg = false;
    var i = 0;
    var any = false;
    var v: i64 = 0;
    if i < raw.len && raw[i] == '-' {
        neg = true;
        i += 1;
    }
    while i < raw.len {
        let c = raw[i];
        if c == '_' { i += 1; continue; }
        if c < '0' || c > '9' { return 0, false; }
        any = true;
        v = v * 10 + (c - '0');
        i += 1;
    }
    if !any { return 0, false; }
    if neg { v = -v; }
    return v, true;
}

fn parse_u64_lit(raw: u8[:]) -> i64, bool {
    // Rust parse::<u64>: optional '+' allowed, '-'/'_' rejected.
    var i = 0;
    if i < raw.len && raw[i] == '+' { i += 1; }
    var any = false;
    var v: i64 = 0;
    while i < raw.len {
        let c = raw[i];
        if c < '0' || c > '9' { return 0, false; }
        any = true;
        v = v * 10 + (c - '0');
        i += 1;
    }
    if !any { return 0, false; }
    return v, true;
}
