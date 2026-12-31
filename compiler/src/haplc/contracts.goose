// Contract analysis tiers 0-1 (+ Tier-3 SMT translation), ported
// from contracts.rs at 31fdee4. Tier 0: malformed detection.
// Tier 1: constant propagation + interval analysis; every clause
// site is proven/disproven/unknown — unknown is NEVER proven
// (warning + runtime check under check-unknown policy).
// Tier-3 SMT translation + execution (via the G5 spawn shim;
// solver absence/failure preserves UNKNOWN, never proven).
// Sites append to cx.sites for the backend (G4).
// Pipeline order: contracts run on the AST before HLIR (as in Rust).

import std;
import os;
import cx;
import loader;
import spawn;
import diag;
import ty;
import lexer;
import math;

const TRI_TRUE:    i64 = 0;
const TRI_FALSE:   i64 = 1;
const TRI_UNKNOWN: i64 = 2;

const SMT_ENSURES: i64 = 0;
const SMT_CALL:    i64 = 1;
const SMT_MAKE:    i64 = 2;

struct Interval {
    lo:     f64  = 0.0,
    hi:     f64  = 0.0,
    has_i:  bool = false,
    ival:   i64  = 0,
    has_f:  bool = false,
    fval:   f64  = 0.0,
    has_ex: bool = false,
    excl:   f64  = 0.0,
}

root struct SmtTr {
    decls:      StrRef[>..]               = [],
    facts:      StrRef[>..]               = [],
    vars:       dictionary<i64, StrRef>   = dictionary<i64, StrRef> {},
    kinds:      dictionary<i64, bool>     = dictionary<i64, bool> {},
    len_vars:   dictionary<i64, StrRef>   = dictionary<i64, StrRef> {},
    counter:    i64                       = 0,
    caller_ivs: dictionary<i64, Interval> = dictionary<i64, Interval> {},
    callee_ivs: dictionary<i64, Interval> = dictionary<i64, Interval> {},
}

root struct CP {
    smt_enabled:   bool                 = false,
    cur_req_head:  i64                  = -1,
    cur_req_n:     i64                  = 0,
    decls_by_name: dictionary<i64, i64> = dictionary<i64, i64> {},
    bind_syms:     i64[>..]             = [],
    seen_syms2:    i64[>..]             = [],
    ret_files:     i64[>..]             = [],
    ret_starts:    i64[>..]             = [],
    ret_ends:      i64[>..]             = [],
    ret_has:       bool[>..]            = [],
    ret_ivs:       Interval[>..]        = [],
    env_syms:      i64[>..]             = [],
    env_log_syms:  i64[>..]             = [],
    env_log_ivs:   Interval[>..]        = [],
    env_log_had:   bool[>..]            = [],
    env_ivs:       Interval[>..]        = [],
}

fn f64_inf() -> f64 { return 1.0 / 0.0; }
fn f64_ninf() -> f64 { return -1.0 / 0.0; }
fn f64_is_finite(x: f64) -> bool {
    if x != x { return false; }
    let inf = f64_inf();
    return x != inf && x != -inf;
}
fn f64_abs(x: f64) -> f64 {
    if x < 0.0 { return -x; }
    return x;
}
fn i64_to_f64(v: i64) -> f64 { return v as f64; }

fn iv_top() -> Interval {
    var iv = Interval {};
    iv.lo = f64_ninf();
    iv.hi = f64_inf();
    return iv;
}

fn iv_int(v: i64) -> Interval {
    var iv = Interval {};
    let f = i64_to_f64(v);
    iv.lo = f;
    iv.hi = f;
    iv.has_i = true;
    iv.ival = v;
    iv.has_f = true;
    iv.fval = f;
    return iv;
}

fn iv_float(v: f64) -> Interval {
    var iv = Interval {};
    iv.lo = v;
    iv.hi = v;
    iv.has_f = true;
    iv.fval = v;
    return iv;
}

fn iv_range(lo: f64, hi: f64) -> Interval {
    var iv = Interval {};
    iv.lo = lo;
    iv.hi = hi;
    return iv;
}

fn iv_const_f64(iv: Interval) -> f64, bool {
    if iv.has_f { return iv.fval, true; }
    if iv.has_i { return i64_to_f64(iv.ival), true; }
    return 0.0, false;
}

fn iv_proven_nonzero(iv: Interval) -> bool {
    let c, ok = iv_const_f64(iv);
    if ok { return c != 0.0; }
    if iv.lo > 0.0 || iv.hi < 0.0 { return true; }
    return iv.has_ex && iv.excl == 0.0;
}

fn tri_state(t: i64) -> i64 {
    if t == TRI_TRUE { return CS_PROVEN; }
    if t == TRI_FALSE { return CS_DISPROVEN; }
    return CS_UNKNOWN;
}

// Checked i64 arithmetic mirroring Rust checked_* (None on overflow).
fn chk_add(a: i64, b: i64) -> i64, bool {
    if (b > 0 && a > 9223372036854775807 - b) || (b < 0 && a < -9223372036854775807 - 1 - b) {
        return 0, false;
    }
    return a + b, true;
}

fn chk_sub(a: i64, b: i64) -> i64, bool {
    if (b < 0 && a > 9223372036854775807 + b) || (b > 0 && a < -9223372036854775807 - 1 + b) {
        return 0, false;
    }
    return a - b, true;
}

fn chk_mul(a: i64, b: i64) -> i64, bool {
    if a == 0 || b == 0 { return 0, true; }
    if a == -9223372036854775807 - 1 || b == -9223372036854775807 - 1 {
        if a == -1 && b == -9223372036854775807 - 1 { return 0, false; }
        if b == -1 && a == -9223372036854775807 - 1 { return 0, false; }
        if a == -9223372036854775807 - 1 || b == -9223372036854775807 - 1 {
            // only -1 * INT64_MIN fits the checks below via generic path
            if a != -1 && b != -1 { return 0, false; }
        }
    }
    if a > 0 {
        if b > 0 {
            if a > 9223372036854775807 / b { return 0, false; }
        } else {
            if b < (-9223372036854775807 - 1) / a { return 0, false; }
        }
    } else {
        if b > 0 {
            if a < (-9223372036854775807 - 1) / b { return 0, false; }
        } else {
            if a != 0 && b < 9223372036854775807 / a { return 0, false; }
        }
    }
    return a * b, true;
}

fn chk_div(a: i64, b: i64) -> i64, bool {
    if b == 0 { return 0, false; }
    if a == -9223372036854775807 - 1 && b == -1 { return 0, false; }
    return a / b, true;
}

fn chk_mod(a: i64, b: i64) -> i64, bool {
    if b == 0 { return 0, false; }
    if a == -9223372036854775807 - 1 && b == -1 { return 0, false; }
    return a % b, true;
}

recursive fn render_expr(cx: Cx&, e: i64, out: u8[>..]&) {
    let x = cx.exprs[e];
    if x.kind == EK_IDENT {
        out.append(sym_text(cx, x.a));
        return;
    }
    if x.kind == EK_INTLIT || x.kind == EK_FLOATLIT || x.kind == EK_CHARLIT {
        out.append(arena_slice(x.a, x.b));
        return;
    }
    if x.kind == EK_STRLIT {
        out.push('"');
        out.append(arena_slice(x.a, x.b));
        out.push('"');
        return;
    }
    if x.kind == EK_BOOLLIT {
        if x.a == 1 { out.append("true"); }
        else { out.append("false"); }
        return;
    }
    if x.kind == EK_BINOP {
        out.push('(');
        render_expr(cx, x.b, out);
        format(out, " ", binop_spelling(x.a), " ");
        render_expr(cx, x.c, out);
        out.push(')');
        return;
    }
    if x.kind == EK_UNOP {
        if x.a == UO_NEG { out.push('-'); }
        else { out.push('!'); }
        render_expr(cx, x.b, out);
        return;
    }
    if x.kind == EK_MEMBER {
        render_expr(cx, x.a, out);
        out.push('.');
        out.append(sym_text(cx, x.b));
        return;
    }
    if x.kind == EK_CALL {
        render_expr(cx, x.a, out);
        out.push('(');
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            render_expr(cx, cx.callargs[cur].expr, out);
            cur = cx.callargs[cur].next;
        }
        out.push(')');
        return;
    }
    if x.kind == EK_INTERP {
        out.append("\"…\"");
        return;
    }
    if x.kind == EK_TRY {
        render_expr(cx, x.a, out);
        out.push('?');
        return;
    }
    out.append("<expr>");
}

fn cp_diag(cx: Cx&, sev: i64, code: u8[:], msg: u8[:], file: i64, start: i64, end: i64, kind: u8[:], expr: i64, state: i64) {
    var rendered: u8[>..] = [];
    render_expr(cx, expr, rendered);
    let idx = diag_new(cx, sev, code, msg);
    diag_span(cx, idx, file, start, end);
    diag_contract(cx, idx, kind, rendered, state);
}

fn push_site(cx: Cx&, fn_name: u8[:], ty_name: u8[:], kind: u8[:], state: i64, file: i64, start: i64, end: i64, expr: i64) {
    let fo, fl = arena_put(fn_name);
    let to, tl = arena_put(ty_name);
    let ko, kl = arena_put(kind);
    cx.sites.push(SiteRec {
        fn_off:   fo, fn_len: fl, ty_off: to, ty_len: tl,
        kind_off: ko, kind_len: kl, state: state,
        file:     file, start: start, end: end, expr: expr,
    });
}

fn contract_kind_str(kind: i64) -> u8[:] {
    if kind == CK_REQUIRES { return "requires"; }
    if kind == CK_ENSURES { return "ensures"; }
    if kind == CK_INVARIANT { return "invariant"; }
    if kind == CK_ALLOCATION_FREE { return "allocation_free"; }
    if kind == CK_ALLOC_BUDGET { return "alloc_budget"; }
    if kind == CK_STACK_BUDGET { return "stack_budget"; }
    return "handle_budget";
}

