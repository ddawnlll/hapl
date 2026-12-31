// Mid-level IR (MLIR) lowering: typed AST (HLIR) -> C-ready IR
// (spec §8), ported from mlir.rs at 31fdee4. MIR lives in Cx arena
// stores (mtds/mfns/mglobals/mstmts/mexprs/...); all MIR strings are
// interned via mstr_intern. Type conversion (mt) uses the Cx
// substitution frame stacks (push/pop around recursion). The
// lowering is queue-based (generic instantiations, operator/method
// impls, lambdas are queued work items with snapshot substitutions).

import std;
import cx;
import diag;
import ty;
import lexer;
import dictionary;

const MTD_STRUCT:  i64 = 0;
const MTD_ENUM:    i64 = 1;
const MTD_OPAQUE:  i64 = 2;
const MTD_CLOSURE: i64 = 3;
const MTD_SLICE:   i64 = 4;
const MTD_ARRAY:   i64 = 5;
const MTD_TUPLE:   i64 = 6;
const MTD_VEC:     i64 = 7;

const MK_LET:      i64 = 0;
const MK_ASSIGN:   i64 = 1;
const MK_RETURN:   i64 = 2;
const MK_IF:       i64 = 3;
const MK_WHILE:    i64 = 4;
const MK_BREAK:    i64 = 5;
const MK_CONTINUE: i64 = 6;
const MK_EXPR:     i64 = 7;
const MK_BLOCK:    i64 = 8;
const MK_CHECK:    i64 = 9;
const MK_DROP:     i64 = 10;
const MK_MATCH:    i64 = 11;

const ME_ADDROF:         i64 = 0;
const ME_VOLATILE_DEREF: i64 = 1;
const ME_WRITE_PTR:      i64 = 2;
const ME_ASM:            i64 = 3;
const ME_SIZEOF:         i64 = 4;
const ME_ALIGNOF:        i64 = 5;
const ME_OFFSETOF:       i64 = 6;
const ME_ATOMIC:         i64 = 7;
const ME_INTLIT:         i64 = 8;
const ME_FLOATLIT:       i64 = 9;
const ME_BOOLLIT:        i64 = 10;
const ME_STRLIT:         i64 = 11;
const ME_CHARLIT:        i64 = 12;
const ME_VAR:            i64 = 13;
const ME_ZEROINIT:       i64 = 14;
const ME_CHECKED_BINOP:  i64 = 15;
const ME_RAW_BINOP:      i64 = 16;
const ME_UNARYOP:        i64 = 17;
const ME_CALLFN:         i64 = 18;
const ME_CALLVALUE:      i64 = 19;
const ME_MEMBER:         i64 = 20;
const ME_INDEXCHECKED:   i64 = 21;
const ME_STRUCTINIT:     i64 = 22;
const ME_ARRAYINIT:      i64 = 23;
const ME_VECLIT:         i64 = 24;
const ME_ENUMINIT:       i64 = 25;
const ME_OPAQUEINIT:     i64 = 26;
const ME_CLOSUREINIT:    i64 = 27;
const ME_STRINGCONCAT:   i64 = 28;
const ME_TOSTRING:       i64 = 29;
const ME_TOCSTRING:      i64 = 30;
const ME_CAST:           i64 = 31;
const ME_DEREF:          i64 = 32;
const ME_CHECKEXPR:      i64 = 33;
const ME_ALLOCCOPY:      i64 = 34;
const ME_TERNARY:        i64 = 35;

const AK_LOAD:  i64 = 0;
const AK_STORE: i64 = 1;
const AK_ADD:   i64 = 2;
const AK_CAS:   i64 = 3;
const AK_FENCE: i64 = 4;

const WI_FNDECL:         i64 = 0;
const WI_OPIMPL:         i64 = 1;
const WI_METHODIMPL:     i64 = 2;
const WI_BUILTINCOMPARE: i64 = 3;
const WI_LAMBDA:         i64 = 4;

const PL_LOCAL:      i64 = 0;
const PL_INOUTPARAM: i64 = 1;
const PL_ENVFIELD:   i64 = 2;
const PL_TEMPLATE:   i64 = 3;

const TM_DISCARD:  i64 = 0;
const TM_ASSIGNTO: i64 = 1;
const TM_RETURN:   i64 = 2;

struct SigEnt {
    par0: i64 = -1,
    parn: i64 = 0,
    ret:  i64 = -1,
}

struct GenEnt {
    gp0: i64 = 0,
    gpn: i64 = 0,
    ty:  i64 = -1,
}

root struct LW {
    counter:            i64                     = 0,
    in_static_assert:   bool                    = false,
    suppress_transfer:  bool                    = false,
    fn_sigs:            dictionary<i64, SigEnt> = dictionary<i64, SigEnt> {},
    generic_fns:        dictionary<i64, GenEnt> = dictionary<i64, GenEnt> {},
    pending:            dictionary<i64, bool>   = dictionary<i64, bool> {},
    decls_by_name:      dictionary<i64, i64>    = dictionary<i64, i64> {},
    ident_counts:       dictionary<i64, i64>    = dictionary<i64, i64> {},
    oi_defs:            i64[>..]                = [],
    oi_ops:             i64[>..]                = [],
    oi_cnames:          i64[>..]                = [],
    sc_syms:            i64[>..]                = [],
    sc_vars:            i64[>..]                = [],
    sc_marks:           i64[>..]                = [],
    drop_marks:         i64[>..]                = [],
    loop_drop_depths:   i64[>..]                = [],
    has_ctx:            bool                    = false,
    fn_name_ref:        i64                     = -1,
    ret_c_ref:          i64                     = -1,
    ret_ty:             i64                     = -1,
    bounds:             dictionary<i64, i64>    = dictionary<i64, i64> {},
    result_var_ref:     i64                     = -1,
    old_map:            dictionary<i64, i64>    = dictionary<i64, i64> {},
    check_ensures_flag: bool                    = false,
    current_module_ref: i64                     = -1,
    qidx:               i64                     = 0,
    stems:              dictionary<i64, i64>    = dictionary<i64, i64> {},
    seen_spans:         i64[>..]                = [],
    free_bound:         i64[>..]                = [],
    free_list:          i64[>..]                = [],
    esc_bound:          i64[>..]                = [],
}

fn mstr_intern(cx: Cx&, s: u8[:]) -> i64 {
    let got = cx.mstr_dict.get(s);
    if got { return got; }
    let off, len = arena_put(s);
    let idx = cx.mstrs.len;
    cx.mstrs.push(StrRef { off: off, len: len });
    cx.mstr_dict.insert(g_arena[off..off + len], idx);
    return idx;
}

fn mstr_text(cx: Cx&, r: i64) -> u8[:] {
    if r < 0 || r >= cx.mstrs.len { return ""; }
    let sr = cx.mstrs[r];
    return arena_slice(sr.off, sr.len);
}

fn mir_sanitize(s: u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var i = 0;
    while i < s.len {
        let c = s[i];
        let ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
        if ok { out.push(c); }
        else { out.push('_'); }
        i += 1;
    }
    if out.len == 0 { out.push('_'); }
    if out.len > 0 && out[0] >= '0' && out[0] <= '9' {
        var out2: u8[>..] = [];
        out2.push('_');
        out2.append(out);
        return out2;
    }
    return out;
}

fn mir_field_name(s: u8[:]) -> u8[>..] {
    return mir_sanitize(s);
}

fn stable_hash(s: u8[:]) -> u8[>..] {
    var h: u64 = 0xcbf29ce484222325;
    for b in s {
        h ^= b as u64;
        h *= 0x100000001b3;
    }
    let hexd = "0123456789abcdef";
    var out:   u8[>..] = [];
    var shift: i64     = 60;
    while shift >= 0 {
        let nib = ((h >> shift) & 15) as! i64;
        out.push(hexd[nib]);
        shift -= 4;
    }
    return out;
}

fn int_c_name(k: i64) -> u8[:] {
    if k == IK_I8 { return "int8_t"; }
    if k == IK_I16 { return "int16_t"; }
    if k == IK_I32 { return "int32_t"; }
    if k == IK_I64 || k == IK_ISIZE { return "int64_t"; }
    if k == IK_U8 { return "uint8_t"; }
    if k == IK_U16 { return "uint16_t"; }
    if k == IK_U32 { return "uint32_t"; }
    return "uint64_t";
}

fn int_suffix_for(c_ty: u8[:]) -> u8[:] {
    if c_ty == "int8_t" { return "i8"; }
    if c_ty == "int16_t" { return "i16"; }
    if c_ty == "int32_t" { return "i32"; }
    if c_ty == "uint8_t" { return "u8"; }
    if c_ty == "uint16_t" { return "u16"; }
    if c_ty == "uint32_t" { return "u32"; }
    if c_ty == "uint64_t" { return "u64"; }
    return "i64";
}

fn arith_name(op: i64) -> u8[:] {
    if op == BO_ADD { return "add"; }
    if op == BO_SUB { return "sub"; }
    if op == BO_MUL { return "mul"; }
    if op == BO_DIV { return "div"; }
    if op == BO_MOD { return "mod"; }
    return "add";
}

fn strip_ptr_text(s: u8[:]) -> u8[:] {
    if s.len > 0 && s[s.len - 1] == '*' {
        return s[..s.len - 1];
    }
    return s;
}

recursive fn contains_nominal(cx: Cx&, ty: i64, def_id: i64) -> bool {
    if ty < 0 { return false; }
    let t = cx.ctys[ty];
    if t.kind == CT_NOMINAL {
        if t.a == def_id { return true; }
        var cur = t.kid0;
        while cur >= 0 {
            if contains_nominal(cx, cx.kids[cur].v, def_id) { return true; }
            cur = cx.kids[cur].next;
        }
        return false;
    }
    if t.kind == CT_FN {
        var cur = t.kid0;
        while cur >= 0 {
            if contains_nominal(cx, cx.kids[cur].v, def_id) { return true; }
            cur = cx.kids[cur].next;
        }
        return contains_nominal(cx, t.a, def_id);
    }
    if t.kind == CT_TUPLE {
        var cur = t.kid0;
        while cur >= 0 {
            if contains_nominal(cx, cx.kids[cur].v, def_id) { return true; }
            cur = cx.kids[cur].next;
        }
        return false;
    }
    if t.kind == CT_SLICE || t.kind == CT_INOUT || t.kind == CT_ARRAY {
        return contains_nominal(cx, t.a, def_id);
    }
    if t.kind == CT_PTR {
        return contains_nominal(cx, t.b, def_id);
    }
    return false;
}

fn lw_err(cx: Cx&, code: u8[:], msg: u8[:], file: i64, start: i64, end: i64) {
    let idx = diag_error(cx, code, msg);
    diag_span(cx, idx, file, start, end);
}

fn lw_unsupported(cx: Cx&, msg: u8[:], file: i64, start: i64, end: i64) {
    lw_err(cx, "HAPL_BACKEND_UNSUPPORTED", msg, file, start, end);
}

fn mir_td_of(cx: Cx&, name_ref: i64) -> i64 {
    var i = 0;
    while i < cx.mtds.len {
        if cx.mtds[i].name == name_ref { return i; }
        i += 1;
    }
    return -1;
}

fn mir_td_add(cx: Cx&, name_ref: i64, kind: i64) -> i64 {
    let idx = cx.mtds.len;
    cx.mtds.push(MirTd { name: name_ref, kind: kind, a: -1, b: 0, kid0: -1, kidn: 0 });
    return idx;
}

fn mir_expr_mk(cx: Cx&, ty_ref: i64, kind: i64) -> i64 {
    let idx = cx.mexprs.len;
    cx.mexprs.push(MirExprRec { ty: ty_ref, kind: kind, a: -1, b: 0, c: -1, d: -1, s: -1, kid0: -1, kidn: 0 });
    return idx;
}

fn mir_stmt_mk(cx: Cx&, kind: i64) -> i64 {
    let idx = cx.mstmts.len;
    cx.mstmts.push(MirStmtRec { kind: kind, next: -1, ty_ref: -1, name_ref: -1, a: -1, b: -1, c: -1, kid0: -1, kidn: 0 });
    return idx;
}

fn mir_stmt_list_add(cx: Cx&, head: i64&, tail: i64&, stmt_idx: i64) {
    cx.mstmts[stmt_idx].next = -1;
    if head < 0 { head = stmt_idx; }
    if tail >= 0 { cx.mstmts[tail].next = stmt_idx; }
    tail = stmt_idx;
}

fn mir_callarg_add(cx: Cx&, head: i64&, tail: i64&, expr: i64, inout: bool) -> i64 {
    let idx = cx.mcargs.len;
    cx.mcargs.push(MCallArg { inout: inout, expr: expr, next: -1 });
    if head < 0 { head = idx; }
    if tail >= 0 { cx.mcargs[tail].next = idx; }
    tail = idx;
    return idx;
}

fn mir_finit_add(cx: Cx&, head: i64&, tail: i64&, name_ref: i64, expr: i64) -> i64 {
    let idx = cx.mfinits.len;
    cx.mfinits.push(MFInit { name: name_ref, expr: expr, next: -1 });
    if head < 0 { head = idx; }
    if tail >= 0 { cx.mfinits[tail].next = idx; }
    tail = idx;
    return idx;
}

fn mir_str_ref_of(cx: Cx&, s: u8[:]) -> i64 {
    return mstr_intern(cx, s);
}

recursive fn mt(cx: Cx&, lw: LW&, ty: i64) -> i64 {
    let t = cx.ctys[ty];
    if t.kind == CT_VOID || t.kind == CT_NOTHING { return mstr_intern(cx, "void"); }
    if t.kind == CT_BOOL { return mstr_intern(cx, "bool"); }
    if t.kind == CT_CHAR { return mstr_intern(cx, "uint32_t"); }
    if t.kind == CT_STR { return mstr_intern(cx, "hapl_String"); }
    if t.kind == CT_INT { return mstr_intern(cx, int_c_name(t.a)); }
    if t.kind == CT_FLOAT {
        if t.a == 0 { return mstr_intern(cx, "float"); }
        return mstr_intern(cx, "double");
    }
    if t.kind == CT_PARAM {
        let got = subst_lookup(cx, t.a);
        if got >= 0 && !(cx.ctys[got].kind == CT_PARAM && cx.ctys[got].a == t.a) {
            return mt(cx, lw, got);
        }
        var msg: u8[>..] = [];
        format(msg, "unresolved type parameter '", sym_text(cx, t.a), "' in backend");
        lw_unsupported(cx, msg, 0, 0, 0);
        return mstr_intern(cx, "int64_t");
    }
    if t.kind == CT_VAR {
        lw_unsupported(cx, "inference variable reached backend (ambiguous type)", 0, 0, 0);
        return mstr_intern(cx, "int64_t");
    }
    if t.kind == CT_ERROR { return mstr_intern(cx, "int64_t"); }
    if t.kind == CT_FN {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        kid_add(cx, khead, ktail, mstr_intern(cx, "void*"));
        kn += 1;
        var cur = t.kid0;
        while cur >= 0 {
            let p = mt(cx, lw, cx.kids[cur].v);
            kid_add(cx, khead, ktail, p);
            kn += 1;
            cur = cx.kids[cur].next;
        }
        let r = mt(cx, lw, t.a);
        var key: u8[>..] = [];
        key.append("fn(");
        var first = true;
        var kc = khead;
        while kc >= 0 {
            if !first { key.push(','); }
            first = false;
            key.append(mstr_text(cx, cx.kids[kc].v));
            kc = cx.kids[kc].next;
        }
        key.append(")->");
        key.append(mstr_text(cx, r));
        var nm: u8[>..] = [];
        nm.append("hapl__fn_");
        nm.append(stable_hash(key));
        let cname = mstr_intern(cx, nm);
        if mir_td_of(cx, cname) < 0 {
            let td = mir_td_add(cx, cname, MTD_CLOSURE);
            cx.mtds[td].a = r;
            cx.mtds[td].kid0 = khead;
            cx.mtds[td].kidn = kn;
        }
        return cname;
    }
    if t.kind == CT_TUPLE {
        if t.kidn == 0 { return mstr_intern(cx, "void"); }
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = t.kid0;
        while cur >= 0 {
            let et = mt_field(cx, lw, cx.kids[cur].v);
            kid_add(cx, khead, ktail, et);
            kn += 1;
            cur = cx.kids[cur].next;
        }
        var nm: u8[>..] = [];
        nm.append("hapl__tuple_");
        var first = true;
        var kc = khead;
        while kc >= 0 {
            if !first { nm.push('_'); }
            first = false;
            nm.append(mir_sanitize(mstr_text(cx, cx.kids[kc].v)));
            kc = cx.kids[kc].next;
        }
        let cname = mstr_intern(cx, nm);
        if mir_td_of(cx, cname) < 0 {
            let td = mir_td_add(cx, cname, MTD_TUPLE);
            cx.mtds[td].kid0 = khead;
            cx.mtds[td].kidn = kn;
        }
        return cname;
    }
    if t.kind == CT_SLICE {
        let et = mt(cx, lw, t.a);
        var nm: u8[>..] = [];
        nm.append("hapl__slice_");
        nm.append(mir_sanitize(mstr_text(cx, et)));
        let cname = mstr_intern(cx, nm);
        if mir_td_of(cx, cname) < 0 {
            let td = mir_td_add(cx, cname, MTD_SLICE);
            cx.mtds[td].a = et;
        }
        return cname;
    }
    if t.kind == CT_ARRAY {
        let et = mt(cx, lw, t.a);
        if t.b >= 0 {
            var nm: u8[>..] = [];
            format(nm, "hapl__array_", mir_sanitize(mstr_text(cx, et)), "_", t.b);
            let cname = mstr_intern(cx, nm);
            if mir_td_of(cx, cname) < 0 {
                let td = mir_td_add(cx, cname, MTD_ARRAY);
                cx.mtds[td].a = et;
                cx.mtds[td].b = t.b;
            }
            return cname;
        }
        lw_unsupported(cx, "array type with non-constant length", 0, 0, 0);
        var nm2: u8[>..] = [];
        nm2.append(mstr_text(cx, et));
        nm2.push('*');
        return mstr_intern(cx, nm2);
    }
    if t.kind == CT_INOUT {
        let inner = mt(cx, lw, t.a);
        var nm: u8[>..] = [];
        nm.append(mstr_text(cx, inner));
        nm.push('*');
        return mstr_intern(cx, nm);
    }
    if t.kind == CT_PTR {
        let it = mt(cx, lw, t.b);
        var nm: u8[>..] = [];
        if t.a == 1 {
            nm.append(mstr_text(cx, it));
        } else {
            nm.append("const ");
            nm.append(mstr_text(cx, it));
        }
        nm.push('*');
        return mstr_intern(cx, nm);
    }
    return mt_nominal(cx, lw, t.a, t.kid0, t.kidn);
}

fn mt_field(cx: Cx&, lw: LW&, ty: i64) -> i64 {
    let substituted = substitute_params(cx, ty);
    if cx.ctys[substituted].kind == CT_VOID {
        return mstr_intern(cx, "uint8_t");
    }
    return mt(cx, lw, ty);
}

recursive fn mt_nominal(cx: Cx&, lw: LW&, def_id: i64, args_head: i64, argn: i64) -> i64 {
    if def_id < 0 || def_id >= cx.nomdefs.len {
        return mstr_intern(cx, "int64_t");
    }
    let def = cx.nomdefs[def_id];
    let def_name_ref = mstr_intern(cx, sym_text(cx, def.name));
    let def_name = mstr_text(cx, def_name_ref);
    if def_name == "EnvResult" { return mstr_intern(cx, "hapl_EnvResult"); }
    if def_name == "RawBuffer" { return mstr_intern(cx, "hapl_RawBuffer"); }
    if def_name == "F64Result" { return mstr_intern(cx, "hapl_F64Result"); }
    if def_name == "I64Result" { return mstr_intern(cx, "hapl_I64Result"); }
    if !def.defined_here && def_name == "CString" {
        return mstr_intern(cx, "const char*");
    }
    if !def.defined_here && def_name == "Vec" {
        var elem_ty = cty_error(cx);
        if argn > 0 && args_head >= 0 {
            elem_ty = cx.kids[args_head].v;
        }
        let elem_sub = substitute_params(cx, elem_ty);
        if cx.ctys[elem_sub].kind == CT_STR {
            return mstr_intern(cx, "hapl_VecStr");
        }
        let et = mt(cx, lw, elem_ty);
        var nm: u8[>..] = [];
        nm.append("hapl_Vec_");
        nm.append(mir_sanitize(mstr_text(cx, et)));
        let cname = mstr_intern(cx, nm);
        if mir_td_of(cx, cname) < 0 {
            let td = mir_td_add(cx, cname, MTD_VEC);
            cx.mtds[td].a = et;
        }
        return cname;
    }
    if !def.defined_here && def.kind == NK_IMPORTED {
        var nm: u8[>..] = [];
        nm.append("hapl__");
        nm.append(mir_sanitize(def_name));
        let cname = mstr_intern(cx, nm);
        if mir_td_of(cx, cname) < 0 {
            mir_td_add(cx, cname, MTD_STRUCT);
        }
        return cname;
    }
    var ahead = -1;
    var atail = -1;
    var acur = args_head;
    while acur >= 0 {
        let st = substitute_params(cx, cx.kids[acur].v);
        kid_add(cx, ahead, atail, st);
        acur = cx.kids[acur].next;
    }
    var mhead = -1;
    var mtail = -1;
    var scur = ahead;
    while scur >= 0 {
        let mtv = mt(cx, lw, cx.kids[scur].v);
        kid_add(cx, mhead, mtail, mtv);
        scur = cx.kids[scur].next;
    }
    var cname = -1;
    {
        var suffix: u8[>..] = [];
        var mcur = mhead;
        var first_arg = true;
        while mcur >= 0 {
            if !first_arg { suffix.append("__"); }
            first_arg = false;
            suffix.append(mir_sanitize(mstr_text(cx, cx.kids[mcur].v)));
            mcur = cx.kids[mcur].next;
        }
        var nm: u8[>..] = [];
        nm.append("hapl__");
        nm.append(mir_sanitize(def_name));
        if suffix.len > 0 {
            nm.append("__");
            nm.append(suffix);
        }
        cname = mstr_intern(cx, nm);
    }
    if mir_td_of(cx, cname) >= 0 {
        return cname;
    }
    let td = mir_td_add(cx, cname, MTD_STRUCT);
    let saved = cx.subst_syms.len;
    var pc = def.par0;
    var av = ahead;
    while pc >= 0 && av >= 0 {
        subst_push(cx, cx.kids[pc].v, cx.kids[av].v);
        pc = cx.kids[pc].next;
        av = cx.kids[av].next;
    }
    if def.kind == NK_OPAQUE {
        let r = mt(cx, lw, def.a);
        cx.mtds[td].kind = MTD_OPAQUE;
        cx.mtds[td].a = r;
    } else if def.kind == NK_STRUCT {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var j = def.a;
        while j < def.a + def.b {
            let f = cx.nomfields[j];
            let substituted_f = substitute_params(cx, f.ty);
            var base = mt_field(cx, lw, substituted_f);
            if contains_nominal(cx, substituted_f, def_id) {
                var nb: u8[>..] = [];
                nb.append(mstr_text(cx, base));
                nb.push('*');
                base = mstr_intern(cx, nb);
            }
            let fidx = cx.mfields.len;
            cx.mfields.push(MField { name: mstr_intern(cx, mir_field_name(sym_text(cx, f.name))), ty: base });
            cx.kids.push(Kid { v: fidx, next: -1 });
            let nidx = cx.kids.len - 1;
            if khead < 0 { khead = nidx; }
            if ktail >= 0 { cx.kids[ktail].next = nidx; }
            ktail = nidx;
            kn += 1;
            j += 1;
        }
        cx.mtds[td].kind = MTD_STRUCT;
        cx.mtds[td].kid0 = khead;
        cx.mtds[td].kidn = kn;
    } else if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var j = def.a;
        while j < def.a + def.b {
            let v = cx.nomvariants[j];
            let vn_ref = mstr_intern(cx, sym_text(cx, v.name));
            var pay_ref = -1;
            if v.payload == 1 {
                if v.b == 1 {
                    let pty = cx.kids[v.a].v;
                    let substituted_p = substitute_params(cx, pty);
                    var base = mt_field(cx, lw, substituted_p);
                    if contains_nominal(cx, substituted_p, def_id) {
                        var nb: u8[>..] = [];
                        nb.append(mstr_text(cx, base));
                        nb.push('*');
                        base = mstr_intern(cx, nb);
                    }
                    pay_ref = base;
                } else {
                    var pcname = -1;
                    {
                        var pnm: u8[>..] = [];
                        pnm.append(mstr_text(cx, cname));
                        pnm.append("__");
                        pnm.append(mir_sanitize(sym_text(cx, v.name)));
                        pcname = mstr_intern(cx, pnm);
                    }
                    pay_ref = pcname;
                    if mir_td_of(cx, pcname) < 0 {
                        let ptd = mir_td_add(cx, pcname, MTD_TUPLE);
                        var pkhead = -1;
                        var pktail = -1;
                        var pkn = 0;
                        var cur2 = v.a;
                        while cur2 >= 0 {
                            let pty2 = cx.kids[cur2].v;
                            let substituted_p2 = substitute_params(cx, pty2);
                            var base2 = mt_field(cx, lw, substituted_p2);
                            if contains_nominal(cx, substituted_p2, def_id) {
                                var nb2: u8[>..] = [];
                                nb2.append(mstr_text(cx, base2));
                                nb2.push('*');
                                base2 = mstr_intern(cx, nb2);
                            }
                            kid_add(cx, pkhead, pktail, base2);
                            pkn += 1;
                            cur2 = cx.kids[cur2].next;
                        }
                        cx.mtds[ptd].kid0 = pkhead;
                        cx.mtds[ptd].kidn = pkn;
                    }
                }
            } else if v.payload == 2 {
                var pcname = -1;
                {
                    var pnm: u8[>..] = [];
                    pnm.append(mstr_text(cx, cname));
                    pnm.append("__");
                    pnm.append(mir_sanitize(sym_text(cx, v.name)));
                    pcname = mstr_intern(cx, pnm);
                }
                pay_ref = pcname;
                if mir_td_of(cx, pcname) < 0 {
                    let ptd = mir_td_add(cx, pcname, MTD_STRUCT);
                    var pkhead = -1;
                    var pktail = -1;
                    var pkn = 0;
                    var fj = v.a;
                    while fj < v.a + v.b {
                        let f = cx.nomfields[fj];
                        let substituted_f = substitute_params(cx, f.ty);
                        var base = mt_field(cx, lw, substituted_f);
                        if contains_nominal(cx, substituted_f, def_id) {
                            var nb: u8[>..] = [];
                            nb.append(mstr_text(cx, base));
                            nb.push('*');
                            base = mstr_intern(cx, nb);
                        }
                        let fidx = cx.mfields.len;
                        cx.mfields.push(MField { name: mstr_intern(cx, mir_field_name(sym_text(cx, f.name))), ty: base });
                        cx.kids.push(Kid { v: fidx, next: -1 });
                        let nidx = cx.kids.len - 1;
                        if pkhead < 0 { pkhead = nidx; }
                        if pktail >= 0 { cx.kids[pktail].next = nidx; }
                        pktail = nidx;
                        pkn += 1;
                        fj += 1;
                    }
                    cx.mtds[ptd].kid0 = pkhead;
                    cx.mtds[ptd].kidn = pkn;
                }
            }
            let vidx = cx.mvariants.len;
            cx.mvariants.push(MVariant { name: vn_ref, pay: pay_ref });
            cx.kids.push(Kid { v: vidx, next: -1 });
            let vnidx = cx.kids.len - 1;
            if khead < 0 { khead = vnidx; }
            if ktail >= 0 { cx.kids[ktail].next = vnidx; }
            ktail = vnidx;
            kn += 1;
            j += 1;
        }
        cx.mtds[td].kind = MTD_ENUM;
        cx.mtds[td].kid0 = khead;
        cx.mtds[td].kidn = kn;
    } else if def.kind == NK_INTERFACE {
        cx.mtds[td].kind = MTD_STRUCT;
        cx.mtds[td].kid0 = -1;
        cx.mtds[td].kidn = 0;
    } else {
        cx.mtds[td].kind = MTD_STRUCT;
        cx.mtds[td].kid0 = -1;
        cx.mtds[td].kidn = 0;
    }
    subst_pop_to(cx, saved);
    return cname;
}

// ---- subst pair segments (workitem snapshots in cx.wsubst) ----

fn subst_seg_lookup(cx: Cx&, start: i64, count: i64, sym: i64) -> i64 {
    var i = start;
    while i < start + count {
        if cx.wsubst[i].sym == sym { return cx.wsubst[i].ty; }
        i += 1;
    }
    return -1;
}

fn subst_seg_push_unique(cx: Cx&, start: i64, sym: i64, ty: i64) {
    var i = start;
    while i < cx.wsubst.len {
        if cx.wsubst[i].sym == sym { return; }
        i += 1;
    }
    cx.wsubst.push(WSubst { sym: sym, ty: ty });
}

fn subst_push_segment(cx: Cx&, start: i64, count: i64) {
    var i = start;
    while i < start + count {
        subst_push(cx, cx.wsubst[i].sym, cx.wsubst[i].ty);
        i += 1;
    }
}

fn subst_snapshot_all(cx: Cx&) -> i64, i64 {
    let start = cx.wsubst.len;
    var i = 0;
    while i < cx.subst_syms.len {
        cx.wsubst.push(WSubst { sym: cx.subst_syms[i], ty: cx.subst_tys[i] });
        i += 1;
    }
    return start, cx.subst_syms.len;
}

fn def_subst_segment(cx: Cx&, def_id: i64, args_head: i64) -> i64, i64 {
    let start = cx.wsubst.len;
    if def_id < 0 || def_id >= cx.nomdefs.len { return start, 0; }
    let def = cx.nomdefs[def_id];
    var pc = def.par0;
    var ac = args_head;
    while pc >= 0 && ac >= 0 {
        cx.wsubst.push(WSubst { sym: cx.kids[pc].v, ty: cx.kids[ac].v });
        pc = cx.kids[pc].next;
        ac = cx.kids[ac].next;
    }
    return start, cx.wsubst.len - start;
}

fn subst_save_all(cx: Cx&) -> i64, i64 {
    return subst_snapshot_all(cx);
}

fn subst_restore_all(cx: Cx&, start: i64, count: i64) {
    while cx.subst_syms.len > 0 {
        cx.subst_syms.pop();
        cx.subst_tys.pop();
    }
    var i = start;
    while i < start + count {
        subst_push(cx, cx.wsubst[i].sym, cx.wsubst[i].ty);
        i += 1;
    }
}

// ---- queue ----

fn queue_push(cx: Cx&, item: WItem) {
    cx.witems.push(item);
}

// ---- scopes ----

fn lw_scope_push(lw: LW&) {
    lw.sc_marks.push(lw.sc_syms.len);
}

fn lw_scope_pop(lw: LW&) {
    let m = lw.sc_marks.pop();
    while lw.sc_syms.len > m {
        lw.sc_syms.pop();
        lw.sc_vars.pop();
    }
}

fn lw_lookup_scope_idx(lw: LW&, sym: i64) -> i64 {
    var i = lw.sc_syms.len - 1;
    while i >= 0 {
        if lw.sc_syms[i] == sym { return lw.sc_vars[i]; }
        i -= 1;
    }
    return -1;
}

fn lw_bind_scope(cx: Cx&, lw: LW&, sym: i64, svar_idx: i64) {
    if lw.sc_marks.len > 0 {
        lw.sc_syms.push(sym);
        lw.sc_vars.push(svar_idx);
    }
}

fn lw_new_svar(cx: Cx&, place_kind: i64, ref1: i64, ref2: i64, ref3: i64, tmpl: i64, ty: i64) -> i64 {
    let idx = cx.svars.len;
    cx.svars.push(ScopeVar {
        place_kind: place_kind, ref1: ref1, ref2: ref2, ref3: ref3,
        tmpl_expr:  tmpl, ty: ty, fresh_owned: false, transferred: false,
    });
    return idx;
}

fn lw_mark_transferred_cx(cx: Cx&, lw: LW&, sym: i64) {
    var i = lw.sc_syms.len - 1;
    while i >= 0 {
        if lw.sc_syms[i] == sym {
            cx.svars[lw.sc_vars[i]].transferred = true;
            return;
        }
        i -= 1;
    }
}

fn lw_mark_fresh(cx: Cx&, lw: LW&, sym: i64) {
    var i = lw.sc_syms.len - 1;
    while i >= 0 {
        if lw.sc_syms[i] == sym {
            cx.svars[lw.sc_vars[i]].fresh_owned = true;
            return;
        }
        i -= 1;
    }
}

fn lw_scope_flags(cx: Cx&, lw: LW&, sym: i64) -> bool, bool {
    var i = lw.sc_syms.len - 1;
    while i >= 0 {
        if lw.sc_syms[i] == sym {
            let sv = cx.svars[lw.sc_vars[i]];
            return sv.fresh_owned, sv.transferred;
        }
        i -= 1;
    }
    return false, true;
}

fn lw_scope_var_place_name(cx: Cx&, lw: LW&, sym: i64) -> i64 {
    let idx = lw_lookup_scope_idx(lw, sym);
    if idx < 0 { return -1; }
    if cx.svars[idx].place_kind == PL_LOCAL {
        return cx.svars[idx].ref1;
    }
    return -1;
}

fn mir_drop_stmt(cx: Cx&, cand: DCand) -> i64 {
    let target = mir_expr_mk(cx, cand.ty, ME_VAR);
    cx.mexprs[target].a = cand.cname;
    let stmt = mir_stmt_mk(cx, MK_DROP);
    cx.mstmts[stmt].a = target;
    cx.mstmts[stmt].ty_ref = cand.ty;
    return stmt;
}

fn lw_push_drop_scope(cx: Cx&, lw: LW&) {
    lw.drop_marks.push(cx.dcands.len);
}

fn lw_pop_drop_scope(cx: Cx&, lw: LW&, head: i64&, tail: i64&) {
    if lw.drop_marks.len == 0 { return; }
    let mark = lw.drop_marks.pop();
    var i = cx.dcands.len - 1;
    while i >= mark {
        let cand = cx.dcands[i];
        let fresh, transferred = lw_scope_flags(cx, lw, cand.sym);
        if fresh && !transferred {
            let stmt = mir_drop_stmt(cx, cand);
            mir_stmt_list_add(cx, head, tail, stmt);
        }
        i -= 1;
    }
    while cx.dcands.len > mark { cx.dcands.pop(); }
}

fn lw_emit_return_drops(cx: Cx&, lw: LW&, head: i64&, tail: i64&) {
    var i = cx.dcands.len - 1;
    while i >= 0 {
        let cand = cx.dcands[i];
        let fresh, transferred = lw_scope_flags(cx, lw, cand.sym);
        if fresh && !transferred {
            let stmt = mir_drop_stmt(cx, cand);
            mir_stmt_list_add(cx, head, tail, stmt);
        }
        i -= 1;
    }
}

fn lw_emit_break_drops(cx: Cx&, lw: LW&, head: i64&, tail: i64&) {
    var depth = 0;
    if lw.loop_drop_depths.len > 0 {
        depth = lw.loop_drop_depths[lw.loop_drop_depths.len - 1];
    }
    var start_idx = cx.dcands.len;
    if depth < lw.drop_marks.len {
        start_idx = lw.drop_marks[depth];
    }
    var i = cx.dcands.len - 1;
    while i >= start_idx {
        let cand = cx.dcands[i];
        let fresh, transferred = lw_scope_flags(cx, lw, cand.sym);
        if fresh && !transferred {
            let stmt = mir_drop_stmt(cx, cand);
            mir_stmt_list_add(cx, head, tail, stmt);
        }
        i -= 1;
    }
}

// ---- fn context / access ----

fn lw_fn_ctx_set(lw: LW&, fn_name_ref: i64, ret_c_ref: i64, ret_ty: i64) {
    lw.has_ctx = true;
    lw.fn_name_ref = fn_name_ref;
    lw.ret_c_ref = ret_c_ref;
    lw.ret_ty = ret_ty;
    lw.result_var_ref = -1;
    lw.old_map.clear();
    lw.check_ensures_flag = false;
}

fn lw_fn_ctx_clear(lw: LW&) {
    lw.has_ctx = false;
    lw.result_var_ref = -1;
    lw.old_map.clear();
    lw.check_ensures_flag = false;
}

fn lw_bounds_of(cx: Cx&, lw: LW&, decl: i64) {
    lw.bounds.clear();
    let d = cx.decls[decl];
    var i = d.tp0;
    while i < d.tp0 + d.tpn {
        let tp = cx.tparams[i];
        if tp.bound >= 0 && cx.tys[tp.bound].kind == TY_NAMED {
            lw.bounds.insert(tp.name, cx.tys[tp.bound].a);
        }
        i += 1;
    }
}

