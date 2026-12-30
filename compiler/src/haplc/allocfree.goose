// Allocation-free verification + alloc_budget enforcement
// (spec §4.1a, §5.5a), ported from allocfree.rs at 31fdee4.
// Conservative fixpoint over the call graph: a function is
// allocation-free iff its body has no allocating sites and it calls
// only allocation-free functions. Unknown callees count as
// allocating except print-family-with-String-arg and the listed
// non-allocating intrinsics.

import std;
import cx;
import diag;
import ty;
import lexer;

struct AfSite {
    file:  i64 = 0,
    start: i64 = 0,
    end:   i64 = 0,
}

root struct AF {
    free:   dictionary<i64, bool> = dictionary<i64, bool> {},
    counts: dictionary<i64, i64>  = dictionary<i64, i64> {},
    starts: dictionary<i64, i64>  = dictionary<i64, i64> {},
    sites:  AfSite[>..]           = [],
}

fn af_is_nonalloc_intrinsic(name: u8[:]) -> bool {
    let names = ["to_i64", "to_u64", "to_i32", "to_u32", "to_f64", "to_f32", "to_u8", "to_i8",
        "to_u16", "to_i16", "to_usize", "to_isize", "addr_of", "addr_of_mut", "read_ptr",
        "write_ptr", "ptr_cast", "volatile_read", "volatile_write", "atomic_load",
        "atomic_store", "atomic_add", "atomic_compare_exchange", "atomic_thread_fence",
        "sizeof", "alignof", "offsetof", "compact_from_ptr", "compact_to_ptr",
        "compact_to_mut_ptr", "asm"];
    var i = 0;
    while i < names.len {
        if names[i] == name { return true; }
        i += 1;
    }
    return false;
}

recursive fn af_is_allocating_type(cx: Cx&, ty: i64) -> bool {
    if ty < 0 { return false; }
    let t = cx.ctys[ty];
    if t.kind == CT_STR { return true; }
    if t.kind == CT_NOMINAL {
        if t.a >= 0 && t.a < cx.nomdefs.len {
            return sym_text(cx, cx.nomdefs[t.a].name) == "Vec";
        }
        return false;
    }
    if t.kind == CT_TUPLE {
        var cur = t.kid0;
        while cur >= 0 {
            if af_is_allocating_type(cx, cx.kids[cur].v) { return true; }
            cur = cx.kids[cur].next;
        }
        return false;
    }
    if t.kind == CT_INOUT || t.kind == CT_SLICE {
        return af_is_allocating_type(cx, t.a);
    }
    return false;
}

fn af_push_site(cx: Cx&, af: AF&, e: i64) {
    let x = cx.exprs[e];
    af.sites.push(AfSite { file: x.file, start: x.start, end: x.end });
}

recursive fn af_walk_stmt(cx: Cx&, af: AF&, stmt: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        af_walk_expr(cx, af, s.d);
    } else if s.kind == ST_ASSIGN {
        af_walk_expr(cx, af, s.a);
        af_walk_expr(cx, af, s.c);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { af_walk_expr(cx, af, s.a); }
    } else if s.kind == ST_EXPR {
        af_walk_expr(cx, af, s.a);
    }
}

recursive fn af_walk_block(cx: Cx&, af: AF&, blk: i64) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        af_walk_stmt(cx, af, cur);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { af_walk_expr(cx, af, fe); }
}