fn env_get(env: dictionary<i64, Interval>&, sym: i64) -> Interval, bool {
    let got = env.get(sym);
    if got { return got, true; }
    return iv_top(), false;
}

recursive fn const_number(cx: Cx&, e: i64) -> f64, bool {
    let x = cx.exprs[e];
    if x.kind == EK_INTLIT {
        var cleaned: u8[>..] = [];
        let raw = arena_slice(x.a, x.b);
        for c in raw {
            if c != '_' { cleaned.push(c); }
        }
        let v, ok = parse_i128_lit(cleaned);
        if !ok { return 0.0, false; }
        return i64_to_f64(v), true;
    }
    if x.kind == EK_FLOATLIT {
        var cleaned: u8[>..] = [];
        let raw2 = arena_slice(x.a, x.b);
        for c in raw2 {
            if c != '_' { cleaned.push(c); }
        }
        return parse_flt(cleaned);
    }
    if x.kind == EK_UNOP && x.a == UO_NEG {
        let v, ok = const_number(cx, x.b);
        if !ok { return 0.0, false; }
        return -v, true;
    }
    return 0.0, false;
}

fn interval_binop(op: i64, l: Interval, r: Interval) -> Interval {
    if l.has_i && r.has_i {
        var v: i64 = 0;
        var ok = false;
        if op == BO_ADD { v, ok = chk_add(l.ival, r.ival); }
        else if op == BO_SUB { v, ok = chk_sub(l.ival, r.ival); }
        else if op == BO_MUL { v, ok = chk_mul(l.ival, r.ival); }
        else if op == BO_DIV { v, ok = chk_div(l.ival, r.ival); }
        else if op == BO_MOD { v, ok = chk_mod(l.ival, r.ival); }
        if ok { return iv_int(v); }
    }
    let lf, lok = iv_const_f64(l);
    let rf, rok = iv_const_f64(r);
    if lok && rok {
        var fv = 0.0;
        var fok = true;
        if op == BO_ADD { fv = lf + rf; }
        else if op == BO_SUB { fv = lf - rf; }
        else if op == BO_MUL { fv = lf * rf; }
        else if op == BO_DIV {
            if rf == 0.0 { fok = false; }
            else { fv = lf / rf; }
        }
        else if op == BO_MOD {
            if rf == 0.0 { fok = false; }
            else { fv = lf % rf; }
        } else { fok = false; }
        if fok && f64_is_finite(fv) { return iv_float(fv); }
    }
    if op == BO_ADD { return iv_range(l.lo + r.lo, l.hi + r.hi); }
    if op == BO_SUB { return iv_range(l.lo - r.hi, l.hi - r.lo); }
    if op == BO_MUL {
        if (l.lo == 0.0 && l.hi == 0.0) || (r.lo == 0.0 && r.hi == 0.0) {
            return iv_float(0.0);
        }
        var lo = f64_inf();
        var hi = f64_ninf();
        let vals = [l.lo * r.lo, l.lo * r.hi, l.hi * r.lo, l.hi * r.hi];
        var i = 0;
        while i < 4 {
            if vals[i] < lo { lo = vals[i]; }
            if vals[i] > hi { hi = vals[i]; }
            i += 1;
        }
        if lo != lo || hi != hi { return iv_top(); }
        return iv_range(lo, hi);
    }
    if op == BO_DIV {
        if !iv_proven_nonzero(r) || r.lo == f64_ninf() || r.hi == f64_inf() {
            return iv_top();
        }
        var lo2 = f64_inf();
        var hi2 = f64_ninf();
        let vals2 = [l.lo / r.lo, l.lo / r.hi, l.hi / r.lo, l.hi / r.hi];
        var i2 = 0;
        while i2 < 4 {
            if vals2[i2] < lo2 { lo2 = vals2[i2]; }
            if vals2[i2] > hi2 { hi2 = vals2[i2]; }
            i2 += 1;
        }
        if lo2 != lo2 || hi2 != hi2 { return iv_top(); }
        return iv_range(lo2, hi2);
    }
    return iv_top();
}

fn tri_compare(op: i64, l: Interval, r: Interval) -> i64 {
    let eps = 0.000000001;
    let lf, lok = iv_const_f64(l);
    let rf, rok = iv_const_f64(r);
    if lok && rok {
        let both_int = l.has_i && r.has_i;
        var eq = false;
        if both_int {
            eq = lf == rf;
        } else {
            eq = f64_abs(lf - rf) <= eps * (1.0 + f64_abs(lf) + f64_abs(rf));
        }
        if op == BO_EQ {
            if eq { return TRI_TRUE; }
            return TRI_FALSE;
        }
        if op == BO_NOTEQ {
            if eq { return TRI_FALSE; }
            return TRI_TRUE;
        }
        if op == BO_LT {
            if lf < rf && !eq { return TRI_TRUE; }
            if lf >= rf { return TRI_FALSE; }
            return TRI_UNKNOWN;
        }
        if op == BO_LTEQ {
            if lf < rf || eq { return TRI_TRUE; }
            return TRI_FALSE;
        }
        if op == BO_GT {
            if lf > rf && !eq { return TRI_TRUE; }
            if lf <= rf { return TRI_FALSE; }
            return TRI_UNKNOWN;
        }
        if op == BO_GTEQ {
            if lf > rf || eq { return TRI_TRUE; }
            return TRI_FALSE;
        }
        return TRI_UNKNOWN;
    }
    if op == BO_LT {
        if l.hi < r.lo { return TRI_TRUE; }
        if l.lo >= r.hi { return TRI_FALSE; }
        return TRI_UNKNOWN;
    }
    if op == BO_LTEQ {
        if l.hi <= r.lo { return TRI_TRUE; }
        if l.lo > r.hi { return TRI_FALSE; }
        return TRI_UNKNOWN;
    }
    if op == BO_GT {
        if l.lo > r.hi { return TRI_TRUE; }
        if l.hi <= r.lo { return TRI_FALSE; }
        return TRI_UNKNOWN;
    }
    if op == BO_GTEQ {
        if l.lo >= r.hi { return TRI_TRUE; }
        if l.hi < r.lo { return TRI_FALSE; }
        return TRI_UNKNOWN;
    }
    if op == BO_EQ {
        if l.hi < r.lo || r.hi < l.lo { return TRI_FALSE; }
        return TRI_UNKNOWN;
    }
    if op == BO_NOTEQ {
        if l.lo == l.hi && r.lo == r.hi && l.lo == r.lo { return TRI_FALSE; }
        if l.hi < r.lo || r.hi < l.lo { return TRI_TRUE; }
        return TRI_UNKNOWN;
    }
    return TRI_UNKNOWN;
}

recursive fn eval_interval(cx: Cx&, e: i64, env: dictionary<i64, Interval>&) -> Interval {
    let x = cx.exprs[e];
    if x.kind == EK_INTLIT {
        var cleaned: u8[>..] = [];
        let raw = arena_slice(x.a, x.b);
        for c in raw {
            if c != '_' { cleaned.push(c); }
        }
        let v, ok = parse_i128_lit(cleaned);
        if ok { return iv_int(v); }
        return iv_top();
    }
    if x.kind == EK_FLOATLIT {
        var cleaned: u8[>..] = [];
        let raw2 = arena_slice(x.a, x.b);
        for c in raw2 {
            if c != '_' { cleaned.push(c); }
        }
        let v2, ok2 = parse_flt(cleaned);
        if ok2 { return iv_float(v2); }
        return iv_top();
    }
    if x.kind == EK_IDENT {
        let iv, found = env_get(env, x.a);
        if found { return iv; }
        return iv_top();
    }
    if x.kind == EK_UNOP && x.a == UO_NEG {
        let v = eval_interval(cx, x.b, env);
        var out = Interval {};
        out.lo = -v.hi;
        out.hi = -v.lo;
        out.has_i = v.has_i;
        out.ival = -v.ival;
        out.has_f = v.has_f;
        out.fval = -v.fval;
        out.has_ex = v.has_ex;
        out.excl = -v.excl;
        return out;
    }
    if x.kind == EK_BINOP {
        let l = eval_interval(cx, x.b, env);
        let r = eval_interval(cx, x.c, env);
        return interval_binop(x.a, l, r);
    }
    if x.kind == EK_MEMBER {
        let nm = sym_text(cx, x.b);
        if nm == "length" {
            return iv_range(0.0, f64_inf());
        }
        let be = cx.exprs[x.a];
        if be.kind == EK_IDENT && sym_text(cx, be.a) == "old" {
            var found_iv = iv_top();
            var found = false;
            env.each() { k, v =>
                if sym_text(cx, k) == nm && !found {
                    found_iv = v;
                    found = true;
                }
            };
            if found { return found_iv; }
            return iv_top();
        }
        if nm == "raw" {
            return eval_interval(cx, x.a, env);
        }
        return iv_top();
    }
    if x.kind == EK_CALL {
        let cal = cx.exprs[x.a];
        if cal.kind == EK_MEMBER && sym_text(cx, cal.b) == "make" {
            if x.kidn > 0 {
                return eval_interval(cx, cx.callargs[x.kid0].expr, env);
            }
        }
        return iv_top();
    }
    if x.kind == EK_COMPTIME || x.kind == EK_TRY {
        return eval_interval(cx, x.a, env);
    }
    return iv_top();
}