fn lw_stem_for(cx: Cx&, lw: LW&, file: i64) -> i64 {
    let got = lw.stems.get(file);
    if got { return got; }
    return mstr_intern(cx, "main");
}

fn lw_access_expr(cx: Cx&, lw: LW&, svar_idx: i64) -> i64 {
    let sv = cx.svars[svar_idx];
    if sv.place_kind == PL_TEMPLATE {
        return sv.tmpl_expr;
    }
    let ty_c = mt(cx, lw, sv.ty);
    if sv.place_kind == PL_LOCAL {
        let e = mir_expr_mk(cx, ty_c, ME_VAR);
        cx.mexprs[e].a = sv.ref1;
        return e;
    }
    if sv.place_kind == PL_INOUTPARAM {
        var pt: u8[>..] = [];
        pt.append(mstr_text(cx, ty_c));
        pt.push('*');
        let inner = mir_expr_mk(cx, mstr_intern(cx, pt), ME_VAR);
        cx.mexprs[inner].a = sv.ref1;
        let e = mir_expr_mk(cx, ty_c, ME_DEREF);
        cx.mexprs[e].a = inner;
        return e;
    }
    // PL_ENVFIELD
    var pt2: u8[>..] = [];
    pt2.append(mstr_text(cx, sv.ref3));
    pt2.push('*');
    let inner_var = mir_expr_mk(cx, mstr_intern(cx, pt2), ME_VAR);
    cx.mexprs[inner_var].a = sv.ref1;
    let deref = mir_expr_mk(cx, sv.ref3, ME_DEREF);
    cx.mexprs[deref].a = inner_var;
    let e = mir_expr_mk(cx, ty_c, ME_MEMBER);
    cx.mexprs[e].a = deref;
    cx.mexprs[e].b = sv.ref2;
    return e;
}

fn lw_var_expr(cx: Cx&, lw: LW&, sym: i64) -> i64 {
    let idx = lw_lookup_scope_idx(lw, sym);
    if idx >= 0 {
        return lw_access_expr(cx, lw, idx);
    }
    var nm: u8[>..] = [];
    nm.append("a_");
    nm.append(mir_sanitize(sym_text(cx, sym)));
    let e = mir_expr_mk(cx, mstr_intern(cx, "int64_t"), ME_VAR);
    cx.mexprs[e].a = mstr_intern(cx, nm);
    return e;
}

fn lw_expr_ty_c(cx: Cx&, lw: LW&, e: i64) -> i64 {
    var t = -1;
    {
        let g = cx.expr_types.get(cx.exprs[e].id);
        if g { t = g; }
    }
    if t < 0 { t = cty_error(cx); }
    return mt(cx, lw, t);
}

fn lw_expr_ty(cx: Cx&, e: i64) -> i64 {
    let g = cx.expr_types.get(cx.exprs[e].id);
    if g { return g; }
    return -1;
}

fn place_for_param(cx: Cx&, cname_ref: i64, pty: i64, prefix_inout: bool) -> bool, i64 {
    // Returns (is_inout_place, stored_ty) ; place kind derived: inout->PL_INOUTPARAM ref1=cname, else PL_LOCAL.
    if cx.ctys[pty].kind == CT_INOUT {
        return true, cx.ctys[pty].a;
    }
    if prefix_inout {
        return true, pty;
    }
    return false, pty;
}

fn lw_bind_param(cx: Cx&, lw: LW&, sym: i64, cname_ref: i64, pty: i64, prefix_inout: bool) {
    let is_inout, stored_ty = place_for_param(cx, cname_ref, pty, prefix_inout);
    var pk = PL_LOCAL;
    if is_inout { pk = PL_INOUTPARAM; }
    let sidx = lw_new_svar(cx, pk, cname_ref, -1, -1, -1, stored_ty);
    lw_bind_scope(cx, lw, sym, sidx);
}

fn mir_param_add(cx: Cx&, head: i64&, tail: i64&, name_ref: i64, ty_ref: i64) -> i64 {
    let idx = cx.mparams.len;
    cx.mparams.push(MParam { name: name_ref, ty: ty_ref, next: -1 });
    if head < 0 { head = idx; }
    if tail >= 0 { cx.mparams[tail].next = idx; }
    tail = idx;
    return idx;
}

fn mir_fn_push(cx: Cx&, module_ref: i64, cname_ref: i64, ret_ref: i64, par_head: i64, parn: i64, body_head: i64, is_extern: bool, is_pub: bool, extern_sym: i64, comment_ref: i64) -> i64 {
    let idx = cx.mfns.len;
    cx.mfns.push(MirFnRec {
        module:    module_ref, cname: cname_ref, ret: ret_ref,
        par0:      par_head, parn: parn, body0: body_head,
        is_extern: is_extern, is_pub: is_pub, extern_sym: extern_sym,
        comment:   comment_ref,
    });
    return idx;
}

fn stmt_list_append(cx: Cx&, head: i64&, tail: i64&, h2: i64, t2: i64) {
    if h2 < 0 { return; }
    if head < 0 { head = h2; }
    if tail >= 0 { cx.mstmts[tail].next = h2; }
    tail = t2;
}

fn sites_for_fn(cx: Cx&, fn_name: u8[:], kind: u8[:]) -> i64, i64 {
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var i = 0;
    while i < cx.sites.len {
        let st = cx.sites[i];
        if arena_slice(st.fn_off, st.fn_len) == fn_name &&
           arena_slice(st.kind_off, st.kind_len) == kind {
            kid_add(cx, khead, ktail, i);
            kn += 1;
        }
        i += 1;
    }
    return khead, kn;
}

fn sites_for_type(cx: Cx&, ty_name: u8[:]) -> i64, i64 {
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    var i = 0;
    while i < cx.sites.len {
        let st = cx.sites[i];
        if arena_slice(st.ty_off, st.ty_len) == ty_name {
            kid_add(cx, khead, ktail, i);
            kn += 1;
        }
        i += 1;
    }
    return khead, kn;
}

fn lw_fresh_name(cx: Cx&, lw: LW&, prefix: u8[:]) -> i64 {
    let n = lw.counter;
    lw.counter += 1;
    var b: u8[>..] = [];
    b.append(prefix);
    format(b, n);
    return mstr_intern(cx, b);
}

recursive fn is_const_expr(cx: Cx&, e: i64) -> bool {
    let x = cx.mexprs[e];
    if x.kind == ME_INTLIT || x.kind == ME_FLOATLIT || x.kind == ME_BOOLLIT ||
       x.kind == ME_STRLIT || x.kind == ME_CHARLIT {
        return true;
    }
    if x.kind == ME_STRUCTINIT {
        var cur = x.kid0;
        while cur >= 0 {
            if !is_const_expr(cx, cx.mfinits[cur].expr) { return false; }
            cur = cx.mfinits[cur].next;
        }
        return true;
    }
    if x.kind == ME_ENUMINIT {
        if x.c < 0 { return true; }
        return is_const_expr(cx, x.c);
    }
    if x.kind == ME_OPAQUEINIT {
        return is_const_expr(cx, x.b);
    }
    if x.kind == ME_ARRAYINIT {
        var cur = x.kid0;
        while cur >= 0 {
            if !is_const_expr(cx, cx.kids[cur].v) { return false; }
            cur = cx.kids[cur].next;
        }
        return true;
    }
    if x.kind == ME_CAST || x.kind == ME_UNARYOP {
        return is_const_expr(cx, x.a);
    }
    return false;
}

recursive fn const_fold_assert(cx: Cx&, e: i64) -> i64 {
    let x = cx.mexprs[e];
    if x.kind == ME_CHECKED_BINOP || x.kind == ME_RAW_BINOP {
        let l = const_fold_assert(cx, x.c);
        let r = const_fold_assert(cx, x.d);
        if x.kind == ME_RAW_BINOP {
            let ne = mir_expr_mk(cx, x.ty, ME_RAW_BINOP);
            cx.mexprs[ne].a = x.a;
            cx.mexprs[ne].b = l;
            cx.mexprs[ne].c = r;
            return ne;
        }
        // RawBinOp payload: a=op, b=left, c=right (checked uses c=left,d=right)
        let ne2 = mir_expr_mk(cx, x.ty, ME_RAW_BINOP);
        cx.mexprs[ne2].a = x.a;
        cx.mexprs[ne2].b = l;
        cx.mexprs[ne2].c = r;
        return ne2;
    }
    if x.kind == ME_CAST {
        let inner = const_fold_assert(cx, x.a);
        let ne = mir_expr_mk(cx, x.ty, ME_CAST);
        cx.mexprs[ne].a = inner;
        cx.mexprs[ne].b = x.b;
        return ne;
    }
    if x.kind == ME_UNARYOP {
        let inner = const_fold_assert(cx, x.b);
        let ne = mir_expr_mk(cx, x.ty, ME_UNARYOP);
        cx.mexprs[ne].a = x.a;
        cx.mexprs[ne].b = inner;
        return ne;
    }
    return e;
}

// ---- function lowering ----

fn lw_reset_ident_counts(cx: Cx&, lw: LW&, blk: i64, body_expr: i64) {
    lw.ident_counts.clear();
    if body_expr >= 0 {
        count_idents_expr(cx, lw, body_expr);
    } else if blk >= 0 {
        count_idents_block(cx, lw, blk);
    }
}

fn lower_fn_decl(cx: Cx&, lw: LW&, name_sym: i64, cname_ref: i64) {
    let decl_got = lw.decls_by_name.get(name_sym);
    if !decl_got { return; }
    let decl = decl_got;
    let d = cx.decls[decl];
    if d.rhs != RHS_FUNCTION { return; }
    lw_reset_ident_counts(cx, lw, d.d, -1);
    let sig = cx.sigs[d.a];
    let saved_module = lw.current_module_ref;
    lw.current_module_ref = lw_stem_for(cx, lw, d.file);
    var sig_ty = -1;
    {
        let vg = cx.values.get(name_sym);
        if vg { sig_ty = vg.ty; }
    }
    if sig_ty < 0 { sig_ty = cty_error(cx); }
    var par_head = -1;
    var parn = 0;
    var ret_ty = sig_ty;
    if cx.ctys[sig_ty].kind == CT_FN {
        par_head = cx.ctys[sig_ty].kid0;
        parn = cx.ctys[sig_ty].kidn;
        ret_ty = cx.ctys[sig_ty].a;
    } else {
        ret_ty = cty_error(cx);
    }
    let ret_c = mt(cx, lw, ret_ty);
    let fname_ref = mstr_intern(cx, sym_text(cx, name_sym));
    lw_fn_ctx_set(lw, fname_ref, ret_c, ret_ty);
    lw_bounds_of(cx, lw, decl);
    lw_scope_push(lw);
    lw_push_drop_scope(cx, lw);
    var head = -1;
    var tail = -1;
    var par_cnames: i64[>..] = [];
    var pi = sig.param0;
    var pcur = par_head;
    while pi < sig.param0 + sig.paramn && pcur >= 0 {
        let p = cx.params[pi];
        let pty = cx.kids[pcur].v;
        var cnb: u8[>..] = [];
        cnb.append("a_");
        cnb.append(mir_sanitize(sym_text(cx, p.name)));
        let cname_p = mstr_intern(cx, cnb);
        par_cnames.push(cname_p);
        let pty_c = mt(cx, lw, pty);
        let mp_idx = cx.mparams.len;
        cx.mparams.push(MParam { name: cname_p, ty: pty_c, next: -1 });
        lw_bind_param(cx, lw, p.name, cname_p, pty, p.inout);
        pi += 1;
        pcur = cx.kids[pcur].next;
    }
    // params list head: rebuild linked list from mparams segment just added
    var par0 = -1;
    var partail = -1;
    var parn2 = 0;
    {
        var start_idx = cx.mparams.len - par_cnames.len;
        var mi = start_idx;
        while mi < cx.mparams.len {
            cx.mparams[mi].next = -1;
            if par0 < 0 { par0 = mi; }
            if partail >= 0 { cx.mparams[partail].next = mi; }
            partail = mi;
            parn2 += 1;
            mi += 1;
        }
    }
    // ensures check flag + old snapshots
    let fname_text = sym_text(cx, name_sym);
    let ens_head, ens_n = sites_for_fn(cx, fname_text, "ensures");
    var check_ens = false;
    var ec = ens_head;
    while ec >= 0 {
        if cx.sites[cx.kids[ec].v].state != CS_PROVEN { check_ens = true; }
        ec = cx.kids[ec].next;
    }
    lw.check_ensures_flag = check_ens;
    if check_ens {
        var old_needed: i64[>..] = [];
        ec = ens_head;
        while ec >= 0 {
            collect_old_fields(cx, cx.sites[cx.kids[ec].v].expr, old_needed);
            ec = cx.kids[ec].next;
        }
        // dedup (Rust Vec::dedup keeps first occurrences in order)
        var dedup: i64[>..] = [];
        var oi = 0;
        while oi < old_needed.len {
            var dup = false;
            var oj = 0;
            while oj < dedup.len {
                if dedup[oj] == old_needed[oi] { dup = true; }
                oj += 1;
            }
            if !dup { dedup.push(old_needed[oi]); }
            oi += 1;
        }
        var pi2 = sig.param0;
        var ci2 = 0;
        while pi2 < sig.param0 + sig.paramn {
            let prm = cx.params[pi2];
            var needed = false;
            var oi2 = 0;
            while oi2 < dedup.len {
                if dedup[oi2] == prm.name { needed = true; }
                oi2 += 1;
            }
            if needed {
                let cname_p = par_cnames[ci2];
                var snapb: u8[>..] = [];
                snapb.append(mstr_text(cx, cname_p));
                snapb.append("_old");
                let snap_ref = mstr_intern(cx, snapb);
                var ty_c = mstr_intern(cx, "int64_t");
                var mi2 = par0;
                while mi2 >= 0 {
                    if cx.mparams[mi2].name == cname_p {
                        ty_c = mstr_intern(cx, strip_ptr_text(mstr_text(cx, cx.mparams[mi2].ty)));
                    }
                    mi2 = cx.mparams[mi2].next;
                }
                let init_e = lw_var_expr(cx, lw, prm.name);
                let stmt = mir_stmt_mk(cx, MK_LET);
                cx.mstmts[stmt].name_ref = snap_ref;
                cx.mstmts[stmt].ty_ref = ty_c;
                cx.mstmts[stmt].a = init_e;
                mir_stmt_list_add(cx, head, tail, stmt);
                lw.old_map.insert(mstr_intern(cx, sym_text(cx, prm.name)), snap_ref);
            }
            pi2 += 1;
            ci2 += 1;
        }
    }
    // requires checks at entry (dedup by clause span start)
    let req_head, _req_n = sites_for_fn(cx, fname_text, "requires");
    var seen_spans: dictionary<i64, bool> = dictionary<i64, bool> {};
    var rc = req_head;
    while rc >= 0 {
        let site = cx.sites[cx.kids[rc].v];
        if site.state != CS_PROVEN && !seen_spans.get(site.start) {
            seen_spans.insert(site.start, true);
            let cond = lower_clause(cx, lw, site.expr);
            if cond >= 0 {
                var label: u8[>..] = [];
                format(label, "requires ", fname_text, " (span ", site.start, ")");
                let stmt = mir_stmt_mk(cx, MK_CHECK);
                cx.mstmts[stmt].a = cond;
                cx.mstmts[stmt].name_ref = mstr_intern(cx, label);
                mir_stmt_list_add(cx, head, tail, stmt);
            }
        }
        rc = cx.kids[rc].next;
    }
    // body
    let bh, bt = lower_block_stmts(cx, lw, d.d);
    stmt_list_append(cx, head, tail, bh, bt);
    let fe = cx.blocks[d.d].final_expr;
    if fe >= 0 {
        lower_tail(cx, lw, fe, TM_RETURN, -1, head, tail);
    } else if mstr_text(cx, ret_c) != "void" {
        let stmt = mir_stmt_mk(cx, MK_RETURN);
        let z = mir_expr_mk(cx, ret_c, ME_ZEROINIT);
        cx.mstmts[stmt].a = z;
        mir_stmt_list_add(cx, head, tail, stmt);
    } else {
        let stmt = mir_stmt_mk(cx, MK_RETURN);
        mir_stmt_list_add(cx, head, tail, stmt);
    }
    lw_pop_drop_scope(cx, lw, head, tail);
    lw_scope_pop(lw);
    lw_fn_ctx_clear(lw);
    var subst_empty = true;
    if cx.subst_syms.len > 0 { subst_empty = false; }
    let is_pub = d.is_pub && subst_empty && !lw.generic_fns.get(name_sym);
    var comment_b: u8[>..] = [];
    comment_b.append("hapl.");
    comment_b.append(fname_text);
    mir_fn_push(cx, lw.current_module_ref, cname_ref, ret_c, par0, parn2, head, false, is_pub, -1, mstr_intern(cx, comment_b));
    lw.current_module_ref = saved_module;
}

fn lower_method_impl(cx: Cx&, lw: LW&, def_id: i64, name_sym: i64, cname_ref: i64) {
    if def_id < 0 || def_id >= cx.nomdefs.len { return; }
    var exists = false;
    var fi = 0;
    while fi < cx.mfns.len {
        if cx.mfns[fi].cname == cname_ref { exists = true; }
        fi += 1;
    }
    if exists { return; }
    let def = cx.nomdefs[def_id];
    var msig = -1;
    var mi = 0;
    while mi < cx.mimpls.len {
        if cx.mimpls[mi].def_id == def_id && cx.mimpls[mi].name == name_sym {
            msig = cx.mimpls[mi].sig;
            break;
        }
        mi += 1;
    }
    if msig < 0 { return; }
    let decl_got = lw.decls_by_name.get(def.name);
    if !decl_got { return; }
    let decl = decl_got;
    let d = cx.decls[decl];
    var m_ast = -1;
    var mj = d.meth0;
    while mj < d.meth0 + d.methn {
        if cx.methods[mj].name == name_sym {
            m_ast = mj;
            break;
        }
        mj += 1;
    }
    if m_ast < 0 { return; }
    let m = cx.methods[m_ast];
    if m.body_expr >= 0 {
        lw_reset_ident_counts(cx, lw, -1, m.body_expr);
    } else if m.body_block >= 0 {
        lw_reset_ident_counts(cx, lw, m.body_block, -1);
    }
    if cx.ctys[msig].kind != CT_FN { return; }
    let mt_sig = cx.ctys[msig];
    let ret_ty = mt_sig.a;
    let saved_module = lw.current_module_ref;
    lw.current_module_ref = lw_stem_for(cx, lw, d.file);
    let ret_c = mt(cx, lw, ret_ty);
    var ctx_name: u8[>..] = [];
    format(ctx_name, sym_text(cx, def.name), "::", sym_text(cx, name_sym));
    lw_fn_ctx_set(lw, mstr_intern(cx, ctx_name), ret_c, ret_ty);
    lw.bounds.clear();
    lw_scope_push(lw);
    lw_push_drop_scope(cx, lw);
    var head = -1;
    var tail = -1;
    var par0 = -1;
    var partail = -1;
    var parn2 = 0;
    var pi = m.param0;
    var pcur = mt_sig.kid0;
    while pi < m.param0 + m.paramn && pcur >= 0 {
        let prm = cx.params[pi];
        let pty = cx.kids[pcur].v;
        var cnb: u8[>..] = [];
        cnb.append("a_");
        cnb.append(mir_sanitize(sym_text(cx, prm.name)));
        let cname_p = mstr_intern(cx, cnb);
        let pty_c = mt(cx, lw, pty);
        mir_param_add(cx, par0, partail, cname_p, pty_c);
        parn2 += 1;
        lw_bind_param(cx, lw, prm.name, cname_p, pty, prm.inout);
        pi += 1;
        pcur = cx.kids[pcur].next;
    }
    if m.body_expr >= 0 {
        lower_tail(cx, lw, m.body_expr, TM_RETURN, -1, head, tail);
    } else if m.body_block >= 0 {
        let bh, bt = lower_block_stmts(cx, lw, m.body_block);
        stmt_list_append(cx, head, tail, bh, bt);
        let fe = cx.blocks[m.body_block].final_expr;
        if fe >= 0 {
            lower_tail(cx, lw, fe, TM_RETURN, -1, head, tail);
        } else {
            let stmt = mir_stmt_mk(cx, MK_RETURN);
            mir_stmt_list_add(cx, head, tail, stmt);
        }
    }
    lw_pop_drop_scope(cx, lw, head, tail);
    lw_scope_pop(lw);
    lw_fn_ctx_clear(lw);
    var comment_b: u8[>..] = [];
    format(comment_b, "method ", sym_text(cx, def.name), "::", sym_text(cx, name_sym));
    mir_fn_push(cx, lw.current_module_ref, cname_ref, ret_c, par0, parn2, head, false, true, -1, mstr_intern(cx, comment_b));
    lw.current_module_ref = saved_module;
}

fn lower_op_impl(cx: Cx&, lw: LW&, def_id: i64, op_ref: i64) {
    if def_id < 0 || def_id >= cx.nomdefs.len { return; }
    let op_text = mstr_text(cx, op_ref);
    var cname_b: u8[>..] = [];
    cname_b.append("hapl__");
    cname_b.append(mir_sanitize(sym_text(cx, cx.nomdefs[def_id].name)));
    cname_b.append("__op_");
    cname_b.append(mir_sanitize(op_text));
    let cname_ref = mstr_intern(cx, cname_b);
    var oi = 0;
    while oi < lw.oi_defs.len {
        if lw.oi_defs[oi] == def_id && lw.oi_ops[oi] == op_ref { return; }
        oi += 1;
    }
    lw.oi_defs.push(def_id);
    lw.oi_ops.push(op_ref);
    lw.oi_cnames.push(cname_ref);
    lw.ident_counts.clear();
    let def = cx.nomdefs[def_id];
    if def.kind != NK_OPAQUE { return; }
    var sig_idx = -1;
    var sj = def.b;
    while sj < def.b + def.c {
        if arena_slice(cx.opsigs[sj].op_off, cx.opsigs[sj].op_len) == op_text {
            sig_idx = sj;
            break;
        }
        sj += 1;
    }
    if sig_idx < 0 { return; }
    let sig = cx.opsigs[sig_idx];
    let decl_got = lw.decls_by_name.get(def.name);
    if !decl_got { return; }
    let decl = decl_got;
    let d = cx.decls[decl];
    let saved_module = lw.current_module_ref;
    lw.current_module_ref = lw_stem_for(cx, lw, d.file);
    if d.rhs != RHS_OPAQUE {
        return;
    }
    var entry_idx = -1;
    var ej = d.b;
    while ej < d.b + d.c {
        if arena_slice(cx.ops[ej].op_off, cx.ops[ej].op_len) == op_text {
            entry_idx = ej;
            break;
        }
        ej += 1;
    }
    if entry_idx < 0 { return; }
    let entry = cx.ops[entry_idx];
    if entry.impl_expr < 0 { return; }
    let ie = cx.exprs[entry.impl_expr];
    if ie.kind != EK_LAMBDA {
        var msg: u8[>..] = [];
        format(msg, "operator '", op_text, "' implementation for '", sym_text(cx, def.name), "' is not a lambda");
        lw_unsupported(cx, msg, entry.file, entry.start, entry.end);
        return;
    }
    let ret_c = mt(cx, lw, sig.ret);
    lw_fn_ctx_set(lw, mstr_intern(cx, sym_text(cx, def.name)), ret_c, sig.ret);
    lw.bounds.clear();
    lw_scope_push(lw);
    lw_push_drop_scope(cx, lw);
    var head = -1;
    var tail = -1;
    var par0 = -1;
    var partail = -1;
    var parn2 = 0;
    var pi = ie.a;
    var pcur = sig.par0;
    while pi < ie.a + ie.b && pcur >= 0 {
        let p = cx.params[pi];
        let pty = cx.kids[pcur].v;
        var cnb: u8[>..] = [];
        cnb.append("a_");
        cnb.append(mir_sanitize(sym_text(cx, p.name)));
        let cname_p = mstr_intern(cx, cnb);
        let pty_c = mt(cx, lw, pty);
        mir_param_add(cx, par0, partail, cname_p, pty_c);
        parn2 += 1;
        lw_bind_param(cx, lw, p.name, cname_p, pty, p.inout);
        pi += 1;
        pcur = cx.kids[pcur].next;
    }
    if ie.e >= 0 {
        lower_tail(cx, lw, ie.e, TM_RETURN, -1, head, tail);
    } else if ie.d >= 0 {
        let bh, bt = lower_block_stmts(cx, lw, ie.d);
        stmt_list_append(cx, head, tail, bh, bt);
        let fe = cx.blocks[ie.d].final_expr;
        if fe >= 0 {
            lower_tail(cx, lw, fe, TM_RETURN, -1, head, tail);
        } else {
            let stmt = mir_stmt_mk(cx, MK_RETURN);
            mir_stmt_list_add(cx, head, tail, stmt);
        }
    }
    lw_pop_drop_scope(cx, lw, head, tail);
    lw_scope_pop(lw);
    lw_fn_ctx_clear(lw);
    var comment_b: u8[>..] = [];
    format(comment_b, "operator ", op_text, " for ", sym_text(cx, def.name));
    mir_fn_push(cx, lw.current_module_ref, cname_ref, ret_c, par0, parn2, head, false, true, -1, mstr_intern(cx, comment_b));
    lw.current_module_ref = saved_module;
}

fn variant_tag_of(cx: Cx&, ty: i64, variant: u8[:]) -> i64 {
    if ty >= 0 && cx.ctys[ty].kind == CT_NOMINAL {
        let def_id = cx.ctys[ty].a;
        if def_id >= 0 && def_id < cx.nomdefs.len {
            let def = cx.nomdefs[def_id];
            if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
                var j = def.a;
                var idx = 0;
                while j < def.a + def.b {
                    if sym_text(cx, cx.nomvariants[j].name) == variant {
                        return idx;
                    }
                    idx += 1;
                    j += 1;
                }
            }
        }
    }
    return 0;
}

fn lower_builtin_compare(cx: Cx&, lw: LW&, cname_ref: i64, ctype_ref: i64, ret_ref: i64) {
    lw.ident_counts.clear();
    var exists = false;
    var fi = 0;
    while fi < cx.mfns.len {
        if cx.mfns[fi].cname == cname_ref { exists = true; }
        fi += 1;
    }
    if exists { return; }
    var ord_id = 0;
    var di = 0;
    var found_ord = false;
    while di < cx.nomdefs.len {
        if sym_text(cx, cx.nomdefs[di].name) == "Ordering" {
            ord_id = di;
            found_ord = true;
            break;
        }
        di += 1;
    }
    let ord_ty = cty_mk(cx, CT_NOMINAL, ord_id, 0);
    let ctype_text = mstr_text(cx, ctype_ref);
    var head = -1;
    var tail = -1;
    let ax_ref = mstr_intern(cx, "a_x");
    let ay_ref = mstr_intern(cx, "a_y");
    let cmp_ref = mstr_intern(cx, "t_cmp");
    if ctype_text == "hapl_String" {
        let cmp_call = mir_expr_mk(cx, mstr_intern(cx, "int32_t"), ME_CALLFN);
        cx.mexprs[cmp_call].a = mstr_intern(cx, "hapl_str_cmp");
        var ah = -1;
        var at = -1;
        let v1 = mir_expr_mk(cx, ctype_ref, ME_VAR);
        cx.mexprs[v1].a = ax_ref;
        mir_callarg_add(cx, ah, at, v1, false);
        let v2 = mir_expr_mk(cx, ctype_ref, ME_VAR);
        cx.mexprs[v2].a = ay_ref;
        mir_callarg_add(cx, ah, at, v2, false);
        cx.mexprs[cmp_call].kid0 = ah;
        var an = 0;
        var ac = ah;
        while ac >= 0 {
            an += 1;
            ac = cx.mcargs[ac].next;
        }
        cx.mexprs[cmp_call].kidn = an;
        let let_stmt = mir_stmt_mk(cx, MK_LET);
        cx.mstmts[let_stmt].name_ref = cmp_ref;
        cx.mstmts[let_stmt].ty_ref = mstr_intern(cx, "int32_t");
        cx.mstmts[let_stmt].a = cmp_call;
        mir_stmt_list_add(cx, head, tail, let_stmt);
        let ops = ["<", ">"];
        var oi2 = 0;
        while oi2 < 2 {
            var vname: const u8[:] = "Less";
            if oi2 == 1 { vname = "Greater"; }
            let tag = variant_tag_of(cx, ord_ty, vname);
            let lhs = mir_expr_mk(cx, mstr_intern(cx, "int32_t"), ME_VAR);
            cx.mexprs[lhs].a = cmp_ref;
            let rhs = mir_expr_mk(cx, mstr_intern(cx, "int32_t"), ME_INTLIT);
            cx.mexprs[rhs].a = mstr_intern(cx, "0");
            let cond = mir_expr_mk(cx, mstr_intern(cx, "bool"), ME_RAW_BINOP);
            cx.mexprs[cond].a = mstr_intern(cx, ops[oi2]);
            cx.mexprs[cond].b = lhs;
            cx.mexprs[cond].c = rhs;
            let ei = mir_expr_mk(cx, ret_ref, ME_ENUMINIT);
            cx.mexprs[ei].a = ret_ref;
            cx.mexprs[ei].b = tag;
            let ret_stmt = mir_stmt_mk(cx, MK_RETURN);
            cx.mstmts[ret_stmt].a = ei;
            let if_stmt = mir_stmt_mk(cx, MK_IF);
            cx.mstmts[if_stmt].a = cond;
            cx.mstmts[if_stmt].b = ret_stmt;
            mir_stmt_list_add(cx, head, tail, if_stmt);
            oi2 += 1;
        }
    } else {
        let ops2 = ["<", ">"];
        var oi3 = 0;
        while oi3 < 2 {
            var vname2: const u8[:] = "Less";
            if oi3 == 1 { vname2 = "Greater"; }
            let tag2 = variant_tag_of(cx, ord_ty, vname2);
            let lhs = mir_expr_mk(cx, ctype_ref, ME_VAR);
            cx.mexprs[lhs].a = ax_ref;
            let rhs = mir_expr_mk(cx, ctype_ref, ME_VAR);
            cx.mexprs[rhs].a = ay_ref;
            let cond = mir_expr_mk(cx, mstr_intern(cx, "bool"), ME_RAW_BINOP);
            cx.mexprs[cond].a = mstr_intern(cx, ops2[oi3]);
            cx.mexprs[cond].b = lhs;
            cx.mexprs[cond].c = rhs;
            let ei = mir_expr_mk(cx, ret_ref, ME_ENUMINIT);
            cx.mexprs[ei].a = ret_ref;
            cx.mexprs[ei].b = tag2;
            let ret_stmt = mir_stmt_mk(cx, MK_RETURN);
            cx.mstmts[ret_stmt].a = ei;
            let if_stmt = mir_stmt_mk(cx, MK_IF);
            cx.mstmts[if_stmt].a = cond;
            cx.mstmts[if_stmt].b = ret_stmt;
            mir_stmt_list_add(cx, head, tail, if_stmt);
            oi3 += 1;
        }
    }
    let tag_eq = variant_tag_of(cx, ord_ty, "Equal");
    let ei = mir_expr_mk(cx, ret_ref, ME_ENUMINIT);
    cx.mexprs[ei].a = ret_ref;
    cx.mexprs[ei].b = tag_eq;
    let ret_stmt = mir_stmt_mk(cx, MK_RETURN);
    cx.mstmts[ret_stmt].a = ei;
    mir_stmt_list_add(cx, head, tail, ret_stmt);
    var par0 = -1;
    var partail = -1;
    mir_param_add(cx, par0, partail, ax_ref, ctype_ref);
    mir_param_add(cx, par0, partail, ay_ref, ctype_ref);
    mir_fn_push(cx, lw.current_module_ref, cname_ref, ret_ref, par0, 2, head, false, true, -1, mstr_intern(cx, "builtin compare"));
}

fn lower_lambda_fn(cx: Cx&, lw: LW&, fn_name_ref: i64, expr: i64, cap0: i64, capn: i64) {
    let x = cx.exprs[expr];
    if x.kind != EK_LAMBDA { return; }
    if x.e >= 0 {
        lw_reset_ident_counts(cx, lw, -1, x.e);
    } else if x.d >= 0 {
        lw_reset_ident_counts(cx, lw, x.d, -1);
    }
    var lambda_ty = -1;
    {
        let g = cx.expr_types.get(x.id);
        if g { lambda_ty = g; }
    }
    if lambda_ty < 0 { lambda_ty = cty_error(cx); }
    var par_tys_head = -1;
    var par_tys_n = 0;
    var ret_ty = cty_void(cx);
    if cx.ctys[lambda_ty].kind == CT_FN {
        par_tys_head = cx.ctys[lambda_ty].kid0;
        par_tys_n = cx.ctys[lambda_ty].kidn;
        ret_ty = cx.ctys[lambda_ty].a;
    }
    let ret_c = mt(cx, lw, ret_ty);
    var env_cname_ref = -1;
    if capn > 0 {
        var env_key: u8[>..] = [];
        format(env_key, x.id);
        var enb: u8[>..] = [];
        enb.append("hapl__env_");
        enb.append(stable_hash(env_key));
        env_cname_ref = mstr_intern(cx, enb);
        if mir_td_of(cx, env_cname_ref) < 0 {
            let td = mir_td_add(cx, env_cname_ref, MTD_STRUCT);
            var khead = -1;
            var ktail = -1;
            var kn = 0;
            var ci2 = cap0;
            while ci2 < cap0 + capn {
                let cap = cx.wcaps[ci2];
                var fnb: u8[>..] = [];
                fnb.append("f_");
                fnb.append(mir_sanitize(sym_text(cx, cap.sym)));
                let fidx = cx.mfields.len;
                cx.mfields.push(MField { name: mstr_intern(cx, fnb), ty: mt(cx, lw, cap.ty) });
                cx.kids.push(Kid { v: fidx, next: -1 });
                let nidx = cx.kids.len - 1;
                if khead < 0 { khead = nidx; }
                if ktail >= 0 { cx.kids[ktail].next = nidx; }
                ktail = nidx;
                kn += 1;
                ci2 += 1;
            }
            cx.mtds[td].kid0 = khead;
            cx.mtds[td].kidn = kn;
        }
    }
    lw_fn_ctx_set(lw, -1, ret_c, ret_ty);
    lw_scope_push(lw);
    lw_push_drop_scope(cx, lw);
    var head = -1;
    var tail = -1;
    var par0 = -1;
    var partail = -1;
    var parn2 = 0;
    var env_ty_ref = mstr_intern(cx, "void*");
    if env_cname_ref >= 0 {
        var eb: u8[>..] = [];
        eb.append(mstr_text(cx, env_cname_ref));
        eb.push('*');
        env_ty_ref = mstr_intern(cx, eb);
    }
    mir_param_add(cx, par0, partail, mstr_intern(cx, "__env"), env_ty_ref);
    parn2 += 1;
    var ci3 = cap0;
    while ci3 < cap0 + capn {
        let cap = cx.wcaps[ci3];
        var fnb: u8[>..] = [];
        fnb.append("f_");
        fnb.append(mir_sanitize(sym_text(cx, cap.sym)));
        let sidx = lw_new_svar(cx, PL_ENVFIELD, mstr_intern(cx, "__env"), mstr_intern(cx, fnb), env_cname_ref, -1, cap.ty);
        lw_bind_scope(cx, lw, cap.sym, sidx);
        ci3 += 1;
    }
    var pi = x.a;
    var pcur = par_tys_head;
    while pi < x.a + x.b && pcur >= 0 {
        let p = cx.params[pi];
        let pty = cx.kids[pcur].v;
        var cnb: u8[>..] = [];
        cnb.append("a_");
        cnb.append(mir_sanitize(sym_text(cx, p.name)));
        let cname_p = mstr_intern(cx, cnb);
        mir_param_add(cx, par0, partail, cname_p, mt(cx, lw, pty));
        parn2 += 1;
        lw_bind_param(cx, lw, p.name, cname_p, pty, p.inout);
        pi += 1;
        pcur = cx.kids[pcur].next;
    }
    if x.e >= 0 {
        lower_tail(cx, lw, x.e, TM_RETURN, -1, head, tail);
    } else if x.d >= 0 {
        let bh, bt = lower_block_stmts(cx, lw, x.d);
        stmt_list_append(cx, head, tail, bh, bt);
        let fe = cx.blocks[x.d].final_expr;
        if fe >= 0 {
            lower_tail(cx, lw, fe, TM_RETURN, -1, head, tail);
        } else {
            let stmt = mir_stmt_mk(cx, MK_RETURN);
            mir_stmt_list_add(cx, head, tail, stmt);
        }
    }
    lw_pop_drop_scope(cx, lw, head, tail);
    lw_scope_pop(lw);
    lw_fn_ctx_clear(lw);
    // closure typedef registration (env-first params)
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    kid_add(cx, khead, ktail, mstr_intern(cx, "void*"));
    kn += 1;
    var pcur2 = par_tys_head;
    while pcur2 >= 0 {
        kid_add(cx, khead, ktail, mt(cx, lw, cx.kids[pcur2].v));
        kn += 1;
        pcur2 = cx.kids[pcur2].next;
    }
    var key: u8[>..] = [];
    key.append("fn(");
    var kc = khead;
    var first = true;
    while kc >= 0 {
        if !first { key.push(','); }
        first = false;
        key.append(mstr_text(cx, cx.kids[kc].v));
        kc = cx.kids[kc].next;
    }
    key.append(")->");
    key.append(mstr_text(cx, ret_c));
    var fnb2: u8[>..] = [];
    fnb2.append("hapl__fn_");
    fnb2.append(stable_hash(key));
    let closure_cname = mstr_intern(cx, fnb2);
    if mir_td_of(cx, closure_cname) < 0 {
        let td = mir_td_add(cx, closure_cname, MTD_CLOSURE);
        cx.mtds[td].a = ret_c;
        cx.mtds[td].kid0 = khead;
        cx.mtds[td].kidn = kn;
    }
    mir_fn_push(cx, lw.current_module_ref, fn_name_ref, ret_c, par0, parn2, head, false, true, -1, mstr_intern(cx, "lambda"));
}