recursive fn af_walk_expr(cx: Cx&, af: AF&, e: i64) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_INTERP {
        af_push_site(cx, af, e);
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { af_walk_expr(cx, af, part.expr); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY {
        var cur = x.kid0;
        while cur >= 0 {
            af_walk_expr(cx, af, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_VECLIT {
        af_push_site(cx, af, e);
        var cur = x.kid0;
        while cur >= 0 {
            af_walk_expr(cx, af, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        af_push_site(cx, af, e);
        if x.e >= 0 {
            af_walk_expr(cx, af, x.e);
        } else if x.d >= 0 {
            af_walk_block(cx, af, x.d);
        }
        return;
    }
    if k == EK_IF {
        af_walk_expr(cx, af, x.a);
        af_walk_block(cx, af, x.b);
        if x.c >= 0 { af_walk_expr(cx, af, x.c); }
        return;
    }
    if k == EK_MATCH {
        af_walk_expr(cx, af, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            if arm.guard_expr >= 0 { af_walk_expr(cx, af, arm.guard_expr); }
            af_walk_expr(cx, af, arm.expr);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        af_walk_expr(cx, af, x.a);
        af_walk_block(cx, af, x.b);
        return;
    }
    if k == EK_FOR {
        af_walk_expr(cx, af, x.b);
        af_walk_block(cx, af, x.c);
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        af_walk_block(cx, af, x.a);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        af_walk_expr(cx, af, x.a);
        return;
    }
    if k == EK_CALL {
        let cal = cx.exprs[x.a];
        if cal.kind == EK_IDENT {
            let cname = sym_text(cx, cal.a);
            if cname == "println" || cname == "print" {
                var arg_allocates = false;
                if x.kidn > 0 {
                    let a0 = cx.callargs[x.kid0].expr;
                    let aty = cx.expr_types.get(cx.exprs[a0].id);
                    var is_str = false;
                    if aty && cx.ctys[aty].kind == CT_STR { is_str = true; }
                    if !is_str { arg_allocates = true; }
                }
                if arg_allocates { af_push_site(cx, af, e); }
            } else if af_is_nonalloc_intrinsic(cname) {
                // no allocation
            } else {
                let fget = af.free.get(cal.a);
                var known_free = false;
                var is_free = false;
                if fget {
                    known_free = true;
                    is_free = fget;
                }
                if !known_free {
                    af_push_site(cx, af, e);
                } else if !is_free {
                    af_push_site(cx, af, e);
                }
            }
        } else if cal.kind == EK_MEMBER {
            af_push_site(cx, af, e);
            af_walk_expr(cx, af, cal.a);
        } else {
            af_push_site(cx, af, e);
            af_walk_expr(cx, af, x.a);
        }
        var cur = x.kid0;
        while cur >= 0 {
            af_walk_expr(cx, af, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if k == EK_INDEX {
        af_walk_expr(cx, af, x.a);
        af_walk_expr(cx, af, x.b);
        return;
    }
    if k == EK_SLICERANGE {
        af_walk_expr(cx, af, x.a);
        af_walk_expr(cx, af, x.b);
        af_walk_expr(cx, af, x.c);
        return;
    }
    if k == EK_MEMBER {
        af_walk_expr(cx, af, x.a);
        return;
    }
    if k == EK_WITH {
        af_walk_expr(cx, af, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            af_walk_expr(cx, af, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            af_walk_expr(cx, af, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        af_walk_expr(cx, af, x.b);
        return;
    }
    if k == EK_BINOP {
        if x.a != BO_PIPE {
            let tyget = cx.expr_types.get(x.id);
            if tyget {
                if af_is_allocating_type(cx, tyget) {
                    af_push_site(cx, af, e);
                }
            }
        }
        af_walk_expr(cx, af, x.b);
        af_walk_expr(cx, af, x.c);
        return;
    }
    if k == EK_ASSIGN {
        af_walk_expr(cx, af, x.a);
        af_walk_expr(cx, af, x.c);
        return;
    }
}

fn verify_allocation_free(cx: Cx&) -> i64, i64 {
    var af = AF {};
    let lo = cx.diags.len;
    // fns: decl indices with RHS_FUNCTION, in item order.
    var fn_decls: i64[>..] = [];
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 && cx.decls[item.a].rhs == RHS_FUNCTION {
            fn_decls.push(item.a);
            af.free.insert(cx.decls[item.a].name, true);
        }
        ii += 1;
    }
    var iter = 0;
    while iter <= fn_decls.len {
        var changed = false;
        // recompute counts with current free map (fresh sites array)
        af.sites.clear();
        af.counts.clear();
        af.starts.clear();
        var fi = 0;
        while fi < fn_decls.len {
            let d = cx.decls[fn_decls[fi]];
            let start0 = af.sites.len;
            af_walk_block(cx, af, d.d);
            af.counts.insert(d.name, af.sites.len - start0);
            af.starts.insert(d.name, start0);
            fi += 1;
        }
        fi = 0;
        while fi < fn_decls.len {
            let d = cx.decls[fn_decls[fi]];
            var now_free = true;
            let cget = af.counts.get(d.name);
            if cget && cget != 0 { now_free = false; }
            let cur_free_get = af.free.get(d.name);
            var cur_free = true;
            if cur_free_get { cur_free = cur_free_get; }
            if cur_free != now_free {
                af.free.insert(d.name, now_free);
                changed = true;
            }
            fi += 1;
        }
        if !changed { break; }
        iter += 1;
    }
    // diagnostics per function, in order
    var fi = 0;
    while fi < fn_decls.len {
        let d = cx.decls[fn_decls[fi]];
        var has_free = false;
        var budget_count = 0;
        var budget_idx = -1;
        var cc = d.b;
        while cc < d.b + d.c {
            if cx.contracts[cc].kind == CK_ALLOCATION_FREE { has_free = true; }
            if cx.contracts[cc].kind == CK_ALLOC_BUDGET {
                budget_count += 1;
                if budget_idx < 0 { budget_idx = cc; }
            }
            cc += 1;
        }
        let fname = sym_text(cx, d.name);
        if has_free && budget_count > 0 {
            let bc = cx.contracts[budget_idx];
            let idx = diag_error(cx, "HAPL_ALLOC_BAD_CLAUSE", "allocation_free and alloc_budget are mutually exclusive");
            diag_span(cx, idx, bc.file, bc.start, bc.end);
            fi += 1;
            continue;
        }
        if budget_count > 1 {
            var seen_b = 0;
            var second = budget_idx;
            var cc2 = d.b;
            while cc2 < d.b + d.c {
                if cx.contracts[cc2].kind == CK_ALLOC_BUDGET {
                    seen_b += 1;
                    if seen_b == 2 { second = cc2; }
                }
                cc2 += 1;
            }
            let bc2 = cx.contracts[second];
            let idx2 = diag_error(cx, "HAPL_ALLOC_BAD_CLAUSE", "duplicate alloc_budget clause");
            diag_span(cx, idx2, bc2.file, bc2.start, bc2.end);
            fi += 1;
            continue;
        }
        var budget = -1;
        var budget_ok = true;
        if budget_count == 1 {
            let bc3 = cx.contracts[budget_idx];
            let be = cx.exprs[bc3.expr];
            if be.kind == EK_INTLIT {
                let v, ok = parse_u64_lit(arena_slice(be.a, be.b));
                if ok { budget = v; }
                else { budget_ok = false; }
            } else {
                budget_ok = false;
            }
            if !budget_ok {
                let idx3 = diag_error(cx, "HAPL_ALLOC_BAD_CLAUSE", "alloc_budget must be a non-negative integer literal");
                diag_span(cx, idx3, bc3.file, bc3.start, bc3.end);
            }
        }
        var count = -1;
        var site_start = 0;
        {
            let cg = af.counts.get(d.name);
            if cg { count = cg; }
            let sg = af.starts.get(d.name);
            if sg { site_start = sg; }
        }
        if count >= 0 {
            if has_free {
                var si = site_start;
                while si < site_start + count {
                    let sp = af.sites[si];
                    var msg: u8[>..] = [];
                    format(msg, "allocating expression in allocation-free function '", fname, "'");
                    let idx4 = diag_error(cx, "HAPL_ALLOC_IN_ALLOCATION_FREE", msg);
                    diag_span(cx, idx4, sp.file, sp.start, sp.end);
                    si += 1;
                }
            } else if budget >= 0 && budget_ok {
                if count > budget {
                    var msg2: u8[>..] = [];
                    format(msg2, "allocation-site budget exceeded in '", fname, "': ", count, " site(s) > budget ", budget);
                    let idx5 = diag_error(cx, "HAPL_ALLOC_BUDGET_EXCEEDED", msg2);
                    diag_span(cx, idx5, d.file, d.nstart, d.nend);
                }
            }
        }
        fi += 1;
    }
    return lo, cx.diags.len;
}