recursive fn eval3(cx: Cx&, e: i64, env: dictionary<i64, Interval>&) -> i64 {
    let x = cx.exprs[e];
    if x.kind == EK_BOOLLIT {
        if x.a == 1 { return TRI_TRUE; }
        return TRI_FALSE;
    }
    if x.kind == EK_UNOP && x.a == UO_NOT {
        let t = eval3(cx, x.b, env);
        if t == TRI_TRUE { return TRI_FALSE; }
        if t == TRI_FALSE { return TRI_TRUE; }
        return TRI_UNKNOWN;
    }
    if x.kind == EK_BINOP {
        if x.a == BO_AND {
            let l = eval3(cx, x.b, env);
            let r = eval3(cx, x.c, env);
            if l == TRI_FALSE || r == TRI_FALSE { return TRI_FALSE; }
            if l == TRI_TRUE && r == TRI_TRUE { return TRI_TRUE; }
            return TRI_UNKNOWN;
        }
        if x.a == BO_OR {
            let l2 = eval3(cx, x.b, env);
            let r2 = eval3(cx, x.c, env);
            if l2 == TRI_TRUE || r2 == TRI_TRUE { return TRI_TRUE; }
            if l2 == TRI_FALSE && r2 == TRI_FALSE { return TRI_FALSE; }
            return TRI_UNKNOWN;
        }
        if x.a == BO_EQ || x.a == BO_NOTEQ || x.a == BO_LT || x.a == BO_LTEQ || x.a == BO_GT || x.a == BO_GTEQ {
            let l3 = eval_interval(cx, x.b, env);
            let r3 = eval_interval(cx, x.c, env);
            return tri_compare(x.a, l3, r3);
        }
        return TRI_UNKNOWN;
    }
    if x.kind == EK_IF {
        let ct = eval3(cx, x.a, env);
        if ct == TRI_TRUE {
            let fe = cx.blocks[x.b].final_expr;
            if fe >= 0 { return eval3(cx, fe, env); }
            return TRI_UNKNOWN;
        }
        if ct == TRI_FALSE {
            if x.c >= 0 { return eval3(cx, x.c, env); }
            return TRI_UNKNOWN;
        }
        return TRI_UNKNOWN;
    }
    return TRI_UNKNOWN;
}

recursive fn bounds_walk(cx: Cx&, e: i64, sym: i64, lo: f64&, hi: f64&, ex_has: bool&, ex_val: f64&) {
    let x = cx.exprs[e];
    if x.kind == EK_BINOP && x.a == BO_AND {
        bounds_walk(cx, x.b, sym, lo, hi, ex_has, ex_val);
        bounds_walk(cx, x.c, sym, lo, hi, ex_has, ex_val);
        return;
    }
    if x.kind != EK_BINOP { return; }
    var cval = 0.0;
    var flipped = false;
    var matched = false;
    let le = cx.exprs[x.b];
    let re = cx.exprs[x.c];
    let rc, rok = const_number(cx, x.c);
    if le.kind == EK_IDENT && le.a == sym && rok {
        cval = rc;
        matched = true;
    } else {
        let lc, lok = const_number(cx, x.b);
        if re.kind == EK_IDENT && re.a == sym && lok {
            cval = lc;
            flipped = true;
            matched = true;
        }
    }
    if !matched { return; }
    var op = x.a;
    if flipped {
        if op == BO_LT { op = BO_GT; }
        else if op == BO_LTEQ { op = BO_GTEQ; }
        else if op == BO_GT { op = BO_LT; }
        else if op == BO_GTEQ { op = BO_LTEQ; }
    }
    if op == BO_GT || op == BO_GTEQ {
        if cval > lo { lo = cval; }
    } else if op == BO_LT || op == BO_LTEQ {
        if cval < hi { hi = cval; }
    } else if op == BO_EQ {
        if cval > lo { lo = cval; }
        if cval < hi { hi = cval; }
    } else if op == BO_NOTEQ {
        ex_has = true;
        ex_val = cval;
    }
}

fn bounds_from_pred(cx: Cx&, e: i64, sym: i64) -> f64, f64, bool, f64 {
    var lo = f64_ninf();
    var hi = f64_inf();
    var ex_has = false;
    var ex_val = 0.0;
    bounds_walk(cx, e, sym, lo, hi, ex_has, ex_val);
    return lo, hi, ex_has, ex_val;
}

fn apply_requires_facts(cx: Cx&, c0: i64, cn: i64, env: dictionary<i64, Interval>&) {
    var keys: i64[>..] = [];
    env.each() { k, _v => keys.push(k); };
    var ci = c0;
    while ci < c0 + cn {
        let con = cx.contracts[ci];
        if con.kind == CK_REQUIRES {
            var ki = 0;
            while ki < keys.len {
                let v = keys[ki];
                let lo, hi, has_ex, ex = bounds_from_pred(cx, con.expr, v);
                let cur, found = env_get(env, v);
                if found {
                    var iv = cur;
                    if lo > iv.lo { iv.lo = lo; }
                    if hi < iv.hi { iv.hi = hi; }
                    if has_ex {
                        iv.has_ex = true;
                        iv.excl = ex;
                    }
                    env.insert(v, iv);
                }
                ki += 1;
            }
        }
        ci += 1;
    }
}

recursive fn param_interval(cx: Cx&, cp: CP&, te: i64) -> Interval {
    let t = cx.tys[te];
    if t.kind != TY_NAMED { return iv_top(); }
    let n = sym_text(cx, t.a);
    if n == "Int8" { return iv_range(-128.0, 127.0); }
    if n == "Int16" { return iv_range(-32768.0, 32767.0); }
    if n == "Int32" { return iv_range(-2147483648.0, 2147483647.0); }
    if n == "Int64" || n == "ISize" { return iv_range(-9.223372036854776e18, 9.223372036854776e18); }
    if n == "UInt8" { return iv_range(0.0, 255.0); }
    if n == "UInt16" { return iv_range(0.0, 65535.0); }
    if n == "UInt32" { return iv_range(0.0, 4294967295.0); }
    if n == "UInt64" || n == "UIntSize" { return iv_range(0.0, 1.8446744073709552e19); }
    if n == "Float32" || n == "Float64" { return iv_top(); }
    let decl_got = cp.decls_by_name.get(t.a);
    if decl_got {
        let d = cx.decls[decl_got];
        if d.rhs == RHS_OPAQUE {
            var iv = param_interval(cx, cp, d.a);
            var self_sym = sym_lookup(cx, "self");
            if self_sym < 0 { self_sym = t.a; }
            var cc = d.d;
            while cc < d.d + d.e {
                let con = cx.contracts[cc];
                if con.kind == CK_ENSURES || con.kind == CK_INVARIANT {
                    let lo, hi, has_ex, ex = bounds_from_pred(cx, con.expr, self_sym);
                    if lo > iv.lo { iv.lo = lo; }
                    if hi < iv.hi { iv.hi = hi; }
                    if has_ex {
                        iv.has_ex = true;
                        iv.excl = ex;
                    }
                    iv.has_i = false;
                    iv.has_f = false;
                }
                cc += 1;
            }
            return iv;
        }
    }
    return iv_top();
}

fn fn_param_env(cx: Cx&, cp: CP&, sig: i64) -> dictionary<i64, Interval> {
    var env: dictionary<i64, Interval> = dictionary<i64, Interval> {};
    let s = cx.sigs[sig];
    var i = s.param0;
    while i < s.param0 + s.paramn {
        let p = cx.params[i];
        var iv = iv_top();
        if p.ty >= 0 { iv = param_interval(cx, cp, p.ty); }
        env.insert(p.name, iv);
        i += 1;
    }
    return env;
}