// ---- run / registration / worklist ----

fn queue_fn_decl(cx: Cx&, lw: LW&, name_sym: i64, subst0: i64, substn: i64, cname_ref: i64) {
    queue_push(cx, WItem {
        kind:        WI_FNDECL, name_sym: name_sym, cname: cname_ref,
        subst0:      subst0, substn: substn, bound0: 0, boundn: 0,
        def_id:      -1, op_ref: -1, expr_idx: -1, cap0: 0, capn: 0,
        fn_name_ref: -1, ctype_ref: -1, ret_ref: -1,
    });
}

fn is_valid_extern_symbol(s: u8[:]) -> bool {
    if s.len == 0 { return false; }
    var i = 0;
    while i < s.len {
        let c = s[i];
        let ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
        if !ok { return false; }
        i += 1;
    }
    return true;
}

fn mlir_run(cx: Cx&, lw: LW&) {
    // static asserts first
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 2 {
            lw.in_static_assert = true;
            let lowered = lower_value_expr(cx, lw, item.a);
            lw.in_static_assert = false;
            let folded = const_fold_assert(cx, lowered);
            let xe = cx.exprs[item.a];
            cx.mstatics.push(MStatic {
                stem: lw_stem_for(cx, lw, xe.file),
                expr: folded,
                msg:  mstr_intern(cx, arena_slice(item.b, item.c)),
            });
        }
        ii += 1;
    }
    // registration
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind != 1 {
            ii += 1;
            continue;
        }
        let decl = item.a;
        let d = cx.decls[decl];
        if d.rhs == RHS_FUNCTION {
            var sig_ty = -1;
            var has_sig = false;
            {
                let vg = cx.values.get(d.name);
                if vg {
                    sig_ty = vg.ty;
                    has_sig = true;
                }
            }
            if d.tpn == 0 {
                if has_sig && cx.ctys[sig_ty].kind == CT_FN {
                    var nb: u8[>..] = [];
                    nb.append("hapl__");
                    nb.append(mir_sanitize(sym_text(cx, d.name)));
                    let cname_ref = mstr_intern(cx, nb);
                    var khead = -1;
                    var ktail = -1;
                    var kn = 0;
                    var cur = cx.ctys[sig_ty].kid0;
                    while cur >= 0 {
                        let pt = mt(cx, lw, cx.kids[cur].v);
                        kid_add(cx, khead, ktail, pt);
                        kn += 1;
                        cur = cx.kids[cur].next;
                    }
                    let ret_c = mt(cx, lw, cx.ctys[sig_ty].a);
                    lw.fn_sigs.insert(cname_ref, SigEnt { par0: khead, parn: kn, ret: ret_c });
                    if sym_text(cx, d.name) == "main" {
                        cx.mir_has_main = true;
                        cx.mir_main_name = cname_ref;
                    }
                    queue_fn_decl(cx, lw, d.name, cx.wsubst.len, 0, cname_ref);
                }
            } else if has_sig {
                var gp0 = 0;
                var gpn = 0;
                {
                    let vg2 = cx.values.get(d.name);
                    if vg2 {
                        gp0 = vg2.gp0;
                        gpn = vg2.gpn;
                    }
                }
                lw.generic_fns.insert(d.name, GenEnt { gp0: gp0, gpn: gpn, ty: sig_ty });
            }
        } else if d.rhs == RHS_EXTERN {
            let symbol = arena_slice(d.a, d.b);
            if !is_valid_extern_symbol(symbol) {
                var msg: u8[>..] = [];
                format(msg, "extern symbol '", symbol, "' is not a valid C identifier");
                lw_err(cx, "HAPL_BACKEND_BAD_EXTERN_SYMBOL", msg, d.file, d.start, d.end);
                ii += 1;
                continue;
            }
            let cname_ref = mstr_intern(cx, symbol);
            var sig_ty2 = -1;
            {
                let vg3 = cx.values.get(d.name);
                if vg3 { sig_ty2 = vg3.ty; }
            }
            var par0 = -1;
            var partail = -1;
            var parn2 = 0;
            var ret_ref = mstr_intern(cx, "int64_t");
            if sig_ty2 >= 0 && cx.ctys[sig_ty2].kind == CT_FN {
                var khead = -1;
                var ktail = -1;
                var kn = 0;
                var cur = cx.ctys[sig_ty2].kid0;
                var ai = 0;
                while cur >= 0 {
                    let pt2 = mt(cx, lw, cx.kids[cur].v);
                    kid_add(cx, khead, ktail, pt2);
                    kn += 1;
                    var anb: u8[>..] = [];
                    format(anb, "a", ai);
                    mir_param_add(cx, par0, partail, mstr_intern(cx, anb), pt2);
                    parn2 += 1;
                    ai += 1;
                    cur = cx.kids[cur].next;
                }
                ret_ref = mt(cx, lw, cx.ctys[sig_ty2].a);
                lw.fn_sigs.insert(cname_ref, SigEnt { par0: khead, parn: kn, ret: ret_ref });
            }
            var comment_b: u8[>..] = [];
            format(comment_b, "extern ", sym_text(cx, d.name));
            mir_fn_push(cx, lw_stem_for(cx, lw, d.file), cname_ref, ret_ref, par0, parn2, -1, true, false, cname_ref, mstr_intern(cx, comment_b));
        } else if d.rhs == RHS_VALUE {
            var declared = -1;
            {
                let vg4 = cx.values.get(d.name);
                if vg4 { declared = vg4.ty; }
            }
            if declared < 0 { declared = cty_error(cx); }
            let ty_c = mt(cx, lw, declared);
            var nb2: u8[>..] = [];
            nb2.append("hapl__");
            nb2.append(mir_sanitize(sym_text(cx, d.name)));
            let cname_ref = mstr_intern(cx, nb2);
            lw_scope_push(lw);
            let init_expr = lower_value_expr(cx, lw, d.b);
            lw_scope_pop(lw);
            let constish = is_const_expr(cx, init_expr);
            cx.mglobals.push(MirGlob {
                module:       lw_stem_for(cx, lw, d.file),
                cname:        cname_ref, ty: ty_c,
                init:         if constish { init_expr } else { -1 },
                thread_local: d.thread_local,
            });
            if !constish {
                let tgt = mir_expr_mk(cx, ty_c, ME_VAR);
                cx.mexprs[tgt].a = cname_ref;
                let stmt = mir_stmt_mk(cx, MK_ASSIGN);
                cx.mstmts[stmt].a = tgt;
                cx.mstmts[stmt].b = init_expr;
                if cx.mir_init_head < 0 { cx.mir_init_head = stmt; }
                var tailc = cx.mir_init_head;
                while cx.mstmts[tailc].next >= 0 { tailc = cx.mstmts[tailc].next; }
                cx.mstmts[tailc].next = stmt;
            }
        } else if d.rhs == RHS_OPAQUE {
            var def_id = -1;
            var di = 0;
            while di < cx.nomdefs.len {
                if cx.nomdefs[di].name == d.name {
                    def_id = di;
                    break;
                }
                di += 1;
            }
            if def_id >= 0 {
                var j = d.b;
                while j < d.b + d.c {
                    if cx.ops[j].impl_expr >= 0 {
                        queue_push(cx, WItem {
                            kind:        WI_OPIMPL, name_sym: -1, cname: -1,
                            subst0:      0, substn: 0, bound0: 0, boundn: 0,
                            def_id:      def_id,
                            op_ref:      mstr_intern(cx, arena_slice(cx.ops[j].op_off, cx.ops[j].op_len)),
                            expr_idx:    -1, cap0: 0, capn: 0,
                            fn_name_ref: -1, ctype_ref: -1, ret_ref: -1,
                        });
                    }
                    j += 1;
                }
            }
        }
        ii += 1;
    }
    // non-generic method impls queued up front
    var mi = 0;
    while mi < cx.mimpls.len {
        let m = cx.mimpls[mi];
        var generic = false;
        if m.def_id >= 0 && m.def_id < cx.nomdefs.len {
            if cx.nomdefs[m.def_id].parn > 0 { generic = true; }
        }
        if !generic && m.def_id >= 0 && m.def_id < cx.nomdefs.len {
            var nb3: u8[>..] = [];
            nb3.append("hapl__");
            nb3.append(mir_sanitize(sym_text(cx, cx.nomdefs[m.def_id].name)));
            nb3.append("__");
            nb3.append(mir_sanitize(sym_text(cx, m.name)));
            queue_push(cx, WItem {
                kind:        WI_METHODIMPL, name_sym: m.name, cname: mstr_intern(cx, nb3),
                subst0:      cx.wsubst.len, substn: 0, bound0: 0, boundn: 0,
                def_id:      m.def_id, op_ref: -1, expr_idx: -1, cap0: 0, capn: 0,
                fn_name_ref: -1, ctype_ref: -1, ret_ref: -1,
            });
        }
        mi += 1;
    }
    param_escape_map(cx, lw);
    // worklist
    lw.qidx = 0;
    while lw.qidx < cx.witems.len {
        let item = cx.witems[lw.qidx];
        lw.qidx += 1;
        let saved = cx.subst_syms.len;
        if item.substn > 0 {
            subst_push_segment(cx, item.subst0, item.substn);
        }
        if item.kind == WI_FNDECL {
            lower_fn_decl(cx, lw, item.name_sym, item.cname);
        } else if item.kind == WI_OPIMPL {
            lower_op_impl(cx, lw, item.def_id, item.op_ref);
        } else if item.kind == WI_METHODIMPL {
            lower_method_impl(cx, lw, item.def_id, item.name_sym, item.cname);
        } else if item.kind == WI_BUILTINCOMPARE {
            lower_builtin_compare(cx, lw, item.cname, item.ctype_ref, item.ret_ref);
        } else if item.kind == WI_LAMBDA {
            lw.bounds.clear();
            var bi = item.bound0;
            while bi < item.bound0 + item.boundn {
                let be = cx.bounds[bi];
                if be.iface >= 0 {
                    lw.bounds.insert(be.param, be.iface);
                }
                bi += 1;
            }
            lower_lambda_fn(cx, lw, item.fn_name_ref, item.expr_idx, item.cap0, item.capn);
        }
        subst_pop_to(cx, saved);
    }
}

fn lower_program_mlir(cx: Cx&, stems: dictionary<i64, i64>&) -> i64, i64 {
    var lw = LW {};
    lw.stems = copy(stems);
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            lw.decls_by_name.insert(d.name, item.a);
        }
        ii += 1;
    }
    let lo = cx.diags.len;
    mlir_run(cx, lw);
    // modules in first-appearance order (functions, then globals)
    var mhead = -1;
    var mtail = -1;
    var mn = 0;
    var fi = 0;
    while fi < cx.mfns.len {
        let mref = cx.mfns[fi].module;
        if mref >= 0 && mstr_text(cx, mref).len > 0 {
            var dup = false;
            var cur = mhead;
            while cur >= 0 {
                if cx.kids[cur].v == mref { dup = true; }
                cur = cx.kids[cur].next;
            }
            if !dup {
                kid_add(cx, mhead, mtail, mref);
                mn += 1;
            }
        }
        fi += 1;
    }
    fi = 0;
    while fi < cx.mglobals.len {
        let mref2 = cx.mglobals[fi].module;
        if mref2 >= 0 && mstr_text(cx, mref2).len > 0 {
            var dup2 = false;
            var cur2 = mhead;
            while cur2 >= 0 {
                if cx.kids[cur2].v == mref2 { dup2 = true; }
                cur2 = cx.kids[cur2].next;
            }
            if !dup2 {
                kid_add(cx, mhead, mtail, mref2);
                mn += 1;
            }
        }
        fi += 1;
    }
    cx.mir_modules_head = mhead;
    cx.mir_modules_n = mn;
    if cx.mir_has_main {
        var found = false;
        var fi2 = 0;
        while fi2 < cx.mfns.len {
            if cx.mfns[fi2].cname == cx.mir_main_name {
                if mstr_text(cx, cx.mfns[fi2].module).len > 0 {
                    cx.mir_main_module = cx.mfns[fi2].module;
                    found = true;
                }
                break;
            }
            fi2 += 1;
        }
    }
    return lo, cx.diags.len;
}

// ---- mir expr construction helpers ----

fn mir_var(cx: Cx&, name_ref: i64, ty_ref: i64) -> i64 {
    let e = mir_expr_mk(cx, ty_ref, ME_VAR);
    cx.mexprs[e].a = name_ref;
    return e;
}

fn mir_intlit(cx: Cx&, ty_ref: i64, raw: u8[:]) -> i64 {
    let e = mir_expr_mk(cx, ty_ref, ME_INTLIT);
    cx.mexprs[e].a = mstr_intern(cx, raw);
    return e;
}

fn mir_bool_lit(cx: Cx&, b: bool) -> i64 {
    let e = mir_expr_mk(cx, mstr_intern(cx, "bool"), ME_BOOLLIT);
    cx.mexprs[e].a = if b { 1 } else { 0 };
    return e;
}

fn mir_rawbinop(cx: Cx&, op: u8[:], l: i64, r: i64, ty_ref: i64) -> i64 {
    let e = mir_expr_mk(cx, ty_ref, ME_RAW_BINOP);
    cx.mexprs[e].a = mstr_intern(cx, op);
    cx.mexprs[e].b = l;
    cx.mexprs[e].c = r;
    return e;
}

fn mir_member(cx: Cx&, base: i64, field_ref: i64, ty_ref: i64) -> i64 {
    let e = mir_expr_mk(cx, ty_ref, ME_MEMBER);
    cx.mexprs[e].a = base;
    cx.mexprs[e].b = field_ref;
    return e;
}

fn mir_callfn(cx: Cx&, name_ref: i64, ty_ref: i64, ahead: i64, argn: i64) -> i64 {
    let e = mir_expr_mk(cx, ty_ref, ME_CALLFN);
    cx.mexprs[e].a = name_ref;
    cx.mexprs[e].kid0 = ahead;
    cx.mexprs[e].kidn = argn;
    return e;
}

fn mir_callarg1(cx: Cx&, expr: i64) -> i64, i64 {
    var head = -1;
    var tail = -1;
    mir_callarg_add(cx, head, tail, expr, false);
    return head, 1;
}

fn mir_zero(cx: Cx&, ty_ref: i64) -> i64 {
    return mir_expr_mk(cx, ty_ref, ME_ZEROINIT);
}

fn mir_decl_stmt(cx: Cx&, kind: i64, name_ref: i64, ty_ref: i64, init: i64) -> i64 {
    let stmt = mir_stmt_mk(cx, kind);
    cx.mstmts[stmt].name_ref = name_ref;
    cx.mstmts[stmt].ty_ref = ty_ref;
    cx.mstmts[stmt].a = init;
    return stmt;
}

// ---- blocks / statements ----

recursive fn lower_block_stmts(cx: Cx&, lw: LW&, blk: i64) -> i64, i64 {
    var head = -1;
    var tail = -1;
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        lower_stmt(cx, lw, cur, head, tail);
        cur = cx.stmts[cur].next;
    }
    return head, tail;
}

fn lower_stmt(cx: Cx&, lw: LW&, stmt: i64, head: i64&, tail: i64&) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        lower_bind(cx, lw, s.b, s.c, s.d, head, tail);
        return;
    }
    if s.kind == ST_ASSIGN {
        lower_assign(cx, lw, s.a, s.b, s.c, head, tail);
        return;
    }
    if s.kind == ST_RETURN {
        if s.a >= 0 {
            lower_tail(cx, lw, s.a, TM_RETURN, -1, head, tail);
        } else {
            lw_emit_return_drops(cx, lw, head, tail);
            let stmt2 = mir_stmt_mk(cx, MK_RETURN);
            mir_stmt_list_add(cx, head, tail, stmt2);
        }
        return;
    }
    if s.kind == ST_BREAK {
        lw_emit_break_drops(cx, lw, head, tail);
        let stmt3 = mir_stmt_mk(cx, MK_BREAK);
        mir_stmt_list_add(cx, head, tail, stmt3);
        return;
    }
    if s.kind == ST_CONTINUE {
        lw_emit_break_drops(cx, lw, head, tail);
        let stmt4 = mir_stmt_mk(cx, MK_CONTINUE);
        mir_stmt_list_add(cx, head, tail, stmt4);
        return;
    }
    // ST_EXPR with last-use drop support
    var lh = -1;
    var lt = -1;
    let e = cx.exprs[s.a];
    if e.kind == EK_CALL {
        let cal = cx.exprs[e.a];
        if cal.kind == EK_IDENT {
            var ci = 0;
            var cur = e.kid0;
            let fesc_head = lw_fesc_for(cx, lw, cal.a);
            while cur >= 0 {
                let a = cx.callargs[cur];
                if !a.inout {
                    var escapes = true;
                    if fesc_head >= 0 {
                        let fesc = cx.fesc[fesc_head];
                        if ci < fesc.parn {
                            var pc = fesc.par0;
                            var steps = ci;
                            while steps > 0 && pc >= 0 {
                                pc = cx.kids[pc].next;
                                steps -= 1;
                            }
                            if pc >= 0 && cx.kids[pc].v == 0 { escapes = false; }
                        }
                    } else {
                        escapes = true;
                    }
                    if !escapes {
                        let ae = cx.exprs[a.expr];
                        if ae.kind == EK_IDENT {
                            var cnt = 0;
                            let cg = lw.ident_counts.get(ae.a);
                            if cg { cnt = cg; }
                            if cnt == 1 {
                                let fresh, transferred = lw_scope_flags(cx, lw, ae.a);
                                if fresh && !transferred {
                                    let cname_ref = lw_scope_var_place_name(cx, lw, ae.a);
                                    let sidx = lw_lookup_scope_idx(lw, ae.a);
                                    if cname_ref >= 0 && sidx >= 0 {
                                        let ty_c = mt(cx, lw, cx.svars[sidx].ty);
                                        let target = mir_var(cx, cname_ref, ty_c);
                                        let stmt5 = mir_stmt_mk(cx, MK_DROP);
                                        cx.mstmts[stmt5].a = target;
                                        cx.mstmts[stmt5].ty_ref = ty_c;
                                        mir_stmt_list_add(cx, lh, lt, stmt5);
                                    }
                                }
                            }
                        }
                    }
                }
                cur = a.next;
                ci += 1;
            }
        }
    }
    lower_tail(cx, lw, s.a, TM_DISCARD, -1, head, tail);
    stmt_list_append(cx, head, tail, lh, lt);
}

fn lw_fesc_for(cx: Cx&, lw: LW&, sym: i64) -> i64 {
    var i = 0;
    while i < cx.fesc.len {
        if cx.fesc[i].sym == sym { return i; }
        i += 1;
    }
    return -1;
}

recursive fn lower_bind(cx: Cx&, lw: LW&, pattern: i64, _ann_ty: i64, value: i64, head: i64&, tail: i64&) {
    var val_ty = lw_expr_ty(cx, value);
    if val_ty < 0 { val_ty = cty_error(cx); }
    let vk = cx.exprs[value].kind;
    if vk == EK_LAMBDA {
        let temp_ref = lw_fresh_name(cx, lw, "v_closure_");
        lower_closure_to_var(cx, lw, value, temp_ref, head, tail);
        bind_pattern_from_var(cx, lw, pattern, temp_ref, val_ty, head, tail);
        return;
    }
    if vk == EK_MATCH || vk == EK_TRY || vk == EK_IF || vk == EK_BLOCK || vk == EK_REGION || vk == EK_UNSAFE {
        let temp_ref = lw_fresh_name(cx, lw, "t_val_");
        let ty_c = mt(cx, lw, val_ty);
        let stmt = mir_stmt_mk(cx, MK_LET);
        cx.mstmts[stmt].name_ref = temp_ref;
        cx.mstmts[stmt].ty_ref = ty_c;
        mir_stmt_list_add(cx, head, tail, stmt);
        lower_tail(cx, lw, value, TM_ASSIGNTO, temp_ref, head, tail);
        bind_pattern_from_var(cx, lw, pattern, temp_ref, val_ty, head, tail);
        return;
    }
    let vsym = cx.exprs[value];
    if vsym.kind == EK_IDENT {
        lw_mark_transferred_cx(cx, lw, vsym.a);
    }
    let init = lower_value_expr(cx, lw, value);
    bind_pattern_from_expr(cx, lw, pattern, init, val_ty, head, tail);
}

recursive fn bind_pattern_from_var(cx: Cx&, lw: LW&, pattern: i64, var_ref: i64, ty: i64, head: i64&, tail: i64&) {
    let ty_c = mt(cx, lw, ty);
    let access = mir_var(cx, var_ref, ty_c);
    bind_pattern_from_expr(cx, lw, pattern, access, ty, head, tail);
}

recursive fn bind_pattern_from_expr(cx: Cx&, lw: LW&, pattern: i64, value: i64, ty: i64, head: i64&, tail: i64&) {
    let fresh_owned = mir_fresh(cx, lw, value) && ty_is_owning_top(cx, lw, cx.mexprs[value].ty);
    let temp_ref = lw_fresh_name(cx, lw, "t_bind_");
    let value_ty_ref = cx.mexprs[value].ty;
    let stmt = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[stmt].name_ref = temp_ref;
    cx.mstmts[stmt].ty_ref = value_ty_ref;
    cx.mstmts[stmt].a = value;
    mir_stmt_list_add(cx, head, tail, stmt);
    let scrut = mir_var(cx, temp_ref, value_ty_ref);
    pattern_bind_stmts(cx, lw, scrut, pattern, ty, head, tail);
    if fresh_owned {
        let p = cx.pats[pattern];
        if p.kind == PK_BINDER {
            lw_mark_fresh(cx, lw, p.a);
            let cname_ref = lw_scope_var_place_name(cx, lw, p.a);
            if cname_ref >= 0 {
                cx.dcands.push(DCand { sym: p.a, cname: cname_ref, ty: value_ty_ref });
            }
        }
    }
}

fn ty_is_owning_top(cx: Cx&, lw: LW&, ty_ref: i64) -> bool {
    var seen: dictionary<i64, bool> = dictionary<i64, bool> {};
    return ty_is_owning_seen(cx, lw, ty_ref, seen);
}

recursive fn ty_is_owning_seen(cx: Cx&, lw: LW&, ty_ref: i64, seen: dictionary<i64, bool>&) -> bool {
    let tname = mstr_text(cx, ty_ref);
    if tname == "hapl_String" || tname == "hapl_VecStr" { return true; }
    if seen.get(ty_ref) { return false; }
    seen.insert(ty_ref, true);
    let td_idx = mir_td_of(cx, ty_ref);
    if td_idx < 0 { return false; }
    let td = cx.mtds[td_idx];
    if td.kind == MTD_STRUCT {
        var cur = td.kid0;
        while cur >= 0 {
            let f = cx.mfields[cx.kids[cur].v];
            if ty_is_owning_seen(cx, lw, f.ty, seen) { return true; }
            cur = cx.kids[cur].next;
        }
        return false;
    }
    if td.kind == MTD_TUPLE {
        var cur = td.kid0;
        while cur >= 0 {
            if ty_is_owning_seen(cx, lw, cx.kids[cur].v, seen) { return true; }
            cur = cx.kids[cur].next;
        }
        return false;
    }
    if td.kind == MTD_ENUM {
        var cur = td.kid0;
        while cur >= 0 {
            let v = cx.mvariants[cx.kids[cur].v];
            if v.pay >= 0 && ty_is_owning_seen(cx, lw, v.pay, seen) { return true; }
            cur = cx.kids[cur].next;
        }
        return false;
    }
    if td.kind == MTD_OPAQUE {
        return ty_is_owning_seen(cx, lw, td.a, seen);
    }
    if td.kind == MTD_VEC { return true; }
    if td.kind == MTD_ARRAY {
        return ty_is_owning_seen(cx, lw, td.a, seen);
    }
    return false;
}

recursive fn mir_fresh(cx: Cx&, lw: LW&, e: i64) -> bool {
    let x = cx.mexprs[e];
    if x.kind == ME_STRINGCONCAT || x.kind == ME_TOSTRING { return true; }
    if x.kind == ME_CALLFN {
        return ty_is_owning_top(cx, lw, x.ty);
    }
    if x.kind == ME_STRUCTINIT {
        if !ty_is_owning_top(cx, lw, x.ty) { return false; }
        var cur = x.kid0;
        while cur >= 0 {
            let f = cx.mfinits[cur];
            if !(mir_fresh(cx, lw, f.expr) || !ty_is_owning_top(cx, lw, cx.mexprs[f.expr].ty)) {
                return false;
            }
            cur = f.next;
        }
        return true;
    }
    if x.kind == ME_ENUMINIT {
        if !ty_is_owning_top(cx, lw, x.ty) { return false; }
        if x.c < 0 { return true; }
        return mir_fresh(cx, lw, x.c) || !ty_is_owning_top(cx, lw, cx.mexprs[x.c].ty);
    }
    if x.kind == ME_OPAQUEINIT {
        return ty_is_owning_top(cx, lw, x.ty) && (mir_fresh(cx, lw, x.b) || !ty_is_owning_top(cx, lw, cx.mexprs[x.b].ty));
    }
    if x.kind == ME_ARRAYINIT {
        if !ty_is_owning_top(cx, lw, x.ty) { return false; }
        var cur = x.kid0;
        while cur >= 0 {
            let el = cx.kids[cur].v;
            if !(mir_fresh(cx, lw, el) || !ty_is_owning_top(cx, lw, cx.mexprs[el].ty)) {
                return false;
            }
            cur = cx.kids[cur].next;
        }
        return true;
    }
    if x.kind == ME_ALLOCCOPY {
        return mir_fresh(cx, lw, x.a);
    }
    if x.kind == ME_CAST {
        return mir_fresh(cx, lw, x.a);
    }
    if x.kind == ME_TERNARY {
        return mir_fresh(cx, lw, x.b) && mir_fresh(cx, lw, x.c);
    }
    if x.kind == ME_CHECKEXPR {
        return mir_fresh(cx, lw, x.b);
    }
    return false;
}

fn lw_fresh_var_name(cx: Cx&, lw: LW&, sym: i64) -> i64 {
    let n = lw.counter;
    lw.counter += 1;
    var b: u8[>..] = [];
    b.append("v_");
    b.append(mir_sanitize(sym_text(cx, sym)));
    format(b, "_", n);
    return mstr_intern(cx, b);
}

fn def_subst_frame(cx: Cx&, def_id: i64, args_head: i64) -> i64 {
    return subst_frame_nominal(cx, def_id, args_head);
}

recursive fn pattern_bind_stmts(cx: Cx&, lw: LW&, scrut: i64, pat: i64, scrut_ty: i64, head: i64&, tail: i64&) {
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        let cname_ref = lw_fresh_var_name(cx, lw, p.a);
        let ty_c = mt(cx, lw, scrut_ty);
        let stmt = mir_stmt_mk(cx, MK_LET);
        cx.mstmts[stmt].name_ref = cname_ref;
        cx.mstmts[stmt].ty_ref = ty_c;
        cx.mstmts[stmt].a = scrut;
        mir_stmt_list_add(cx, head, tail, stmt);
        let sidx = lw_new_svar(cx, PL_LOCAL, cname_ref, -1, -1, -1, scrut_ty);
        lw_bind_scope(cx, lw, p.a, sidx);
        return;
    }
    if p.kind == PK_VARIANT {
        let ehead, _en, thead, _tn = payload_accesses(cx, lw, scrut, scrut_ty, pat);
        var pa = p.kid0;
        var ea = ehead;
        var ta = thead;
        while pa >= 0 && ea >= 0 {
            pattern_bind_stmts(cx, lw, cx.kids[ea].v, cx.kids[pa].v, cx.kids[ta].v, head, tail);
            pa = cx.kids[pa].next;
            ea = cx.kids[ea].next;
            ta = cx.kids[ta].next;
        }
        return;
    }
    if p.kind == PK_STRUCTVARIANT {
        let sk = cx.ctys[scrut_ty].kind;
        var def_id = -1;
        var def_args_head = -1;
        if sk == CT_NOMINAL {
            def_id = cx.ctys[scrut_ty].a;
            def_args_head = cx.ctys[scrut_ty].kid0;
        }
        var cur = p.kid0;
        while cur >= 0 {
            let f = cx.patflds[cur];
            let fty, access = struct_variant_field_access(cx, lw, scrut, f.name, def_id, def_args_head, p.a);
            pattern_bind_stmts(cx, lw, access, f.pat, fty, head, tail);
            cur = f.next;
        }
        return;
    }
    if p.kind == PK_TUPLE {
        let is_tuple = cx.ctys[scrut_ty].kind == CT_TUPLE;
        var cur = p.kid0;
        var i = 0;
        while cur >= 0 {
            var et = cty_error(cx);
            if is_tuple {
                var tc = cx.ctys[scrut_ty].kid0;
                var steps = i;
                while steps > 0 && tc >= 0 {
                    tc = cx.kids[tc].next;
                    steps -= 1;
                }
                if tc >= 0 { et = cx.kids[tc].v; }
            }
            let et_c = mt(cx, lw, et);
            var acc = -1;
            {
                var fb: u8[>..] = [];
                format(fb, "f", i);
                acc = mir_member(cx, scrut, mstr_intern(cx, fb), et_c);
            }
            pattern_bind_stmts(cx, lw, acc, cx.kids[cur].v, et, head, tail);
            cur = cx.kids[cur].next;
            i += 1;
        }
        return;
    }
    if p.kind == PK_ARRAY {
        var elem = cty_error(cx);
        let sk2 = cx.ctys[scrut_ty].kind;
        if sk2 == CT_SLICE || sk2 == CT_ARRAY {
            elem = cx.ctys[scrut_ty].a;
        }
        var cur = p.kid0;
        var i = 0;
        while cur >= 0 {
            let et_c = mt(cx, lw, elem);
            let idx_e = mir_intlit(cx, mstr_intern(cx, "uint64_t"), int_to_text(i));
            let acc = mir_expr_mk(cx, et_c, ME_INDEXCHECKED);
            cx.mexprs[acc].a = scrut;
            cx.mexprs[acc].b = idx_e;
            pattern_bind_stmts(cx, lw, acc, cx.kids[cur].v, elem, head, tail);
            cur = cx.kids[cur].next;
            i += 1;
        }
        return;
    }
    if p.kind == PK_OR {
        if p.kid0 >= 0 {
            pattern_bind_stmts(cx, lw, scrut, cx.kids[p.kid0].v, scrut_ty, head, tail);
        }
        return;
    }
}

fn int_to_text(v: i64) -> u8[>..] {
    var b: u8[>..] = [];
    format(b, v);
    return b;
}

fn payload_accesses(cx: Cx&, lw: LW&, scrut: i64, scrut_ty: i64, pat: i64) -> i64, i64, i64, i64 {
    var ehead = -1;
    var etail = -1;
    var en = 0;
    var thead = -1;
    var ttail = -1;
    var tn = 0;
    if scrut_ty < 0 || cx.ctys[scrut_ty].kind != CT_NOMINAL {
        return ehead, en, thead, tn;
    }
    let def_id = cx.ctys[scrut_ty].a;
    let p = cx.pats[pat];
    if p.kind != PK_VARIANT { return ehead, en, thead, tn; }
    let vname = p.a;
    let saved = subst_frame_nominal(cx, def_id, cx.ctys[scrut_ty].kid0);
    // payload tys raw (unsubstituted defs) for pointer-wrap checks
    var raw_head = -1;
    var raw_tail = -1;
    var raw_n = 0;
    {
        let def = cx.nomdefs[def_id];
        var j = def.a;
        while j < def.a + def.b {
            let v = cx.nomvariants[j];
            if v.name == vname {
                if v.payload == 1 {
                    var cur = v.a;
                    while cur >= 0 {
                        kid_add(cx, raw_head, raw_tail, cx.kids[cur].v);
                        raw_n += 1;
                        cur = cx.kids[cur].next;
                    }
                } else if v.payload == 2 {
                    var fj = v.a;
                    while fj < v.a + v.b {
                        kid_add(cx, raw_head, raw_tail, cx.nomfields[fj].ty);
                        raw_n += 1;
                        fj += 1;
                    }
                }
                break;
            }
            j += 1;
        }
    }
    let tag = variant_tag_of(cx, scrut_ty, sym_text(cx, vname));
    let enum_c = cx.mexprs[scrut].ty;
    var ri = 0;
    var rc = raw_head;
    while rc >= 0 {
        let raw_ty = cx.kids[rc].v;
        let t = substitute_params(cx, raw_ty);
        let tc = mt(cx, lw, t);
        let u_acc = mir_member(cx, scrut, mstr_intern(cx, "u"), enum_c);
        var fb: u8[>..] = [];
        format(fb, "f", tag);
        let tagged = mir_member(cx, u_acc, mstr_intern(cx, fb), tc);
        var access = tagged;
        if raw_n == 1 {
            access = tagged;
        } else {
            var pnb: u8[>..] = [];
            pnb.append(mstr_text(cx, enum_c));
            pnb.append("__");
            pnb.append(mir_sanitize(sym_text(cx, vname)));
            let payload_struct_c = mstr_intern(cx, pnb);
            let u_acc2 = mir_member(cx, scrut, mstr_intern(cx, "u"), enum_c);
            let inner = mir_member(cx, u_acc2, mstr_intern(cx, fb), payload_struct_c);
            var fb2: u8[>..] = [];
            format(fb2, "f", ri);
            access = mir_member(cx, inner, mstr_intern(cx, fb2), tc);
        }
        if contains_nominal(cx, t, def_id) {
            let d_e = mir_expr_mk(cx, tc, ME_DEREF);
            cx.mexprs[d_e].a = access;
            access = d_e;
        }
        cx.kids.push(Kid { v: access, next: -1 });
        let nidx = cx.kids.len - 1;
        if ehead < 0 { ehead = nidx; }
        if etail >= 0 { cx.kids[etail].next = nidx; }
        etail = nidx;
        en += 1;
        kid_add(cx, thead, ttail, t);
        tn += 1;
        rc = cx.kids[rc].next;
        ri += 1;
    }
    subst_pop_to(cx, saved);
    return ehead, en, thead, tn;
}

fn struct_variant_field_access(cx: Cx&, lw: LW&, scrut: i64, fname: i64, def_id: i64, def_args_head: i64, vname: i64) -> i64, i64 {
    let saved = subst_frame_nominal(cx, def_id, def_args_head);
    var fty = cty_error(cx);
    if def_id >= 0 && def_id < cx.nomdefs.len {
        let def = cx.nomdefs[def_id];
        if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
            var j = def.a;
            while j < def.a + def.b {
                let v = cx.nomvariants[j];
                if v.name == vname && v.payload == 2 {
                    var fj = v.a;
                    while fj < v.a + v.b {
                        if cx.nomfields[fj].name == fname {
                            fty = substitute_params(cx, cx.nomfields[fj].ty);
                        }
                        fj += 1;
                    }
                }
                j += 1;
            }
        }
    }
    let fc = mt(cx, lw, fty);
    let enum_c = cx.mexprs[scrut].ty;
    var pnb: u8[>..] = [];
    pnb.append(mstr_text(cx, enum_c));
    pnb.append("__");
    pnb.append(mir_sanitize(sym_text(cx, vname)));
    let payload_struct_c = mstr_intern(cx, pnb);
    var dummy_ty = cty_mk(cx, CT_NOMINAL, def_id, 0);
    cx.ctys[dummy_ty].kid0 = -1;
    cx.ctys[dummy_ty].kidn = 0;
    let tag = variant_tag_of(cx, dummy_ty, sym_text(cx, vname));
    let u_acc = mir_member(cx, scrut, mstr_intern(cx, "u"), enum_c);
    var fb: u8[>..] = [];
    format(fb, "f", tag);
    let tagged = mir_member(cx, u_acc, mstr_intern(cx, fb), payload_struct_c);
    let access0 = mir_member(cx, tagged, mstr_intern(cx, mir_field_name(sym_text(cx, fname))), fc);
    var access = access0;
    if contains_nominal(cx, fty, def_id) {
        let d_e = mir_expr_mk(cx, fc, ME_DEREF);
        cx.mexprs[d_e].a = access0;
        access = d_e;
    }
    subst_pop_to(cx, saved);
    return fty, access;
}

