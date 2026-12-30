// Static stack-usage estimation (spec §5.9) + resource budgets,
// ported from stackuse.rs at 31fdee4. Per-function frame estimates
// (params + bind value sizes, LP64 layout) and worst-case
// frame-weighted call-chain depth with cycle detection. This is a
// documented lower-bound estimate, not a C frame guarantee.

import std;
import cx;
import diag;
import ty;
import lexer;
import dictionary;

struct FrameRec {
    sym:  i64 = -1,
    size: i64 = 0,
}

root struct StackRep {
    frames:      FrameRec[>..]         = [],
    frame_of:    dictionary<i64, i64>  = dictionary<i64, i64> {},
    graph_head:  dictionary<i64, i64>  = dictionary<i64, i64> {},
    graph_n:     dictionary<i64, i64>  = dictionary<i64, i64> {},
    worst_from:  dictionary<i64, i64>  = dictionary<i64, i64> {},
    cyclic:      dictionary<i64, bool> = dictionary<i64, bool> {},
    has_worst:   bool                  = false,
    worst_total: i64                   = 0,
    worst_head:  i64                   = -1,
    worst_n:     i64                   = 0,
    has_cycle:   bool                  = false,
    cycle_head:  i64                   = -1,
    cycle_n:     i64                   = 0,
    nexts:       i64[>..]              = [],
}

fn su_type_size(cx: Cx&, ty: i64) -> i64 {
    let sz, _al = layout_of(cx, ty);
    return sz;
}

recursive fn su_walk_stmt(cx: Cx&, rep: StackRep&, stmt: i64, frame: i64&, ehead: i64&, etail: i64&, known: dictionary<i64, bool>&) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        var tv = -1;
        {
            let g = cx.expr_types.get(cx.exprs[s.d].id);
            if g { tv = g; }
        }
        if tv >= 0 {
            frame += su_type_size(cx, tv);
        }
        su_walk_expr(cx, rep, s.d, frame, ehead, etail, known);
    } else if s.kind == ST_ASSIGN {
        su_walk_expr(cx, rep, s.a, frame, ehead, etail, known);
        su_walk_expr(cx, rep, s.c, frame, ehead, etail, known);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { su_walk_expr(cx, rep, s.a, frame, ehead, etail, known); }
    } else if s.kind == ST_EXPR {
        su_walk_expr(cx, rep, s.a, frame, ehead, etail, known);
    }
}

recursive fn su_walk_block(cx: Cx&, rep: StackRep&, blk: i64, frame: i64&, ehead: i64&, etail: i64&, known: dictionary<i64, bool>&) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        su_walk_stmt(cx, rep, cur, frame, ehead, etail, known);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { su_walk_expr(cx, rep, fe, frame, ehead, etail, known); }
}