recursive fn collect_binders_cp(cx: Cx&, cp: CP&, pat: i64) {
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        cp.bind_syms.push(p.a);
    } else if p.kind == PK_VARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            collect_binders_cp(cx, cp, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            collect_binders_cp(cx, cp, cx.patflds[cur].pat);
            cur = cx.patflds[cur].next;
        }
    } else if p.kind == PK_TUPLE || p.kind == PK_ARRAY || p.kind == PK_OR {
        var cur = p.kid0;
        while cur >= 0 {
            collect_binders_cp(cx, cp, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if p.kind == PK_RANGE {
        collect_binders_cp(cx, cp, p.a);
        collect_binders_cp(cx, cp, p.b);
    }
}

recursive fn tier0_walk(cx: Cx&, cp: CP&, e: i64, env: dictionary<i64, Interval>&, kind: i64, is_type: bool, malf_has: bool&, malf_off: i64&, malf_len: i64&) {
    if malf_has { return; }
    let x = cx.exprs[e];
    if x.kind == EK_CALL {
        let cal = cx.exprs[x.a];
        var is_make = false;
        if cal.kind == EK_MEMBER {
            let be = cx.exprs[cal.a];
            if sym_text(cx, cal.b) == "make" && be.kind == EK_IDENT { is_make = true; }
        }
        if !is_make {
            malf_has = true;
            let off, len = arena_put("function calls are not allowed in contract clauses (contracts must be pure and total; only Type.make is permitted in v1)");
            malf_off = off;
            malf_len = len;
            return;
        }
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        var cur = x.kid0;
        while cur >= 0 {
            tier0_walk(cx, cp, cx.callargs[cur].expr, env, kind, is_type, malf_has, malf_off, malf_len);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if x.kind == EK_ASSIGN {
        malf_has = true;
        let off, len = arena_put("assignment is not allowed in contract clauses");
        malf_off = off;
        malf_len = len;
        return;
    }
    if x.kind == EK_IDENT {
        let n = sym_text(cx, x.a);
        if n == "old" && kind != CK_ENSURES {
            malf_has = true;
            let off, len = arena_put("'old' is only available in 'ensures' clauses");
            malf_off = off;
            malf_len = len;
        } else if n == "result" && (kind != CK_ENSURES || is_type) {
            malf_has = true;
            let off, len = arena_put("'result' is only available in function 'ensures' clauses");
            malf_off = off;
            malf_len = len;
        }
        return;
    }
    if x.kind == EK_BINOP {
        if x.a == BO_DIV || x.a == BO_MOD {
            let div = eval_interval(cx, x.c, env);
            if !iv_proven_nonzero(div) {
                malf_has = true;
                let off, len = arena_put("division/modulo by a value that is not provably nonzero in a contract clause");
                malf_off = off;
                malf_len = len;
                return;
            }
        }
        tier0_walk(cx, cp, x.b, env, kind, is_type, malf_has, malf_off, malf_len);
        tier0_walk(cx, cp, x.c, env, kind, is_type, malf_has, malf_off, malf_len);
        return;
    }
    if x.kind == EK_UNOP {
        tier0_walk(cx, cp, x.b, env, kind, is_type, malf_has, malf_off, malf_len);
        return;
    }
    if x.kind == EK_MEMBER {
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        return;
    }
    if x.kind == EK_SLICERANGE {
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        tier0_walk(cx, cp, x.b, env, kind, is_type, malf_has, malf_off, malf_len);
        tier0_walk(cx, cp, x.c, env, kind, is_type, malf_has, malf_off, malf_len);
        return;
    }
    if x.kind == EK_INDEX {
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        tier0_walk(cx, cp, x.b, env, kind, is_type, malf_has, malf_off, malf_len);
        return;
    }
    if x.kind == EK_IF {
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        tier0_block(cx, cp, x.b, env, kind, is_type, malf_has, malf_off, malf_len);
        if x.c >= 0 {
            tier0_walk(cx, cp, x.c, env, kind, is_type, malf_has, malf_off, malf_len);
        }
        return;
    }
    if x.kind == EK_MATCH {
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            if arm.guard_expr >= 0 {
                tier0_walk(cx, cp, arm.guard_expr, env, kind, is_type, malf_has, malf_off, malf_len);
            }
            tier0_walk(cx, cp, arm.expr, env, kind, is_type, malf_has, malf_off, malf_len);
            cur = arm.next;
        }
        return;
    }
    if x.kind == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr {
                tier0_walk(cx, cp, part.expr, env, kind, is_type, malf_has, malf_off, malf_len);
            }
            cur = part.next;
        }
        return;
    }
    if x.kind == EK_TUPLE || x.kind == EK_ARRAY || x.kind == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            tier0_walk(cx, cp, cx.kids[cur].v, env, kind, is_type, malf_has, malf_off, malf_len);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if x.kind == EK_WITH {
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        var cur = x.kid0;
        while cur >= 0 {
            tier0_walk(cx, cp, cx.finits[cur].value, env, kind, is_type, malf_has, malf_off, malf_len);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if x.kind == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            tier0_walk(cx, cp, cx.finits[cur].value, env, kind, is_type, malf_has, malf_off, malf_len);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if x.kind == EK_TRY || x.kind == EK_COMPTIME {
        tier0_walk(cx, cp, x.a, env, kind, is_type, malf_has, malf_off, malf_len);
        return;
    }
}

recursive fn tier0_block(cx: Cx&, cp: CP&, blk: i64, env: dictionary<i64, Interval>&, kind: i64, is_type: bool, malf_has: bool&, malf_off: i64&, malf_len: i64&) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        let s = cx.stmts[cur];
        if s.kind == ST_EXPR {
            tier0_walk(cx, cp, s.a, env, kind, is_type, malf_has, malf_off, malf_len);
        } else if s.kind == ST_BIND {
            tier0_walk(cx, cp, s.d, env, kind, is_type, malf_has, malf_off, malf_len);
        } else if s.kind == ST_ASSIGN {
            tier0_walk(cx, cp, s.a, env, kind, is_type, malf_has, malf_off, malf_len);
            tier0_walk(cx, cp, s.c, env, kind, is_type, malf_has, malf_off, malf_len);
        } else if s.kind == ST_RETURN {
            if s.a >= 0 {
                tier0_walk(cx, cp, s.a, env, kind, is_type, malf_has, malf_off, malf_len);
            }
        }
        cur = s.next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 {
        tier0_walk(cx, cp, fe, env, kind, is_type, malf_has, malf_off, malf_len);
    }
}

fn tier0_clause(cx: Cx&, cp: CP&, cidx: i64, env: dictionary<i64, Interval>&, is_type: bool) {
    let con = cx.contracts[cidx];
    var has = false;
    var off = 0;
    var len = 0;
    tier0_walk(cx, cp, con.expr, env, con.kind, is_type, has, off, len);
    if has {
        var msg: u8[>..] = [];
        format(msg, "malformed ", contract_kind_str(con.kind), " clause: ", arena_slice(off, len));
        cp_diag(cx, SEV_ERROR, "HAPL_CONTRACT_MALFORMED", msg, con.file, con.start, con.end, contract_kind_str(con.kind), con.expr, CS_MALFORMED);
    }
}

fn tier0_decl(cx: Cx&, cp: CP&, decl: i64) {
    let d = cx.decls[decl];
    if d.rhs == RHS_FUNCTION {
        var env:     dictionary<i64, Interval> = fn_param_env(cx, cp, d.a);
        var req_env: dictionary<i64, Interval> = copy(env);
        var cc = d.b;
        while cc < d.b + d.c {
            let con = cx.contracts[cc];
            if con.kind == CK_ENSURES {
                var e2: dictionary<i64, Interval> = copy(env);
                apply_requires_facts(cx, d.b, d.c, e2);
                tier0_clause(cx, cp, cc, e2, false);
            } else {
                var e3: dictionary<i64, Interval> = copy(req_env);
                tier0_clause(cx, cp, cc, e3, false);
            }
            cc += 1;
        }
        return;
    }
    if d.rhs == RHS_OPAQUE || d.rhs == RHS_STRUCT || d.rhs == RHS_ENUM {
        var env: dictionary<i64, Interval> = dictionary<i64, Interval> {};
        let ss = sym_lookup(cx, "self");
        if ss >= 0 { env.insert(ss, iv_top()); }
        var cc = d.d;
        while cc < d.d + d.e {
            tier0_clause(cx, cp, cc, env, true);
            cc += 1;
        }
    }
}

recursive fn find_ident_in(cx: Cx&, cexpr: i64, word: u8[:]) -> i64 {
    let x = cx.exprs[cexpr];
    if x.kind == EK_IDENT && sym_text(cx, x.a) == word { return x.a; }
    if x.kind == EK_BINOP {
        let l = find_ident_in(cx, x.b, word);
        if l >= 0 { return l; }
        return find_ident_in(cx, x.c, word);
    }
    if x.kind == EK_UNOP { return find_ident_in(cx, x.b, word); }
    if x.kind == EK_MEMBER { return find_ident_in(cx, x.a, word); }
    if x.kind == EK_CALL {
        let c = find_ident_in(cx, x.a, word);
        if c >= 0 { return c; }
        var cur = x.kid0;
        while cur >= 0 {
            let r = find_ident_in(cx, cx.callargs[cur].expr, word);
            if r >= 0 { return r; }
            cur = cx.callargs[cur].next;
        }
    }
    return -1;
}

recursive fn env_put_logged(cp: CP&, env: dictionary<i64, Interval>&, sym: i64, iv: Interval) {
    let old, found = env_get(env, sym);
    cp.env_log_syms.push(sym);
    cp.env_log_ivs.push(old);
    cp.env_log_had.push(found);
    env.insert(sym, iv);
}

fn env_restore(cp: CP&, env: dictionary<i64, Interval>&, mark: i64) {
    while cp.env_log_syms.len > mark {
        let sym = cp.env_log_syms.pop();
        let old = cp.env_log_ivs.pop();
        let had = cp.env_log_had.pop();
        if had {
            env.insert(sym, old);
        } else {
            env.remove(sym);
        }
    }
}

recursive fn walk_block_scoped_cp(cx: Cx&, cp: CP&, blk: i64, env: dictionary<i64, Interval>&) {
    let mark = cp.env_log_syms.len;
    walk_block_cp(cx, cp, blk, env);
    env_restore(cp, env, mark);
}

recursive fn walk_block_cp(cx: Cx&, cp: CP&, blk: i64, env: dictionary<i64, Interval>&) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        let s = cx.stmts[cur];
        if s.kind == ST_BIND {
            walk_expr_cp(cx, cp, s.d, env);
            let iv = eval_interval(cx, s.d, env);
            cp.bind_syms.clear();
            collect_binders_cp(cx, cp, s.b);
            var bi = 0;
            while bi < cp.bind_syms.len {
                env_put_logged(cp, env, cp.bind_syms[bi], iv);
                bi += 1;
            }
            cp.bind_syms.clear();
        } else if s.kind == ST_ASSIGN {
            walk_expr_cp(cx, cp, s.a, env);
            walk_expr_cp(cx, cp, s.c, env);
            if s.b == AO_EQ {
                let te = cx.exprs[s.a];
                if te.kind == EK_IDENT {
                    let iv2 = eval_interval(cx, s.c, env);
                    env_put_logged(cp, env, te.a, iv2);
                }
            }
        } else if s.kind == ST_RETURN {
            if s.a >= 0 { walk_expr_cp(cx, cp, s.a, env); }
        } else if s.kind == ST_EXPR {
            walk_expr_cp(cx, cp, s.a, env);
        }
        cur = s.next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { walk_expr_cp(cx, cp, fe, env); }
}

recursive fn walk_expr_cp(cx: Cx&, cp: CP&, e: i64, env: dictionary<i64, Interval>&) {
    let x = cx.exprs[e];
    if x.kind == EK_CALL {
        walk_expr_cp(cx, cp, x.a, env);
        var cur = x.kid0;
        while cur >= 0 {
            walk_expr_cp(cx, cp, cx.callargs[cur].expr, env);
            cur = cx.callargs[cur].next;
        }
        classify_call(cx, cp, e, env);
        return;
    }
    if x.kind == EK_BINOP {
        walk_expr_cp(cx, cp, x.b, env);
        walk_expr_cp(cx, cp, x.c, env);
        return;
    }
    if x.kind == EK_UNOP {
        walk_expr_cp(cx, cp, x.b, env);
        return;
    }
    if x.kind == EK_MEMBER {
        walk_expr_cp(cx, cp, x.a, env);
        return;
    }
    if x.kind == EK_INDEX {
        walk_expr_cp(cx, cp, x.a, env);
        walk_expr_cp(cx, cp, x.b, env);
        return;
    }
    if x.kind == EK_SLICERANGE {
        walk_expr_cp(cx, cp, x.a, env);
        walk_expr_cp(cx, cp, x.b, env);
        walk_expr_cp(cx, cp, x.c, env);
        return;
    }
    if x.kind == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { walk_expr_cp(cx, cp, part.expr, env); }
            cur = part.next;
        }
        return;
    }
    if x.kind == EK_TUPLE || x.kind == EK_ARRAY || x.kind == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            walk_expr_cp(cx, cp, cx.kids[cur].v, env);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if x.kind == EK_LAMBDA {
        let mark = cp.env_log_syms.len;
        var i = x.a;
        while i < x.a + x.b {
            let p = cx.params[i];
            var iv = iv_top();
            if p.ty >= 0 { iv = param_interval(cx, cp, p.ty); }
            env_put_logged(cp, env, p.name, iv);
            i += 1;
        }
        if x.e >= 0 {
            walk_expr_cp(cx, cp, x.e, env);
        } else if x.d >= 0 {
            walk_block_cp(cx, cp, x.d, env);
        }
        env_restore(cp, env, mark);
        return;
    }
    if x.kind == EK_IF {
        walk_expr_cp(cx, cp, x.a, env);
        walk_block_scoped_cp(cx, cp, x.b, env);
        if x.c >= 0 { walk_expr_cp(cx, cp, x.c, env); }
        return;
    }
    if x.kind == EK_MATCH {
        walk_expr_cp(cx, cp, x.a, env);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            let mark = cp.env_log_syms.len;
            if arm.guard_expr >= 0 {
                walk_expr_cp(cx, cp, arm.guard_expr, env);
                env_restore(cp, env, mark);
            }
            walk_expr_cp(cx, cp, arm.expr, env);
            env_restore(cp, env, mark);
            cur = arm.next;
        }
        return;
    }
    if x.kind == EK_WHILE {
        walk_expr_cp(cx, cp, x.a, env);
        walk_block_scoped_cp(cx, cp, x.b, env);
        return;
    }
    if x.kind == EK_FOR {
        walk_expr_cp(cx, cp, x.b, env);
        walk_block_scoped_cp(cx, cp, x.c, env);
        return;
    }
    if x.kind == EK_REGION || x.kind == EK_UNSAFE || x.kind == EK_BLOCK {
        walk_block_scoped_cp(cx, cp, x.a, env);
        return;
    }
    if x.kind == EK_COMPTIME || x.kind == EK_TRY {
        walk_expr_cp(cx, cp, x.a, env);
        return;
    }
    if x.kind == EK_WITH {
        walk_expr_cp(cx, cp, x.a, env);
        var cur = x.kid0;
        while cur >= 0 {
            walk_expr_cp(cx, cp, cx.finits[cur].value, env);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if x.kind == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            walk_expr_cp(cx, cp, cx.finits[cur].value, env);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if x.kind == EK_ASSIGN {
        walk_expr_cp(cx, cp, x.a, env);
        walk_expr_cp(cx, cp, x.c, env);
        return;
    }
}

fn classify_call(cx: Cx&, cp: CP&, call: i64, env: dictionary<i64, Interval>&) {
    let x = cx.exprs[call];
    let cal = cx.exprs[x.a];
    // Type.make(x): type invariant at this construction.
    if cal.kind == EK_MEMBER {
        let be = cx.exprs[cal.a];
        if sym_text(cx, cal.b) == "make" && be.kind == EK_IDENT {
            let decl_got = cp.decls_by_name.get(be.a);
            if decl_got {
                let d = cx.decls[decl_got];
                if d.rhs == RHS_OPAQUE && x.kidn > 0 {
                    let a0e = cx.callargs[x.kid0].expr;
                    let arg_iv = eval_interval(cx, a0e, env);
                    var cc = d.d;
                    while cc < d.d + d.e {
                        let con = cx.contracts[cc];
                        if con.kind == CK_ENSURES || con.kind == CK_INVARIANT {
                            var cenv: dictionary<i64, Interval> = dictionary<i64, Interval> {};
                            let ss = find_ident_in(cx, con.expr, "self");
                            if ss >= 0 { cenv.insert(ss, arg_iv); }
                            var tri = eval3(cx, con.expr, cenv);
                            if tri == TRI_UNKNOWN && cp.smt_enabled {
                                var cp_syms:  i64[>..]      = [];
                                var cp_ivs:   Interval[>..] = [];
                                var cp_exprs: i64[>..]      = [];
                                var cp_has:   bool[>..]     = [];
                                var self_key = ss;
                                if self_key < 0 { self_key = 0; }
                                cp_syms.push(self_key);
                                cp_ivs.push(arg_iv);
                                cp_exprs.push(a0e);
                                cp_has.push(true);
                                let r, rok = try_smt(cx, cp, con.expr, cenv, cp_syms, cp_ivs, cp_exprs, cp_has, -1, 0, SMT_MAKE);
                                if rok { tri = r; }
                            }
                            push_site(cx, "", sym_text(cx, be.a), contract_kind_str(con.kind), tri_state(tri), con.file, con.start, con.end, con.expr);
                            if tri == TRI_FALSE {
                                var msg: u8[>..] = [];
                                format(msg, "type invariant of '", sym_text(cx, be.a), "' is disproven at this construction");
                                cp_diag(cx, SEV_ERROR, "HAPL_CONTRACT_DISPROVEN", msg, x.file, x.start, x.end, contract_kind_str(con.kind), con.expr, CS_DISPROVEN);
                            } else if tri == TRI_UNKNOWN {
                                var msg2: u8[>..] = [];
                                format(msg2, "type invariant of '", sym_text(cx, be.a), "' could not be proven here; a runtime check will be emitted (policy: check-unknown)");
                                cp_diag(cx, SEV_WARNING, "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK", msg2, x.file, x.start, x.end, contract_kind_str(con.kind), con.expr, CS_UNKNOWN);
                            }
                        }
                        cc += 1;
                    }
                }
            }
            return;
        }
        return;
    }
    // Function call: requires at this call site.
    if cal.kind == EK_IDENT {
        let decl_got2 = cp.decls_by_name.get(cal.a);
        if decl_got2 {
            let d2 = cx.decls[decl_got2];
            if d2.rhs == RHS_FUNCTION {
                var has_req = false;
                var cc = d2.b;
                while cc < d2.b + d2.c {
                    if cx.contracts[cc].kind == CK_REQUIRES { has_req = true; }
                    cc += 1;
                }
                if !has_req { return; }
                let sig = cx.sigs[d2.a];
                var cenv: dictionary<i64, Interval> = dictionary<i64, Interval> {};
                var pi = sig.param0;
                var ai = 0;
                while pi < sig.param0 + sig.paramn {
                    var iv = iv_top();
                    if ai < x.kidn {
                        iv = eval_interval(cx, arg_expr_at(cx, x.kid0, ai), env);
                    }
                    cenv.insert(cx.params[pi].name, iv);
                    pi += 1;
                    ai += 1;
                }
                var cc2 = d2.b;
                while cc2 < d2.b + d2.c {
                    let con2 = cx.contracts[cc2];
                    if con2.kind == CK_REQUIRES {
                        var tri2 = eval3(cx, con2.expr, cenv);
                        if tri2 == TRI_UNKNOWN && cp.smt_enabled {
                            var cp_syms:  i64[>..]      = [];
                            var cp_ivs:   Interval[>..] = [];
                            var cp_exprs: i64[>..]      = [];
                            var cp_has:   bool[>..]     = [];
                            var pj = sig.param0;
                            var aj = 0;
                            while pj < sig.param0 + sig.paramn {
                                let ivv, _found = env_get(cenv, cx.params[pj].name);
                                cp_syms.push(cx.params[pj].name);
                                cp_ivs.push(ivv);
                                if aj < x.kidn {
                                    cp_exprs.push(arg_expr_at(cx, x.kid0, aj));
                                    cp_has.push(true);
                                } else {
                                    cp_exprs.push(-1);
                                    cp_has.push(false);
                                }
                                pj += 1;
                                aj += 1;
                            }
                            let r2, rok2 = try_smt(cx, cp, con2.expr, cenv, cp_syms, cp_ivs, cp_exprs, cp_has, cp.cur_req_head, cp.cur_req_n, SMT_CALL);
                            if rok2 { tri2 = r2; }
                        }
                        push_site(cx, sym_text(cx, cal.a), "", "requires", tri_state(tri2), con2.file, con2.start, con2.end, con2.expr);
                        if tri2 == TRI_FALSE {
                            var msg: u8[>..] = [];
                            format(msg, "'requires' clause of '", sym_text(cx, cal.a), "' is disproven at this call");
                            cp_diag(cx, SEV_ERROR, "HAPL_CONTRACT_DISPROVEN", msg, x.file, x.start, x.end, "requires", con2.expr, CS_DISPROVEN);
                        } else if tri2 == TRI_UNKNOWN {
                            var msg2: u8[>..] = [];
                            format(msg2, "'requires' clause of '", sym_text(cx, cal.a), "' could not be proven at this call; a runtime check will be emitted (policy: check-unknown)");
                            cp_diag(cx, SEV_WARNING, "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK", msg2, x.file, x.start, x.end, "requires", con2.expr, CS_UNKNOWN);
                        }
                    }
                    cc2 += 1;
                }
            }
        }
    }
}

fn env_stack_lookup(cp: CP&, sym: i64) -> Interval, bool {
    var i = cp.env_syms.len - 1;
    while i >= 0 {
        if cp.env_syms[i] == sym { return cp.env_ivs[i], true; }
        i -= 1;
    }
    return iv_top(), false;
}

fn env_stack_pop_to(cp: CP&, saved: i64) {
    while cp.env_syms.len > saved {
        cp.env_syms.pop();
        cp.env_ivs.pop();
    }
}

recursive fn eval_interval_st(cx: Cx&, cp: CP&, e: i64) -> Interval {
    let x = cx.exprs[e];
    if x.kind == EK_IDENT {
        let iv, found = env_stack_lookup(cp, x.a);
        if found { return iv; }
        return iv_top();
    }
    if x.kind == EK_BINOP {
        let l = eval_interval_st(cx, cp, x.b);
        let r = eval_interval_st(cx, cp, x.c);
        return interval_binop(x.a, l, r);
    }
    if x.kind == EK_UNOP && x.a == UO_NEG {
        let v = eval_interval_st(cx, cp, x.b);
        var out = Interval {};
        out.lo = -v.hi;
        out.hi = -v.lo;
        out.has_i = v.has_i;
        out.ival = -v.ival;
        out.has_f = v.has_f;
        out.fval = -v.fval;
        out.has_ex = v.has_ex;
        out.excl = -v.excl;
        return out;
    }
    if x.kind == EK_MEMBER {
        let nm = sym_text(cx, x.b);
        if nm == "length" {
            return iv_range(0.0, f64_inf());
        }
        let be = cx.exprs[x.a];
        if be.kind == EK_IDENT && sym_text(cx, be.a) == "old" {
            var i = cp.env_syms.len - 1;
            while i >= 0 {
                if sym_text(cx, cp.env_syms[i]) == nm {
                    return cp.env_ivs[i];
                }
                i -= 1;
            }
            return iv_top();
        }
        if nm == "raw" {
            return eval_interval_st(cx, cp, x.a);
        }
        return iv_top();
    }
    if x.kind == EK_CALL {
        let cal = cx.exprs[x.a];
        if cal.kind == EK_MEMBER && sym_text(cx, cal.b) == "make" {
            if x.kidn > 0 {
                return eval_interval_st(cx, cp, cx.callargs[x.kid0].expr);
            }
        }
        return iv_top();
    }
    if x.kind == EK_COMPTIME || x.kind == EK_TRY {
        return eval_interval_st(cx, cp, x.a);
    }
    if x.kind == EK_INTLIT || x.kind == EK_FLOATLIT {
        var env_empty: dictionary<i64, Interval> = dictionary<i64, Interval> {};
        return eval_interval(cx, e, env_empty);
    }
    return iv_top();
}

recursive fn collect_return_intervals(cx: Cx&, cp: CP&, blk: i64) {
    let saved = cp.env_syms.len;
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        let s = cx.stmts[cur];
        if s.kind == ST_RETURN {
            var has_iv = false;
            var iv = iv_top();
            if s.a >= 0 {
                iv = eval_interval_st(cx, cp, s.a);
                has_iv = true;
            }
            cp.ret_files.push(s.file);
            cp.ret_starts.push(s.start);
            cp.ret_ends.push(s.end);
            cp.ret_has.push(has_iv);
            cp.ret_ivs.push(iv);
        } else if s.kind == ST_BIND {
            let iv2 = eval_interval_st(cx, cp, s.d);
            cp.bind_syms.clear();
            collect_binders_cp(cx, cp, s.b);
            var bi = 0;
            while bi < cp.bind_syms.len {
                cp.env_syms.push(cp.bind_syms[bi]);
                cp.env_ivs.push(iv2);
                bi += 1;
            }
            cp.bind_syms.clear();
        } else if s.kind == ST_EXPR {
            collect_returns_in_expr(cx, cp, s.a);
        }
        cur = s.next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 {
        let iv3 = eval_interval_st(cx, cp, fe);
        cp.ret_files.push(cx.exprs[fe].file);
        cp.ret_starts.push(cx.exprs[fe].start);
        cp.ret_ends.push(cx.exprs[fe].end);
        cp.ret_has.push(true);
        cp.ret_ivs.push(iv3);
        collect_returns_in_expr(cx, cp, fe);
    }
    env_stack_pop_to(cp, saved);
}

recursive fn collect_returns_in_expr(cx: Cx&, cp: CP&, e: i64) {
    let x = cx.exprs[e];
    if x.kind == EK_IF {
        collect_return_intervals(cx, cp, x.b);
        if x.c >= 0 { collect_returns_in_expr(cx, cp, x.c); }
        return;
    }
    if x.kind == EK_MATCH {
        var cur = x.kid0;
        while cur >= 0 {
            collect_returns_in_expr(cx, cp, cx.arms[cur].expr);
            cur = cx.arms[cur].next;
        }
        return;
    }
    if x.kind == EK_BLOCK || x.kind == EK_REGION || x.kind == EK_UNSAFE {
        collect_return_intervals(cx, cp, x.a);
    }
}

fn check_ensures_sites(cx: Cx&, cp: CP&, decl: i64) {
    let d = cx.decls[decl];
    var has_ensures = false;
    var cc = d.b;
    while cc < d.b + d.c {
        if cx.contracts[cc].kind == CK_ENSURES { has_ensures = true; }
        cc += 1;
    }
    if !has_ensures { return; }
    var base_env: dictionary<i64, Interval> = fn_param_env(cx, cp, d.a);
    cp.ret_files.clear();
    cp.ret_starts.clear();
    cp.ret_ends.clear();
    cp.ret_has.clear();
    cp.ret_ivs.clear();
    base_env.each() { k, v =>
        cp.env_syms.push(k);
        cp.env_ivs.push(v);
    };
    collect_return_intervals(cx, cp, d.d);
    env_stack_pop_to(cp, 0);
    if cp.ret_files.len == 0 {
        let b = cx.blocks[d.d];
        cp.ret_files.push(b.file);
        cp.ret_starts.push(b.start);
        cp.ret_ends.push(b.end);
        cp.ret_has.push(false);
        cp.ret_ivs.push(iv_top());
    }
    var cc2 = d.b;
    while cc2 < d.b + d.c {
        let con = cx.contracts[cc2];
        if con.kind == CK_ENSURES {
            var any_unknown = false;
            var any_disproven = false;
            var first_file = con.file;
            var first_start = con.start;
            var first_end = con.end;
            var si = 0;
            while si < cp.ret_files.len {
                var env: dictionary<i64, Interval> = copy(base_env);
                apply_requires_facts(cx, d.b, d.c, env);
                if cp.ret_has[si] {
                    let rs = find_ident_in(cx, con.expr, "result");
                    if rs >= 0 { env.insert(rs, cp.ret_ivs[si]); }
                }
                var tri = eval3(cx, con.expr, env);
                if tri == TRI_TRUE {
                    // ok
                } else if tri == TRI_FALSE {
                    any_disproven = true;
                    first_file = cp.ret_files[si];
                    first_start = cp.ret_starts[si];
                    first_end = cp.ret_ends[si];
                } else {
                    var discharged = TRI_UNKNOWN;
                    var has_dis = false;
                    if cp.smt_enabled {
                        var empty_syms:  i64[>..]      = [];
                        var empty_ivs:   Interval[>..] = [];
                        var empty_exprs: i64[>..]      = [];
                        var empty_has:   bool[>..]     = [];
                        let r, rok = try_smt(cx, cp, con.expr, env, empty_syms, empty_ivs, empty_exprs, empty_has, d.b, d.c, SMT_ENSURES);
                        if rok {
                            discharged = r;
                            has_dis = true;
                        }
                    }
                    if has_dis && discharged == TRI_TRUE {
                        // proven by SMT
                    } else if has_dis && discharged == TRI_FALSE {
                        any_disproven = true;
                        first_file = cp.ret_files[si];
                        first_start = cp.ret_starts[si];
                        first_end = cp.ret_ends[si];
                    } else {
                        any_unknown = true;
                        first_file = cp.ret_files[si];
                        first_start = cp.ret_starts[si];
                        first_end = cp.ret_ends[si];
                    }
                }
                si += 1;
            }
            var agg = CS_PROVEN;
            if any_disproven { agg = CS_DISPROVEN; }
            else if any_unknown { agg = CS_UNKNOWN; }
            push_site(cx, sym_text(cx, d.name), "", "ensures", agg, con.file, con.start, con.end, con.expr);
            if any_disproven {
                var msg: u8[>..] = [];
                format(msg, "'ensures' clause of '", sym_text(cx, d.name), "' is disproven at a return site");
                cp_diag(cx, SEV_ERROR, "HAPL_CONTRACT_DISPROVEN", msg, first_file, first_start, first_end, "ensures", con.expr, CS_DISPROVEN);
            } else if any_unknown {
                var msg2: u8[>..] = [];
                format(msg2, "'ensures' clause of '", sym_text(cx, d.name), "' could not be proven statically; a runtime check will be emitted (policy: check-unknown)");
                cp_diag(cx, SEV_WARNING, "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK", msg2, first_file, first_start, first_end, "ensures", con.expr, CS_UNKNOWN);
            }
        }
        cc2 += 1;
    }
}

fn tier1_decl(cx: Cx&, cp: CP&, decl: i64) {
    let d = cx.decls[decl];
    if d.rhs == RHS_FUNCTION {
        check_ensures_sites(cx, cp, decl);
        var env: dictionary<i64, Interval> = fn_param_env(cx, cp, d.a);
        let prev_head = cp.cur_req_head;
        let prev_n = cp.cur_req_n;
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        var cc = d.b;
        while cc < d.b + d.c {
            if cx.contracts[cc].kind == CK_REQUIRES {
                kid_add(cx, khead, ktail, cc);
                kn += 1;
            }
            cc += 1;
        }
        cp.cur_req_head = khead;
        cp.cur_req_n = kn;
        walk_block_cp(cx, cp, d.d, env);
        cp.cur_req_head = prev_head;
        cp.cur_req_n = prev_n;
        return;
    }
    if d.rhs == RHS_VALUE {
        var env: dictionary<i64, Interval> = dictionary<i64, Interval> {};
        walk_expr_cp(cx, cp, d.b, env);
        return;
    }
    if d.rhs == RHS_OPAQUE {
        var j = d.b;
        while j < d.b + d.c {
            let op = cx.ops[j];
            if op.impl_expr >= 0 {
                var env: dictionary<i64, Interval> = dictionary<i64, Interval> {};
                let ie = cx.exprs[op.impl_expr];
                if ie.kind == EK_LAMBDA {
                    var pi = ie.a;
                    while pi < ie.a + ie.b {
                        let p = cx.params[pi];
                        var iv = iv_top();
                        if p.ty >= 0 { iv = param_interval(cx, cp, p.ty); }
                        env.insert(p.name, iv);
                        pi += 1;
                    }
                }
                walk_expr_cp(cx, cp, op.impl_expr, env);
            }
            j += 1;
        }
    }
}

fn analyze_contracts(cx: Cx&, smt_enabled: bool) -> i64, i64 {
    var cp = CP { smt_enabled: smt_enabled };
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            cp.decls_by_name.insert(d.name, item.a);
        }
        ii += 1;
    }
    let lo = cx.diags.len;
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 { tier0_decl(cx, cp, item.a); }
        ii += 1;
    }
    ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            tier1_decl(cx, cp, item.a);
        } else if item.kind == 2 {
            var env: dictionary<i64, Interval> = dictionary<i64, Interval> {};
            walk_expr_cp(cx, cp, item.a, env);
        }
        ii += 1;
    }
    return lo, cx.diags.len;
}