fn lower_assign(cx: Cx&, lw: LW&, target: i64, op: i64, value: i64, head: i64&, tail: i64&) {
    var target_sym = -1;
    let te = cx.exprs[target];
    if te.kind == EK_IDENT { target_sym = te.a; }
    var self_assign = false;
    let ve0 = cx.exprs[value];
    if ve0.kind == EK_IDENT && target_sym >= 0 && ve0.a == target_sym {
        self_assign = true;
    }
    if self_assign && op == AO_EQ {
        return;
    }
    var has_drop_cand = false;
    var dc_cname = -1;
    var dc_ty = -1;
    if !self_assign && target_sym >= 0 {
        let fresh, transferred = lw_scope_flags(cx, lw, target_sym);
        if fresh && !transferred {
            let cn = lw_scope_var_place_name(cx, lw, target_sym);
            let sidx = lw_lookup_scope_idx(lw, target_sym);
            if cn >= 0 && sidx >= 0 {
                has_drop_cand = true;
                dc_cname = cn;
                dc_ty = mt(cx, lw, cx.svars[sidx].ty);
            }
        }
    }
    let target_access = lower_place(cx, lw, target);
    if !has_drop_cand && target_sym >= 0 {
        lw_mark_transferred_cx(cx, lw, target_sym);
    }
    var result_expr = -1;
    if op == AO_EQ {
        result_expr = lower_value_expr(cx, lw, value);
    } else {
        var binop = BO_ADD;
        if op == AO_ADDEQ { binop = BO_ADD; }
        else if op == AO_SUBEQ { binop = BO_SUB; }
        else if op == AO_MULEQ { binop = BO_MUL; }
        else if op == AO_DIVEQ { binop = BO_DIV; }
        else if op == AO_MODEQ { binop = BO_MOD; }
        let v = lower_value_expr(cx, lw, value);
        var rhs_clone = clone_mir_expr_shallow(cx, target_access);
        result_expr = checked_binop_expr(cx, lw, binop, rhs_clone, v, cx.exprs[target].file, cx.exprs[target].start, cx.exprs[target].end);
    }
    let result_ty = cx.mexprs[result_expr].ty;
    let result_fresh = mir_fresh(cx, lw, result_expr) && ty_is_owning_top(cx, lw, result_ty);
    var transferred_after = false;
    if target_sym >= 0 {
        let _f2, tr2 = lw_scope_flags(cx, lw, target_sym);
        transferred_after = tr2;
    }
    let do_drop = has_drop_cand && !transferred_after;
    if do_drop {
        let tmp_ref = lw_fresh_name(cx, lw, "t_assign_");
        let let_stmt = mir_stmt_mk(cx, MK_LET);
        cx.mstmts[let_stmt].name_ref = tmp_ref;
        cx.mstmts[let_stmt].ty_ref = result_ty;
        cx.mstmts[let_stmt].a = result_expr;
        mir_stmt_list_add(cx, head, tail, let_stmt);
        let drop_target = mir_var(cx, dc_cname, dc_ty);
        let drop_stmt = mir_stmt_mk(cx, MK_DROP);
        cx.mstmts[drop_stmt].a = drop_target;
        cx.mstmts[drop_stmt].ty_ref = dc_ty;
        mir_stmt_list_add(cx, head, tail, drop_stmt);
        let assign_stmt = mir_stmt_mk(cx, MK_ASSIGN);
        cx.mstmts[assign_stmt].a = target_access;
        cx.mstmts[assign_stmt].b = mir_var(cx, tmp_ref, result_ty);
        mir_stmt_list_add(cx, head, tail, assign_stmt);
        if target_sym >= 0 {
            let sidx2 = lw_lookup_scope_idx(lw, target_sym);
            if sidx2 >= 0 {
                cx.svars[sidx2].fresh_owned = result_fresh;
                cx.svars[sidx2].transferred = false;
            }
        }
    } else {
        let assign_stmt = mir_stmt_mk(cx, MK_ASSIGN);
        cx.mstmts[assign_stmt].a = target_access;
        cx.mstmts[assign_stmt].b = result_expr;
        mir_stmt_list_add(cx, head, tail, assign_stmt);
    }
}

fn clone_mir_expr_shallow(cx: Cx&, e: i64) -> i64 {
    let x = cx.mexprs[e];
    let ne = mir_expr_mk(cx, x.ty, x.kind);
    cx.mexprs[ne].a = x.a;
    cx.mexprs[ne].b = x.b;
    cx.mexprs[ne].c = x.c;
    cx.mexprs[ne].d = x.d;
    cx.mexprs[ne].s = x.s;
    cx.mexprs[ne].kid0 = x.kid0;
    cx.mexprs[ne].kidn = x.kidn;
    return ne;
}

recursive fn lower_place(cx: Cx&, lw: LW&, e: i64) -> i64 {
    let x = cx.exprs[e];
    if x.kind == EK_IDENT {
        let idx = lw_lookup_scope_idx(lw, x.a);
        if idx >= 0 {
            return lw_access_expr(cx, lw, idx);
        }
        let decl_got = lw.decls_by_name.get(x.a);
        if decl_got {
            let d = cx.decls[decl_got];
            if d.rhs == RHS_VALUE {
                var nb: u8[>..] = [];
                nb.append("hapl__");
                nb.append(mir_sanitize(sym_text(cx, x.a)));
                let ve = mir_expr_mk(cx, lw_expr_ty_c(cx, lw, e), ME_VAR);
                cx.mexprs[ve].a = mstr_intern(cx, nb);
                return ve;
            }
        }
        var nb2: u8[>..] = [];
        nb2.append("a_");
        nb2.append(mir_sanitize(sym_text(cx, x.a)));
        let ve2 = mir_expr_mk(cx, lw_expr_ty_c(cx, lw, e), ME_VAR);
        cx.mexprs[ve2].a = mstr_intern(cx, nb2);
        return ve2;
    }
    if x.kind == EK_MEMBER {
        let b = lower_place(cx, lw, x.a);
        let ty_c = lw_expr_ty_c(cx, lw, e);
        return mir_member(cx, b, mstr_intern(cx, mir_field_name(sym_text(cx, x.b))), ty_c);
    }
    if x.kind == EK_INDEX {
        let b = lower_value_expr(cx, lw, x.a);
        let i = lower_value_expr(cx, lw, x.b);
        let ty_c = lw_expr_ty_c(cx, lw, e);
        let ne = mir_expr_mk(cx, ty_c, ME_INDEXCHECKED);
        cx.mexprs[ne].a = b;
        cx.mexprs[ne].b = i;
        return ne;
    }
    {
        let xe = cx.exprs[e];
        lw_unsupported(cx, "assignment target is not a place", xe.file, xe.start, xe.end);
    }
    return lower_value_expr(cx, lw, e);
}

// ---- tail lowering ----

recursive fn emit_mode_value(cx: Cx&, lw: LW&, v: i64, mode: i64, mode_ref: i64, head: i64&, tail: i64&) {
    if mode == TM_DISCARD {
        let vk = cx.mexprs[v].kind;
        if vk == ME_VAR || vk == ME_INTLIT || vk == ME_STRLIT {
            return;
        }
        let stmt = mir_stmt_mk(cx, MK_EXPR);
        cx.mstmts[stmt].a = v;
        mir_stmt_list_add(cx, head, tail, stmt);
        return;
    }
    if mode == TM_ASSIGNTO {
        let tgt = mir_var(cx, mode_ref, cx.mexprs[v].ty);
        let stmt = mir_stmt_mk(cx, MK_ASSIGN);
        cx.mstmts[stmt].a = tgt;
        cx.mstmts[stmt].b = v;
        mir_stmt_list_add(cx, head, tail, stmt);
        return;
    }
    // TM_RETURN
    var ret_c = -1;
    if lw.has_ctx { ret_c = lw.ret_c_ref; }
    var vv = v;
    if ret_c >= 0 {
        vv = convert_to_slice(cx, lw, v, ret_c);
    }
    let check = lw.has_ctx && lw.check_ensures_flag;
    let vty_text = mstr_text(cx, cx.mexprs[vv].ty);
    if vty_text == "void" {
        let stmt = mir_stmt_mk(cx, MK_EXPR);
        cx.mstmts[stmt].a = vv;
        mir_stmt_list_add(cx, head, tail, stmt);
        if check {
            let temp_ref = lw_fresh_name(cx, lw, "t_result_");
            let zero = mir_intlit(cx, mstr_intern(cx, "uint8_t"), "0");
            let stmt2 = mir_stmt_mk(cx, MK_LET);
            cx.mstmts[stmt2].name_ref = temp_ref;
            cx.mstmts[stmt2].ty_ref = mstr_intern(cx, "uint8_t");
            cx.mstmts[stmt2].a = zero;
            mir_stmt_list_add(cx, head, tail, stmt2);
            ensures_checks_for_result(cx, lw, temp_ref, head, tail);
        }
        lw_emit_return_drops(cx, lw, head, tail);
        let stmt3 = mir_stmt_mk(cx, MK_RETURN);
        mir_stmt_list_add(cx, head, tail, stmt3);
        return;
    }
    let temp_ref = lw_fresh_name(cx, lw, "t_result_");
    let ty_ref = cx.mexprs[vv].ty;
    let stmt4 = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[stmt4].name_ref = temp_ref;
    cx.mstmts[stmt4].ty_ref = ty_ref;
    cx.mstmts[stmt4].a = vv;
    mir_stmt_list_add(cx, head, tail, stmt4);
    if check {
        ensures_checks_for_result(cx, lw, temp_ref, head, tail);
    }
    lw_emit_return_drops(cx, lw, head, tail);
    let var_e = mir_var(cx, temp_ref, ty_ref);
    let stmt5 = mir_stmt_mk(cx, MK_RETURN);
    cx.mstmts[stmt5].a = var_e;
    mir_stmt_list_add(cx, head, tail, stmt5);
}

recursive fn lower_block_tail(cx: Cx&, lw: LW&, blk: i64, mode: i64, mode_ref: i64, head: i64&, tail: i64&) {
    lw_scope_push(lw);
    lw_push_drop_scope(cx, lw);
    let bh, bt = lower_block_stmts(cx, lw, blk);
    stmt_list_append(cx, head, tail, bh, bt);
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 {
        lower_tail(cx, lw, fe, mode, mode_ref, head, tail);
    }
    lw_pop_drop_scope(cx, lw, head, tail);
    lw_scope_pop(lw);
}

recursive fn lower_tail(cx: Cx&, lw: LW&, e: i64, mode: i64, mode_ref: i64, head: i64&, tail: i64&) {
    if mode == TM_RETURN || mode == TM_ASSIGNTO {
        let xe = cx.exprs[e];
        if xe.kind == EK_IDENT {
            lw_mark_transferred_cx(cx, lw, xe.a);
        }
    }
    let x = cx.exprs[e];
    if x.kind == EK_MATCH {
        lower_match_tail(cx, lw, e, x.a, x.kid0, mode, mode_ref, head, tail);
        return;
    }
    if x.kind == EK_TRY {
        lower_try_tail(cx, lw, e, x.a, mode, mode_ref, head, tail);
        return;
    }
    if x.kind == EK_IF {
        let cond_m = lower_value_expr(cx, lw, x.a);
        var th = -1;
        var tt = -1;
        lower_block_tail(cx, lw, x.b, mode, mode_ref, th, tt);
        var eh = -1;
        var et = -1;
        if x.c >= 0 {
            lw_scope_push(lw);
            lower_tail(cx, lw, x.c, mode, mode_ref, eh, et);
            lw_scope_pop(lw);
        }
        let stmt = mir_stmt_mk(cx, MK_IF);
        cx.mstmts[stmt].a = cond_m;
        cx.mstmts[stmt].b = th;
        cx.mstmts[stmt].c = eh;
        mir_stmt_list_add(cx, head, tail, stmt);
        return;
    }
    if x.kind == EK_BLOCK || x.kind == EK_REGION || x.kind == EK_UNSAFE {
        lw_scope_push(lw);
        lw_push_drop_scope(cx, lw);
        let bh, bt = lower_block_stmts(cx, lw, x.a);
        stmt_list_append(cx, head, tail, bh, bt);
        let fe = cx.blocks[x.a].final_expr;
        if fe >= 0 {
            lower_tail(cx, lw, fe, mode, mode_ref, head, tail);
        }
        lw_pop_drop_scope(cx, lw, head, tail);
        lw_scope_pop(lw);
        return;
    }
    if x.kind == EK_WHILE {
        let cond_m = lower_value_expr(cx, lw, x.a);
        lw.loop_drop_depths.push(lw.drop_marks.len);
        var bh = -1;
        var bt = -1;
        lower_block_tail(cx, lw, x.b, TM_DISCARD, -1, bh, bt);
        lw.loop_drop_depths.pop();
        let stmt = mir_stmt_mk(cx, MK_WHILE);
        cx.mstmts[stmt].a = cond_m;
        cx.mstmts[stmt].b = bh;
        mir_stmt_list_add(cx, head, tail, stmt);
        var ret_is_void = false;
        if lw.has_ctx && mstr_text(cx, lw.ret_c_ref) == "void" { ret_is_void = true; }
        if mode == TM_RETURN && !ret_is_void {
            let check_stmt = mir_stmt_mk(cx, MK_CHECK);
            cx.mstmts[check_stmt].a = mir_bool_lit(cx, false);
            cx.mstmts[check_stmt].name_ref = mstr_intern(cx, "while used as a value");
            mir_stmt_list_add(cx, head, tail, check_stmt);
        }
        return;
    }
    if x.kind == EK_FOR {
        var ret_is_void2 = false;
        if lw.has_ctx && mstr_text(cx, lw.ret_c_ref) == "void" { ret_is_void2 = true; }
        var eff_mode = mode;
        var eff_ref = mode_ref;
        if mode == TM_RETURN && ret_is_void2 {
            eff_mode = TM_DISCARD;
            eff_ref = -1;
        }
        lower_for_tail(cx, lw, x.a, x.b, x.c, eff_mode, eff_ref, head, tail);
        return;
    }
    if x.kind == EK_LAMBDA {
        let temp_ref = lw_fresh_name(cx, lw, "v_closure_");
        lower_closure_to_var(cx, lw, e, temp_ref, head, tail);
        let v = mir_var(cx, temp_ref, lw_expr_ty_c(cx, lw, e));
        emit_mode_value(cx, lw, v, mode, mode_ref, head, tail);
        return;
    }
    let v = lower_value_expr(cx, lw, e);
    emit_mode_value(cx, lw, v, mode, mode_ref, head, tail);
}

recursive fn lower_for_tail(cx: Cx&, lw: LW&, pattern: i64, iter: i64, body: i64, mode: i64, mode_ref: i64, head: i64&, tail: i64&) {
    var iter_ty = lw_expr_ty(cx, iter);
    if iter_ty < 0 { iter_ty = cty_error(cx); }
    let iter_mir = lower_value_expr(cx, lw, iter);
    let temp_ref = lw_fresh_name(cx, lw, "t_iter_");
    let iter_ty_c = mt(cx, lw, iter_ty);
    let idx_ref = lw_fresh_name(cx, lw, "v_idx_");
    var lh = -1;
    var lt = -1;
    let s1 = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[s1].name_ref = temp_ref;
    cx.mstmts[s1].ty_ref = iter_ty_c;
    cx.mstmts[s1].a = iter_mir;
    mir_stmt_list_add(cx, lh, lt, s1);
    let zero_e = mir_intlit(cx, mstr_intern(cx, "uint64_t"), "0");
    let s2 = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[s2].name_ref = idx_ref;
    cx.mstmts[s2].ty_ref = mstr_intern(cx, "uint64_t");
    cx.mstmts[s2].a = zero_e;
    mir_stmt_list_add(cx, lh, lt, s2);
    // iter/idx lets belong to the enclosing list, before the while;
    // only the elem temp (added below) goes inside the loop body
    stmt_list_append(cx, head, tail, lh, lt);
    lh = -1;
    lt = -1;
    var len_expr = -1;
    if cx.ctys[iter_ty].kind == CT_ARRAY && cx.ctys[iter_ty].b >= 0 {
        len_expr = mir_intlit(cx, mstr_intern(cx, "uint64_t"), int_to_text(cx.ctys[iter_ty].b));
    } else {
        let base_v = mir_var(cx, temp_ref, iter_ty_c);
        len_expr = mir_member(cx, base_v, mstr_intern(cx, "len"), mstr_intern(cx, "uint64_t"));
    }
    let idx_v = mir_var(cx, idx_ref, mstr_intern(cx, "uint64_t"));
    let cond = mir_rawbinop(cx, "<", idx_v, len_expr, mstr_intern(cx, "bool"));
    var elem_ty = cty_error(cx);
    let itk = cx.ctys[iter_ty].kind;
    if itk == CT_SLICE || itk == CT_ARRAY {
        elem_ty = cx.ctys[iter_ty].a;
    } else if itk == CT_NOMINAL && def_name_is(cx, cx.ctys[iter_ty].a, "Vec") && cx.ctys[iter_ty].kidn > 0 {
        elem_ty = cx.kids[cx.ctys[iter_ty].kid0].v;
    } else if itk == CT_STR {
        elem_ty = cty_char(cx);
    }
    lw.loop_drop_depths.push(lw.drop_marks.len);
    lw_scope_push(lw);
    lw_push_drop_scope(cx, lw);
    var elem_access = -1;
    if itk == CT_STR {
        var ah = -1;
        var at = -1;
        let b1 = mir_var(cx, temp_ref, iter_ty_c);
        mir_callarg_add(cx, ah, at, b1, false);
        let i1 = mir_var(cx, idx_ref, mstr_intern(cx, "uint64_t"));
        mir_callarg_add(cx, ah, at, i1, false);
        elem_access = mir_callfn(cx, mstr_intern(cx, "hapl_str_char_at"), mstr_intern(cx, "uint32_t"), ah, 2);
    } else {
        let et_c = mt(cx, lw, elem_ty);
        let b2 = mir_var(cx, temp_ref, iter_ty_c);
        let i2 = mir_var(cx, idx_ref, mstr_intern(cx, "uint64_t"));
        let ne = mir_expr_mk(cx, et_c, ME_INDEXCHECKED);
        cx.mexprs[ne].a = b2;
        cx.mexprs[ne].b = i2;
        elem_access = ne;
    }
    let elem_temp_ref = lw_fresh_name(cx, lw, "t_elem_");
    let elem_c = mt(cx, lw, elem_ty);
    let s3 = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[s3].name_ref = elem_temp_ref;
    cx.mstmts[s3].ty_ref = elem_c;
    cx.mstmts[s3].a = elem_access;
    mir_stmt_list_add(cx, lh, lt, s3);
    var bh = -1;
    var bt = -1;
    stmt_list_append(cx, bh, bt, lh, lt);
    // pattern binds into bh/bt via temp var
    let elem_var = mir_var(cx, elem_temp_ref, elem_c);
    pattern_bind_stmts(cx, lw, elem_var, pattern, elem_ty, bh, bt);
    let bb_h, bb_t = lower_block_stmts(cx, lw, body);
    stmt_list_append(cx, bh, bt, bb_h, bb_t);
    let fe = cx.blocks[body].final_expr;
    if fe >= 0 {
        lower_tail(cx, lw, fe, TM_DISCARD, -1, bh, bt);
    }
    lw_pop_drop_scope(cx, lw, bh, bt);
    lw_scope_pop(lw);
    lw.loop_drop_depths.pop();
    // increment stmt
    let inc_target = mir_var(cx, idx_ref, mstr_intern(cx, "uint64_t"));
    let inc_left = mir_var(cx, idx_ref, mstr_intern(cx, "uint64_t"));
    let inc_right = mir_intlit(cx, mstr_intern(cx, "uint64_t"), "1");
    let inc_val = mir_expr_mk(cx, mstr_intern(cx, "uint64_t"), ME_CHECKED_BINOP);
    cx.mexprs[inc_val].a = mstr_intern(cx, "+");
    cx.mexprs[inc_val].b = mstr_intern(cx, "hapl_add_u64");
    cx.mexprs[inc_val].c = inc_left;
    cx.mexprs[inc_val].d = inc_right;
    let inc_stmt = mir_stmt_mk(cx, MK_ASSIGN);
    cx.mstmts[inc_stmt].a = inc_target;
    cx.mstmts[inc_stmt].b = inc_val;
    bh = rewrite_for_continues(cx, bh, inc_stmt);
    // recompute tail after rewrite (last node)
    var new_tail = -1;
    var cc = bh;
    while cc >= 0 {
        new_tail = cc;
        cc = cx.mstmts[cc].next;
    }
    bt = new_tail;
    mir_stmt_list_add(cx, bh, bt, inc_stmt);
    let while_stmt = mir_stmt_mk(cx, MK_WHILE);
    cx.mstmts[while_stmt].a = cond;
    cx.mstmts[while_stmt].b = bh;
    mir_stmt_list_add(cx, head, tail, while_stmt);
    if mode == TM_RETURN || mode == TM_ASSIGNTO {
        let check_stmt = mir_stmt_mk(cx, MK_CHECK);
        cx.mstmts[check_stmt].a = mir_bool_lit(cx, false);
        cx.mstmts[check_stmt].name_ref = mstr_intern(cx, "for used as a value");
        mir_stmt_list_add(cx, head, tail, check_stmt);
    }
}

recursive fn lower_match_tail(cx: Cx&, lw: LW&, _expr: i64, scrutinee: i64, arms_head: i64, mode: i64, mode_ref: i64, head: i64&, tail: i64&) {
    var scrut_ty = lw_expr_ty(cx, scrutinee);
    if scrut_ty < 0 { scrut_ty = cty_error(cx); }
    let scrut_init = lower_value_expr(cx, lw, scrutinee);
    let scrut_name_ref = lw_fresh_name(cx, lw, "t_scrut_");
    let scrut_ty_c = mt(cx, lw, scrut_ty);
    let let_stmt = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[let_stmt].name_ref = scrut_name_ref;
    cx.mstmts[let_stmt].ty_ref = scrut_ty_c;
    cx.mstmts[let_stmt].a = scrut_init;
    mir_stmt_list_add(cx, head, tail, let_stmt);
    let scrut_access = mir_var(cx, scrut_name_ref, scrut_ty_c);
    // iterate arms in reverse (Rust builds the if-chain backwards)
    var arm_count = 0;
    var ac_count = arms_head;
    while ac_count >= 0 {
        arm_count += 1;
        ac_count = cx.arms[ac_count].next;
    }
    var else_h = -1;
    var else_t = -1;
    let check_stmt = mir_stmt_mk(cx, MK_CHECK);
    cx.mstmts[check_stmt].a = mir_bool_lit(cx, false);
    cx.mstmts[check_stmt].name_ref = mstr_intern(cx, "unreachable match fallthrough");
    mir_stmt_list_add(cx, else_h, else_t, check_stmt);
    var ai = arm_count - 1;
    while ai >= 0 {
        var arm_node = arms_head;
        var steps = ai;
        while steps > 0 {
            arm_node = cx.arms[arm_node].next;
            steps -= 1;
        }
        let arm = cx.arms[arm_node];
        lw_scope_push(lw);
        lw_push_drop_scope(cx, lw);
        var bh = -1;
        var bt = -1;
        pattern_bind_stmts(cx, lw, scrut_access, arm.pattern, scrut_ty, bh, bt);
        let conds_head, conds_n = pattern_conds(cx, lw, scrut_access, arm.pattern, scrut_ty);
        var cond_m = flatten_conds(cx, conds_head, conds_n);
        if arm.guard_expr >= 0 {
            let gm = lower_value_expr(cx, lw, arm.guard_expr);
            cond_m = mir_rawbinop(cx, "&&", cond_m, gm, mstr_intern(cx, "bool"));
        }
        lower_tail(cx, lw, arm.expr, mode, mode_ref, bh, bt);
        lw_pop_drop_scope(cx, lw, bh, bt);
        lw_scope_pop(lw);
        let if_stmt = mir_stmt_mk(cx, MK_IF);
        cx.mstmts[if_stmt].a = cond_m;
        cx.mstmts[if_stmt].b = bh;
        cx.mstmts[if_stmt].c = else_h;
        else_h = if_stmt;
        else_t = if_stmt;
        ai -= 1;
    }
    stmt_list_append(cx, head, tail, else_h, else_t);
}

recursive fn lower_try_tail(cx: Cx&, lw: LW&, expr: i64, inner: i64, mode: i64, mode_ref: i64, head: i64&, tail: i64&) {
    var inner_ty = lw_expr_ty(cx, inner);
    if inner_ty < 0 { inner_ty = cty_error(cx); }
    let temp_ref = lw_fresh_name(cx, lw, "t_try_");
    let inner_ty_c = mt(cx, lw, inner_ty);
    let tv = lower_value_expr(cx, lw, inner);
    let let_stmt = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[let_stmt].name_ref = temp_ref;
    cx.mstmts[let_stmt].ty_ref = inner_ty_c;
    cx.mstmts[let_stmt].a = tv;
    mir_stmt_list_add(cx, head, tail, let_stmt);
    let temp_expr = mir_var(cx, temp_ref, inner_ty_c);
    var is_result = false;
    var is_optional = false;
    var ok_ty = -2;
    var err_ty = -2;
    if cx.ctys[inner_ty].kind == CT_NOMINAL {
        let nid = cx.ctys[inner_ty].a;
        var dname: const u8[:] = "";
        if nid >= 0 && nid < cx.nomdefs.len {
            dname = sym_text(cx, cx.nomdefs[nid].name);
        }
        if dname == "Result" && cx.ctys[inner_ty].kidn == 2 {
            is_result = true;
            ok_ty = cx.kids[cx.ctys[inner_ty].kid0].v;
            err_ty = cx.kids[cx.kids[cx.ctys[inner_ty].kid0].next].v;
        } else if dname == "Optional" && cx.ctys[inner_ty].kidn == 1 {
            is_optional = true;
            ok_ty = cx.kids[cx.ctys[inner_ty].kid0].v;
        }
    }
    if is_result {
        var ret_ty = cty_error(cx);
        if lw.has_ctx { ret_ty = lw.ret_ty; }
        let err_tag = variant_tag_of(cx, inner_ty, "Err");
        let tag_m = mir_member(cx, temp_expr, mstr_intern(cx, "tag"), mstr_intern(cx, "uint32_t"));
        let tag_r = mir_intlit(cx, mstr_intern(cx, "uint32_t"), int_to_text(err_tag));
        let cond = mir_rawbinop(cx, "==", tag_m, tag_r, mstr_intern(cx, "bool"));
        var err_c = mstr_intern(cx, "int64_t");
        if err_ty >= 0 { err_c = mt(cx, lw, err_ty); }
        let u_m = mir_member(cx, temp_expr, mstr_intern(cx, "u"), inner_ty_c);
        var e_fb: u8[>..] = [];
        format(e_fb, "f", err_tag);
        let payload = mir_member(cx, u_m, mstr_intern(cx, e_fb), err_c);
        let ret_c = mt(cx, lw, ret_ty);
        let err_init = mir_expr_mk(cx, ret_c, ME_ENUMINIT);
        cx.mexprs[err_init].a = ret_c;
        cx.mexprs[err_init].b = err_tag;
        cx.mexprs[err_init].c = payload;
        var th = -1;
        var tt = -1;
        emit_mode_value(cx, lw, err_init, TM_RETURN, -1, th, tt);
        let if_stmt = mir_stmt_mk(cx, MK_IF);
        cx.mstmts[if_stmt].a = cond;
        cx.mstmts[if_stmt].b = th;
        mir_stmt_list_add(cx, head, tail, if_stmt);
        let ok_tag = variant_tag_of(cx, inner_ty, "Ok");
        var ok_c = mstr_intern(cx, "int64_t");
        if ok_ty >= 0 { ok_c = mt(cx, lw, ok_ty); }
        let u_m2 = mir_member(cx, temp_expr, mstr_intern(cx, "u"), inner_ty_c);
        var o_fb: u8[>..] = [];
        format(o_fb, "f", ok_tag);
        let ok_access = mir_member(cx, u_m2, mstr_intern(cx, o_fb), ok_c);
        emit_mode_value(cx, lw, ok_access, mode, mode_ref, head, tail);
        return;
    }
    if is_optional {
        let none_tag = variant_tag_of(cx, inner_ty, "None");
        let tag_m = mir_member(cx, temp_expr, mstr_intern(cx, "tag"), mstr_intern(cx, "uint32_t"));
        let tag_r = mir_intlit(cx, mstr_intern(cx, "uint32_t"), int_to_text(none_tag));
        let cond = mir_rawbinop(cx, "==", tag_m, tag_r, mstr_intern(cx, "bool"));
        var ret_ty2 = cty_error(cx);
        if lw.has_ctx { ret_ty2 = lw.ret_ty; }
        let ret_c2 = mt(cx, lw, ret_ty2);
        let none_init = mir_expr_mk(cx, ret_c2, ME_ENUMINIT);
        cx.mexprs[none_init].a = ret_c2;
        cx.mexprs[none_init].b = none_tag;
        var th = -1;
        var tt = -1;
        emit_mode_value(cx, lw, none_init, TM_RETURN, -1, th, tt);
        let if_stmt = mir_stmt_mk(cx, MK_IF);
        cx.mstmts[if_stmt].a = cond;
        cx.mstmts[if_stmt].b = th;
        mir_stmt_list_add(cx, head, tail, if_stmt);
        let some_tag = variant_tag_of(cx, inner_ty, "Some");
        var ok_c2 = mstr_intern(cx, "int64_t");
        if ok_ty >= 0 { ok_c2 = mt(cx, lw, ok_ty); }
        let u_m3 = mir_member(cx, temp_expr, mstr_intern(cx, "u"), inner_ty_c);
        var s_fb: u8[>..] = [];
        format(s_fb, "f", some_tag);
        let some_access = mir_member(cx, u_m3, mstr_intern(cx, s_fb), ok_c2);
        emit_mode_value(cx, lw, some_access, mode, mode_ref, head, tail);
        return;
    }
    let xe = cx.exprs[expr];
    lw_unsupported(cx, "'?' requires Result or Optional at this position", xe.file, xe.start, xe.end);
}

fn flatten_conds(cx: Cx&, head_list: i64, _count: i64) -> i64 {
    var acc = mir_bool_lit(cx, true);
    var cur = head_list;
    while cur >= 0 {
        let c = cx.kids[cur].v;
        acc = mir_rawbinop(cx, "&&", acc, c, mstr_intern(cx, "bool"));
        cur = cx.kids[cur].next;
    }
    return acc;
}

fn eq_expr(cx: Cx&, l: i64, r: i64) -> i64 {
    return mir_rawbinop(cx, "==", l, r, mstr_intern(cx, "bool"));
}

fn pattern_lit_expr(cx: Cx&, pat: i64, scrut: i64) -> i64 {
    let p = cx.pats[pat];
    let sty = cx.mexprs[scrut].ty;
    if p.kind == PK_INTLIT {
        let e = mir_expr_mk(cx, sty, ME_INTLIT);
        cx.mexprs[e].a = mstr_intern(cx, arena_slice(p.a, p.b));
        return e;
    }
    if p.kind == PK_FLOATLIT {
        let e = mir_expr_mk(cx, sty, ME_FLOATLIT);
        cx.mexprs[e].a = mstr_intern(cx, arena_slice(p.a, p.b));
        return e;
    }
    if p.kind == PK_CHARLIT {
        let e = mir_expr_mk(cx, sty, ME_CHARLIT);
        cx.mexprs[e].a = char_raw_value(cx, arena_slice(p.a, p.b));
        return e;
    }
    return mir_expr_mk(cx, sty, ME_ZEROINIT);
}

fn char_raw_value(cx: Cx&, raw: u8[:]) -> i64 {
    if raw.len >= 3 && raw[0] == '\\' && raw[1] == 'u' && raw[2] == '{' {
        if raw[raw.len - 1] == '}' {
            let hexs = raw[3..raw.len - 1];
            var v: i64 = 0;
            var ok = hexs.len > 0;
            for c in hexs {
                v *= 16;
                if c >= '0' && c <= '9' { v += c - '0'; }
                else if c >= 'a' && c <= 'f' { v += c - 'a' + 10; }
                else if c >= 'A' && c <= 'F' { v += c - 'A' + 10; }
                else { ok = false; }
            }
            if ok { return v; }
            return 0;
        }
    }
    if raw == "\\n" { return 10; }
    if raw == "\\r" { return 13; }
    if raw == "\\t" { return 9; }
    if raw == "\\0" { return 0; }
    if raw == "\\\\" { return 92; }
    if raw == "\\'" { return 39; }
    if raw.len == 0 { return 0; }
    let r, _rl = utf8_at(raw, 0);
    if r < 0 { return 0; }
    return r;
}