recursive fn su_walk_expr(cx: Cx&, rep: StackRep&, e: i64, frame: i64&, ehead: i64&, etail: i64&, known: dictionary<i64, bool>&) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { su_walk_expr(cx, rep, part.expr, frame, ehead, etail, known); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            su_walk_expr(cx, rep, cx.kids[cur].v, frame, ehead, etail, known);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        if x.e >= 0 {
            su_walk_expr(cx, rep, x.e, frame, ehead, etail, known);
        } else if x.d >= 0 {
            su_walk_block(cx, rep, x.d, frame, ehead, etail, known);
        }
        return;
    }
    if k == EK_IF {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        su_walk_block(cx, rep, x.b, frame, ehead, etail, known);
        if x.c >= 0 { su_walk_expr(cx, rep, x.c, frame, ehead, etail, known); }
        return;
    }
    if k == EK_MATCH {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            if arm.guard_expr >= 0 { su_walk_expr(cx, rep, arm.guard_expr, frame, ehead, etail, known); }
            su_walk_expr(cx, rep, arm.expr, frame, ehead, etail, known);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        su_walk_block(cx, rep, x.b, frame, ehead, etail, known);
        return;
    }
    if k == EK_FOR {
        su_walk_expr(cx, rep, x.b, frame, ehead, etail, known);
        su_walk_block(cx, rep, x.c, frame, ehead, etail, known);
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        su_walk_block(cx, rep, x.a, frame, ehead, etail, known);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        return;
    }
    if k == EK_CALL {
        let cal = cx.exprs[x.a];
        if cal.kind == EK_IDENT {
            if known.get(cal.a) {
                cx.kids.push(Kid { v: cal.a, next: -1 });
                let nidx = cx.kids.len - 1;
                if ehead < 0 { ehead = nidx; }
                if etail >= 0 { cx.kids[etail].next = nidx; }
                etail = nidx;
            }
        } else {
            su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        }
        var cur = x.kid0;
        while cur >= 0 {
            su_walk_expr(cx, rep, cx.callargs[cur].expr, frame, ehead, etail, known);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if k == EK_INDEX {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        su_walk_expr(cx, rep, x.b, frame, ehead, etail, known);
        return;
    }
    if k == EK_SLICERANGE {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        su_walk_expr(cx, rep, x.b, frame, ehead, etail, known);
        su_walk_expr(cx, rep, x.c, frame, ehead, etail, known);
        return;
    }
    if k == EK_MEMBER {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        return;
    }
    if k == EK_WITH {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        var cur = x.kid0;
        while cur >= 0 {
            su_walk_expr(cx, rep, cx.finits[cur].value, frame, ehead, etail, known);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            su_walk_expr(cx, rep, cx.finits[cur].value, frame, ehead, etail, known);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        su_walk_expr(cx, rep, x.b, frame, ehead, etail, known);
        return;
    }
    if k == EK_BINOP {
        su_walk_expr(cx, rep, x.b, frame, ehead, etail, known);
        su_walk_expr(cx, rep, x.c, frame, ehead, etail, known);
        return;
    }
    if k == EK_ASSIGN {
        su_walk_expr(cx, rep, x.a, frame, ehead, etail, known);
        su_walk_expr(cx, rep, x.c, frame, ehead, etail, known);
        return;
    }
}

recursive fn su_dfs(cx: Cx&, rep: StackRep&, node: i64, marks: dictionary<i64, i64>&, memo_total: dictionary<i64, i64>&, memo_head: dictionary<i64, i64>&, memo_n: dictionary<i64, i64>&, stack: i64[>..]&) -> bool, i64, i64, i64, i64, i64 {
    // Returns (ok, total, head, n, cycle_head, cycle_n).
    var mark_v = 0;
    {
        let mg = marks.get(node);
        if mg { mark_v = mg; }
    }
    if mark_v == 2 {
        var mt = 0;
        var mh = -1;
        var mn = 0;
        let tg = memo_total.get(node);
        if tg { mt = tg; }
        let hg = memo_head.get(node);
        if hg { mh = hg; }
        let ng = memo_n.get(node);
        if ng { mn = ng; }
        return true, mt, mh, mn, -1, 0;
    }
    if mark_v == 1 {
        var start = 0;
        var si = 0;
        while si < stack.len {
            if stack[si] == node {
                start = si;
                break;
            }
            si += 1;
        }
        var khead = -1;
        var ktail = -1;
        var kn = 0;
        si = start;
        while si < stack.len {
            kid_add(cx, khead, ktail, stack[si]);
            kn += 1;
            si += 1;
        }
        kid_add(cx, khead, ktail, node);
        kn += 1;
        return false, 0, -1, 0, khead, kn;
    }
    marks.insert(node, 1);
    stack.push(node);
    var frame_node = 0;
    {
        let fg = rep.frame_of.get(node);
        if fg { frame_node = fg; }
    }
    var best_total = frame_node;
    var best_head = -1;
    var best_tail = -1;
    kid_add(cx, best_head, best_tail, node);
    var best_n = 1;
    let seg_saved = rep.nexts.len;
    {
        let hg2 = rep.graph_head.get(node);
        if hg2 {
            var cur3 = hg2;
            while cur3 >= 0 {
                rep.nexts.push(cx.kids[cur3].v);
                cur3 = cx.kids[cur3].next;
            }
        }
    }
    sort(rep.nexts[seg_saved..]) { a, b => slice_lt(sym_text(cx, a), sym_text(cx, b)) };
    let seg_end = rep.nexts.len;
    var prev_sym = -2;
    var ni = seg_saved;
    while ni < seg_end {
        let nxt = rep.nexts[ni];
        ni += 1;
        if nxt == prev_sym { continue; }
        prev_sym = nxt;
        let ok2, sub_total, sub_head, _sub_n, cyc_head, cyc_n = su_dfs(cx, rep, nxt, marks, memo_total, memo_head, memo_n, stack);
        if !ok2 {
            while rep.nexts.len > seg_saved { rep.nexts.pop(); }
            stack.pop();
            marks.insert(node, 2);
            return false, 0, -1, 0, cyc_head, cyc_n;
        }
        let total = frame_node + sub_total;
        if total > best_total {
            var nhead = -1;
            var ntail = -1;
            kid_add(cx, nhead, ntail, node);
            var cur2 = sub_head;
            while cur2 >= 0 {
                kid_add(cx, nhead, ntail, cx.kids[cur2].v);
                cur2 = cx.kids[cur2].next;
            }
            best_total = total;
            best_head = nhead;
            best_n = _sub_n + 1;
        }
    }
    while rep.nexts.len > seg_saved { rep.nexts.pop(); }
    stack.pop();
    marks.insert(node, 2);
    memo_total.insert(node, best_total);
    memo_head.insert(node, best_head);
    memo_n.insert(node, best_n);
    return true, best_total, best_head, best_n, -1, 0;
}

fn analyze_stack(cx: Cx&, rep: StackRep&) {
    var fn_decls: i64[>..] = [];
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 && cx.decls[item.a].rhs == RHS_FUNCTION {
            fn_decls.push(item.a);
        }
        ii += 1;
    }
    var known: dictionary<i64, bool> = dictionary<i64, bool> {};
    var fi = 0;
    while fi < fn_decls.len {
        known.insert(cx.decls[fn_decls[fi]].name, true);
        fi += 1;
    }
    fi = 0;
    while fi < fn_decls.len {
        let d = cx.decls[fn_decls[fi]];
        var frame: i64 = 0;
        {
            var sig_ty = -1;
            let vg = cx.values.get(d.name);
            if vg { sig_ty = vg.ty; }
            if sig_ty >= 0 && cx.ctys[sig_ty].kind == CT_FN {
                var cur = cx.ctys[sig_ty].kid0;
                while cur >= 0 {
                    frame += su_type_size(cx, cx.kids[cur].v);
                    cur = cx.kids[cur].next;
                }
            }
        }
        var ehead = -1;
        var etail = -1;
        su_walk_block(cx, rep, d.d, frame, ehead, etail, known);
        rep.frame_of.insert(d.name, frame);
        rep.graph_head.insert(d.name, ehead);
        var en = 0;
        var ec = ehead;
        while ec >= 0 {
            en += 1;
            ec = cx.kids[ec].next;
        }
        rep.graph_n.insert(d.name, en);
        rep.frames.push(FrameRec { sym: d.name, size: frame });
        fi += 1;
    }
    sort(rep.frames) { a, b => slice_lt(sym_text(cx, a.sym), sym_text(cx, b.sym)) };
    var marks:      dictionary<i64, i64> = dictionary<i64, i64> {};
    var memo_total: dictionary<i64, i64> = dictionary<i64, i64> {};
    var memo_head:  dictionary<i64, i64> = dictionary<i64, i64> {};
    var memo_n:     dictionary<i64, i64> = dictionary<i64, i64> {};
    var stack:      i64[>..]             = [];
    var roots:      i64[>..]             = [];
    fi = 0;
    while fi < fn_decls.len {
        roots.push(cx.decls[fn_decls[fi]].name);
        fi += 1;
    }
    sort(roots) { a, b => slice_lt(sym_text(cx, a), sym_text(cx, b)) };
    rep.has_worst = false;
    rep.has_cycle = false;
    var ri = 0;
    while ri < roots.len {
        let root = roots[ri];
        let ok3, total, head, _pn, cyc_head, cyc_n = su_dfs(cx, rep, root, marks, memo_total, memo_head, memo_n, stack);
        if ok3 {
            rep.worst_from.insert(root, total);
            if !rep.has_worst || total > rep.worst_total {
                rep.has_worst = true;
                rep.worst_total = total;
                rep.worst_head = head;
                var wn = 0;
                var wc = head;
                while wc >= 0 {
                    wn += 1;
                    wc = cx.kids[wc].next;
                }
                rep.worst_n = wn;
            }
        } else {
            if !rep.has_cycle {
                rep.has_cycle = true;
                rep.cycle_head = cyc_head;
                rep.cycle_n = cyc_n;
            }
            var cur = cyc_head;
            while cur >= 0 {
                rep.cyclic.insert(cx.kids[cur].v, true);
                cur = cx.kids[cur].next;
            }
        }
        ri += 1;
    }
    if rep.has_cycle {
        rep.has_worst = false;
    }
}

fn su_count_handle_name(cx: Cx&, name: u8[:]) -> bool {
    if name == "spawn_int" { return true; }
    var i = 0;
    while i + 6 <= name.len {
        if name[i..i + 6] == "listen" { return true; }
        i += 1;
    }
    i = 0;
    while i + 6 <= name.len {
        if name[i..i + 6] == "accept" { return true; }
        i += 1;
    }
    return false;
}

recursive fn su_count_stmt(cx: Cx&, stmt: i64, n: i64&) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        su_count_expr(cx, s.d, n);
    } else if s.kind == ST_ASSIGN {
        su_count_expr(cx, s.a, n);
        su_count_expr(cx, s.c, n);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { su_count_expr(cx, s.a, n); }
    } else if s.kind == ST_EXPR {
        su_count_expr(cx, s.a, n);
    }
}