// ---- Tier-3 SMT translation (execution deferred to G5 spawn shim) ----

fn smt_run_solver(script: u8[:]) -> u8[:], bool {
    // Run $Z3 (default `z3`) -smt2 -in with the script on stdin via a
    // temp file + the spawn shim. Any spawn failure returns false so
    // callers preserve UNKNOWN (never upgraded to proven), matching
    // contracts.rs run_smt_solver.
    var solver: u8[>..] = [];
    if !env("Z3", solver) || solver.len == 0 {
        solver.clear();
        solver.append("z3");
    }
    var script_path: u8[>..] = [];
    format(script_path, ".hapl_smt_", time_ns(), ".smt2");
    if !write_file(script_path, script) { return "", false; }
    var argv: const u8[:][>..] = [];
    argv.push(ld_arena_copy(solver));
    argv.push("-smt2");
    argv.push("-in");
    var sout: u8[>..] = [];
    var serr: u8[>..] = [];
    let rc = spawn_capture(argv, "", script_path, sout, serr);
    delete_file(script_path);
    if rc < 0 { return "", false; }
    if rc != 0 && sout.len == 0 { return "", false; }
    return ld_arena_copy(sout), true;
}

fn smt_key(site: i64, callee_ids: dictionary<i64, bool>&, sym: i64) -> i64 {
    if site == SMT_CALL || site == SMT_MAKE {
        if callee_ids.get(sym) { return sym + 4294967296; }
    }
    return sym;
}