recursive fn pattern_conds(cx: Cx&, lw: LW&, scrut: i64, pat: i64, scrut_ty: i64) -> i64, i64 {
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    let p = cx.pats[pat];
    if p.kind == PK_WILDCARD || p.kind == PK_BINDER {
        kid_add(cx, khead, ktail, mir_bool_lit(cx, true));
        kn += 1;
        return khead, kn;
    }
    if p.kind == PK_BOOLLIT {
        let r = mir_bool_lit(cx, p.a == 1);
        kid_add(cx, khead, ktail, eq_expr(cx, scrut, r));
        return khead, 1;
    }
    if p.kind == PK_INTLIT {
        let lit = mir_expr_mk(cx, cx.mexprs[scrut].ty, ME_INTLIT);
        cx.mexprs[lit].a = mstr_intern(cx, arena_slice(p.a, p.b));
        kid_add(cx, khead, ktail, eq_expr(cx, scrut, lit));
        return khead, 1;
    }
    if p.kind == PK_FLOATLIT {
        let lit = mir_expr_mk(cx, cx.mexprs[scrut].ty, ME_FLOATLIT);
        cx.mexprs[lit].a = mstr_intern(cx, arena_slice(p.a, p.b));
        kid_add(cx, khead, ktail, eq_expr(cx, scrut, lit));
        return khead, 1;
    }
    if p.kind == PK_STRLIT {
        var ah = -1;
        var at = -1;
        mir_callarg_add(cx, ah, at, scrut, false);
        let lit = mir_expr_mk(cx, mstr_intern(cx, "hapl_String"), ME_STRLIT);
        cx.mexprs[lit].a = mstr_intern(cx, arena_slice(p.a, p.b));
        mir_callarg_add(cx, ah, at, lit, false);
        let call_e = mir_callfn(cx, mstr_intern(cx, "hapl_str_equal"), mstr_intern(cx, "bool"), ah, 2);
        kid_add(cx, khead, ktail, call_e);
        return khead, 1;
    }
    if p.kind == PK_CHARLIT {
        let lit = mir_expr_mk(cx, mstr_intern(cx, "uint32_t"), ME_CHARLIT);
        cx.mexprs[lit].a = char_raw_value(cx, arena_slice(p.a, p.b));
        kid_add(cx, khead, ktail, eq_expr(cx, scrut, lit));
        return khead, 1;
    }
    if p.kind == PK_VARIANT {
        let tag = variant_tag_of(cx, scrut_ty, sym_text(cx, p.a));
        let tag_m = mir_member(cx, scrut, mstr_intern(cx, "tag"), mstr_intern(cx, "uint32_t"));
        let tag_r = mir_intlit(cx, mstr_intern(cx, "uint32_t"), int_to_text(tag));
        kid_add(cx, khead, ktail, mir_rawbinop(cx, "==", tag_m, tag_r, mstr_intern(cx, "bool")));
        kn += 1;
        let ehead, _en, thead, _tn = payload_accesses(cx, lw, scrut, scrut_ty, pat);
        var pa = p.kid0;
        var ea = ehead;
        var ta = thead;
        while pa >= 0 && ea >= 0 {
            let sub_head, sub_n = pattern_conds(cx, lw, cx.kids[ea].v, cx.kids[pa].v, cx.kids[ta].v);
            var sc = sub_head;
            while sc >= 0 {
                kid_add(cx, khead, ktail, cx.kids[sc].v);
                sc = cx.kids[sc].next;
            }
            kn += sub_n;
            pa = cx.kids[pa].next;
            ea = cx.kids[ea].next;
            ta = cx.kids[ta].next;
        }
        return khead, kn;
    }
    if p.kind == PK_STRUCTVARIANT {
        let tag = variant_tag_of(cx, scrut_ty, sym_text(cx, p.a));
        let tag_m = mir_member(cx, scrut, mstr_intern(cx, "tag"), mstr_intern(cx, "uint32_t"));
        let tag_r = mir_intlit(cx, mstr_intern(cx, "uint32_t"), int_to_text(tag));
        kid_add(cx, khead, ktail, mir_rawbinop(cx, "==", tag_m, tag_r, mstr_intern(cx, "bool")));
        kn += 1;
        var def_id = -1;
        var def_args_head = -1;
        if cx.ctys[scrut_ty].kind == CT_NOMINAL {
            def_id = cx.ctys[scrut_ty].a;
            def_args_head = cx.ctys[scrut_ty].kid0;
        }
        var cur = p.kid0;
        while cur >= 0 {
            let f = cx.patflds[cur];
            let fty, access = struct_variant_field_access(cx, lw, scrut, f.name, def_id, def_args_head, p.a);
            let sub_head2, sub_n2 = pattern_conds(cx, lw, access, f.pat, fty);
            var sc2 = sub_head2;
            while sc2 >= 0 {
                kid_add(cx, khead, ktail, cx.kids[sc2].v);
                sc2 = cx.kids[sc2].next;
            }
            kn += sub_n2;
            cur = f.next;
        }
        return khead, kn;
    }
    if p.kind == PK_TUPLE {
        var cur = p.kid0;
        var i = 0;
        while cur >= 0 {
            var et = cty_error(cx);
            if cx.ctys[scrut_ty].kind == CT_TUPLE {
                var tc = cx.ctys[scrut_ty].kid0;
                var steps = i;
                while steps > 0 && tc >= 0 {
                    tc = cx.kids[tc].next;
                    steps -= 1;
                }
                if tc >= 0 { et = cx.kids[tc].v; }
            }
            let et_c = mt(cx, lw, et);
            var acc = -1;
            {
                var fb: u8[>..] = [];
                format(fb, "f", i);
                acc = mir_member(cx, scrut, mstr_intern(cx, fb), et_c);
            }
            let sub_head3, sub_n3 = pattern_conds(cx, lw, acc, cx.kids[cur].v, et);
            var sc3 = sub_head3;
            while sc3 >= 0 {
                kid_add(cx, khead, ktail, cx.kids[sc3].v);
                sc3 = cx.kids[sc3].next;
            }
            kn += sub_n3;
            cur = cx.kids[cur].next;
            i += 1;
        }
        return khead, kn;
    }
    if p.kind == PK_ARRAY {
        var elem = cty_error(cx);
        let sk = cx.ctys[scrut_ty].kind;
        if sk == CT_SLICE || sk == CT_ARRAY {
            elem = cx.ctys[scrut_ty].a;
        }
        var cur = p.kid0;
        var i = 0;
        while cur >= 0 {
            let et_c = mt(cx, lw, elem);
            let idx_e = mir_intlit(cx, mstr_intern(cx, "uint64_t"), int_to_text(i));
            let acc = mir_expr_mk(cx, et_c, ME_INDEXCHECKED);
            cx.mexprs[acc].a = scrut;
            cx.mexprs[acc].b = idx_e;
            let sub_head4, sub_n4 = pattern_conds(cx, lw, acc, cx.kids[cur].v, elem);
            var sc4 = sub_head4;
            while sc4 >= 0 {
                kid_add(cx, khead, ktail, cx.kids[sc4].v);
                sc4 = cx.kids[sc4].next;
            }
            kn += sub_n4;
            cur = cx.kids[cur].next;
            i += 1;
        }
        return khead, kn;
    }
    if p.kind == PK_OR {
        var result = -1;
        var cur = p.kid0;
        while cur >= 0 {
            let cs_head, cs_n = pattern_conds(cx, lw, scrut, cx.kids[cur].v, scrut_ty);
            let flat = flatten_conds(cx, cs_head, cs_n);
            if result < 0 {
                result = flat;
            } else {
                result = mir_rawbinop(cx, "||", result, flat, mstr_intern(cx, "bool"));
            }
            cur = cx.kids[cur].next;
        }
        if result < 0 { result = mir_bool_lit(cx, false); }
        kid_add(cx, khead, ktail, result);
        return khead, 1;
    }
    if p.kind == PK_RANGE {
        let lo_c = pattern_lit_expr(cx, p.a, scrut);
        let hi_c = pattern_lit_expr(cx, p.b, scrut);
        let ge = mir_rawbinop(cx, ">=", scrut, lo_c, mstr_intern(cx, "bool"));
        var hi_op: const u8[:] = "<";
        if p.c == 1 { hi_op = "<="; }
        let le = mir_rawbinop(cx, hi_op, scrut, hi_c, mstr_intern(cx, "bool"));
        kid_add(cx, khead, ktail, ge);
        kid_add(cx, khead, ktail, le);
        return khead, 2;
    }
    kid_add(cx, khead, ktail, mir_bool_lit(cx, true));
    return khead, 1;
}

recursive fn lower_clause(cx: Cx&, lw: LW&, expr: i64) -> i64 {
    return lower_value_expr(cx, lw, expr);
}

recursive fn ensures_checks_for_result(cx: Cx&, lw: LW&, result_ref: i64, head: i64&, tail: i64&) {
    if !lw.has_ctx { return; }
    let fname_text = mstr_text(cx, lw.fn_name_ref);
    let saved_mark = lw.seen_spans.len;
    let prev_result = lw.result_var_ref;
    lw.result_var_ref = result_ref;
    var i = 0;
    while i < cx.sites.len {
        let site = cx.sites[i];
        if arena_slice(site.fn_off, site.fn_len) == fname_text &&
           arena_slice(site.kind_off, site.kind_len) == "ensures" &&
           site.state != CS_PROVEN {
            var dup = false;
            var sj = saved_mark;
            while sj < lw.seen_spans.len {
                if lw.seen_spans[sj] == site.start { dup = true; }
                sj += 1;
            }
            if !dup {
                lw.seen_spans.push(site.start);
                let cond = lower_clause(cx, lw, site.expr);
                var label: u8[>..] = [];
                format(label, "ensures ", fname_text, " (span ", site.start, ")");
                let stmt = mir_stmt_mk(cx, MK_CHECK);
                cx.mstmts[stmt].a = cond;
                cx.mstmts[stmt].name_ref = mstr_intern(cx, label);
                mir_stmt_list_add(cx, head, tail, stmt);
            }
        }
        i += 1;
    }
    while lw.seen_spans.len > saved_mark { lw.seen_spans.pop(); }
    lw.result_var_ref = prev_result;
}

recursive fn maybe_check_invariant(cx: Cx&, lw: LW&, value: i64, type_name: u8[:], _call_file: i64, _call_start: i64, _call_end: i64) -> i64 {
    var result = value;
    let saved_mark = lw.seen_spans.len;
    var i = 0;
    while i < cx.sites.len {
        let site = cx.sites[i];
        if arena_slice(site.ty_off, site.ty_len) == type_name &&
           (arena_slice(site.kind_off, site.kind_len) == "ensures" ||
            arena_slice(site.kind_off, site.kind_len) == "invariant") &&
           site.state != CS_PROVEN {
            var dup = false;
            var sj = saved_mark;
            while sj < lw.seen_spans.len {
                if lw.seen_spans[sj] == site.start { dup = true; }
                sj += 1;
            }
            if !dup {
                lw.seen_spans.push(site.start);
                let ss = sym_lookup(cx, "self");
                if ss >= 0 {
                    lw_scope_push(lw);
                    let raw_access = mir_member(cx, result, mstr_intern(cx, "v"), cx.mexprs[result].ty);
                    let err_ty = cty_error(cx);
                    let sidx = lw_new_svar(cx, PL_TEMPLATE, -1, -1, -1, raw_access, err_ty);
                    lw_bind_scope(cx, lw, ss, sidx);
                    let cond = lower_clause(cx, lw, site.expr);
                    var label: u8[>..] = [];
                    format(label, "invariant ", type_name, " (span ", site.start, ")");
                    let ne = mir_expr_mk(cx, cx.mexprs[result].ty, ME_CHECKEXPR);
                    cx.mexprs[ne].a = cond;
                    cx.mexprs[ne].b = result;
                    cx.mexprs[ne].s = mstr_intern(cx, label);
                    result = ne;
                    lw_scope_pop(lw);
                }
            }
        }
        i += 1;
    }
    while lw.seen_spans.len > saved_mark { lw.seen_spans.pop(); }
    return result;
}

recursive fn collect_old_fields(cx: Cx&, e: i64, out: i64[>..]&) {
    let x = cx.exprs[e];
    if x.kind == EK_MEMBER {
        let be = cx.exprs[x.a];
        if be.kind == EK_IDENT {
            out.push(x.b);
        }
        collect_old_fields(cx, x.a, out);
        return;
    }
    if x.kind == EK_BINOP {
        collect_old_fields(cx, x.b, out);
        collect_old_fields(cx, x.c, out);
        return;
    }
    if x.kind == EK_UNOP {
        collect_old_fields(cx, x.b, out);
        return;
    }
    if x.kind == EK_CALL {
        collect_old_fields(cx, x.a, out);
        var cur = x.kid0;
        while cur >= 0 {
            collect_old_fields(cx, cx.callargs[cur].expr, out);
            cur = cx.callargs[cur].next;
        }
        return;
    }
}

recursive fn rewrite_for_continues(cx: Cx&, head: i64, inc_stmt: i64) -> i64 {
    var nhead = -1;
    var ntail = -1;
    var cur = head;
    while cur >= 0 {
        let st = cx.mstmts[cur];
        if st.kind == MK_CONTINUE {
            let inc_clone = mir_stmt_mk(cx, MK_ASSIGN);
            cx.mstmts[inc_clone].a = cx.mstmts[inc_stmt].a;
            cx.mstmts[inc_clone].b = cx.mstmts[inc_stmt].b;
            mir_stmt_list_add(cx, nhead, ntail, inc_clone);
            let cont = mir_stmt_mk(cx, MK_CONTINUE);
            mir_stmt_list_add(cx, nhead, ntail, cont);
        } else if st.kind == MK_IF {
            let ns = mir_stmt_mk(cx, MK_IF);
            cx.mstmts[ns].a = st.a;
            cx.mstmts[ns].b = rewrite_for_continues(cx, st.b, inc_stmt);
            cx.mstmts[ns].c = rewrite_for_continues(cx, st.c, inc_stmt);
            mir_stmt_list_add(cx, nhead, ntail, ns);
        } else if st.kind == MK_BLOCK {
            let ns = mir_stmt_mk(cx, MK_BLOCK);
            cx.mstmts[ns].a = rewrite_for_continues(cx, st.a, inc_stmt);
            mir_stmt_list_add(cx, nhead, ntail, ns);
        } else if st.kind == MK_MATCH {
            // MLIR lowering emits If chains for matches; Match stmts do not
            // occur in lowered bodies. Copy structure faithfully anyway.
            let ns = mir_stmt_mk(cx, MK_MATCH);
            cx.mstmts[ns].name_ref = st.name_ref;
            var ahead = -1;
            var atail = -1;
            var ac = st.a;
            while ac >= 0 {
                let arm = cx.marms[ac];
                let narm = cx.marms.len;
                cx.marms.push(MArm {
                    cond0: arm.cond0, condn: arm.condn,
                    bind0: rewrite_for_continues(cx, arm.bind0, inc_stmt),
                    body0: rewrite_for_continues(cx, arm.body0, inc_stmt),
                    next:  -1,
                });
                if ahead < 0 { ahead = narm; }
                if atail >= 0 { cx.marms[atail].next = narm; }
                atail = narm;
                ac = arm.next;
            }
            cx.mstmts[ns].a = ahead;
            mir_stmt_list_add(cx, nhead, ntail, ns);
        } else {
            mir_stmt_list_add(cx, nhead, ntail, cur);
        }
        cur = st.next;
    }
    return nhead;
}

// ---- value expressions ----

fn find_variant_ml(cx: Cx&, sym: i64) -> bool, i64, i64 {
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

fn lower_ident_value(cx: Cx&, lw: LW&, e: i64, sym: i64) -> i64 {
    let idx = lw_lookup_scope_idx(lw, sym);
    if idx >= 0 {
        return lw_access_expr(cx, lw, idx);
    }
    var ty_c = -1;
    {
        let vg = cx.values.get(sym);
        if vg {
            ty_c = lw_expr_ty_c(cx, lw, e);
            let is_fn = cx.ctys[vg.ty].kind == CT_FN;
            if is_fn {
                var gpn_g = 0;
                {
                    let gg = lw.generic_fns.get(sym);
                    if gg { gpn_g = gg.gpn; }
                }
                if gpn_g == 0 {
                    var fnb: u8[>..] = [];
                    fnb.append("hapl__");
                    fnb.append(mir_sanitize(sym_text(cx, sym)));
                    let fn_c = mstr_intern(cx, fnb);
                    var ps_head = -1;
                    var psn = 0;
                    var ret_ref = -1;
                    {
                        let sg = lw.fn_sigs.get(fn_c);
                        if sg {
                            ps_head = sg.par0;
                            psn = sg.parn;
                            ret_ref = sg.ret;
                        }
                    }
                    var khead = -1;
                    var ktail = -1;
                    var kn = 0;
                    kid_add(cx, khead, ktail, mstr_intern(cx, "void*"));
                    kn += 1;
                    var kc = ps_head;
                    while kc >= 0 {
                        kid_add(cx, khead, ktail, cx.kids[kc].v);
                        kn += 1;
                        kc = cx.kids[kc].next;
                    }
                    var key: u8[>..] = [];
                    key.append("fn(");
                    var first = true;
                    var kc2 = khead;
                    while kc2 >= 0 {
                        if !first { key.push(','); }
                        first = false;
                        key.append(mstr_text(cx, cx.kids[kc2].v));
                        kc2 = cx.kids[kc2].next;
                    }
                    key.append(")->");
                    if ret_ref >= 0 { key.append(mstr_text(cx, ret_ref)); }
                    var nb: u8[>..] = [];
                    nb.append("hapl__fn_");
                    nb.append(stable_hash(key));
                    let closure_ty = mstr_intern(cx, nb);
                    if mir_td_of(cx, closure_ty) < 0 {
                        let td = mir_td_add(cx, closure_ty, MTD_CLOSURE);
                        cx.mtds[td].a = ret_ref;
                        cx.mtds[td].kid0 = khead;
                        cx.mtds[td].kidn = kn;
                    }
                    var fn_name_ref = fn_c;
                    if ret_ref >= 0 {
                        fn_name_ref = env_adapter_for(cx, lw, fn_c, ps_head, psn, ret_ref);
                    }
                    let ne = mir_expr_mk(cx, closure_ty, ME_CLOSUREINIT);
                    cx.mexprs[ne].a = fn_name_ref;
                    cx.mexprs[ne].b = closure_ty;
                    cx.mexprs[ne].c = -1;
                    return ne;
                }
                let xe = cx.exprs[e];
                lw_unsupported(cx, "generic function used as a value is not supported in the v1 backend", xe.file, xe.start, xe.end);
                return mir_zero(cx, ty_c);
            }
            var nb2: u8[>..] = [];
            nb2.append("hapl__");
            nb2.append(mir_sanitize(sym_text(cx, sym)));
            let ve = mir_expr_mk(cx, ty_c, ME_VAR);
            cx.mexprs[ve].a = mstr_intern(cx, nb2);
            return ve;
        }
    }
    ty_c = lw_expr_ty_c(cx, lw, e);
    let fnd, def_id, _vi = find_variant_ml(cx, sym);
    if fnd {
        var ty_t = lw_expr_ty(cx, e);
        if ty_t < 0 { ty_t = cty_error(cx); }
        let tag = variant_tag_of(cx, ty_t, sym_text(cx, sym));
        let ty_c2 = mt(cx, lw, ty_t);
        let ne = mir_expr_mk(cx, ty_c2, ME_ENUMINIT);
        cx.mexprs[ne].a = ty_c2;
        cx.mexprs[ne].b = tag;
        cx.mexprs[ne].c = -1;
        return ne;
    }
    if sym_text(cx, sym) == "result" {
        if lw.has_ctx && lw.result_var_ref >= 0 {
            let ve = mir_expr_mk(cx, lw.ret_c_ref, ME_VAR);
            cx.mexprs[ve].a = lw.result_var_ref;
            return ve;
        }
    }
    var msg: u8[>..] = [];
    let xe2 = cx.exprs[e];
    format(msg, "name '", sym_text(cx, sym), "' cannot be lowered (not a local, global, or function)");
    lw_unsupported(cx, msg, xe2.file, xe2.start, xe2.end);
    return mir_zero(cx, ty_c);
}

fn lower_member_value(cx: Cx&, lw: LW&, e: i64, base: i64, name: i64) -> i64 {
    let x = cx.exprs[e];
    let ty_c = lw_expr_ty_c(cx, lw, e);
    let be = cx.exprs[base];
    if be.kind == EK_IDENT && lw_lookup_scope_idx(lw, be.a) < 0 {
        var def_id = -1;
        var di = 0;
        while di < cx.nomdefs.len {
            if cx.nomdefs[di].name == be.a {
                def_id = di;
                break;
            }
            di += 1;
        }
        if def_id >= 0 {
            let def = cx.nomdefs[def_id];
            if def.kind == NK_ENUM || def.kind == NK_BUILTIN_ENUM {
                var j = def.a;
                while j < def.a + def.b {
                    let v = cx.nomvariants[j];
                    if v.name == name && v.payload == 0 {
                        var dummy_ty = cty_mk(cx, CT_NOMINAL, def_id, 0);
                        let tag = variant_tag_of(cx, dummy_ty, sym_text(cx, name));
                        let ne = mir_expr_mk(cx, ty_c, ME_ENUMINIT);
                        cx.mexprs[ne].a = ty_c;
                        cx.mexprs[ne].b = tag;
                        cx.mexprs[ne].c = -1;
                        return ne;
                    }
                    j += 1;
                }
            }
        }
    }
    if be.kind == EK_IDENT && sym_text(cx, be.a) == "old" {
        if lw.has_ctx {
            var snap_ref = -1;
            {
                let sg = lw.old_map.get(mstr_intern(cx, sym_text(cx, name)));
                if sg { snap_ref = sg; }
            }
            if snap_ref >= 0 {
                let ve = mir_expr_mk(cx, ty_c, ME_VAR);
                cx.mexprs[ve].a = snap_ref;
                return ve;
            }
        }
    }
    var bt = lw_expr_ty(cx, base);
    if bt < 0 { bt = cty_error(cx); }
    let b = lower_value_expr(cx, lw, base);
    let mname = sym_text(cx, name);
    if mname == "length" {
        let inner = mir_member(cx, b, mstr_intern(cx, "len"), mstr_intern(cx, "uint64_t"));
        let ne = mir_expr_mk(cx, mstr_intern(cx, "uint64_t"), ME_CAST);
        cx.mexprs[ne].a = inner;
        cx.mexprs[ne].b = mstr_intern(cx, "uint64_t");
        return ne;
    }
    if mname == "raw" {
        return mir_member(cx, b, mstr_intern(cx, "v"), ty_c);
    }
    var fb: u8[>..] = [];
    var all_digits = mname.len > 0;
    var di2 = 0;
    while di2 < mname.len {
        if mname[di2] < '0' || mname[di2] > '9' { all_digits = false; }
        di2 += 1;
    }
    if all_digits {
        fb.append("f");
        fb.append(mname);
    } else {
        fb.append(mir_field_name(mname));
    }
    let member = mir_member(cx, b, mstr_intern(cx, fb), ty_c);
    if cx.ctys[bt].kind == CT_NOMINAL {
        let def_id2 = cx.ctys[bt].a;
        var result_ty = lw_expr_ty(cx, e);
        if result_ty >= 0 && cx.ctys[result_ty].kind == CT_NOMINAL &&
           cx.ctys[result_ty].a == def_id2 && contains_nominal(cx, result_ty, def_id2) {
            let ne = mir_expr_mk(cx, ty_c, ME_DEREF);
            cx.mexprs[ne].a = member;
            return ne;
        }
    }
    return member;
}

fn stringify_expr(cx: Cx&, lw: LW&, v: i64, hapl_ty: i64) -> i64 {
    let tk = cx.ctys[hapl_ty].kind;
    if tk == CT_STR { return v; }
    var helper:  const u8[:] = "hapl_to_string_i64";
    var cast_to: const u8[:] = "";
    var has_cast = false;
    if tk == CT_INT {
        if int_kind_is_signed(cx.ctys[hapl_ty].a) {
            helper = "hapl_to_string_i64";
            if mstr_text(cx, cx.mexprs[v].ty) != "int64_t" {
                cast_to = "int64_t";
                has_cast = true;
            }
        } else {
            helper = "hapl_to_string_u64";
            if mstr_text(cx, cx.mexprs[v].ty) != "uint64_t" {
                cast_to = "uint64_t";
                has_cast = true;
            }
        }
    } else if tk == CT_FLOAT {
        if cx.ctys[hapl_ty].a == 0 { helper = "hapl_to_string_f32"; }
        else { helper = "hapl_to_string_f64"; }
    } else if tk == CT_BOOL {
        helper = "hapl_to_string_bool";
    } else if tk == CT_CHAR {
        helper = "hapl_to_string_char";
    } else {
        var msg: u8[>..] = [];
        var td:  u8[>..] = [];
        type_desc(cx, hapl_ty, td);
        format(msg, "to_string on type ", td, " is not supported by the v1 backend");
        lw_unsupported(cx, msg, 0, 0, 0);
        helper = "hapl_to_string_i64";
        cast_to = "int64_t";
        has_cast = true;
    }
    var inner = v;
    if has_cast {
        let ne = mir_expr_mk(cx, mstr_intern(cx, cast_to), ME_CAST);
        cx.mexprs[ne].a = v;
        cx.mexprs[ne].b = mstr_intern(cx, cast_to);
        inner = ne;
    }
    let ah, _an = mir_callarg1(cx, inner);
    return mir_callfn(cx, mstr_intern(cx, helper), mstr_intern(cx, "hapl_String"), ah, 1);
}

fn type_desc(cx: Cx&, ty: i64, out: u8[>..]&) {
    let t = cx.ctys[ty];
    if t.kind == CT_NOMINAL {
        if t.a >= 0 && t.a < cx.nomdefs.len {
            out.append(sym_text(cx, cx.nomdefs[t.a].name));
            return;
        }
        out.append("<type>");
        return;
    }
    if t.kind == CT_SLICE {
        out.append("[T]");
        return;
    }
    type_debug(cx, ty, out);
}

recursive fn type_debug(cx: Cx&, ty: i64, out: u8[>..]&) {
    let t = cx.ctys[ty];
    if t.kind == CT_VOID { out.append("Void"); return; }
    if t.kind == CT_NOTHING { out.append("Nothing"); return; }
    if t.kind == CT_BOOL { out.append("Bool"); return; }
    if t.kind == CT_CHAR { out.append("Char"); return; }
    if t.kind == CT_STR { out.append("Str"); return; }
    if t.kind == CT_INT {
        out.append("Int(");
        out.append(int_kind_debug(t.a));
        out.push(')');
        return;
    }
    if t.kind == CT_FLOAT {
        if t.a == 0 { out.append("Float(F32)"); }
        else { out.append("Float(F64)"); }
        return;
    }
    if t.kind == CT_FN {
        out.append("Fn([");
        var cur = t.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            type_debug(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.append("], ");
        type_debug(cx, t.a, out);
        out.push(')');
        return;
    }
    if t.kind == CT_TUPLE {
        out.append("Tuple([");
        var cur = t.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            type_debug(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.append("])");
        return;
    }
    if t.kind == CT_SLICE {
        out.append("Slice(");
        type_debug(cx, t.a, out);
        out.push(')');
        return;
    }
    if t.kind == CT_ARRAY {
        out.append("Array(");
        type_debug(cx, t.a, out);
        out.append(", ");
        if t.b >= 0 { format(out, "Some(", t.b, ")"); }
        else { out.append("None"); }
        out.push(')');
        return;
    }
    if t.kind == CT_NOMINAL {
        out.append("Nominal(");
        format(out, t.a, ", [");
        var cur = t.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            type_debug(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.append("])");
        return;
    }
    if t.kind == CT_PARAM {
        format(out, "Param(Symbol(", t.a, "))");
        return;
    }
    if t.kind == CT_VAR {
        format(out, "Var(", t.a, ")");
        return;
    }
    if t.kind == CT_INOUT {
        out.append("Inout(");
        type_debug(cx, t.a, out);
        out.push(')');
        return;
    }
    if t.kind == CT_PTR {
        out.append("Ptr { mutable: ");
        if t.a == 1 { out.append("true"); }
        else { out.append("false"); }
        out.append(", inner: ");
        type_debug(cx, t.b, out);
        out.append(" }");
        return;
    }
    out.append("Error");
}

fn int_kind_debug(k: i64) -> u8[:] {
    if k == IK_I8 { return "I8"; }
    if k == IK_I16 { return "I16"; }
    if k == IK_I32 { return "I32"; }
    if k == IK_I64 { return "I64"; }
    if k == IK_U8 { return "U8"; }
    if k == IK_U16 { return "U16"; }
    if k == IK_U32 { return "U32"; }
    if k == IK_U64 { return "U64"; }
    if k == IK_ISIZE { return "ISize"; }
    return "USize";
}

fn raw_of(cx: Cx&, lw: LW&, v: i64, ty: i64) -> i64 {
    var repr_c = cx.mexprs[v].ty;
    if cx.ctys[ty].kind == CT_NOMINAL {
        let def_id = cx.ctys[ty].a;
        if def_id >= 0 && def_id < cx.nomdefs.len {
            let def = cx.nomdefs[def_id];
            if def.kind == NK_OPAQUE {
                let saved = subst_frame_nominal(cx, def_id, cx.ctys[ty].kid0);
                let sub = substitute_params(cx, def.a);
                subst_pop_to(cx, saved);
                repr_c = mt(cx, lw, sub);
            }
        }
    }
    return mir_member(cx, v, mstr_intern(cx, "v"), repr_c);
}

fn op_call_expr(cx: Cx&, lw: LW&, def_id: i64, op_text: u8[:], a1: i64, a2: i64, left_ty: i64) -> bool, i64 {
    var oi = 0;
    while oi < lw.oi_defs.len {
        if lw.oi_defs[oi] == def_id && mstr_text(cx, lw.oi_ops[oi]) == op_text {
            let cname_ref = lw.oi_cnames[oi];
            let ty_c = mt(cx, lw, left_ty);
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, a1, false);
            mir_callarg_add(cx, ah, at, a2, false);
            return true, mir_callfn(cx, cname_ref, ty_c, ah, 2);
        }
        oi += 1;
    }
    return false, -1;
}

fn env_adapter_for(cx: Cx&, lw: LW&, fn_c: i64, ps_head: i64, psn: i64, ret_ref: i64) -> i64 {
    if mstr_text(cx, ret_ref).len == 0 {
        return fn_c;
    }
    var ab: u8[>..] = [];
    ab.append(mstr_text(cx, fn_c));
    ab.append("__env_adapter");
    let adapter = mstr_intern(cx, ab);
    if lw.fn_sigs.get(adapter) {
        return adapter;
    }
    var par0 = -1;
    var partail = -1;
    mir_param_add(cx, par0, partail, mstr_intern(cx, "a_env"), mstr_intern(cx, "void*"));
    var ah = -1;
    var at = -1;
    var kc = ps_head;
    var ai = 0;
    while kc >= 0 {
        var anb: u8[>..] = [];
        format(anb, "a", ai);
        let an_ref = mstr_intern(cx, anb);
        mir_param_add(cx, par0, partail, an_ref, cx.kids[kc].v);
        let vex = mir_var(cx, an_ref, cx.kids[kc].v);
        mir_callarg_add(cx, ah, at, vex, false);
        kc = cx.kids[kc].next;
        ai += 1;
    }
    let call_e = mir_callfn(cx, fn_c, ret_ref, ah, ai);
    var head = -1;
    var tail = -1;
    let ret_stmt = mir_stmt_mk(cx, MK_RETURN);
    cx.mstmts[ret_stmt].a = call_e;
    mir_stmt_list_add(cx, head, tail, ret_stmt);
    var ecb: u8[>..] = [];
    format(ecb, "env adapter for ", mstr_text(cx, fn_c));
    mir_fn_push(cx, lw.current_module_ref, adapter, ret_ref, par0, ai + 1, head, false, true, -1, mstr_intern(cx, ecb));
    var shead = -1;
    var stail = -1;
    kid_add(cx, shead, stail, mstr_intern(cx, "void*"));
    var kc2 = ps_head;
    while kc2 >= 0 {
        kid_add(cx, shead, stail, cx.kids[kc2].v);
        kc2 = cx.kids[kc2].next;
    }
    lw.fn_sigs.insert(adapter, SigEnt { par0: shead, parn: psn + 1, ret: ret_ref });
    return adapter;
}

fn plain_adapter_for(cx: Cx&, lw: LW&, fn_name_ref: i64, arg_expr: i64, is_lambda_literal: bool) -> i64 {
    var ab: u8[>..] = [];
    ab.append(mstr_text(cx, fn_name_ref));
    ab.append("__plain");
    let adapter = mstr_intern(cx, ab);
    if lw.fn_sigs.get(adapter) {
        return adapter;
    }
    var par_tys_head = -1;
    var ret_ty = cty_void(cx);
    {
        let tg = cx.expr_types.get(cx.exprs[arg_expr].id);
        if tg && cx.ctys[tg].kind == CT_FN {
            par_tys_head = cx.ctys[tg].kid0;
            ret_ty = cx.ctys[tg].a;
        }
    }
    var par_cnames: i64[>..] = [];
    var par_cites:  i64[>..] = [];
    var pc = par_tys_head;
    var ai = 0;
    while pc >= 0 {
        let ptc = mt(cx, lw, cx.kids[pc].v);
        par_cites.push(ptc);
        var anb: u8[>..] = [];
        format(anb, "a", ai);
        par_cnames.push(mstr_intern(cx, anb));
        pc = cx.kids[pc].next;
        ai += 1;
    }
    let ret_c = mt(cx, lw, ret_ty);
    var fn_sig_extra_env = false;
    {
        let sg = lw.fn_sigs.get(fn_name_ref);
        if sg && sg.parn == ai + 1 { fn_sig_extra_env = true; }
    }
    let needs_env_arg = is_lambda_literal || fn_sig_extra_env;
    var ah = -1;
    var at = -1;
    var an = 0;
    if needs_env_arg {
        let zero_e = mir_expr_mk(cx, mstr_intern(cx, "void*"), ME_ZEROINIT);
        mir_callarg_add(cx, ah, at, zero_e, false);
        an += 1;
    }
    var par0 = -1;
    var partail = -1;
    var ci = 0;
    while ci < par_cnames.len {
        mir_param_add(cx, par0, partail, par_cnames[ci], par_cites[ci]);
        let vex = mir_var(cx, par_cnames[ci], par_cites[ci]);
        mir_callarg_add(cx, ah, at, vex, false);
        an += 1;
        ci += 1;
    }
    let call_e = mir_callfn(cx, fn_name_ref, ret_c, ah, an);
    var head = -1;
    var tail = -1;
    let ret_stmt = mir_stmt_mk(cx, MK_RETURN);
    cx.mstmts[ret_stmt].a = call_e;
    mir_stmt_list_add(cx, head, tail, ret_stmt);
    var comment_b: u8[>..] = [];
    format(comment_b, "plain callback adapter for ", mstr_text(cx, fn_name_ref));
    mir_fn_push(cx, lw.current_module_ref, adapter, ret_c, par0, par_cnames.len, head, false, false, -1, mstr_intern(cx, comment_b));
    var shead = -1;
    var stail = -1;
    var si = 0;
    while si < par_cites.len {
        kid_add(cx, shead, stail, par_cites[si]);
        si += 1;
    }
    lw.fn_sigs.insert(adapter, SigEnt { par0: shead, parn: par_cites.len, ret: ret_c });
    return adapter;
}

fn spawn_plain_adapter(cx: Cx&, lw: LW&, fn_name_ref: i64) -> i64 {
    var ab: u8[>..] = [];
    ab.append(mstr_text(cx, fn_name_ref));
    ab.append("__spawn_plain");
    let adapter = mstr_intern(cx, ab);
    if lw.fn_sigs.get(adapter) {
        return adapter;
    }
    var ret_c = mstr_intern(cx, "int64_t");
    {
        let sg = lw.fn_sigs.get(fn_name_ref);
        if sg { ret_c = sg.ret; }
    }
    let call_e = mir_callfn(cx, fn_name_ref, ret_c, -1, 0);
    var head = -1;
    var tail = -1;
    let ret_stmt = mir_stmt_mk(cx, MK_RETURN);
    cx.mstmts[ret_stmt].a = call_e;
    mir_stmt_list_add(cx, head, tail, ret_stmt);
    var par0 = -1;
    var partail = -1;
    mir_param_add(cx, par0, partail, mstr_intern(cx, "a_env"), mstr_intern(cx, "void*"));
    var comment_b: u8[>..] = [];
    format(comment_b, "spawn adapter for ", mstr_text(cx, fn_name_ref));
    mir_fn_push(cx, lw.current_module_ref, adapter, ret_c, par0, 1, head, false, false, -1, mstr_intern(cx, comment_b));
    var shead = -1;
    var stail = -1;
    kid_add(cx, shead, stail, mstr_intern(cx, "void*"));
    lw.fn_sigs.insert(adapter, SigEnt { par0: shead, parn: 1, ret: ret_c });
    return adapter;
}

fn atomic_order(cx: Cx&, e: i64) -> u8[:] {
    let x = cx.exprs[e];
    var vname: const u8[:] = "";
    if x.kind == EK_MEMBER {
        vname = sym_text(cx, x.b);
    } else if x.kind == EK_IDENT {
        vname = sym_text(cx, x.a);
    }
    if vname == "Relaxed" { return "__ATOMIC_RELAXED"; }
    if vname == "Acquire" { return "__ATOMIC_ACQUIRE"; }
    if vname == "Release" { return "__ATOMIC_RELEASE"; }
    if vname == "AcqRel" { return "__ATOMIC_ACQREL"; }
    return "__ATOMIC_SEQ_CST";
}

fn checked_binop_expr(cx: Cx&, lw: LW&, op: i64, l: i64, r: i64, file: i64, start: i64, end: i64) -> i64 {
    let lt = mstr_text(cx, cx.mexprs[l].ty);
    let rt = mstr_text(cx, cx.mexprs[r].ty);
    let l_ptr = lt.len > 0 && lt[lt.len - 1] == '*';
    let r_ptr = rt.len > 0 && rt[rt.len - 1] == '*';
    if l_ptr || r_ptr {
        var out_ty = mstr_intern(cx, "int64_t");
        if l_ptr && !r_ptr { out_ty = cx.mexprs[l].ty; }
        else if r_ptr && !l_ptr { out_ty = cx.mexprs[r].ty; }
        let ne = mir_expr_mk(cx, out_ty, ME_RAW_BINOP);
        cx.mexprs[ne].a = mstr_intern(cx, binop_spelling(op));
        cx.mexprs[ne].b = l;
        cx.mexprs[ne].c = r;
        return ne;
    }
    if lt == "float" || lt == "double" {
        let ne = mir_expr_mk(cx, cx.mexprs[l].ty, ME_RAW_BINOP);
        cx.mexprs[ne].a = mstr_intern(cx, binop_spelling(op));
        cx.mexprs[ne].b = l;
        cx.mexprs[ne].c = r;
        return ne;
    }
    var hb: u8[>..] = [];
    hb.append("hapl_");
    hb.append(arith_name(op));
    hb.push('_');
    hb.append(int_suffix_for(lt));
    let ne2 = mir_expr_mk(cx, cx.mexprs[l].ty, ME_CHECKED_BINOP);
    cx.mexprs[ne2].a = mstr_intern(cx, binop_spelling(op));
    cx.mexprs[ne2].b = mstr_intern(cx, hb);
    cx.mexprs[ne2].c = l;
    cx.mexprs[ne2].d = r;
    return ne2;
}

fn mir_td_kind_of(cx: Cx&, ty_ref: i64) -> i64 {
    let idx = mir_td_of(cx, ty_ref);
    if idx < 0 { return -1; }
    return cx.mtds[idx].kind;
}

fn convert_to_slice(cx: Cx&, lw: LW&, v: i64, expected_c: i64) -> i64 {
    let exp_kind = mir_td_kind_of(cx, expected_c);
    let is_slice = exp_kind == MTD_SLICE;
    let v_ty = cx.mexprs[v].ty;
    let v_kind = mir_td_kind_of(cx, v_ty);
    let is_array = v_kind == MTD_ARRAY;
    let is_vec = mstr_text(cx, v_ty) == "hapl_VecStr" || v_kind == MTD_VEC;
    if is_slice && is_vec {
        var fh = -1;
        var ft = -1;
        let ptr_m = mir_member(cx, v, mstr_intern(cx, "ptr"), v_ty);
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "ptr"), ptr_m);
        let len_m = mir_member(cx, v, mstr_intern(cx, "len"), mstr_intern(cx, "size_t"));
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "len"), len_m);
        let ne = mir_expr_mk(cx, expected_c, ME_STRUCTINIT);
        cx.mexprs[ne].a = expected_c;
        cx.mexprs[ne].kid0 = fh;
        var fn2 = 0;
        var fc = fh;
        while fc >= 0 {
            fn2 += 1;
            fc = cx.mfinits[fc].next;
        }
        cx.mexprs[ne].kidn = fn2;
        return ne;
    }
    if !is_slice || !is_array {
        return v;
    }
    var len_n = 0;
    let vtd = mir_td_of(cx, v_ty);
    if vtd >= 0 { len_n = cx.mtds[vtd].b; }
    var fh = -1;
    var ft = -1;
    let ptr_m = mir_member(cx, v, mstr_intern(cx, "elems"), cx.mexprs[v].ty);
    mir_finit_add(cx, fh, ft, mstr_intern(cx, "ptr"), ptr_m);
    let len_m = mir_intlit(cx, mstr_intern(cx, "size_t"), int_to_text(len_n));
    mir_finit_add(cx, fh, ft, mstr_intern(cx, "len"), len_m);
    let ne = mir_expr_mk(cx, expected_c, ME_STRUCTINIT);
    cx.mexprs[ne].a = expected_c;
    cx.mexprs[ne].kid0 = fh;
    cx.mexprs[ne].kidn = 2;
    return ne;
}