recursive fn su_count_block(cx: Cx&, blk: i64, n: i64&) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        su_count_stmt(cx, cur, n);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { su_count_expr(cx, fe, n); }
}

recursive fn su_count_expr(cx: Cx&, e: i64, n: i64&) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_CALL {
        let cal = cx.exprs[x.a];
        var cname: const u8[:] = "";
        if cal.kind == EK_IDENT {
            cname = sym_text(cx, cal.a);
        } else if cal.kind == EK_MEMBER {
            cname = sym_text(cx, cal.b);
        }
        if su_count_handle_name(cx, cname) { n += 1; }
        su_count_expr(cx, x.a, n);
        var cur = x.kid0;
        while cur >= 0 {
            su_count_expr(cx, cx.callargs[cur].expr, n);
            cur = cx.callargs[cur].next;
        }
        return;
    }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { su_count_expr(cx, part.expr, n); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            su_count_expr(cx, cx.kids[cur].v, n);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        if x.e >= 0 {
            su_count_expr(cx, x.e, n);
        } else if x.d >= 0 {
            su_count_block(cx, x.d, n);
        }
        return;
    }
    if k == EK_IF {
        su_count_expr(cx, x.a, n);
        su_count_block(cx, x.b, n);
        if x.c >= 0 { su_count_expr(cx, x.c, n); }
        return;
    }
    if k == EK_MATCH {
        su_count_expr(cx, x.a, n);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            if arm.guard_expr >= 0 { su_count_expr(cx, arm.guard_expr, n); }
            su_count_expr(cx, arm.expr, n);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        su_count_expr(cx, x.a, n);
        su_count_block(cx, x.b, n);
        return;
    }
    if k == EK_FOR {
        su_count_expr(cx, x.b, n);
        su_count_block(cx, x.c, n);
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        su_count_block(cx, x.a, n);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        su_count_expr(cx, x.a, n);
        return;
    }
    if k == EK_INDEX {
        su_count_expr(cx, x.a, n);
        su_count_expr(cx, x.b, n);
        return;
    }
    if k == EK_SLICERANGE {
        su_count_expr(cx, x.a, n);
        su_count_expr(cx, x.b, n);
        su_count_expr(cx, x.c, n);
        return;
    }
    if k == EK_MEMBER {
        su_count_expr(cx, x.a, n);
        return;
    }
    if k == EK_WITH {
        su_count_expr(cx, x.a, n);
        var cur = x.kid0;
        while cur >= 0 {
            su_count_expr(cx, cx.finits[cur].value, n);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            su_count_expr(cx, cx.finits[cur].value, n);
            cur = cx.finits[cur].next;
        }
        return;
    }
    if k == EK_UNOP {
        su_count_expr(cx, x.b, n);
        return;
    }
    if k == EK_BINOP {
        su_count_expr(cx, x.b, n);
        su_count_expr(cx, x.c, n);
        return;
    }
    if k == EK_ASSIGN {
        su_count_expr(cx, x.a, n);
        su_count_expr(cx, x.c, n);
        return;
    }
}