fn smt_fresh(tr: SmtTr&) -> StrRef {
    let n = tr.counter;
    tr.counter += 1;
    var b: u8[>..] = [];
    format(b, "v", n);
    let off, len = arena_put(b);
    return StrRef { off: off, len: len };
}

fn smt_add_interval_facts(tr: SmtTr&, name: StrRef, iv: Interval) -> bool {
    if iv.has_i {
        var b: u8[>..] = [];
        format(b, "(assert (= ", arena_slice(name.off, name.len), " ", iv.ival, "))");
        let off, len = arena_put(b);
        tr.facts.push(StrRef { off: off, len: len });
        return true;
    }
    if f64_is_finite(iv.lo) {
        if trunc(iv.lo) != iv.lo { return false; }
        var b: u8[>..] = [];
        format(b, "(assert (>= ", arena_slice(name.off, name.len), " ", iv.lo as! i64, "))");
        let off, len = arena_put(b);
        tr.facts.push(StrRef { off: off, len: len });
    }
    if f64_is_finite(iv.hi) {
        if trunc(iv.hi) != iv.hi { return false; }
        var b2: u8[>..] = [];
        format(b2, "(assert (<= ", arena_slice(name.off, name.len), " ", iv.hi as! i64, "))");
        let off2, len2 = arena_put(b2);
        tr.facts.push(StrRef { off: off2, len: len2 });
    }
    if iv.has_ex && f64_is_finite(iv.excl) && trunc(iv.excl) == iv.excl {
        var b3: u8[>..] = [];
        format(b3, "(assert (not (= ", arena_slice(name.off, name.len), " ", iv.excl as! i64, ")))");
        let off3, len3 = arena_put(b3);
        tr.facts.push(StrRef { off: off3, len: len3 });
    }
    return true;
}