fn convert_call_args(cx: Cx&, lw: LW&, ahead: i64, par_head: i64, parn: i64, file: i64, start: i64, end: i64) {
    var cur = ahead;
    var pcur = par_head;
    var steps = parn;
    while cur >= 0 && steps > 0 {
        steps -= 1;
        if pcur < 0 { break; }
        let pty = cx.kids[pcur].v;
        let a = cx.mcargs[cur];
        if !a.inout {
            cx.mcargs[cur].expr = convert_to_slice(cx, lw, a.expr, pty);
        } else if mir_td_kind_of(cx, pty) == MTD_SLICE &&
                  mir_td_kind_of(cx, cx.mexprs[a.expr].ty) == MTD_ARRAY {
            lw_unsupported(cx, "inout array-to-slice conversion is not supported by the v1 backend", file, start, end);
        }
        cur = a.next;
        pcur = cx.kids[pcur].next;
    }
}

fn lower_call_arg(cx: Cx&, lw: LW&, aidx: i64) -> i64, bool {
    let a = cx.callargs[aidx];
    if !a.inout && !lw.suppress_transfer {
        let ae = cx.exprs[a.expr];
        if ae.kind == EK_IDENT {
            lw_mark_transferred_cx(cx, lw, ae.a);
        }
    }
    if a.inout {
        return lower_place(cx, lw, a.expr), true;
    }
    return lower_value_expr(cx, lw, a.expr), false;
}

fn alloc_copy_if_recursive(cx: Cx&, lw: LW&, v: i64, payload_ty: i64, def_id: i64) -> i64 {
    if contains_nominal(cx, payload_ty, def_id) {
        var pb: u8[>..] = [];
        pb.append(mstr_text(cx, cx.mexprs[v].ty));
        pb.push('*');
        let ne = mir_expr_mk(cx, mstr_intern(cx, pb), ME_ALLOCCOPY);
        cx.mexprs[ne].a = v;
        return ne;
    }
    return v;
}

fn binop_expr(cx: Cx&, lw: LW&, op: i64, l: i64, r: i64, e: i64, left: i64, _right: i64) -> i64 {
    var lt = lw_expr_ty(cx, left);
    if lt < 0 { lt = cty_error(cx); }
    let lt_c = mt(cx, lw, lt);
    let ty_c = lw_expr_ty_c(cx, lw, e);
    let bool_ref = mstr_intern(cx, "bool");
    if op == BO_AND {
        return mir_rawbinop(cx, "&&", l, r, bool_ref);
    }
    if op == BO_OR {
        return mir_rawbinop(cx, "||", l, r, bool_ref);
    }
    if op == BO_EQ || op == BO_NOTEQ {
        var eq_helper = -1;
        let td_idx = mir_td_of(cx, lt_c);
        if td_idx >= 0 {
            let tk = cx.mtds[td_idx].kind;
            if tk == MTD_ENUM || tk == MTD_STRUCT || tk == MTD_TUPLE || tk == MTD_OPAQUE || tk == MTD_CLOSURE {
                var hb: u8[>..] = [];
                hb.append("hapl_eq_");
                hb.append(mir_sanitize(mstr_text(cx, lt_c)));
                eq_helper = mstr_intern(cx, hb);
            } else if tk == MTD_VEC {
                var hb: u8[>..] = [];
                hb.append("hapl_vec_eq_");
                hb.append(mir_sanitize(mstr_text(cx, cx.mtds[td_idx].a)));
                eq_helper = mstr_intern(cx, hb);
            } else if tk == MTD_SLICE {
                var hb: u8[>..] = [];
                hb.append("hapl_slice_eq_");
                hb.append(mir_sanitize(mstr_text(cx, cx.mtds[td_idx].a)));
                eq_helper = mstr_intern(cx, hb);
            } else if tk == MTD_ARRAY {
                var hb: u8[>..] = [];
                format(hb, "hapl_array_eq_", mir_sanitize(mstr_text(cx, cx.mtds[td_idx].a)), "_", cx.mtds[td_idx].b);
                eq_helper = mstr_intern(cx, hb);
            }
        }
        var base = -1;
        if mstr_text(cx, lt_c) == "hapl_String" {
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, l, false);
            mir_callarg_add(cx, ah, at, r, false);
            base = mir_callfn(cx, mstr_intern(cx, "hapl_str_equal"), bool_ref, ah, 2);
        } else if eq_helper >= 0 {
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, l, false);
            mir_callarg_add(cx, ah, at, r, false);
            base = mir_callfn(cx, eq_helper, bool_ref, ah, 2);
        } else {
            var ops: const u8[:] = "==";
            if op == BO_NOTEQ { ops = "!="; }
            base = mir_rawbinop(cx, ops, l, r, bool_ref);
        }
        if op == BO_NOTEQ && eq_helper < 0 && mstr_text(cx, lt_c) != "hapl_String" {
            return base;
        }
        if op == BO_NOTEQ {
            let ne = mir_expr_mk(cx, bool_ref, ME_UNARYOP);
            cx.mexprs[ne].a = mstr_intern(cx, "!");
            cx.mexprs[ne].b = base;
            return ne;
        }
        return base;
    }
    if op == BO_LT || op == BO_LTEQ || op == BO_GT || op == BO_GTEQ {
        if mstr_text(cx, lt_c) == "hapl_String" {
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, l, false);
            mir_callarg_add(cx, ah, at, r, false);
            let cmp = mir_callfn(cx, mstr_intern(cx, "hapl_str_cmp"), mstr_intern(cx, "int32_t"), ah, 2);
            let zero = mir_intlit(cx, mstr_intern(cx, "int32_t"), "0");
            return mir_rawbinop(cx, binop_spelling(op), cmp, zero, bool_ref);
        }
        if cx.ctys[lt].kind == CT_NOMINAL {
            let def_id = cx.ctys[lt].a;
            let found_op, ocall = op_call_expr(cx, lw, def_id, binop_spelling(op), l, r, lt);
            if found_op { return ocall; }
            let lraw = raw_of(cx, lw, l, lt);
            let rraw = raw_of(cx, lw, r, lt);
            return mir_rawbinop(cx, binop_spelling(op), lraw, rraw, bool_ref);
        }
        return mir_rawbinop(cx, binop_spelling(op), l, r, bool_ref);
    }
    if op == BO_PIPE {
        let xe = cx.exprs[e];
        lw_unsupported(cx, "pipe operator reached MLIR (HLIR desugaring missed a pipe)", xe.file, xe.start, xe.end);
        return mir_zero(cx, ty_c);
    }
    // arithmetic
    if mstr_text(cx, lt_c) == "hapl_String" && op == BO_ADD {
        var khead = -1;
        var ktail = -1;
        kid_add(cx, khead, ktail, l);
        kid_add(cx, khead, ktail, r);
        let ne = mir_expr_mk(cx, mstr_intern(cx, "hapl_String"), ME_STRINGCONCAT);
        cx.mexprs[ne].kid0 = khead;
        cx.mexprs[ne].kidn = 2;
        return ne;
    }
    if cx.ctys[lt].kind == CT_NOMINAL {
        let def_id = cx.ctys[lt].a;
        let found_op2, ocall2 = op_call_expr(cx, lw, def_id, binop_spelling(op), l, r, lt);
        if found_op2 { return ocall2; }
        let lraw = raw_of(cx, lw, l, lt);
        let rraw = raw_of(cx, lw, r, lt);
        let xe2 = cx.exprs[e];
        let checked = checked_binop_expr(cx, lw, op, lraw, rraw, xe2.file, xe2.start, xe2.end);
        let ty_c2 = mt(cx, lw, lt);
        let ne = mir_expr_mk(cx, ty_c2, ME_OPAQUEINIT);
        cx.mexprs[ne].a = ty_c2;
        cx.mexprs[ne].b = checked;
        return ne;
    }
    let xe3 = cx.exprs[e];
    return checked_binop_expr(cx, lw, op, l, r, xe3.file, xe3.start, xe3.end);
}

// ---- value expressions ----

recursive fn lower_value_expr(cx: Cx&, lw: LW&, e: i64) -> i64 {
    let ty_c = lw_expr_ty_c(cx, lw, e);
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_INTLIT {
        let ne = mir_expr_mk(cx, ty_c, ME_INTLIT);
        cx.mexprs[ne].a = mstr_intern(cx, arena_slice(x.a, x.b));
        return ne;
    }
    if k == EK_FLOATLIT {
        let ne = mir_expr_mk(cx, ty_c, ME_FLOATLIT);
        cx.mexprs[ne].a = mstr_intern(cx, arena_slice(x.a, x.b));
        return ne;
    }
    if k == EK_STRLIT {
        let ne = mir_expr_mk(cx, mstr_intern(cx, "hapl_String"), ME_STRLIT);
        cx.mexprs[ne].a = mstr_intern(cx, arena_slice(x.a, x.b));
        return ne;
    }
    if k == EK_CHARLIT {
        let ne = mir_expr_mk(cx, mstr_intern(cx, "uint32_t"), ME_CHARLIT);
        cx.mexprs[ne].a = char_raw_value(cx, arena_slice(x.a, x.b));
        return ne;
    }
    if k == EK_BOOLLIT {
        let ne = mir_expr_mk(cx, mstr_intern(cx, "bool"), ME_BOOLLIT);
        cx.mexprs[ne].a = x.a;
        return ne;
    }
    if k == EK_IDENT {
        return lower_ident_value(cx, lw, e, x.a);
    }
    if k == EK_INTERP {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if !part.is_expr {
                let ne = mir_expr_mk(cx, mstr_intern(cx, "hapl_String"), ME_STRLIT);
                cx.mexprs[ne].a = mstr_intern(cx, arena_slice(part.off, part.len));
                kid_add(cx, khead, ktail, ne);
                kn += 1;
            } else {
                let v = lower_value_expr(cx, lw, part.expr);
                var ht = lw_expr_ty(cx, part.expr);
                if ht < 0 { ht = cty_error(cx); }
                let sv = stringify_expr(cx, lw, v, ht);
                kid_add(cx, khead, ktail, sv);
                kn += 1;
            }
            cur = part.next;
        }
        let ne = mir_expr_mk(cx, mstr_intern(cx, "hapl_String"), ME_STRINGCONCAT);
        cx.mexprs[ne].kid0 = khead;
        cx.mexprs[ne].kidn = kn;
        return ne;
    }
    if k == EK_TUPLE {
        if x.kidn == 0 {
            let ne = mir_expr_mk(cx, mstr_intern(cx, "uint8_t"), ME_INTLIT);
            cx.mexprs[ne].a = mstr_intern(cx, "0");
            return ne;
        }
        var fh = -1;
        var ft = -1;
        var fn2 = 0;
        var cur = x.kid0;
        var i = 0;
        while cur >= 0 {
            let el = cx.kids[cur].v;
            let ee = cx.exprs[el];
            if ee.kind == EK_IDENT {
                lw_mark_transferred_cx(cx, lw, ee.a);
            }
            let v = lower_value_expr(cx, lw, el);
            var fb: u8[>..] = [];
            format(fb, "f", i);
            mir_finit_add(cx, fh, ft, mstr_intern(cx, fb), v);
            fn2 += 1;
            cur = cx.kids[cur].next;
            i += 1;
        }
        let ne = mir_expr_mk(cx, ty_c, ME_STRUCTINIT);
        cx.mexprs[ne].a = ty_c;
        cx.mexprs[ne].kid0 = fh;
        cx.mexprs[ne].kidn = fn2;
        return ne;
    }
    if k == EK_VECLIT || k == EK_ARRAY {
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cur = x.kid0;
        while cur >= 0 {
            let el = cx.kids[cur].v;
            let ee = cx.exprs[el];
            if ee.kind == EK_IDENT {
                lw_mark_transferred_cx(cx, lw, ee.a);
            }
            let v = lower_value_expr(cx, lw, el);
            kid_add(cx, khead, ktail, v);
            kn += 1;
            cur = cx.kids[cur].next;
        }
        if k == EK_VECLIT {
            let ne = mir_expr_mk(cx, ty_c, ME_VECLIT);
            cx.mexprs[ne].kid0 = khead;
            cx.mexprs[ne].kidn = kn;
            return ne;
        }
        let ne = mir_expr_mk(cx, ty_c, ME_ARRAYINIT);
        cx.mexprs[ne].a = ty_c;
        cx.mexprs[ne].kid0 = khead;
        cx.mexprs[ne].kidn = kn;
        return ne;
    }
    if k == EK_WITH {
        var bt = lw_expr_ty(cx, x.a);
        if bt < 0 { bt = cty_error(cx); }
        let ty_c2 = mt(cx, lw, bt);
        let be = cx.exprs[x.a];
        if be.kind == EK_IDENT {
            lw_mark_transferred_cx(cx, lw, be.a);
        }
        let base_m = lower_value_expr(cx, lw, x.a);
        let saved = subst_frame_nominal(cx, cx.ctys[bt].a, cx.ctys[bt].kid0);
        var fh = -1;
        var ft = -1;
        var fn2 = 0;
        let def_id = cx.ctys[bt].a;
        var fstart = -1;
        var fcount = 0;
        if def_id >= 0 && def_id < cx.nomdefs.len && cx.nomdefs[def_id].kind == NK_STRUCT {
            fstart = cx.nomdefs[def_id].a;
            fcount = cx.nomdefs[def_id].b;
        }
        var fj = fstart;
        while fcount > 0 && fj < fstart + fcount {
            let fname = cx.nomfields[fj].name;
            let fty_sub = substitute_params(cx, cx.nomfields[fj].ty);
            var found_f = -1;
            var fc2 = x.kid0;
            while fc2 >= 0 {
                if cx.finits[fc2].name == fname {
                    found_f = fc2;
                    break;
                }
                fc2 = cx.finits[fc2].next;
            }
            var v = -1;
            if found_f >= 0 {
                let fe = cx.exprs[cx.finits[found_f].value];
                if fe.kind == EK_IDENT {
                    lw_mark_transferred_cx(cx, lw, fe.a);
                }
                v = lower_value_expr(cx, lw, cx.finits[found_f].value);
            } else {
                let fc_ref = mt(cx, lw, fty_sub);
                v = mir_member(cx, base_m, mstr_intern(cx, mir_field_name(sym_text(cx, fname))), fc_ref);
            }
            mir_finit_add(cx, fh, ft, mstr_intern(cx, mir_field_name(sym_text(cx, fname))), v);
            fn2 += 1;
            fj += 1;
        }
        subst_pop_to(cx, saved);
        let ne = mir_expr_mk(cx, ty_c2, ME_STRUCTINIT);
        cx.mexprs[ne].a = ty_c2;
        cx.mexprs[ne].kid0 = fh;
        cx.mexprs[ne].kidn = fn2;
        return ne;
    }
    if k == EK_CONSTRUCT {
        var bt = lw_expr_ty(cx, e);
        if bt < 0 { bt = cty_error(cx); }
        let ty_c2 = mt(cx, lw, bt);
        let def_id = cx.ctys[bt].a;
        let saved = subst_frame_nominal(cx, def_id, cx.ctys[bt].kid0);
        var fh = -1;
        var ft = -1;
        var fn2 = 0;
        var fstart = -1;
        var fcount = 0;
        if def_id >= 0 && def_id < cx.nomdefs.len && cx.nomdefs[def_id].kind == NK_STRUCT {
            fstart = cx.nomdefs[def_id].a;
            fcount = cx.nomdefs[def_id].b;
        }
        var fj = fstart;
        while fcount > 0 && fj < fstart + fcount {
            let fname = cx.nomfields[fj].name;
            var found_f = -1;
            var fc2 = x.kid0;
            while fc2 >= 0 {
                if cx.finits[fc2].name == fname {
                    found_f = fc2;
                    break;
                }
                fc2 = cx.finits[fc2].next;
            }
            var v = -1;
            if found_f >= 0 {
                let fe = cx.exprs[cx.finits[found_f].value];
                if fe.kind == EK_IDENT {
                    lw_mark_transferred_cx(cx, lw, fe.a);
                }
                v = lower_value_expr(cx, lw, cx.finits[found_f].value);
            } else {
                v = mir_zero(cx, mstr_intern(cx, "int64_t"));
            }
            mir_finit_add(cx, fh, ft, mstr_intern(cx, mir_field_name(sym_text(cx, fname))), v);
            fn2 += 1;
            fj += 1;
        }
        subst_pop_to(cx, saved);
        let ne = mir_expr_mk(cx, ty_c2, ME_STRUCTINIT);
        cx.mexprs[ne].a = ty_c2;
        cx.mexprs[ne].kid0 = fh;
        cx.mexprs[ne].kidn = fn2;
        return ne;
    }
    if k == EK_CALL {
        return lower_call(cx, lw, e, x.a, x.kid0, x.kidn);
    }
    if k == EK_INDEX {
        var bt = lw_expr_ty(cx, x.a);
        if bt < 0 { bt = cty_error(cx); }
        if cx.ctys[bt].kind == CT_STR {
            let b = lower_value_expr(cx, lw, x.a);
            let i_raw = lower_value_expr(cx, lw, x.b);
            let i_cast = mir_expr_mk(cx, mstr_intern(cx, "uint64_t"), ME_CAST);
            cx.mexprs[i_cast].a = i_raw;
            cx.mexprs[i_cast].b = mstr_intern(cx, "uint64_t");
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, b, false);
            mir_callarg_add(cx, ah, at, i_cast, false);
            return mir_callfn(cx, mstr_intern(cx, "hapl_str_char_at"), mstr_intern(cx, "uint32_t"), ah, 2);
        }
        let b = lower_value_expr(cx, lw, x.a);
        let i2 = lower_value_expr(cx, lw, x.b);
        let ne = mir_expr_mk(cx, ty_c, ME_INDEXCHECKED);
        cx.mexprs[ne].a = b;
        cx.mexprs[ne].b = i2;
        return ne;
    }
    if k == EK_SLICERANGE {
        var bt = lw_expr_ty(cx, x.a);
        if bt < 0 { bt = cty_error(cx); }
        let b = lower_value_expr(cx, lw, x.a);
        let lo_m = lower_value_expr(cx, lw, x.b);
        let hi_m = lower_value_expr(cx, lw, x.c);
        let lo64 = mir_expr_mk(cx, mstr_intern(cx, "uint64_t"), ME_CAST);
        cx.mexprs[lo64].a = lo_m;
        cx.mexprs[lo64].b = mstr_intern(cx, "uint64_t");
        let hi64 = mir_expr_mk(cx, mstr_intern(cx, "uint64_t"), ME_CAST);
        cx.mexprs[hi64].a = hi_m;
        cx.mexprs[hi64].b = mstr_intern(cx, "uint64_t");
        if cx.ctys[bt].kind == CT_STR {
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, b, false);
            mir_callarg_add(cx, ah, at, lo64, false);
            mir_callarg_add(cx, ah, at, hi64, false);
            return mir_callfn(cx, mstr_intern(cx, "hapl_str_slice"), mstr_intern(cx, "hapl_String"), ah, 3);
        }
        var elem_ty = cty_error(cx);
        let bk = cx.ctys[bt].kind;
        if bk == CT_SLICE || bk == CT_ARRAY {
            elem_ty = cx.ctys[bt].a;
        } else if bk == CT_NOMINAL && cx.ctys[bt].kidn > 0 {
            elem_ty = cx.kids[cx.ctys[bt].kid0].v;
        }
        let elem_c = mt(cx, lw, elem_ty);
        var pnb: u8[>..] = [];
        pnb.append(mstr_text(cx, elem_c));
        pnb.push('*');
        let elem_ptr_ref = mstr_intern(cx, pnb);
        let lo_for_len = lo64;
        var ptr_e = -1;
        if bk == CT_ARRAY {
            let base_m = mir_member(cx, b, mstr_intern(cx, "elems"), elem_ptr_ref);
            let raw_add = mir_rawbinop(cx, "+", base_m, lo64, elem_ptr_ref);
            let cast_e = mir_expr_mk(cx, elem_ptr_ref, ME_CAST);
            cx.mexprs[cast_e].a = raw_add;
            cx.mexprs[cast_e].b = elem_ptr_ref;
            ptr_e = cast_e;
        } else {
            let base_m = mir_member(cx, b, mstr_intern(cx, "ptr"), elem_ptr_ref);
            let raw_add = mir_rawbinop(cx, "+", base_m, lo64, elem_ptr_ref);
            let cast_e = mir_expr_mk(cx, elem_ptr_ref, ME_CAST);
            cx.mexprs[cast_e].a = raw_add;
            cx.mexprs[cast_e].b = elem_ptr_ref;
            ptr_e = cast_e;
        }
        let len_e = mir_expr_mk(cx, mstr_intern(cx, "uint64_t"), ME_CHECKED_BINOP);
        cx.mexprs[len_e].a = mstr_intern(cx, "-");
        cx.mexprs[len_e].b = mstr_intern(cx, "hapl_sub_u64");
        cx.mexprs[len_e].c = hi64;
        cx.mexprs[len_e].d = lo_for_len;
        var fh = -1;
        var ft = -1;
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "ptr"), ptr_e);
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "len"), len_e);
        let ne = mir_expr_mk(cx, ty_c, ME_STRUCTINIT);
        cx.mexprs[ne].a = ty_c;
        cx.mexprs[ne].kid0 = fh;
        cx.mexprs[ne].kidn = 2;
        return ne;
    }
    if k == EK_MEMBER {
        return lower_member_value(cx, lw, e, x.a, x.b);
    }
    if k == EK_UNOP {
        let v = lower_value_expr(cx, lw, x.b);
        if x.a == UO_NOT {
            let ne = mir_expr_mk(cx, mstr_intern(cx, "bool"), ME_UNARYOP);
            cx.mexprs[ne].a = mstr_intern(cx, "!");
            cx.mexprs[ne].b = v;
            return ne;
        }
        var vt = lw_expr_ty(cx, x.b);
        if vt < 0 { vt = cty_error(cx); }
        let vc = mt(cx, lw, vt);
        let vct = mstr_text(cx, vc);
        if vct == "float" || vct == "double" {
            let ne = mir_expr_mk(cx, vc, ME_UNARYOP);
            cx.mexprs[ne].a = mstr_intern(cx, "-");
            cx.mexprs[ne].b = v;
            return ne;
        }
        var hb: u8[>..] = [];
        hb.append("hapl_sub_");
        hb.append(int_suffix_for(vct));
        let zero_e = mir_intlit(cx, vc, "0");
        var ah = -1;
        var at = -1;
        mir_callarg_add(cx, ah, at, zero_e, false);
        mir_callarg_add(cx, ah, at, v, false);
        return mir_callfn(cx, mstr_intern(cx, hb), vc, ah, 2);
    }
    if k == EK_BINOP {
        let l = lower_value_expr(cx, lw, x.b);
        let r = lower_value_expr(cx, lw, x.c);
        return binop_expr(cx, lw, x.a, l, r, e, x.b, x.c);
    }
    if k == EK_COMPTIME {
        return lower_value_expr(cx, lw, x.a);
    }
    if k == EK_LAMBDA {
        return lambda_closure_expr(cx, lw, e);
    }
    if k == EK_IF {
        var then_final = -1;
        var then_simple = false;
        if cx.blocks[x.b].stmtn == 0 && cx.blocks[x.b].final_expr >= 0 {
            then_final = cx.blocks[x.b].final_expr;
            then_simple = true;
        }
        var else_simple_expr = -1;
        var else_simple = false;
        if x.c >= 0 {
            let ee = cx.exprs[x.c];
            if ee.kind == EK_BLOCK {
                let eb = ee.a;
                if cx.blocks[eb].stmtn == 0 && cx.blocks[eb].final_expr >= 0 {
                    else_simple_expr = cx.blocks[eb].final_expr;
                    else_simple = true;
                }
            } else if ee.kind == EK_IF {
                else_simple_expr = x.c;
                else_simple = true;
            }
        }
        if then_simple && else_simple {
            let cond_m = lower_value_expr(cx, lw, x.a);
            let then_m = lower_value_expr(cx, lw, then_final);
            let else_m = lower_value_expr(cx, lw, else_simple_expr);
            let ty2 = cx.mexprs[then_m].ty;
            let ne = mir_expr_mk(cx, ty2, ME_TERNARY);
            cx.mexprs[ne].a = cond_m;
            cx.mexprs[ne].b = then_m;
            cx.mexprs[ne].c = else_m;
            return ne;
        }
        lw_unsupported(cx, "complex if/match expressions are only supported in statement/tail position in the v1 backend (bind them to a variable first)", x.file, x.start, x.end);
        return mir_zero(cx, ty_c);
    }
    if k == EK_TRY || k == EK_MATCH || k == EK_BLOCK || k == EK_REGION ||
       k == EK_UNSAFE || k == EK_WHILE || k == EK_FOR {
        lw_unsupported(cx, "this expression form is only supported in statement/tail position in the v1 backend", x.file, x.start, x.end);
        return mir_zero(cx, ty_c);
    }
    // EK_ASSIGN as value
    lw_unsupported(cx, "assignment as a value is not supported by the v1 backend", x.file, x.start, x.end);
    return mir_zero(cx, ty_c);
}

fn struct_fields_range(cx: Cx&, ty: i64) -> i64, i64 {
    if ty < 0 || cx.ctys[ty].kind != CT_NOMINAL { return -1, 0; }
    let def_id = cx.ctys[ty].a;
    if def_id < 0 || def_id >= cx.nomdefs.len { return -1, 0; }
    let def = cx.nomdefs[def_id];
    if def.kind != NK_STRUCT { return -1, 0; }
    return def.a, def.b;
}

// ---- calls ----

fn closure_env_zero(cx: Cx&, e: i64) -> bool {
    let x = cx.mexprs[e];
    if x.kind != ME_STRUCTINIT { return true; }
    var cur = x.kid0;
    while cur >= 0 {
        let f = cx.mfinits[cur];
        if mstr_text(cx, f.name) == "env" {
            let v = cx.mexprs[f.expr];
            if v.kind == ME_ZEROINIT { return true; }
            if v.kind == ME_STRUCTINIT && v.kidn == 0 { return true; }
            return false;
        }
        cur = f.next;
    }
    return true;
}

fn closure_fn_name(cx: Cx&, e: i64) -> i64 {
    let x = cx.mexprs[e];
    if x.kind == ME_CLOSUREINIT {
        return x.a;
    }
    if x.kind == ME_STRUCTINIT {
        var cur = x.kid0;
        while cur >= 0 {
            let f = cx.mfinits[cur];
            if mstr_text(cx, f.name) == "fn" {
                let v = cx.mexprs[f.expr];
                if v.kind == ME_VAR { return v.a; }
                return -1;
            }
            cur = f.next;
        }
    }
    return -1;
}

fn find_variant_in_ml(cx: Cx&, def_id: i64, variant: i64) -> i64 {
    if def_id < 0 || def_id >= cx.nomdefs.len { return -1; }
    let def = cx.nomdefs[def_id];
    if def.kind != NK_ENUM && def.kind != NK_BUILTIN_ENUM { return -1; }
    var j = def.a;
    while j < def.a + def.b {
        if cx.nomvariants[j].name == variant { return j; }
        j += 1;
    }
    return -1;
}

fn variant_payloads_raw(cx: Cx&, def_id: i64, variant: i64) -> i64, i64 {
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    let vi = find_variant_in_ml(cx, def_id, variant);
    if vi < 0 { return khead, kn; }
    let v = cx.nomvariants[vi];
    if v.payload == 1 {
        var cur = v.a;
        while cur >= 0 {
            kid_add(cx, khead, ktail, cx.kids[cur].v);
            kn += 1;
            cur = cx.kids[cur].next;
        }
    } else if v.payload == 2 {
        var fj = v.a;
        while fj < v.a + v.b {
            kid_add(cx, khead, ktail, cx.nomfields[fj].ty);
            kn += 1;
            fj += 1;
        }
    }
    return khead, kn;
}

fn lower_variant_call(cx: Cx&, lw: LW&, e: i64, def_id: i64, variant: i64, ahead: i64, argn: i64) -> i64 {
    var cur = ahead;
    while cur >= 0 {
        let ae = cx.exprs[cx.callargs[cur].expr];
        if ae.kind == EK_IDENT {
            lw_mark_transferred_cx(cx, lw, ae.a);
        }
        cur = cx.callargs[cur].next;
    }
    var ty_t = lw_expr_ty(cx, e);
    if ty_t < 0 { ty_t = cty_error(cx); }
    let ty_c = mt(cx, lw, ty_t);
    let vname = sym_text(cx, variant);
    let tag = variant_tag_of(cx, ty_t, vname);
    let pay_head, pay_n = variant_payloads_raw(cx, def_id, variant);
    var payload_expr = -1;
    if pay_n == 1 {
        if argn > 0 {
            let a0 = arg_expr_at(cx, ahead, 0);
            let v = lower_value_expr(cx, lw, a0);
            payload_expr = alloc_copy_if_recursive(cx, lw, v, cx.kids[pay_head].v, def_id);
        }
    } else if pay_n > 1 {
        var fh = -1;
        var ft = -1;
        var fn2 = 0;
        var ac = ahead;
        var tc = pay_head;
        var i = 0;
        while ac >= 0 {
            let v = lower_value_expr(cx, lw, cx.callargs[ac].expr);
            var vv = v;
            if tc >= 0 {
                vv = alloc_copy_if_recursive(cx, lw, v, cx.kids[tc].v, def_id);
                tc = cx.kids[tc].next;
            }
            var fb: u8[>..] = [];
            format(fb, "f", i);
            mir_finit_add(cx, fh, ft, mstr_intern(cx, fb), vv);
            fn2 += 1;
            ac = cx.callargs[ac].next;
            i += 1;
        }
        var pnb: u8[>..] = [];
        pnb.append(mstr_text(cx, ty_c));
        pnb.append("__");
        pnb.append(mir_sanitize(vname));
        let pcname = mstr_intern(cx, pnb);
        let ne = mir_expr_mk(cx, pcname, ME_STRUCTINIT);
        cx.mexprs[ne].a = pcname;
        cx.mexprs[ne].kid0 = fh;
        cx.mexprs[ne].kidn = fn2;
        payload_expr = ne;
    }
    let vi = find_variant_in_ml(cx, def_id, variant);
    if vi >= 0 && cx.nomvariants[vi].payload == 2 {
        var fh = -1;
        var ft = -1;
        var fn2 = 0;
        let v = cx.nomvariants[vi];
        var ac = ahead;
        var fj = v.a;
        while ac >= 0 && fj < v.a + v.b {
            let f = cx.nomfields[fj];
            let vv0 = lower_value_expr(cx, lw, cx.callargs[ac].expr);
            let vv = alloc_copy_if_recursive(cx, lw, vv0, f.ty, def_id);
            mir_finit_add(cx, fh, ft, mstr_intern(cx, mir_field_name(sym_text(cx, f.name))), vv);
            fn2 += 1;
            ac = cx.callargs[ac].next;
            fj += 1;
        }
        var pnb: u8[>..] = [];
        pnb.append(mstr_text(cx, ty_c));
        pnb.append("__");
        pnb.append(mir_sanitize(vname));
        let pcname = mstr_intern(cx, pnb);
        let pne = mir_expr_mk(cx, pcname, ME_STRUCTINIT);
        cx.mexprs[pne].a = pcname;
        cx.mexprs[pne].kid0 = fh;
        cx.mexprs[pne].kidn = fn2;
        let ne = mir_expr_mk(cx, ty_c, ME_ENUMINIT);
        cx.mexprs[ne].a = ty_c;
        cx.mexprs[ne].b = tag;
        cx.mexprs[ne].c = pne;
        return ne;
    }
    let ne = mir_expr_mk(cx, ty_c, ME_ENUMINIT);
    cx.mexprs[ne].a = ty_c;
    cx.mexprs[ne].b = tag;
    cx.mexprs[ne].c = payload_expr;
    return ne;
}