fn verify_resource_budgets(cx: Cx&) -> i64, i64 {
    var rep = StackRep {};
    analyze_stack(cx, rep);
    let lo = cx.diags.len;
    var ii = 0;
    while ii < cx.items.len {
        let item = cx.items[ii];
        if item.kind == 1 {
            let d = cx.decls[item.a];
            if d.rhs == RHS_FUNCTION {
                let fname = sym_text(cx, d.name);
                var kind_i = 0;
                while kind_i < 2 {
                    var kind = CK_STACK_BUDGET;
                    var label: const u8[:] = "stack_budget";
                    if kind_i == 1 {
                        kind = CK_HANDLE_BUDGET;
                        label = "handle_budget";
                    }
                    var clauses: i64[>..] = [];
                    var cc = d.b;
                    while cc < d.b + d.c {
                        if cx.contracts[cc].kind == kind { clauses.push(cc); }
                        cc += 1;
                    }
                    if clauses.len > 1 {
                        let bc = cx.contracts[clauses[1]];
                        var msg: u8[>..] = [];
                        format(msg, "duplicate ", label, " clause");
                        let idx = diag_error(cx, "HAPL_RESOURCE_BAD_CLAUSE", msg);
                        diag_span(cx, idx, bc.file, bc.start, bc.end);
                        kind_i += 1;
                        continue;
                    }
                    if clauses.len == 1 {
                        let clause = cx.contracts[clauses[0]];
                        var budget = -1;
                        var budget_ok = true;
                        let be = cx.exprs[clause.expr];
                        if be.kind == EK_INTLIT {
                            let v, okb = parse_u64_lit(arena_slice(be.a, be.b));
                            if okb { budget = v; }
                            else { budget_ok = false; }
                        } else {
                            budget_ok = false;
                        }
                        if !budget_ok {
                            var msg2: u8[>..] = [];
                            format(msg2, label, " must be a non-negative integer literal");
                            let idx2 = diag_error(cx, "HAPL_RESOURCE_BAD_CLAUSE", msg2);
                            diag_span(cx, idx2, clause.file, clause.start, clause.end);
                        } else if kind == CK_STACK_BUDGET {
                            var is_cyclic = false;
                            {
                                let cg = rep.cyclic.get(d.name);
                                if cg { is_cyclic = true; }
                            }
                            var wf = -1;
                            {
                                let wg = rep.worst_from.get(d.name);
                                if wg { wf = wg; }
                            }
                            if is_cyclic || wf < 0 {
                                var msg3: u8[>..] = [];
                                format(msg3, "stack budget exceeded in '", fname, "': worst-case stack is unbounded (recursive cycle) > budget ", budget);
                                let idx3 = diag_error(cx, "HAPL_STACK_BUDGET_EXCEEDED", msg3);
                                diag_span(cx, idx3, d.file, d.nstart, d.nend);
                            } else if wf > budget {
                                var msg4: u8[>..] = [];
                                format(msg4, "stack budget exceeded in '", fname, "': worst-case ", wf, " bytes > budget ", budget);
                                let idx4 = diag_error(cx, "HAPL_STACK_BUDGET_EXCEEDED", msg4);
                                diag_span(cx, idx4, d.file, d.nstart, d.nend);
                            }
                        } else {
                            var cnt: i64 = 0;
                            su_count_block(cx, d.d, cnt);
                            if cnt > budget {
                                var msg5: u8[>..] = [];
                                format(msg5, "handle budget exceeded in '", fname, "': ", cnt, " handle site(s) > budget ", budget);
                                let idx5 = diag_error(cx, "HAPL_HANDLE_BUDGET_EXCEEDED", msg5);
                                diag_span(cx, idx5, d.file, d.nstart, d.nend);
                            }
                        }
                    }
                    kind_i += 1;
                }
            }
        }
        ii += 1;
    }
    return lo, cx.diags.len;
}