fn smt_interval_for(tr: SmtTr&, key: i64) -> Interval, bool {
    if key >= 4294967296 {
        let callee_key = key - 4294967296;
        let got = tr.callee_ivs.get(callee_key);
        if got { return got, true; }
        return iv_top(), false;
    }
    let got2 = tr.caller_ivs.get(key);
    if got2 { return got2, true; }
    return iv_top(), false;
}

fn smt_declare(tr: SmtTr&, key: i64, is_bool: bool, with_facts: bool) -> StrRef, bool {
    let existing = tr.vars.get(key);
    if existing {
        var stored_bool = false;
        let kb = tr.kinds.get(key);
        if kb { stored_bool = kb; }
        if stored_bool { return existing, false; }
        return existing, true;
    }
    let name = smt_fresh(tr);
    var b: u8[>..] = [];
    if is_bool {
        format(b, "(declare-const ", arena_slice(name.off, name.len), " Bool)");
    } else {
        format(b, "(declare-const ", arena_slice(name.off, name.len), " Int)");
    }
    let off, len = arena_put(b);
    tr.decls.push(StrRef { off: off, len: len });
    tr.vars.insert(key, name);
    tr.kinds.insert(key, is_bool);
    if with_facts && !is_bool {
        let iv, has = smt_interval_for(tr, key);
        if has {
            if !smt_add_interval_facts(tr, name, iv) { return name, false; }
        }
    }
    return name, true;
}

fn smt_int_lit(raw: u8[:]) -> StrRef, bool {
    var cleaned: u8[>..] = [];
    for c in raw {
        if c != '_' { cleaned.push(c); }
    }
    var neg = false;
    var start = 0;
    if cleaned.len > 0 && cleaned[0] == '-' {
        neg = true;
        start = 1;
    }
    let rest = cleaned[start..];
    var base = 10;
    var digits: u8[:] = rest;
    if rest.len >= 2 && rest[0] == '0' && (rest[1] == 'x' || rest[1] == 'X') {
        base = 16;
        digits = rest[2..];
    } else if rest.len >= 2 && rest[0] == '0' && (rest[1] == 'b' || rest[1] == 'B') {
        base = 2;
        digits = rest[2..];
    }
    let v, ok = parse_int(digits, base);
    if !ok { return StrRef {}, false; }
    var b: u8[>..] = [];
    if neg {
        if v == 0 { b.append("0"); }
        else { format(b, "(- ", v, ")"); }
    } else {
        format(b, v);
    }
    let off, len = arena_put(b);
    return StrRef { off: off, len: len }, true;
}

fn smt_is_numeral(term: StrRef) -> bool {
    let s = arena_slice(term.off, term.len);
    if s.len == 0 { return false; }
    if s[0] >= '0' && s[0] <= '9' { return true; }
    return s.len >= 3 && s[0] == '(' && s[1] == '-' && s[2] == ' ';
}

fn smt_term_ref(term: StrRef) -> u8[:] {
    return arena_slice(term.off, term.len);
}

recursive fn smt_translate_int(cx: Cx&, tr: SmtTr&, e: i64, site: i64, callee_ids: dictionary<i64, bool>&) -> StrRef, bool {
    let x = cx.exprs[e];
    if x.kind == EK_INTLIT {
        return smt_int_lit(arena_slice(x.a, x.b));
    }
    if x.kind == EK_IDENT {
        return smt_declare(tr, smt_key(site, callee_ids, x.a), false, true);
    }
    if x.kind == EK_UNOP && x.a == UO_NEG {
        let inner, ok = smt_translate_int(cx, tr, x.b, site, callee_ids);
        if !ok { return inner, false; }
        var b: u8[>..] = [];
        format(b, "(- ", smt_term_ref(inner), ")");
        let off, len = arena_put(b);
        return StrRef { off: off, len: len }, true;
    }
    if x.kind == EK_BINOP {
        let l, lok = smt_translate_int(cx, tr, x.b, site, callee_ids);
        if !lok { return l, false; }
        let r, rok = smt_translate_int(cx, tr, x.c, site, callee_ids);
        if !rok { return r, false; }
        var b: u8[>..] = [];
        if x.a == BO_ADD {
            format(b, "(+ ", smt_term_ref(l), " ", smt_term_ref(r), ")");
        } else if x.a == BO_SUB {
            format(b, "(- ", smt_term_ref(l), " ", smt_term_ref(r), ")");
        } else if x.a == BO_MUL {
            if smt_is_numeral(l) || smt_is_numeral(r) {
                format(b, "(* ", smt_term_ref(l), " ", smt_term_ref(r), ")");
            } else {
                return StrRef {}, false;
            }
        } else {
            return StrRef {}, false;
        }
        let off, len = arena_put(b);
        return StrRef { off: off, len: len }, true;
    }
    if x.kind == EK_MEMBER {
        let mn = sym_text(cx, x.b);
        if mn == "raw" {
            return smt_translate_int(cx, tr, x.a, site, callee_ids);
        }
        if mn == "length" {
            let be = cx.exprs[x.a];
            if be.kind != EK_IDENT { return StrRef {}, false; }
            let key = smt_key(site, callee_ids, be.a);
            let existing = tr.len_vars.get(key);
            if existing { return existing, true; }
            let v = smt_fresh(tr);
            var b: u8[>..] = [];
            format(b, "(declare-const ", arena_slice(v.off, v.len), " Int)");
            let off, len = arena_put(b);
            tr.decls.push(StrRef { off: off, len: len });
            var b2: u8[>..] = [];
            format(b2, "(assert (>= ", arena_slice(v.off, v.len), " 0))");
            let off2, len2 = arena_put(b2);
            tr.facts.push(StrRef { off: off2, len: len2 });
            tr.len_vars.insert(key, v);
            return v, true;
        }
        let be2 = cx.exprs[x.a];
        if be2.kind == EK_IDENT && sym_text(cx, be2.a) == "old" {
            return smt_declare(tr, x.b, false, true);
        }
        return StrRef {}, false;
    }
    if x.kind == EK_COMPTIME {
        return smt_translate_int(cx, tr, x.a, site, callee_ids);
    }
    return StrRef {}, false;
}