fn lower_method_call(cx: Cx&, lw: LW&, e: i64, base: i64, name: i64, ahead: i64, argn: i64) -> bool, i64 {
    var ac = ahead;
    while ac >= 0 {
        let ae = cx.exprs[cx.callargs[ac].expr];
        if ae.kind == EK_IDENT {
            lw_mark_transferred_cx(cx, lw, ae.a);
        }
        ac = cx.callargs[ac].next;
    }
    let mname = sym_text(cx, name);
    var bt = lw_expr_ty(cx, base);
    if bt < 0 { bt = cty_error(cx); }
    let ty_c = lw_expr_ty_c(cx, lw, e);
    var bt_sub = bt;
    if cx.ctys[bt].kind == CT_PARAM {
        let got = subst_lookup(cx, cx.ctys[bt].a);
        if got >= 0 { bt_sub = got; }
    }
    if cx.ctys[bt_sub].kind == CT_NOMINAL {
        let vid = cx.ctys[bt_sub].a;
        if def_name_is(cx, vid, "Vec") && cx.ctys[bt_sub].kidn > 0 {
            let elem_ty = cx.kids[cx.ctys[bt_sub].kid0].v;
            let elem_c = mt(cx, lw, elem_ty);
            if mname == "push" {
                let place = lower_place(cx, lw, base);
                var arg_e = mir_zero(cx, elem_c);
                if argn > 0 {
                    arg_e = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
                }
                var ah = -1;
                var at = -1;
                mir_callarg_add(cx, ah, at, place, true);
                mir_callarg_add(cx, ah, at, arg_e, false);
                var nb: u8[>..] = [];
                nb.append("hapl_vec_push_");
                nb.append(mir_sanitize(mstr_text(cx, elem_c)));
                return true, mir_callfn(cx, mstr_intern(cx, nb), mstr_intern(cx, "void"), ah, 2);
            }
            if mname == "pop" {
                let place = lower_place(cx, lw, base);
                var nb: u8[>..] = [];
                nb.append("hapl_vec_pop_");
                nb.append(mir_sanitize(mstr_text(cx, elem_c)));
                var ah = -1;
                var at = -1;
                mir_callarg_add(cx, ah, at, place, true);
                return true, mir_callfn(cx, mstr_intern(cx, nb), ty_c, ah, 1);
            }
        }
    }
    if mname == "compare" {
        var prim_ctype = -1;
        let bk = cx.ctys[bt_sub].kind;
        if bk == CT_INT { prim_ctype = mstr_intern(cx, int_c_name(cx.ctys[bt_sub].a)); }
        else if bk == CT_FLOAT {
            if cx.ctys[bt_sub].a == 0 { prim_ctype = mstr_intern(cx, "float"); }
            else { prim_ctype = mstr_intern(cx, "double"); }
        }
        else if bk == CT_BOOL { prim_ctype = mstr_intern(cx, "bool"); }
        else if bk == CT_CHAR { prim_ctype = mstr_intern(cx, "uint32_t"); }
        else if bk == CT_STR { prim_ctype = mstr_intern(cx, "hapl_String"); }
        if prim_ctype >= 0 {
            var cname_ref = -1;
            {
                var nb: u8[>..] = [];
                nb.append("hapl__builtin_compare_");
                nb.append(mir_sanitize(mstr_text(cx, prim_ctype)));
                cname_ref = mstr_intern(cx, nb);
            }
            var ord_id = 0;
            var di = 0;
            while di < cx.nomdefs.len {
                if sym_text(cx, cx.nomdefs[di].name) == "Ordering" {
                    ord_id = di;
                    break;
                }
                di += 1;
            }
            let ord_ty = cty_mk(cx, CT_NOMINAL, ord_id, 0);
            let ret_c = mt(cx, lw, ord_ty);
            if !lw.pending.get(cname_ref) {
                lw.pending.insert(cname_ref, true);
                queue_push(cx, WItem {
                    kind:        WI_BUILTINCOMPARE, name_sym: -1, cname: cname_ref,
                    subst0:      0, substn: 0, bound0: 0, boundn: 0,
                    def_id:      -1, op_ref: -1, expr_idx: -1, cap0: 0, capn: 0,
                    fn_name_ref: -1, ctype_ref: prim_ctype, ret_ref: ret_c,
                });
            }
            let recv = lower_value_expr(cx, lw, base);
            var arg0 = mir_zero(cx, prim_ctype);
            if argn > 0 {
                arg0 = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
            }
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, recv, false);
            mir_callarg_add(cx, ah, at, arg0, false);
            return true, mir_callfn(cx, cname_ref, ret_c, ah, 2);
        }
    }
    if cx.ctys[bt_sub].kind == CT_NOMINAL {
        let def_id = cx.ctys[bt_sub].a;
        var msig = -1;
        var mi = 0;
        while mi < cx.mimpls.len {
            if cx.mimpls[mi].def_id == def_id && cx.mimpls[mi].name == name {
                msig = cx.mimpls[mi].sig;
                break;
            }
            mi += 1;
        }
        if msig >= 0 {
            let def = cx.nomdefs[def_id];
            var cname_ref = -1;
            if def.parn == 0 {
                var base_nb: u8[>..] = [];
                base_nb.append("hapl__");
                base_nb.append(mir_sanitize(sym_text(cx, def.name)));
                base_nb.append("__");
                base_nb.append(mir_sanitize(mname));
                cname_ref = mstr_intern(cx, base_nb);
            } else {
                var mthead = -1;
                var mttail = -1;
                var acur = cx.ctys[bt_sub].kid0;
                while acur >= 0 {
                    let at = mt(cx, lw, cx.kids[acur].v);
                    kid_add(cx, mthead, mttail, at);
                    acur = cx.kids[acur].next;
                }
                var nb: u8[>..] = [];
                nb.append("hapl__");
                nb.append(mir_sanitize(sym_text(cx, def.name)));
                nb.append("__");
                nb.append(mir_sanitize(mname));
                var mc = mthead;
                var first = true;
                while mc >= 0 {
                    if !first { nb.push('_'); }
                    first = false;
                    nb.append(mir_sanitize(mstr_text(cx, cx.kids[mc].v)));
                    mc = cx.kids[mc].next;
                }
                cname_ref = mstr_intern(cx, nb);
                if !lw.pending.get(cname_ref) {
                    lw.pending.insert(cname_ref, true);
                    let seg0, segn = def_subst_segment(cx, def_id, cx.ctys[bt_sub].kid0);
                    queue_push(cx, WItem {
                        kind:        WI_METHODIMPL, name_sym: name, cname: cname_ref,
                        subst0:      seg0, substn: segn, bound0: 0, boundn: 0,
                        def_id:      def_id, op_ref: -1, expr_idx: -1, cap0: 0, capn: 0,
                        fn_name_ref: -1, ctype_ref: -1, ret_ref: -1,
                    });
                }
            }
            var recv_is_inout = false;
            if cx.ctys[msig].kind == CT_FN && cx.ctys[msig].kidn > 0 {
                let first_p = cx.kids[cx.ctys[msig].kid0].v;
                if cx.ctys[first_p].kind == CT_INOUT { recv_is_inout = true; }
            }
            var ah = -1;
            var at = -1;
            var an = 0;
            if recv_is_inout {
                let pl = lower_place(cx, lw, base);
                mir_callarg_add(cx, ah, at, pl, true);
            } else {
                let vv = lower_value_expr(cx, lw, base);
                mir_callarg_add(cx, ah, at, vv, false);
            }
            an += 1;
            var ac2 = ahead;
            while ac2 >= 0 {
                let me, mi2 = lower_call_arg(cx, lw, ac2);
                mir_callarg_add(cx, ah, at, me, mi2);
                an += 1;
                ac2 = cx.callargs[ac2].next;
            }
            return true, mir_callfn(cx, cname_ref, ty_c, ah, an);
        }
    }
    if mname == "to_string" {
        let b = lower_value_expr(cx, lw, base);
        return true, stringify_expr(cx, lw, b, bt);
    }
    if (mname == "to_upper" || mname == "to_lower") && cx.ctys[bt].kind == CT_STR {
        let b = lower_value_expr(cx, lw, base);
        var helper: const u8[:] = "hapl_str_to_upper";
        if mname == "to_lower" { helper = "hapl_str_to_lower"; }
        var ah = -1;
        var at = -1;
        mir_callarg_add(cx, ah, at, b, false);
        return true, mir_callfn(cx, mstr_intern(cx, helper), mstr_intern(cx, "hapl_String"), ah, 1);
    }
    if mname == "to_cstring" && cx.ctys[bt].kind == CT_STR {
        var is_place = false;
        let bk2 = cx.exprs[base].kind;
        if bk2 == EK_IDENT || bk2 == EK_MEMBER || bk2 == EK_INDEX { is_place = true; }
        var b = -1;
        if is_place {
            b = lower_place(cx, lw, base);
        } else {
            b = lower_value_expr(cx, lw, base);
        }
        let ne = mir_expr_mk(cx, mstr_intern(cx, "const char*"), ME_TOCSTRING);
        cx.mexprs[ne].a = b;
        return true, ne;
    }
    if mname == "to_bytes" && cx.ctys[bt].kind == CT_STR {
        let b = lower_value_expr(cx, lw, base);
        let slice_ty = cty_mk(cx, CT_SLICE, cty_int(cx, IK_U8), 0);
        let slice_c = mt(cx, lw, slice_ty);
        var fh = -1;
        var ft = -1;
        let ptr_m0 = mir_member(cx, b, mstr_intern(cx, "ptr"), mstr_intern(cx, "char*"));
        let ptr_m = mir_expr_mk(cx, mstr_intern(cx, "uint8_t*"), ME_CAST);
        cx.mexprs[ptr_m].a = ptr_m0;
        cx.mexprs[ptr_m].b = mstr_intern(cx, "uint8_t*");
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "ptr"), ptr_m);
        let len_m = mir_member(cx, b, mstr_intern(cx, "len"), mstr_intern(cx, "size_t"));
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "len"), len_m);
        let ne = mir_expr_mk(cx, slice_c, ME_STRUCTINIT);
        cx.mexprs[ne].a = slice_c;
        cx.mexprs[ne].kid0 = fh;
        cx.mexprs[ne].kidn = 2;
        return true, ne;
    }
    if mname == "get" {
        let xe = cx.exprs[e];
        lw_unsupported(cx, "slice/vec `.get()` is not supported by the v1 backend (use checked indexing)", xe.file, xe.start, xe.end);
        return true, mir_zero(cx, ty_c);
    }
    if cx.ctys[bt].kind == CT_PARAM {
        let xe = cx.exprs[e];
        {
            var msg: u8[>..] = [];
            format(msg, "interface method '", mname, "' on a generic receiver has no v1 conformance implementation");
            lw_unsupported(cx, msg, xe.file, xe.start, xe.end);
        }
        var ac3 = ahead;
        while ac3 >= 0 {
            lower_value_expr(cx, lw, cx.callargs[ac3].expr);
            ac3 = cx.callargs[ac3].next;
        }
        return true, mir_zero(cx, ty_c);
    }
    let bk3 = cx.ctys[bt].kind;
    if bk3 == CT_INT || bk3 == CT_FLOAT || bk3 == CT_BOOL || bk3 == CT_CHAR || bk3 == CT_STR || bk3 == CT_ERROR {
        return false, -1;
    }
    let xe2 = cx.exprs[e];
    {
        var msg2: u8[>..] = [];
        var td:   u8[>..] = [];
        type_desc(cx, bt, td);
        format(msg2, "method '", mname, "' on ", td, " is not supported by the v1 backend");
        lw_unsupported(cx, msg2, xe2.file, xe2.start, xe2.end);
    }
    var ac4 = ahead;
    while ac4 >= 0 {
        lower_value_expr(cx, lw, cx.callargs[ac4].expr);
        ac4 = cx.callargs[ac4].next;
    }
    return true, mir_zero(cx, ty_c);
}

fn extern_symbol_of(cx: Cx&, lw: LW&, sym: i64) -> u8[:], bool {
    let decl_got = lw.decls_by_name.get(sym);
    if !decl_got { return "", false; }
    let d = cx.decls[decl_got];
    if d.rhs == RHS_EXTERN {
        return arena_slice(d.a, d.b), true;
    }
    return "", false;
}

fn lower_call(cx: Cx&, lw: LW&, e: i64, callee: i64, ahead: i64, argn: i64) -> i64 {
    let ty_c = lw_expr_ty_c(cx, lw, e);
    let x = cx.exprs[e];
    let cal = cx.exprs[callee];
    if cal.kind == EK_MEMBER {
        let be = cx.exprs[cal.a];
        if sym_text(cx, cal.b) == "make" && be.kind == EK_IDENT {
            var def_id = -1;
            var di = 0;
            while di < cx.nomdefs.len {
                if cx.nomdefs[di].name == be.a {
                    def_id = di;
                    break;
                }
                di += 1;
            }
            if def_id >= 0 && cx.nomdefs[def_id].kind == NK_OPAQUE {
                let has_contracts = cx.nomdefs[def_id].d == 1;
                if argn > 0 {
                    let arg_mir = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
                    var opaque_ty_t = lw_expr_ty(cx, e);
                    if opaque_ty_t < 0 { opaque_ty_t = cty_error(cx); }
                    var nom_ty = opaque_ty_t;
                    if cx.ctys[opaque_ty_t].kind == CT_NOMINAL &&
                       def_name_is(cx, cx.ctys[opaque_ty_t].a, "Result") &&
                       cx.ctys[opaque_ty_t].kidn > 0 {
                        nom_ty = cx.kids[cx.ctys[opaque_ty_t].kid0].v;
                    }
                    let nom_c = mt(cx, lw, nom_ty);
                    let wrapped0 = mir_expr_mk(cx, nom_c, ME_OPAQUEINIT);
                    cx.mexprs[wrapped0].a = nom_c;
                    cx.mexprs[wrapped0].b = arg_mir;
                    var wrapped = wrapped0;
                    if has_contracts {
                        wrapped = maybe_check_invariant(cx, lw, wrapped, sym_text(cx, be.a), x.file, x.start, x.end);
                    }
                    var res_ty = lw_expr_ty(cx, e);
                    if res_ty >= 0 && cx.ctys[res_ty].kind == CT_NOMINAL &&
                       def_name_is(cx, cx.ctys[res_ty].a, "Result") {
                        let tag = variant_tag_of(cx, res_ty, "Ok");
                        let ne = mir_expr_mk(cx, ty_c, ME_ENUMINIT);
                        cx.mexprs[ne].a = ty_c;
                        cx.mexprs[ne].b = tag;
                        cx.mexprs[ne].c = wrapped;
                        return ne;
                    }
                    return wrapped;
                }
            }
        }
        if be.kind == EK_IDENT && lw_lookup_scope_idx(lw, be.a) < 0 {
            var def_id2 = -1;
            var di2 = 0;
            while di2 < cx.nomdefs.len {
                if cx.nomdefs[di2].name == be.a {
                    def_id2 = di2;
                    break;
                }
                di2 += 1;
            }
            if def_id2 >= 0 {
                let dk = cx.nomdefs[def_id2].kind;
                if dk == NK_ENUM || dk == NK_BUILTIN_ENUM {
                    return lower_variant_call(cx, lw, e, def_id2, cal.b, ahead, argn);
                }
            }
        }
        let fnd_m, mres = lower_method_call(cx, lw, e, cal.a, cal.b, ahead, argn);
        if fnd_m { return mres; }
    }
    if cal.kind == EK_IDENT {
        if lw_lookup_scope_idx(lw, cal.a) < 0 {
            let fnd_v, vdef, _vi = find_variant_ml(cx, cal.a);
            if fnd_v {
                return lower_variant_call(cx, lw, e, vdef, cal.a, ahead, argn);
            }
        }
    }
    if cal.kind == EK_IDENT {
        let r = lower_named_call(cx, lw, e, cal.a, ahead, argn, ty_c);
        return r;
    }
    let callee_m = lower_value_expr(cx, lw, callee);
    var ah = -1;
    var at = -1;
    var an = 0;
    var ac = ahead;
    while ac >= 0 {
        let me, mi2 = lower_call_arg(cx, lw, ac);
        mir_callarg_add(cx, ah, at, me, mi2);
        an += 1;
        ac = cx.callargs[ac].next;
    }
    let ne = mir_expr_mk(cx, ty_c, ME_CALLVALUE);
    cx.mexprs[ne].a = callee_m;
    cx.mexprs[ne].kid0 = ah;
    cx.mexprs[ne].kidn = an;
    return ne;
}

fn lower_named_call(cx: Cx&, lw: LW&, e: i64, fsym: i64, ahead: i64, argn: i64, ty_c: i64) -> i64 {
    let x = cx.exprs[e];
    let cal = cx.exprs[x.a];
    let fname = sym_text(cx, fsym);
    // conversions
    let target_c = conv_target_ref(cx, fname);
    if target_c >= 0 {
        var inner = mir_intlit(cx, mstr_intern(cx, "int64_t"), "0");
        if argn > 0 {
            inner = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        }
        let ne = mir_expr_mk(cx, target_c, ME_CAST);
        cx.mexprs[ne].a = inner;
        cx.mexprs[ne].b = target_c;
        return ne;
    }
    if fname == "addr_of" || fname == "addr_of_mut" {
        var place = mir_zero(cx, mstr_intern(cx, "void*"));
        if argn > 0 {
            place = lower_place(cx, lw, arg_expr_at(cx, ahead, 0));
        }
        let ne = mir_expr_mk(cx, ty_c, ME_ADDROF);
        cx.mexprs[ne].a = place;
        return ne;
    }
    if fname == "read_ptr" || fname == "volatile_read" {
        var ptr = mir_zero(cx, mstr_intern(cx, "void*"));
        if argn > 0 {
            ptr = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        }
        if fname == "volatile_read" {
            let ne = mir_expr_mk(cx, ty_c, ME_VOLATILE_DEREF);
            cx.mexprs[ne].a = ptr;
            return ne;
        }
        let ne = mir_expr_mk(cx, ty_c, ME_DEREF);
        cx.mexprs[ne].a = ptr;
        return ne;
    }
    if fname == "write_ptr" || fname == "volatile_write" {
        if argn >= 2 {
            let ptr = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
            let val = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 1));
            let ne = mir_expr_mk(cx, mstr_intern(cx, "void"), ME_WRITE_PTR);
            cx.mexprs[ne].a = ptr;
            cx.mexprs[ne].b = val;
            cx.mexprs[ne].c = if fname == "volatile_write" { 1 } else { 0 };
            return ne;
        }
        return mir_zero(cx, mstr_intern(cx, "void"));
    }
    if fname == "asm" {
        var tmpl: const u8[:] = "";
        if argn > 0 {
            let a0 = cx.exprs[arg_expr_at(cx, ahead, 0)];
            if a0.kind == EK_STRLIT {
                tmpl = arena_slice(a0.a, a0.b);
            }
        }
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var ci = 1;
        while ci < argn {
            let v = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, ci));
            kid_add(cx, khead, ktail, v);
            kn += 1;
            ci += 1;
        }
        let na = mir_expr_mk(cx, mstr_intern(cx, "void"), ME_ASM);
        cx.mexprs[na].a = mstr_intern(cx, tmpl);
        cx.mexprs[na].kid0 = khead;
        cx.mexprs[na].kidn = kn;
        return na;
    }
    if fname == "ptr_cast" {
        var v = mir_zero(cx, mstr_intern(cx, "void*"));
        if argn > 0 {
            v = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        }
        let ne = mir_expr_mk(cx, ty_c, ME_CAST);
        cx.mexprs[ne].a = v;
        cx.mexprs[ne].b = ty_c;
        return ne;
    }
    if fname == "atomic_load" && argn >= 2 {
        let ptr = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        let ne = mir_expr_mk(cx, ty_c, ME_ATOMIC);
        cx.mexprs[ne].a = AK_LOAD;
        cx.mexprs[ne].b = ptr;
        cx.mexprs[ne].kid0 = mstr_intern(cx, atomic_order(cx, arg_expr_at(cx, ahead, 1)));
        return ne;
    }
    if fname == "atomic_store" && argn >= 3 {
        let ptr = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        let val = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 1));
        let ne = mir_expr_mk(cx, mstr_intern(cx, "void"), ME_ATOMIC);
        cx.mexprs[ne].a = AK_STORE;
        cx.mexprs[ne].b = ptr;
        cx.mexprs[ne].c = val;
        cx.mexprs[ne].kid0 = mstr_intern(cx, atomic_order(cx, arg_expr_at(cx, ahead, 2)));
        return ne;
    }
    if fname == "atomic_add" && argn >= 3 {
        let ptr = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        let val = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 1));
        let ne = mir_expr_mk(cx, ty_c, ME_ATOMIC);
        cx.mexprs[ne].a = AK_ADD;
        cx.mexprs[ne].b = ptr;
        cx.mexprs[ne].c = val;
        cx.mexprs[ne].kid0 = mstr_intern(cx, atomic_order(cx, arg_expr_at(cx, ahead, 2)));
        return ne;
    }
    if fname == "atomic_compare_exchange" && argn >= 4 {
        let ptr = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        let expected = lower_place(cx, lw, arg_expr_at(cx, ahead, 1));
        let val = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 2));
        let ne = mir_expr_mk(cx, ty_c, ME_ATOMIC);
        cx.mexprs[ne].a = AK_CAS;
        cx.mexprs[ne].b = ptr;
        cx.mexprs[ne].c = val;
        cx.mexprs[ne].d = expected;
        cx.mexprs[ne].kid0 = mstr_intern(cx, atomic_order(cx, arg_expr_at(cx, ahead, 3)));
        return ne;
    }
    if fname == "atomic_thread_fence" && argn >= 1 {
        let ne = mir_expr_mk(cx, mstr_intern(cx, "void"), ME_ATOMIC);
        cx.mexprs[ne].a = AK_FENCE;
        cx.mexprs[ne].kid0 = mstr_intern(cx, atomic_order(cx, arg_expr_at(cx, ahead, 0)));
        return ne;
    }
    if fname == "sizeof" || fname == "alignof" || fname == "offsetof" {
        var base_ty = cty_error(cx);
        if argn > 0 {
            let bt = lw_expr_ty(cx, arg_expr_at(cx, ahead, 0));
            if bt >= 0 { base_ty = bt; }
        }
        if lw.in_static_assert {
            let ty_c2 = mt(cx, lw, base_ty);
            if fname == "sizeof" {
                let ne = mir_expr_mk(cx, ty_c, ME_SIZEOF);
                cx.mexprs[ne].a = ty_c2;
                return ne;
            }
            if fname == "alignof" {
                let ne = mir_expr_mk(cx, ty_c, ME_ALIGNOF);
                cx.mexprs[ne].a = ty_c2;
                return ne;
            }
            var field_ref = mstr_intern(cx, "");
            if argn > 1 {
                let a1 = cx.exprs[arg_expr_at(cx, ahead, 1)];
                if a1.kind == EK_MEMBER {
                    field_ref = mstr_intern(cx, mir_field_name(sym_text(cx, a1.b)));
                }
            }
            let ne = mir_expr_mk(cx, ty_c, ME_OFFSETOF);
            cx.mexprs[ne].a = ty_c2;
            cx.mexprs[ne].b = field_ref;
            return ne;
        }
        var v: i64 = 0;
        if fname == "sizeof" {
            let sz, _al = layout_of(cx, base_ty);
            v = sz;
        } else if fname == "alignof" {
            let _sz, al = layout_of(cx, base_ty);
            v = al;
        } else if argn > 1 {
            let a1 = cx.exprs[arg_expr_at(cx, ahead, 1)];
            if a1.kind == EK_MEMBER {
                let off = field_offset(cx, base_ty, sym_text(cx, a1.b));
                if off >= 0 { v = off; }
            }
        }
        return mir_intlit(cx, ty_c, int_to_text(v));
    }
    if fname == "compact_from_ptr" && argn >= 1 {
        let v = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        var ah = -1;
        var at = -1;
        mir_callarg_add(cx, ah, at, v, false);
        let call_e = mir_callfn(cx, mstr_intern(cx, "hapl_compact_from_ptr"), mstr_intern(cx, "uint32_t"), ah, 1);
        let ne = mir_expr_mk(cx, ty_c, ME_OPAQUEINIT);
        cx.mexprs[ne].a = ty_c;
        cx.mexprs[ne].b = call_e;
        return ne;
    }
    if (fname == "compact_to_ptr" || fname == "compact_to_mut_ptr") && argn >= 1 {
        let v = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
        let inner = mir_member(cx, v, mstr_intern(cx, "v"), mstr_intern(cx, "uint32_t"));
        var ah = -1;
        var at = -1;
        mir_callarg_add(cx, ah, at, inner, false);
        let call_e = mir_callfn(cx, mstr_intern(cx, "hapl_compact_to_ptr"), mstr_intern(cx, "void*"), ah, 1);
        let ne = mir_expr_mk(cx, ty_c, ME_CAST);
        cx.mexprs[ne].a = call_e;
        cx.mexprs[ne].b = ty_c;
        return ne;
    }
    if fname == "vec_new" {
        var fh = -1;
        var ft = -1;
        let p1 = mir_expr_mk(cx, mstr_intern(cx, "void*"), ME_VAR);
        cx.mexprs[p1].a = mstr_intern(cx, "NULL");
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "ptr"), p1);
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "len"), mir_intlit(cx, mstr_intern(cx, "size_t"), "0"));
        mir_finit_add(cx, fh, ft, mstr_intern(cx, "cap"), mir_intlit(cx, mstr_intern(cx, "size_t"), "0"));
        let ne = mir_expr_mk(cx, ty_c, ME_STRUCTINIT);
        cx.mexprs[ne].a = ty_c;
        cx.mexprs[ne].kid0 = fh;
        cx.mexprs[ne].kidn = 3;
        return ne;
    }
    if fname == "println" || fname == "print" {
        var a0_ty = cty_str(cx);
        var a0 = mir_expr_mk(cx, mstr_intern(cx, "hapl_String"), ME_STRLIT);
        cx.mexprs[a0].a = mstr_intern(cx, "");
        if argn > 0 {
            let a0e = arg_expr_at(cx, ahead, 0);
            let at0 = lw_expr_ty(cx, a0e);
            if at0 >= 0 { a0_ty = at0; }
            a0 = lower_value_expr(cx, lw, a0e);
        }
        var callee_name: const u8[:] = "hapl_println";
        if fname == "print" { callee_name = "hapl_print"; }
        var ah = -1;
        var at = -1;
        let sv = stringify_expr(cx, lw, a0, a0_ty);
        mir_callarg_add(cx, ah, at, sv, false);
        return mir_callfn(cx, mstr_intern(cx, callee_name), mstr_intern(cx, "void"), ah, 1);
    }
    if fname == "args" {
        var ah = -1;
        var at = -1;
        let v1 = mir_var(cx, mstr_intern(cx, "hapl_argc"), mstr_intern(cx, "int32_t"));
        mir_callarg_add(cx, ah, at, v1, false);
        let v2 = mir_var(cx, mstr_intern(cx, "hapl_argv"), mstr_intern(cx, "char**"));
        mir_callarg_add(cx, ah, at, v2, false);
        return mir_callfn(cx, mstr_intern(cx, "hapl_runtime_args"), mstr_intern(cx, "hapl_VecStr"), ah, 2);
    }
    // extern adaptations
    let symbol, is_extern_decl = extern_symbol_of(cx, lw, fsym);
    if is_extern_decl {
        if symbol == "hapl_str_from_bytes" && argn == 1 {
            let slice_m = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
            let ptr_m = mir_member(cx, slice_m, mstr_intern(cx, "ptr"), mstr_intern(cx, "uint8_t*"));
            let len_m = mir_member(cx, slice_m, mstr_intern(cx, "len"), mstr_intern(cx, "size_t"));
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, ptr_m, false);
            mir_callarg_add(cx, ah, at, len_m, false);
            return mir_callfn(cx, mstr_intern(cx, "hapl_str_from_bytes"), mstr_intern(cx, "hapl_String"), ah, 2);
        }
        if symbol == "hapl_thread_spawn" && argn >= 1 {
            let closure_m = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
            let env_m = mir_member(cx, closure_m, mstr_intern(cx, "env"), mstr_intern(cx, "void*"));
            var fn_var_name = closure_fn_name(cx, closure_m);
            var plain_found = false;
            if fn_var_name >= 0 {
                let sg = lw.fn_sigs.get(fn_var_name);
                if sg && sg.parn == 0 { plain_found = true; }
            }
            var fn_m = -1;
            if plain_found {
                let adapter = spawn_plain_adapter(cx, lw, fn_var_name);
                fn_m = mir_var(cx, adapter, mstr_intern(cx, "int64_t (*)(void*)"));
            } else {
                let mem = mir_member(cx, closure_m, mstr_intern(cx, "fn"), cx.mexprs[closure_m].ty);
                let cast_e = mir_expr_mk(cx, mstr_intern(cx, "int64_t (*)(void*)"), ME_CAST);
                cx.mexprs[cast_e].a = mem;
                cx.mexprs[cast_e].b = mstr_intern(cx, "int64_t (*)(void*)");
                fn_m = cast_e;
            }
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, env_m, false);
            mir_callarg_add(cx, ah, at, fn_m, false);
            let call_e = mir_callfn(cx, mstr_intern(cx, "hapl_thread_spawn"), mstr_intern(cx, "int64_t"), ah, 2);
            let ne = mir_expr_mk(cx, ty_c, ME_OPAQUEINIT);
            cx.mexprs[ne].a = ty_c;
            cx.mexprs[ne].b = call_e;
            return ne;
        }
        if symbol == "hapl_set_trap_handler" && argn >= 1 {
            let closure_m = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
            let env_m = mir_member(cx, closure_m, mstr_intern(cx, "env"), mstr_intern(cx, "void*"));
            let mem = mir_member(cx, closure_m, mstr_intern(cx, "fn"), cx.mexprs[closure_m].ty);
            let cast_e = mir_expr_mk(cx, mstr_intern(cx, "void (*)(void*, hapl_String)"), ME_CAST);
            cx.mexprs[cast_e].a = mem;
            cx.mexprs[cast_e].b = mstr_intern(cx, "void (*)(void*, hapl_String)");
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, cast_e, false);
            mir_callarg_add(cx, ah, at, env_m, false);
            return mir_callfn(cx, mstr_intern(cx, "hapl_set_trap_handler"), ty_c, ah, 2);
        }
        if symbol != "hapl_set_trap_handler" {
            var ah = -1;
            var at = -1;
            var an = 0;
            var any_fn = false;
            var capture_err_file = -1;
            var capture_err_start = 0;
            var capture_err_end = 0;
            var has_capture_err = false;
            var ac = ahead;
            while ac >= 0 && !has_capture_err {
                let a = cx.callargs[ac];
                var is_fn_arg = false;
                {
                    let aty = lw_expr_ty(cx, a.expr);
                    if aty >= 0 && cx.ctys[aty].kind == CT_FN { is_fn_arg = true; }
                }
                if !is_fn_arg {
                    let me, mi2 = lower_call_arg(cx, lw, ac);
                    mir_callarg_add(cx, ah, at, me, mi2);
                    an += 1;
                } else {
                    any_fn = true;
                    let closure_m = lower_value_expr(cx, lw, a.expr);
                    let env_zero = closure_env_zero(cx, closure_m);
                    let fn_nm = closure_fn_name(cx, closure_m);
                    if !env_zero || fn_nm < 0 {
                        let ae = cx.exprs[a.expr];
                        capture_err_file = ae.file;
                        capture_err_start = ae.start;
                        capture_err_end = ae.end;
                        has_capture_err = true;
                        break;
                    }
                    let is_lambda = cx.exprs[a.expr].kind == EK_LAMBDA;
                    let adapter = plain_adapter_for(cx, lw, fn_nm, a.expr, is_lambda);
                    let av = mir_var(cx, adapter, mstr_intern(cx, "void*"));
                    mir_callarg_add(cx, ah, at, av, false);
                    an += 1;
                }
                ac = a.next;
            }
            if has_capture_err {
                lw_unsupported(cx, "capturing closure passed to extern callback: plain C callbacks cannot carry captures (use an env-first extern convention)", capture_err_file, capture_err_start, capture_err_end);
                return mir_zero(cx, ty_c);
            }
            if any_fn {
                return mir_callfn(cx, mstr_intern(cx, symbol), ty_c, ah, an);
            }
        }
        if symbol == "hapl_thread_join" && argn >= 1 {
            let hm = lower_value_expr(cx, lw, arg_expr_at(cx, ahead, 0));
            var inner_e = hm;
            if cx.mexprs[hm].kind == ME_OPAQUEINIT {
                inner_e = cx.mexprs[hm].b;
            } else {
                inner_e = mir_member(cx, hm, mstr_intern(cx, "v"), cx.mexprs[hm].ty);
            }
            var ah = -1;
            var at = -1;
            mir_callarg_add(cx, ah, at, inner_e, false);
            return mir_callfn(cx, mstr_intern(cx, "hapl_thread_join"), ty_c, ah, 1);
        }
    }
    // local function variable?
    let sidx = lw_lookup_scope_idx(lw, fsym);
    if sidx >= 0 {
        let callee_m = lw_access_expr(cx, lw, sidx);
        var ah = -1;
        var at = -1;
        var an = 0;
        var ac = ahead;
        while ac >= 0 {
            let me, mi2 = lower_call_arg(cx, lw, ac);
            mir_callarg_add(cx, ah, at, me, mi2);
            an += 1;
            ac = cx.callargs[ac].next;
        }
        let ne = mir_expr_mk(cx, ty_c, ME_CALLVALUE);
        cx.mexprs[ne].a = callee_m;
        cx.mexprs[ne].kid0 = ah;
        cx.mexprs[ne].kidn = an;
        return ne;
    }
    // top-level function (maybe generic)
    var has_value = false;
    {
        let vg = cx.values.get(fsym);
        if vg { has_value = true; }
    }
    if has_value {
        var read_only_extern = false;
        {
            let decl_got = lw.decls_by_name.get(fsym);
            if decl_got {
                let d = cx.decls[decl_got];
                if d.rhs == RHS_EXTERN {
                    let sym_text2 = arena_slice(d.a, d.b);
                    if sym_text2.len >= 6 && sym_text2[..6] == "hapl_" && sym_text2 != "hapl_thread_spawn" {
                        read_only_extern = true;
                    }
                }
            }
        }
        let prev_suppress = lw.suppress_transfer;
        lw.suppress_transfer = prev_suppress || read_only_extern;
        var ah = -1;
        var at = -1;
        var an = 0;
        var ac = ahead;
        while ac >= 0 {
            let me, mi2 = lower_call_arg(cx, lw, ac);
            mir_callarg_add(cx, ah, at, me, mi2);
            an += 1;
            ac = cx.callargs[ac].next;
        }
        lw.suppress_transfer = prev_suppress;
        var gen_found = false;
        var gen_ty = -1;
        {
            let gg = lw.generic_fns.get(fsym);
            if gg {
                gen_found = true;
                gen_ty = gg.ty;
            }
        }
        if gen_found {
            var arg_head = -1;
            var arg_tail = -1;
            var ac2 = ahead;
            while ac2 >= 0 {
                var aty = lw_expr_ty(cx, cx.callargs[ac2].expr);
                if aty < 0 { aty = cty_error(cx); }
                kid_add(cx, arg_head, arg_tail, aty);
                ac2 = cx.callargs[ac2].next;
            }
            let cname_ref = instantiate_generic(cx, lw, fsym, gen_ty, arg_head, argn);
            var par_head = -1;
            var parn2 = 0;
            {
                let sg = lw.fn_sigs.get(cname_ref);
                if sg {
                    par_head = sg.par0;
                    parn2 = sg.parn;
                }
            }
            convert_call_args(cx, lw, ah, par_head, parn2, x.file, x.start, x.end);
            return mir_callfn(cx, cname_ref, ty_c, ah, an);
        }
        var nb: u8[>..] = [];
        nb.append("hapl__");
        nb.append(mir_sanitize(fname));
        var cname_ref = mstr_intern(cx, nb);
        if !lw.fn_sigs.get(cname_ref) {
            let decl_got2 = lw.decls_by_name.get(fsym);
            if decl_got2 {
                let d2 = cx.decls[decl_got2];
                if d2.rhs == RHS_EXTERN {
                    cname_ref = mstr_intern(cx, arena_slice(d2.a, d2.b));
                }
            }
        }
        var par_head = -1;
        var parn2 = 0;
        {
            let sg2 = lw.fn_sigs.get(cname_ref);
            if sg2 {
                par_head = sg2.par0;
                parn2 = sg2.parn;
            }
        }
        convert_call_args(cx, lw, ah, par_head, parn2, x.file, x.start, x.end);
        return mir_callfn(cx, cname_ref, ty_c, ah, an);
    }
    {
        var msg: u8[>..] = [];
        format(msg, "calling imported/unknown function '", fname, "' is not supported by the v1 backend (stdlib arrives in a later task)");
        lw_unsupported(cx, msg, x.file, x.start, x.end);
    }
    var ah = -1;
    var at = -1;
    var an = 0;
    var ac = ahead;
    while ac >= 0 {
        let me, mi2 = lower_call_arg(cx, lw, ac);
        mir_callarg_add(cx, ah, at, me, mi2);
        an += 1;
        ac = cx.callargs[ac].next;
    }
    var nb: u8[>..] = [];
    nb.append("hapl__ext_");
    nb.append(mir_sanitize(fname));
    return mir_callfn(cx, mstr_intern(cx, nb), ty_c, ah, an);
}

fn conv_cname(fname: u8[:]) -> i64 {
    // returns strref idx or -1; caller interns via mstr in lower_named_call
    if fname == "to_i64" { return 1000 + IK_I64; }
    if fname == "to_u64" { return 1000 + IK_U64; }
    if fname == "to_i32" { return 1000 + IK_I32; }
    if fname == "to_u32" { return 1000 + IK_U32; }
    if fname == "to_f64" { return 2000; }
    if fname == "to_f32" { return 2001; }
    if fname == "to_u8" { return 1000 + IK_U8; }
    if fname == "to_i8" { return 1000 + IK_I8; }
    if fname == "to_u16" { return 1000 + IK_U16; }
    if fname == "to_i16" { return 1000 + IK_I16; }
    if fname == "to_usize" { return 1000 + IK_USIZE; }
    if fname == "to_isize" { return 1000 + IK_ISIZE; }
    return -1;
}

fn conv_target_ref(cx: Cx&, fname: u8[:]) -> i64 {
    let code = conv_cname(fname);
    if code < 0 { return -1; }
    if code == 2000 { return mstr_intern(cx, "double"); }
    if code == 2001 { return mstr_intern(cx, "float"); }
    return mstr_intern(cx, int_c_name(code - 1000));
}

// ---- closures ----

recursive fn mlir_collect_binder_syms(cx: Cx&, pat: i64, out: i64[>..]&) {
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        out.push(p.a);
        return;
    }
    if p.kind == PK_VARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            mlir_collect_binder_syms(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            mlir_collect_binder_syms(cx, cx.patflds[cur].pat, out);
            cur = cx.patflds[cur].next;
        }
        return;
    }
    if p.kind == PK_TUPLE || p.kind == PK_ARRAY || p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            mlir_collect_binder_syms(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if p.kind == PK_RANGE {
        mlir_collect_binder_syms(cx, p.a, out);
        mlir_collect_binder_syms(cx, p.b, out);
    }
}