recursive fn smt_translate_bool(cx: Cx&, tr: SmtTr&, e: i64, site: i64, callee_ids: dictionary<i64, bool>&) -> StrRef, bool {
    let x = cx.exprs[e];
    if x.kind == EK_BOOLLIT {
        var b: u8[>..] = [];
        if x.a == 1 { b.append("true"); }
        else { b.append("false"); }
        let off, len = arena_put(b);
        return StrRef { off: off, len: len }, true;
    }
    if x.kind == EK_IDENT {
        return smt_declare(tr, smt_key(site, callee_ids, x.a), true, false);
    }
    if x.kind == EK_UNOP && x.a == UO_NOT {
        let inner, ok = smt_translate_bool(cx, tr, x.b, site, callee_ids);
        if !ok { return inner, false; }
        var b: u8[>..] = [];
        format(b, "(not ", smt_term_ref(inner), ")");
        let off, len = arena_put(b);
        return StrRef { off: off, len: len }, true;
    }
    if x.kind == EK_BINOP {
        if x.a == BO_AND || x.a == BO_OR {
            let l, lok = smt_translate_bool(cx, tr, x.b, site, callee_ids);
            if !lok { return l, false; }
            let r, rok = smt_translate_bool(cx, tr, x.c, site, callee_ids);
            if !rok { return r, false; }
            var b: u8[>..] = [];
            if x.a == BO_AND { format(b, "(and ", smt_term_ref(l), " ", smt_term_ref(r), ")"); }
            else { format(b, "(or ", smt_term_ref(l), " ", smt_term_ref(r), ")"); }
            let off, len = arena_put(b);
            return StrRef { off: off, len: len }, true;
        }
        if x.a == BO_EQ || x.a == BO_NOTEQ {
            let il, iok = smt_translate_int(cx, tr, x.b, site, callee_ids);
            var done = false;
            var out_ref = StrRef { off: 0, len: 0 };
            if iok {
                let ir, irok = smt_translate_int(cx, tr, x.c, site, callee_ids);
                if irok {
                    var out_b: u8[>..] = [];
                    if x.a == BO_EQ { format(out_b, "(= ", smt_term_ref(il), " ", smt_term_ref(ir), ")"); }
                    else { format(out_b, "(not (= ", smt_term_ref(il), " ", smt_term_ref(ir), "))"); }
                    let off, len = arena_put(out_b);
                    out_ref = StrRef { off: off, len: len };
                    done = true;
                }
            }
            if done { return out_ref, true; }
            let bl, bok = smt_translate_bool(cx, tr, x.b, site, callee_ids);
            if !bok { return bl, false; }
            let br, brok = smt_translate_bool(cx, tr, x.c, site, callee_ids);
            if !brok { return br, false; }
            var out_b2: u8[>..] = [];
            if x.a == BO_EQ { format(out_b2, "(= ", smt_term_ref(bl), " ", smt_term_ref(br), ")"); }
            else { format(out_b2, "(not (= ", smt_term_ref(bl), " ", smt_term_ref(br), "))"); }
            let off2, len2 = arena_put(out_b2);
            return StrRef { off: off2, len: len2 }, true;
        }
        if x.a == BO_LT || x.a == BO_LTEQ || x.a == BO_GT || x.a == BO_GTEQ {
            let l2, lok2 = smt_translate_int(cx, tr, x.b, site, callee_ids);
            if !lok2 { return l2, false; }
            let r2, rok2 = smt_translate_int(cx, tr, x.c, site, callee_ids);
            if !rok2 { return r2, false; }
            var sym: const u8[:] = "<";
            if x.a == BO_LTEQ { sym = "<="; }
            else if x.a == BO_GT { sym = ">"; }
            else if x.a == BO_GTEQ { sym = ">="; }
            var b2: u8[>..] = [];
            format(b2, "(", sym, " ", smt_term_ref(l2), " ", smt_term_ref(r2), ")");
            let off2, len2 = arena_put(b2);
            return StrRef { off: off2, len: len2 }, true;
        }
        return StrRef {}, false;
    }
    if x.kind == EK_MEMBER {
        let be = cx.exprs[x.a];
        if be.kind == EK_IDENT && sym_text(cx, be.a) == "old" {
            return smt_declare(tr, x.b, true, false);
        }
        return StrRef {}, false;
    }
    if x.kind == EK_COMPTIME {
        return smt_translate_bool(cx, tr, x.a, site, callee_ids);
    }
    return StrRef {}, false;
}

// extra_head/extra_n: kids list of contract indices used as caller
// `requires` facts (current_fn_requires for calls; the decl's requires
// contracts range passed as encoded head=-2 + range in extra_head when
// extra_n>0 and site==SMT_ENSURES — see try_smt_ensures emulation in
// classify/check_ensures: for ENSURES we pass the decl contracts range
// start/count directly via extra_head=start index into cx.contracts
// when extra_head >= 0 and site == SMT_ENSURES; for CALL/MAKE the
// caller passes a kids-list head. Distinguished by site.
fn try_smt(cx: Cx&, cp: CP&, clause: i64, env: dictionary<i64, Interval>&, cp_syms: i64[>..]&, cp_ivs: Interval[>..]&, cp_exprs: i64[>..]&, cp_has: bool[>..]&, extra_head: i64, extra_n: i64, site: i64) -> i64, bool {
    var tr = SmtTr {};
    env.each() { k, v => tr.caller_ivs.insert(k, v); };
    var callee_ids: dictionary<i64, bool> = dictionary<i64, bool> {};
    var ci = 0;
    while ci < cp_syms.len {
        tr.callee_ivs.insert(cp_syms[ci], cp_ivs[ci]);
        callee_ids.insert(cp_syms[ci], true);
        ci += 1;
    }
    var script: u8[>..] = [];
    script.append("(set-logic QF_LIA)\n(set-option :timeout 5000)\n");
    // callee params equality facts
    ci = 0;
    while ci < cp_syms.len {
        let cvar, ok1 = smt_declare(tr, cp_syms[ci] + 4294967296, false, true);
        if !ok1 { return TRI_UNKNOWN, false; }
        if cp_has[ci] {
            var caller_ids: dictionary<i64, bool> = dictionary<i64, bool> {};
            let cterm, ok2 = smt_translate_int(cx, tr, cp_exprs[ci], SMT_ENSURES, caller_ids);
            if !ok2 { return TRI_UNKNOWN, false; }
            var b: u8[>..] = [];
            format(b, "(assert (= ", smt_term_ref(cvar), " ", smt_term_ref(cterm), "))");
            let off, len = arena_put(b);
            tr.facts.push(StrRef { off: off, len: len });
        }
        ci += 1;
    }
    // extra requires facts
    if site == SMT_ENSURES {
        var cc = extra_head;
        while cc < extra_head + extra_n {
            let con = cx.contracts[cc];
            if con.kind == CK_REQUIRES {
                var caller_ids2: dictionary<i64, bool> = dictionary<i64, bool> {};
                let ct, ok3 = smt_translate_bool(cx, tr, con.expr, SMT_ENSURES, caller_ids2);
                if !ok3 { return TRI_UNKNOWN, false; }
                var b2: u8[>..] = [];
                format(b2, "(assert ", smt_term_ref(ct), ")");
                let off2, len2 = arena_put(b2);
                tr.facts.push(StrRef { off: off2, len: len2 });
            }
            cc += 1;
        }
    } else if extra_n > 0 {
        var cur = extra_head;
        while cur >= 0 {
            let con = cx.contracts[cx.kids[cur].v];
            if con.kind == CK_REQUIRES {
                var caller_ids3: dictionary<i64, bool> = dictionary<i64, bool> {};
                let ct3, ok4 = smt_translate_bool(cx, tr, con.expr, SMT_ENSURES, caller_ids3);
                if !ok4 { return TRI_UNKNOWN, false; }
                var b3: u8[>..] = [];
                format(b3, "(assert ", smt_term_ref(ct3), ")");
                let off3, len3 = arena_put(b3);
                tr.facts.push(StrRef { off: off3, len: len3 });
            }
            cur = cx.kids[cur].next;
        }
    }
    let clause_term, cok = smt_translate_bool(cx, tr, clause, site, callee_ids);
    if !cok { return TRI_UNKNOWN, false; }
    var di = 0;
    while di < tr.decls.len {
        script.append(arena_slice(tr.decls[di].off, tr.decls[di].len));
        script.push('\n');
        di += 1;
    }
    di = 0;
    while di < tr.facts.len {
        script.append(arena_slice(tr.facts[di].off, tr.facts[di].len));
        script.push('\n');
        di += 1;
    }
    format(script, "(assert (not ", smt_term_ref(clause_term), "))\n(check-sat)\n");
    let out, sok = smt_run_solver(script);
    if !sok { return TRI_UNKNOWN, false; }
    var trimmed: u8[>..] = [];
    var ti = 0;
    while ti < out.len {
        let c = out[ti];
        if c != ' ' && c != '\n' && c != '\r' && c != '\t' {
            trimmed.push(c);
        }
        ti += 1;
    }
    if trimmed == "unsat" { return TRI_TRUE, true; }
    if trimmed == "sat" { return TRI_FALSE, true; }
    return TRI_UNKNOWN, false;
}