fn free_bound_contains(lw: LW&, sym: i64) -> bool {
    var i = 0;
    while i < lw.free_bound.len {
        if lw.free_bound[i] == sym { return true; }
        i += 1;
    }
    return false;
}

recursive fn collect_free_in_block(cx: Cx&, lw: LW&, blk: i64) {
    let saved = lw.free_bound.len;
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        let s = cx.stmts[cur];
        if s.kind == ST_BIND {
            collect_free_names(cx, lw, s.d);
            var binders: i64[>..] = [];
            mlir_collect_binder_syms(cx, s.b, binders);
            var bi = 0;
            while bi < binders.len {
                lw.free_bound.push(binders[bi]);
                bi += 1;
            }
        } else if s.kind == ST_ASSIGN {
            collect_free_names(cx, lw, s.a);
            collect_free_names(cx, lw, s.c);
        } else if s.kind == ST_RETURN {
            if s.a >= 0 { collect_free_names(cx, lw, s.a); }
        } else if s.kind == ST_EXPR {
            collect_free_names(cx, lw, s.a);
        }
        cur = s.next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { collect_free_names(cx, lw, fe); }
    while lw.free_bound.len > saved { lw.free_bound.pop(); }
}

recursive fn collect_free_names(cx: Cx&, lw: LW&, e: i64) {
    let x = cx.exprs[e];
    if x.kind == EK_IDENT {
        if !free_bound_contains(lw, x.a) {
            var dup = false;
            var i = 0;
            while i < lw.free_list.len {
                if lw.free_list[i] == x.a { dup = true; }
                i += 1;
            }
            if !dup { lw.free_list.push(x.a); }
        }
        return;
    }
    if x.kind == EK_LAMBDA {
        let saved = lw.free_bound.len;
        var i = x.a;
        while i < x.a + x.b {
            lw.free_bound.push(cx.params[i].name);
            i += 1;
        }
        if x.e >= 0 {
            collect_free_names(cx, lw, x.e);
        } else if x.d >= 0 {
            collect_free_in_block(cx, lw, x.d);
        }
        while lw.free_bound.len > saved { lw.free_bound.pop(); }
        return;
    }
    if x.kind == EK_BINOP {
        collect_free_names(cx, lw, x.b);
        collect_free_names(cx, lw, x.c);
        return;
    }
    if x.kind == EK_UNOP {
        collect_free_names(cx, lw, x.b);
        return;
    }
    if x.kind == EK_CALL {
        collect_free_names(cx, lw, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            collect_free_names(cx, lw, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if x.kind == EK_MEMBER {
        collect_free_names(cx, lw, x.a);
        return;
    }
    if x.kind == EK_INDEX {
        collect_free_names(cx, lw, x.a);
        collect_free_names(cx, lw, x.b);
        return;
    }
    if x.kind == EK_SLICERANGE {
        collect_free_names(cx, lw, x.a);
        collect_free_names(cx, lw, x.b);
        collect_free_names(cx, lw, x.c);
        return;
    }
    if x.kind == EK_IF {
        collect_free_names(cx, lw, x.a);
        collect_free_in_block(cx, lw, x.b);
        if x.c >= 0 {
            let saved = lw.free_bound.len;
            collect_free_names(cx, lw, x.c);
            while lw.free_bound.len > saved { lw.free_bound.pop(); }
        }
        return;
    }
    if x.kind == EK_MATCH {
        collect_free_names(cx, lw, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            let saved = lw.free_bound.len;
            mlir_collect_binder_syms(cx, arm.pattern, lw.free_bound);
            if arm.guard_expr >= 0 {
                collect_free_names(cx, lw, arm.guard_expr);
            }
            collect_free_names(cx, lw, arm.expr);
            while lw.free_bound.len > saved { lw.free_bound.pop(); }
            cur = arm.next;
        }
        return;
    }
    if x.kind == EK_BLOCK || x.kind == EK_REGION || x.kind == EK_UNSAFE {
        collect_free_in_block(cx, lw, x.a);
        return;
    }
    if x.kind == EK_WHILE {
        collect_free_names(cx, lw, x.a);
        collect_free_in_block(cx, lw, x.b);
        return;
    }
    if x.kind == EK_FOR {
        collect_free_names(cx, lw, x.b);
        let saved = lw.free_bound.len;
        mlir_collect_binder_syms(cx, x.a, lw.free_bound);
        collect_free_in_block(cx, lw, x.c);
        while lw.free_bound.len > saved { lw.free_bound.pop(); }
        return;
    }
    if x.kind == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { collect_free_names(cx, lw, part.expr); }
            cur = part.next;
        }
        return;
    }
    if x.kind == EK_TUPLE || x.kind == EK_ARRAY {
        var cur = x.kid0;
        while cur >= 0 {
            collect_free_names(cx, lw, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if x.kind == EK_WITH {
        collect_free_names(cx, lw, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            collect_free_names(cx, lw, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if x.kind == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            collect_free_names(cx, lw, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if x.kind == EK_TRY || x.kind == EK_COMPTIME {
        collect_free_names(cx, lw, x.a);
        return;
    }
    if x.kind == EK_ASSIGN {
        collect_free_names(cx, lw, x.a);
        collect_free_names(cx, lw, x.c);
        return;
    }
}

fn access_from_place(cx: Cx&, lw: LW&, cap_idx: i64) -> i64 {
    let cap = cx.wcaps[cap_idx];
    let sidx = lw_new_svar(cx, cap.place_kind, cap.ref1, cap.ref2, cap.ref3, cap.tmpl_expr, cap.ty);
    return lw_access_expr(cx, lw, sidx);
}

fn lambda_closure_expr(cx: Cx&, lw: LW&, e: i64) -> i64 {
    let x = cx.exprs[e];
    if x.kind != EK_LAMBDA {
        return mir_zero(cx, mstr_intern(cx, "int64_t"));
    }
    let saved_bound = lw.free_bound.len;
    var pi = x.a;
    while pi < x.a + x.b {
        lw.free_bound.push(cx.params[pi].name);
        pi += 1;
    }
    lw.free_list.clear();
    collect_free_names(cx, lw, e);
    while lw.free_bound.len > saved_bound { lw.free_bound.pop(); }
    let cap0 = cx.wcaps.len;
    var capn = 0;
    var fi = 0;
    while fi < lw.free_list.len {
        let sym = lw.free_list[fi];
        lw_mark_transferred_cx(cx, lw, sym);
        let sidx = lw_lookup_scope_idx(lw, sym);
        if sidx >= 0 {
            let sv = cx.svars[sidx];
            cx.wcaps.push(WCap {
                sym:  sym, ty: sv.ty, place_kind: sv.place_kind,
                ref1: sv.ref1, ref2: sv.ref2, ref3: sv.ref3, tmpl_expr: sv.tmpl_expr,
            });
            capn += 1;
        }
        fi += 1;
    }
    var lambda_ty = -1;
    {
        let g = cx.expr_types.get(x.id);
        if g { lambda_ty = g; }
    }
    if lambda_ty < 0 { lambda_ty = cty_error(cx); }
    var par_tys_head = -1;
    var ret_ty = cty_void(cx);
    if cx.ctys[lambda_ty].kind == CT_FN {
        par_tys_head = cx.ctys[lambda_ty].kid0;
        ret_ty = cx.ctys[lambda_ty].a;
    }
    var khead = -1;
    var ktail = -1;
    var kn = 0;
    kid_add(cx, khead, ktail, mstr_intern(cx, "void*"));
    kn += 1;
    var pc = par_tys_head;
    while pc >= 0 {
        let pt = mt(cx, lw, cx.kids[pc].v);
        kid_add(cx, khead, ktail, pt);
        kn += 1;
        pc = cx.kids[pc].next;
    }
    let ret_c = mt(cx, lw, ret_ty);
    var key: u8[>..] = [];
    key.append("fn(");
    var first = true;
    var kc = khead;
    while kc >= 0 {
        if !first { key.push(','); }
        first = false;
        key.append(mstr_text(cx, cx.kids[kc].v));
        kc = cx.kids[kc].next;
    }
    key.append(")->");
    key.append(mstr_text(cx, ret_c));
    var nb: u8[>..] = [];
    nb.append("hapl__fn_");
    nb.append(stable_hash(key));
    let closure_ty = mstr_intern(cx, nb);
    if mir_td_of(cx, closure_ty) < 0 {
        let td = mir_td_add(cx, closure_ty, MTD_CLOSURE);
        cx.mtds[td].a = ret_c;
        cx.mtds[td].kid0 = khead;
        cx.mtds[td].kidn = kn;
    }
    let fn_counter = lw.counter;
    lw.counter += 1;
    var fnb: u8[>..] = [];
    format(fnb, "hapl__lambda_", fn_counter);
    let fn_name_ref = mstr_intern(cx, fnb);
    // bounds snapshot
    let bound0 = cx.bounds.len;
    var boundn = 0;
    lw.bounds.each() { k, v =>
        cx.bounds.push(BoundEnt { param: k, iface: v, arg0: -1, argn: 0 });
        boundn += 1;
    };
    let subst0, substn = subst_snapshot_all(cx);
    queue_push(cx, WItem {
        kind:        WI_LAMBDA, name_sym: -1, cname: -1,
        subst0:      subst0, substn: substn, bound0: bound0, boundn: boundn,
        def_id:      -1, op_ref: -1, expr_idx: e, cap0: cap0, capn: capn,
        fn_name_ref: fn_name_ref, ctype_ref: -1, ret_ref: -1,
    });
    var env_expr = -1;
    if capn > 0 {
        var env_key: u8[>..] = [];
        format(env_key, x.id);
        var enb: u8[>..] = [];
        enb.append("hapl__env_");
        enb.append(stable_hash(env_key));
        let env_name_ref = mstr_intern(cx, enb);
        var fh = -1;
        var ft = -1;
        var fn2 = 0;
        var ci = cap0;
        while ci < cap0 + capn {
            let cap = cx.wcaps[ci];
            var fnmb: u8[>..] = [];
            fnmb.append("f_");
            fnmb.append(mir_sanitize(sym_text(cx, cap.sym)));
            let fname_ref = mstr_intern(cx, fnmb);
            let fty_ref = mt(cx, lw, cap.ty);
            let acc = access_from_place(cx, lw, ci);
            mir_finit_add(cx, fh, ft, fname_ref, acc);
            fn2 += 1;
            ci += 1;
        }
        if mir_td_of(cx, env_name_ref) < 0 {
            let td = mir_td_add(cx, env_name_ref, MTD_STRUCT);
            // fields list rebuilt in same order (names/tys recomputed)
            var khead2 = -1;
            var ktail2 = -1;
            var kn2 = 0;
            var ci2 = cap0;
            while ci2 < cap0 + capn {
                let cap2 = cx.wcaps[ci2];
                var fnmb2: u8[>..] = [];
                fnmb2.append("f_");
                fnmb2.append(mir_sanitize(sym_text(cx, cap2.sym)));
                let fidx = cx.mfields.len;
                cx.mfields.push(MField { name: mstr_intern(cx, fnmb2), ty: mt(cx, lw, cap2.ty) });
                cx.kids.push(Kid { v: fidx, next: -1 });
                let nidx = cx.kids.len - 1;
                if khead2 < 0 { khead2 = nidx; }
                if ktail2 >= 0 { cx.kids[ktail2].next = nidx; }
                ktail2 = nidx;
                kn2 += 1;
                ci2 += 1;
            }
            cx.mtds[td].kid0 = khead2;
            cx.mtds[td].kidn = kn2;
        }
        let init_e = mir_expr_mk(cx, env_name_ref, ME_STRUCTINIT);
        cx.mexprs[init_e].a = env_name_ref;
        cx.mexprs[init_e].kid0 = fh;
        cx.mexprs[init_e].kidn = fn2;
        let alloc_e = mir_expr_mk(cx, env_name_ref, ME_ALLOCCOPY);
        cx.mexprs[alloc_e].a = init_e;
        let cast_e = mir_expr_mk(cx, mstr_intern(cx, "void*"), ME_CAST);
        cx.mexprs[cast_e].a = alloc_e;
        cx.mexprs[cast_e].b = mstr_intern(cx, "void*");
        env_expr = cast_e;
    }
    let ne = mir_expr_mk(cx, closure_ty, ME_CLOSUREINIT);
    cx.mexprs[ne].a = fn_name_ref;
    cx.mexprs[ne].b = closure_ty;
    cx.mexprs[ne].c = env_expr;
    return ne;
}

fn lower_closure_to_var(cx: Cx&, lw: LW&, e: i64, var_ref: i64, head: i64&, tail: i64&) {
    let v = lambda_closure_expr(cx, lw, e);
    let stmt = mir_stmt_mk(cx, MK_LET);
    cx.mstmts[stmt].name_ref = var_ref;
    cx.mstmts[stmt].ty_ref = cx.mexprs[v].ty;
    cx.mstmts[stmt].a = v;
    mir_stmt_list_add(cx, head, tail, stmt);
}

// ---- generic instantiation ----

fn gp_contains(cx: Cx&, gp0: i64, gpn: i64, sym: i64) -> bool {
    var i = gp0;
    while i < gp0 + gpn {
        if cx.bounds[i].param == sym { return true; }
        i += 1;
    }
    return false;
}

recursive fn match_ty(cx: Cx&, pat: i64, actual: i64, gp0: i64, gpn: i64, seg_start: i64) {
    let pt = cx.ctys[pat];
    let at = cx.ctys[actual];
    if pt.kind == CT_PARAM {
        if gp_contains(cx, gp0, gpn, pt.a) {
            subst_seg_push_unique(cx, seg_start, pt.a, actual);
        }
        return;
    }
    if pt.kind == CT_FN && at.kind == CT_FN {
        var pa = pt.kid0;
        var aa = at.kid0;
        while pa >= 0 && aa >= 0 {
            match_ty(cx, cx.kids[pa].v, cx.kids[aa].v, gp0, gpn, seg_start);
            pa = cx.kids[pa].next;
            aa = cx.kids[aa].next;
        }
        match_ty(cx, pt.a, at.a, gp0, gpn, seg_start);
        return;
    }
    if pt.kind == CT_NOMINAL && at.kind == CT_NOMINAL {
        var pa = pt.kid0;
        var aa = at.kid0;
        while pa >= 0 && aa >= 0 {
            match_ty(cx, cx.kids[pa].v, cx.kids[aa].v, gp0, gpn, seg_start);
            pa = cx.kids[pa].next;
            aa = cx.kids[aa].next;
        }
        return;
    }
    if pt.kind == CT_TUPLE && at.kind == CT_TUPLE {
        var pa = pt.kid0;
        var aa = at.kid0;
        while pa >= 0 && aa >= 0 {
            match_ty(cx, cx.kids[pa].v, cx.kids[aa].v, gp0, gpn, seg_start);
            pa = cx.kids[pa].next;
            aa = cx.kids[aa].next;
        }
        return;
    }
    if (pt.kind == CT_SLICE && at.kind == CT_SLICE) || (pt.kind == CT_INOUT && at.kind == CT_INOUT) {
        match_ty(cx, pt.a, at.a, gp0, gpn, seg_start);
        return;
    }
    if pt.kind == CT_INOUT {
        match_ty(cx, pt.a, actual, gp0, gpn, seg_start);
        return;
    }
    if at.kind == CT_INOUT {
        match_ty(cx, pat, at.a, gp0, gpn, seg_start);
        return;
    }
    if pt.kind == CT_ARRAY && at.kind == CT_ARRAY {
        match_ty(cx, pt.a, at.a, gp0, gpn, seg_start);
        return;
    }
    if (pt.kind == CT_SLICE && at.kind == CT_ARRAY) || (pt.kind == CT_ARRAY && at.kind == CT_SLICE) {
        match_ty(cx, pt.a, at.a, gp0, gpn, seg_start);
        return;
    }
}

fn infer_generic_subst(cx: Cx&, lw: LW&, fty: i64, arg_head: i64, _argn: i64, gp0: i64, gpn: i64) -> i64, i64 {
    let seg_start = cx.wsubst.len;
    if fty >= 0 && cx.ctys[fty].kind == CT_FN {
        let ft = cx.ctys[fty];
        var pa = ft.kid0;
        var aa = arg_head;
        while pa >= 0 && aa >= 0 {
            match_ty(cx, cx.kids[pa].v, cx.kids[aa].v, gp0, gpn, seg_start);
            pa = cx.kids[pa].next;
            aa = cx.kids[aa].next;
        }
    }
    return seg_start, cx.wsubst.len - seg_start;
}

fn vec_def_id(cx: Cx&) -> i64 {
    var di = 0;
    while di < cx.nomdefs.len {
        if sym_text(cx, cx.nomdefs[di].name) == "Vec" { return di; }
        di += 1;
    }
    return 0;
}

fn instantiate_generic(cx: Cx&, lw: LW&, sym: i64, fty: i64, arg_head: i64, argn: i64) -> i64 {
    var gp0 = 0;
    var gpn = 0;
    {
        let gg = lw.generic_fns.get(sym);
        if gg {
            gp0 = gg.gp0;
            gpn = gg.gpn;
        }
    }
    let seg_start, _seg_n0 = infer_generic_subst(cx, lw, fty, arg_head, argn, gp0, gpn);
    // bound-arg matching (conformance-derived refinements)
    var bi = gp0;
    while bi < gp0 + gpn {
        let b = cx.bounds[bi];
        if b.iface >= 0 {
            let concrete = subst_seg_lookup(cx, seg_start, cx.wsubst.len - seg_start, b.param);
            if concrete >= 0 && cx.ctys[concrete].kind == CT_NOMINAL {
                let cid = cx.ctys[concrete].a;
                var iface_id = -1;
                var di = 0;
                while di < cx.nomdefs.len {
                    if cx.nomdefs[di].name == b.iface {
                        iface_id = di;
                        break;
                    }
                    di += 1;
                }
                if iface_id >= 0 && cid >= 0 && cid < cx.nomdefs.len {
                    let cdef = cx.nomdefs[cid];
                    var conf_head = -1;
                    var conf_n = 0;
                    var cj = cdef.conf0;
                    while cj < cdef.conf0 + cdef.confn {
                        if cx.confs[cj].def_id == iface_id {
                            conf_head = cx.confs[cj].arg0;
                            conf_n = cx.confs[cj].argn;
                        }
                        cj += 1;
                    }
                    if conf_n > 0 || conf_head >= 0 {
                        let saved = subst_frame_nominal(cx, cid, cx.ctys[concrete].kid0);
                        var pa = b.arg0;
                        var ca = conf_head;
                        while pa >= 0 && ca >= 0 {
                            let conc = substitute_params(cx, cx.kids[ca].v);
                            match_ty(cx, cx.kids[pa].v, conc, gp0, gpn, seg_start);
                            pa = cx.kids[pa].next;
                            ca = cx.kids[ca].next;
                        }
                        subst_pop_to(cx, saved);
                    }
                }
            }
        }
        bi += 1;
    }
    let seg_n = cx.wsubst.len - seg_start;
    // arg names with EMPTY subst (Rustfresh-map quirk, replicated)
    var name_refs_head = -1;
    var name_refs_tail = -1;
    var gi = gp0;
    while gi < gp0 + gpn {
        var t = subst_seg_lookup(cx, seg_start, seg_n, cx.bounds[gi].param);
        if t < 0 { t = cty_error(cx); }
        let saved_seg, saved_n = subst_save_all(cx);
        while cx.subst_syms.len > 0 {
            cx.subst_syms.pop();
            cx.subst_tys.pop();
        }
        let mted = mt(cx, lw, t);
        subst_restore_all(cx, saved_seg, saved_n);
        kid_add(cx, name_refs_head, name_refs_tail, mstr_intern(cx, mir_sanitize(mstr_text(cx, mted))));
        gi += 1;
    }
    var cnb: u8[>..] = [];
    cnb.append("hapl__");
    cnb.append(mir_sanitize(sym_text(cx, sym)));
    cnb.append("__");
    var ncur = name_refs_head;
    var first_n = true;
    while ncur >= 0 {
        if !first_n { cnb.push('_'); }
        first_n = false;
        cnb.append(mstr_text(cx, cx.kids[ncur].v));
        ncur = cx.kids[ncur].next;
    }
    let cname_ref = mstr_intern(cx, cnb);
    if sym_text(cx, sym) == "vec_new" {
        if !lw.pending.get(cname_ref) {
            lw.pending.insert(cname_ref, true);
            var elem_ty = cty_error(cx);
            if gpn > 0 {
                let lt = subst_seg_lookup(cx, seg_start, seg_n, cx.bounds[gp0].param);
                if lt >= 0 { elem_ty = lt; }
            }
            subst_push_segment(cx, seg_start, seg_n);
            var khead = -1;
            var ktail = -1;
            kid_add(cx, khead, ktail, elem_ty);
            let nom_ty = cty_mk(cx, CT_NOMINAL, vec_def_id(cx), 0);
            cx.ctys[nom_ty].kid0 = khead;
            cx.ctys[nom_ty].kidn = 1;
            let ret_c = mt(cx, lw, nom_ty);
            subst_pop_to(cx, 0);
            lw.fn_sigs.insert(cname_ref, SigEnt { par0: -1, parn: 0, ret: ret_c });
            var fh = -1;
            var ft = -1;
            let p1 = mir_expr_mk(cx, mstr_intern(cx, "void*"), ME_VAR);
            cx.mexprs[p1].a = mstr_intern(cx, "NULL");
            mir_finit_add(cx, fh, ft, mstr_intern(cx, "ptr"), p1);
            mir_finit_add(cx, fh, ft, mstr_intern(cx, "len"), mir_intlit(cx, mstr_intern(cx, "size_t"), "0"));
            mir_finit_add(cx, fh, ft, mstr_intern(cx, "cap"), mir_intlit(cx, mstr_intern(cx, "size_t"), "0"));
            let init_e = mir_expr_mk(cx, ret_c, ME_STRUCTINIT);
            cx.mexprs[init_e].a = ret_c;
            cx.mexprs[init_e].kid0 = fh;
            cx.mexprs[init_e].kidn = 3;
            var head = -1;
            var tail = -1;
            let ret_stmt = mir_stmt_mk(cx, MK_RETURN);
            cx.mstmts[ret_stmt].a = init_e;
            mir_stmt_list_add(cx, head, tail, ret_stmt);
            mir_fn_push(cx, lw.current_module_ref, cname_ref, ret_c, -1, 0, head, false, false, -1, mstr_intern(cx, "vec_new intrinsic"));
        }
        return cname_ref;
    }
    if !lw.pending.get(cname_ref) {
        lw.pending.insert(cname_ref, true);
        queue_push(cx, WItem {
            kind:        WI_FNDECL, name_sym: sym, cname: cname_ref,
            subst0:      seg_start, substn: seg_n, bound0: 0, boundn: 0,
            def_id:      -1, op_ref: -1, expr_idx: -1, cap0: 0, capn: 0,
            fn_name_ref: -1, ctype_ref: -1, ret_ref: -1,
        });
        if fty >= 0 && cx.ctys[fty].kind == CT_FN {
            subst_push_segment(cx, seg_start, seg_n);
            var khead = -1;
            var ktail = -1;
            var kn = 0;
            var pc = cx.ctys[fty].kid0;
            while pc >= 0 {
                let pt = mt(cx, lw, cx.kids[pc].v);
                kid_add(cx, khead, ktail, pt);
                kn += 1;
                pc = cx.kids[pc].next;
            }
            let ret_c2 = mt(cx, lw, cx.ctys[fty].a);
            subst_pop_to(cx, 0);
            lw.fn_sigs.insert(cname_ref, SigEnt { par0: khead, parn: kn, ret: ret_c2 });
        }
    }
    return cname_ref;
}

// ---- parameter escape analysis ----

fn esc_contains_bound(lw: LW&, sym: i64) -> bool {
    var i = 0;
    while i < lw.esc_bound.len {
        if lw.esc_bound[i] == sym { return true; }
        i += 1;
    }
    return false;
}

fn esc_mark(cx: Cx&, lw: LW&, escapes: i64[>..]&, sig_param0: i64, sig_paramn: i64, sym: i64) {
    if esc_contains_bound(lw, sym) { return; }
    var i = 0;
    while i < sig_paramn {
        if cx.params[sig_param0 + i].name == sym {
            escapes[i] = 1;
        }
        i += 1;
    }
}

recursive fn esc_walk_block(cx: Cx&, lw: LW&, blk: i64, sig_param0: i64, sig_paramn: i64, escapes: i64[>..]&, mode: i64, tail_return: bool) {
    let saved = lw.esc_bound.len;
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        esc_walk_stmt(cx, lw, cur, sig_param0, sig_paramn, escapes, mode);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 {
        var m = mode;
        if tail_return { m = 1; }
        esc_walk_expr(cx, lw, fe, sig_param0, sig_paramn, escapes, m);
    }
    while lw.esc_bound.len > saved { lw.esc_bound.pop(); }
}

recursive fn esc_walk_stmt(cx: Cx&, lw: LW&, stmt: i64, sig_param0: i64, sig_paramn: i64, escapes: i64[>..]&, _mode: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        esc_walk_expr(cx, lw, s.d, sig_param0, sig_paramn, escapes, 1);
        var binders: i64[>..] = [];
        mlir_collect_binder_syms(cx, s.b, binders);
        var bi = 0;
        while bi < binders.len {
            lw.esc_bound.push(binders[bi]);
            bi += 1;
        }
    } else if s.kind == ST_ASSIGN {
        esc_walk_expr(cx, lw, s.c, sig_param0, sig_paramn, escapes, 1);
        esc_walk_expr(cx, lw, s.a, sig_param0, sig_paramn, escapes, 0);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { esc_walk_expr(cx, lw, s.a, sig_param0, sig_paramn, escapes, 1); }
    } else if s.kind == ST_EXPR {
        esc_walk_expr(cx, lw, s.a, sig_param0, sig_paramn, escapes, 0);
    }
}

recursive fn esc_walk_expr(cx: Cx&, lw: LW&, e: i64, sig_param0: i64, sig_paramn: i64, escapes: i64[>..]&, mode: i64) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_IDENT {
        if mode == 1 {
            esc_mark(cx, lw, escapes, sig_param0, sig_paramn, x.a);
        }
        return;
    }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { esc_walk_expr(cx, lw, part.expr, sig_param0, sig_paramn, escapes, 0); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            esc_walk_expr(cx, lw, cx.kids[cur].v, sig_param0, sig_paramn, escapes, 1);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        let saved = lw.esc_bound.len;
        var i = x.a;
        while i < x.a + x.b {
            lw.esc_bound.push(cx.params[i].name);
            i += 1;
        }
        if x.e >= 0 {
            esc_walk_expr(cx, lw, x.e, sig_param0, sig_paramn, escapes, 1);
        } else if x.d >= 0 {
            esc_walk_block(cx, lw, x.d, sig_param0, sig_paramn, escapes, 1, false);
        }
        while lw.esc_bound.len > saved { lw.esc_bound.pop(); }
        return;
    }
    if k == EK_IF {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode);
        esc_walk_block(cx, lw, x.b, sig_param0, sig_paramn, escapes, mode, false);
        if x.c >= 0 { esc_walk_expr(cx, lw, x.c, sig_param0, sig_paramn, escapes, mode); }
        return;
    }
    if k == EK_MATCH {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            let saved = lw.esc_bound.len;
            mlir_collect_binder_syms(cx, arm.pattern, lw.esc_bound);
            if arm.guard_expr >= 0 {
                esc_walk_expr(cx, lw, arm.guard_expr, sig_param0, sig_paramn, escapes, mode);
            }
            esc_walk_expr(cx, lw, arm.expr, sig_param0, sig_paramn, escapes, mode);
            while lw.esc_bound.len > saved { lw.esc_bound.pop(); }
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode);
        esc_walk_block(cx, lw, x.b, sig_param0, sig_paramn, escapes, mode, false);
        return;
    }
    if k == EK_FOR {
        esc_walk_expr(cx, lw, x.b, sig_param0, sig_paramn, escapes, mode);
        let saved = lw.esc_bound.len;
        mlir_collect_binder_syms(cx, x.a, lw.esc_bound);
        esc_walk_block(cx, lw, x.c, sig_param0, sig_paramn, escapes, mode, false);
        while lw.esc_bound.len > saved { lw.esc_bound.pop(); }
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        esc_walk_block(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode, false);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode);
        return;
    }
    if k == EK_CALL {
        let cal = cx.exprs[x.a];
        if cal.kind == EK_IDENT {
            let fesc_idx = lw_fesc_for(cx, lw, cal.a);
            if fesc_idx >= 0 {
                let fesc = cx.fesc[fesc_idx];
                var cur = x.kid0;
                var ai = 0;
                while cur >= 0 {
                    var esc = 1;
                    if ai < fesc.parn {
                        var pc = fesc.par0;
                        var steps = ai;
                        while steps > 0 && pc >= 0 {
                            pc = cx.kids[pc].next;
                            steps -= 1;
                        }
                        if pc >= 0 { esc = cx.kids[pc].v; }
                    }
                    var m = mode;
                    if esc == 1 { m = 1; }
                    else { m = 0; }
                    esc_walk_expr(cx, lw, cx.callargs[cur].expr, sig_param0, sig_paramn, escapes, m);
                    cur = cx.callargs[cur].next;
                    ai += 1;
                }
                return;
            }
            if mode == 1 {
                esc_mark(cx, lw, escapes, sig_param0, sig_paramn, cal.a);
            }
            var cur2 = x.kid0;
            while cur2 >= 0 {
                esc_walk_expr(cx, lw, cx.callargs[cur2].expr, sig_param0, sig_paramn, escapes, 1);
                cur2 = cx.callargs[cur2].next;
            }
            return;
        }
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, 1);
        var cur3 = x.kid0;
        while cur3 >= 0 {
            esc_walk_expr(cx, lw, cx.callargs[cur3].expr, sig_param0, sig_paramn, escapes, 1);
            cur3 = cx.callargs[cur3].next;
        }
        return;
    }
    if k == EK_INDEX {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode);
        esc_walk_expr(cx, lw, x.b, sig_param0, sig_paramn, escapes, mode);
        return;
    }
    if k == EK_SLICERANGE {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode);
        esc_walk_expr(cx, lw, x.b, sig_param0, sig_paramn, escapes, mode);
        esc_walk_expr(cx, lw, x.c, sig_param0, sig_paramn, escapes, mode);
        return;
    }
    if k == EK_MEMBER {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, mode);
        return;
    }
    if k == EK_WITH {
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, 1);
        var cur = x.kid0;
        while cur >= 0 {
            esc_walk_expr(cx, lw, cx.finits[cur].value, sig_param0, sig_paramn, escapes, 1);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            esc_walk_expr(cx, lw, cx.finits[cur].value, sig_param0, sig_paramn, escapes, 1);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        esc_walk_expr(cx, lw, x.b, sig_param0, sig_paramn, escapes, mode);
        return;
    }
    if k == EK_BINOP {
        esc_walk_expr(cx, lw, x.b, sig_param0, sig_paramn, escapes, 1);
        esc_walk_expr(cx, lw, x.c, sig_param0, sig_paramn, escapes, 1);
        return;
    }
    if k == EK_ASSIGN {
        esc_walk_expr(cx, lw, x.c, sig_param0, sig_paramn, escapes, 1);
        esc_walk_expr(cx, lw, x.a, sig_param0, sig_paramn, escapes, 0);
        return;
    }
}

fn param_escape_map(cx: Cx&, lw: LW&) {
    var fn_sigs: i64[>..] = [];
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            if d.rhs == RHS_FUNCTION {
                var found = false;
                var fi = 0;
                while fi < cx.fesc.len {
                    if cx.fesc[fi].sym == d.name { found = true; }
                    fi += 1;
                }
                if !found {
                    cx.fesc.push(Fesc { sym: d.name, par0: -1, parn: cx.sigs[d.a].paramn });
                    var pc = -1;
                    var pt = -1;
                    var pi = 0;
                    while pi < cx.sigs[d.a].paramn {
                        kid_add(cx, pc, pt, 0);
                        pi += 1;
                    }
                    cx.fesc[cx.fesc.len - 1].par0 = pc;
                }
                fn_sigs.push(item.a);
            } else if d.rhs == RHS_EXTERN {
                var ehead = -1;
                var etail = -1;
                var pi = 0;
                while pi < cx.sigs[d.c].paramn {
                    kid_add(cx, ehead, etail, 1);
                    pi += 1;
                }
                cx.fesc.push(Fesc { sym: d.name, par0: ehead, parn: cx.sigs[d.c].paramn });
            }
        }
        ii += 1;
    }
    var iter = 0;
    while iter <= fn_sigs.len {
        var changed = false;
        var fi = 0;
        while fi < fn_sigs.len {
            let d = cx.decls[fn_sigs[fi]];
            let sig = cx.sigs[d.a];
            var escapes: i64[>..] = [];
            var pi = 0;
            while pi < sig.paramn { escapes.push(0); pi += 1; }
            lw.esc_bound.clear();
            esc_walk_block(cx, lw, d.d, sig.param0, sig.paramn, escapes, 0, true);
            let fidx = lw_fesc_for(cx, lw, d.name);
            if fidx >= 0 {
                var pc2 = cx.fesc[fidx].par0;
                var ei = 0;
                while ei < escapes.len && pc2 >= 0 {
                    if escapes[ei] == 1 && cx.kids[pc2].v == 0 {
                        cx.kids[pc2].v = 1;
                        changed = true;
                    }
                    pc2 = cx.kids[pc2].next;
                    ei += 1;
                }
            }
            fi += 1;
        }
        if !changed { break; }
        iter += 1;
    }
}

// ---- identifier occurrence counting ----

fn count_one(lw: LW&, sym: i64) {
    var cur = 0;
    let g = lw.ident_counts.get(sym);
    if g { cur = g; }
    lw.ident_counts.insert(sym, cur + 1);
}

recursive fn count_idents_stmt(cx: Cx&, lw: LW&, stmt: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        count_idents_expr(cx, lw, s.d);
    } else if s.kind == ST_ASSIGN {
        count_idents_expr(cx, lw, s.a);
        count_idents_expr(cx, lw, s.c);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { count_idents_expr(cx, lw, s.a); }
    } else if s.kind == ST_EXPR {
        count_idents_expr(cx, lw, s.a);
    }
}

fn count_idents_block(cx: Cx&, lw: LW&, blk: i64) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        count_idents_stmt(cx, lw, cur);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { count_idents_expr(cx, lw, fe); }
}

recursive fn count_idents_expr(cx: Cx&, lw: LW&, e: i64) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_IDENT {
        count_one(lw, x.a);
        return;
    }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { count_idents_expr(cx, lw, part.expr); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            count_idents_expr(cx, lw, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        if x.e >= 0 {
            count_idents_expr(cx, lw, x.e);
        } else if x.d >= 0 {
            count_idents_block(cx, lw, x.d);
        }
        return;
    }
    if k == EK_IF {
        count_idents_expr(cx, lw, x.a);
        count_idents_block(cx, lw, x.b);
        if x.c >= 0 { count_idents_expr(cx, lw, x.c); }
        return;
    }
    if k == EK_MATCH {
        count_idents_expr(cx, lw, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            if arm.guard_expr >= 0 { count_idents_expr(cx, lw, arm.guard_expr); }
            count_idents_expr(cx, lw, arm.expr);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        count_idents_expr(cx, lw, x.a);
        count_idents_block(cx, lw, x.b);
        return;
    }
    if k == EK_FOR {
        count_idents_expr(cx, lw, x.b);
        count_idents_block(cx, lw, x.c);
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        count_idents_block(cx, lw, x.a);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        count_idents_expr(cx, lw, x.a);
        return;
    }
    if k == EK_CALL {
        count_idents_expr(cx, lw, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            count_idents_expr(cx, lw, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if k == EK_INDEX {
        count_idents_expr(cx, lw, x.a);
        count_idents_expr(cx, lw, x.b);
        return;
    }
    if k == EK_SLICERANGE {
        count_idents_expr(cx, lw, x.a);
        count_idents_expr(cx, lw, x.b);
        count_idents_expr(cx, lw, x.c);
        return;
    }
    if k == EK_MEMBER {
        count_idents_expr(cx, lw, x.a);
        return;
    }
    if k == EK_WITH {
        count_idents_expr(cx, lw, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            count_idents_expr(cx, lw, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            count_idents_expr(cx, lw, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        count_idents_expr(cx, lw, x.b);
        return;
    }
    if k == EK_BINOP {
        count_idents_expr(cx, lw, x.b);
        count_idents_expr(cx, lw, x.c);
        return;
    }
    if k == EK_ASSIGN {
        count_idents_expr(cx, lw, x.a);
        count_idents_expr(cx, lw, x.c);
        return;
    }
}
