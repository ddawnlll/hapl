// HLIR: pipe desugaring in place over the arena AST, mirroring
// hlir.rs (which clones then rewrites). `x |> f` -> `f(x)`,
// `x |> f(a)` -> `f(x, a)`. The pipe node keeps its span, gets a
// fresh ExprId >= 1<<30 (cx.hl_next), and becomes a Call. Runs after
// contracts in the pipeline (contracts see the original AST, as in
// Rust where HLIR is a clone). expr_types are keyed by parser ids
// and are not updated for synthetic nodes (Rust behaves the same:
// lookup misses yield None downstream).

import std;
import cx;

fn hlir_fresh(cx: Cx&) -> i64 {
    let id = cx.hl_next;
    cx.hl_next += 1;
    return id;
}

fn hlir_lower(cx: Cx&) {
    cx.hl_next = 1073741824;
    var i = 0;
    while i < cx.items.len {
        let item = cx.items[i];
        if item.kind == 2 {
            hlir_rewrite_expr(cx, item.a);
        } else if item.kind == 1 {
            hlir_rewrite_decl(cx, item.a);
        }
        i += 1;
    }
}

fn hlir_rewrite_decl(cx: Cx&, decl: i64) {
    let d = cx.decls[decl];
    var i = d.tp0;
    while i < d.tp0 + d.tpn {
        if cx.tparams[i].bound >= 0 {
            hlir_rewrite_type(cx, cx.tparams[i].bound);
        }
        i += 1;
    }
    if d.rhs == RHS_OPAQUE {
        hlir_rewrite_type(cx, d.a);
        var j = d.b;
        while j < d.b + d.c {
            hlir_rewrite_type(cx, cx.ops[j].ty);
            if cx.ops[j].impl_expr >= 0 {
                hlir_rewrite_expr(cx, cx.ops[j].impl_expr);
            }
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            hlir_rewrite_expr(cx, cx.contracts[cc].expr);
            cc += 1;
        }
    } else if d.rhs == RHS_STRUCT {
        var j = d.a;
        while j < d.a + d.b {
            hlir_rewrite_type(cx, cx.fdecls[j].ty);
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            hlir_rewrite_expr(cx, cx.contracts[cc].expr);
            cc += 1;
        }
    } else if d.rhs == RHS_ENUM {
        var j = d.a;
        while j < d.a + d.b {
            let v = cx.variants[j];
            if v.payload == 1 {
                var cur = v.a;
                while cur >= 0 {
                    hlir_rewrite_type(cx, cx.kids[cur].v);
                    cur = cx.kids[cur].next;
                }
            } else if v.payload == 2 {
                var fj = v.a;
                while fj < v.a + v.b {
                    hlir_rewrite_type(cx, cx.fdecls[fj].ty);
                    fj += 1;
                }
            }
            j += 1;
        }
        var cc = d.d;
        while cc < d.d + d.e {
            hlir_rewrite_expr(cx, cx.contracts[cc].expr);
            cc += 1;
        }
    } else if d.rhs == RHS_INTERFACE {
        var j = d.a;
        while j < d.a + d.b {
            hlir_rewrite_type(cx, cx.mdecls[j].ty);
            j += 1;
        }
    } else if d.rhs == RHS_FUNCTION {
        hlir_rewrite_sig(cx, d.a);
        var cc = d.b;
        while cc < d.b + d.c {
            hlir_rewrite_expr(cx, cx.contracts[cc].expr);
            cc += 1;
        }
        hlir_rewrite_block(cx, d.d);
    } else if d.rhs == RHS_EXTERN {
        hlir_rewrite_sig(cx, d.c);
    } else if d.rhs == RHS_VALUE {
        hlir_rewrite_type(cx, d.a);
        hlir_rewrite_expr(cx, d.b);
    }
    // methods declared on the type (Rust hlir does not rewrite these;
    // method bodies keep pipes for MLIR — replicate exactly).
}

fn hlir_rewrite_sig(cx: Cx&, sig: i64) {
    let s = cx.sigs[sig];
    var i = s.param0;
    while i < s.param0 + s.paramn {
        if cx.params[i].ty >= 0 {
            hlir_rewrite_type(cx, cx.params[i].ty);
        }
        i += 1;
    }
    hlir_rewrite_type(cx, s.ret);
}

recursive fn hlir_rewrite_type(cx: Cx&, ty: i64) {
    let t = cx.tys[ty];
    if t.kind == TY_NAMED {
        var cur = t.kid0;
        while cur >= 0 {
            hlir_rewrite_type(cx, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if t.kind == TY_FN {
        var cur = t.kid0;
        while cur >= 0 {
            hlir_rewrite_type(cx, cx.fnpts[cur].ty);
            cur = cx.fnpts[cur].next;
        }
        hlir_rewrite_type(cx, t.a);
    } else if t.kind == TY_TUPLE {
        var cur = t.kid0;
        while cur >= 0 {
            hlir_rewrite_type(cx, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if t.kind == TY_SLICE || t.kind == TY_INOUT {
        hlir_rewrite_type(cx, t.a);
    } else if t.kind == TY_ARRAY {
        hlir_rewrite_type(cx, t.a);
        hlir_rewrite_expr(cx, t.b);
    } else if t.kind == TY_POINTER {
        hlir_rewrite_type(cx, t.b);
    }
}

recursive fn hlir_rewrite_block(cx: Cx&, blk: i64) {
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        hlir_rewrite_stmt(cx, cur);
        cur = cx.stmts[cur].next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { hlir_rewrite_expr(cx, fe); }
}

recursive fn hlir_rewrite_stmt(cx: Cx&, stmt: i64) {
    let s = cx.stmts[stmt];
    if s.kind == ST_BIND {
        if s.c >= 0 { hlir_rewrite_type(cx, s.c); }
        hlir_rewrite_expr(cx, s.d);
    } else if s.kind == ST_ASSIGN {
        hlir_rewrite_expr(cx, s.a);
        hlir_rewrite_expr(cx, s.c);
    } else if s.kind == ST_RETURN {
        if s.a >= 0 { hlir_rewrite_expr(cx, s.a); }
    } else if s.kind == ST_EXPR {
        hlir_rewrite_expr(cx, s.a);
    }
}

recursive fn hlir_rewrite_expr(cx: Cx&, e: i64) {
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { hlir_rewrite_expr(cx, part.expr); }
            cur = part.next;
        }
    } else if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            hlir_rewrite_expr(cx, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if k == EK_LAMBDA {
        if x.c >= 0 { hlir_rewrite_type(cx, x.c); }
        if x.e >= 0 {
            hlir_rewrite_expr(cx, x.e);
        } else if x.d >= 0 {
            hlir_rewrite_block(cx, x.d);
        }
    } else if k == EK_IF {
        hlir_rewrite_expr(cx, x.a);
        hlir_rewrite_block(cx, x.b);
        if x.c >= 0 { hlir_rewrite_expr(cx, x.c); }
    } else if k == EK_MATCH {
        hlir_rewrite_expr(cx, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            if arm.guard_expr >= 0 { hlir_rewrite_expr(cx, arm.guard_expr); }
            hlir_rewrite_expr(cx, arm.expr);
            cur = arm.next;
        }
    } else if k == EK_WHILE {
        hlir_rewrite_expr(cx, x.a);
        hlir_rewrite_block(cx, x.b);
    } else if k == EK_FOR {
        hlir_rewrite_expr(cx, x.b);
        hlir_rewrite_block(cx, x.c);
    } else if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        hlir_rewrite_block(cx, x.a);
    } else if k == EK_COMPTIME || k == EK_TRY {
        hlir_rewrite_expr(cx, x.a);
    } else if k == EK_CALL {
        hlir_rewrite_expr(cx, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            hlir_rewrite_expr(cx, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
    } else if k == EK_INDEX {
        hlir_rewrite_expr(cx, x.a);
        hlir_rewrite_expr(cx, x.b);
    } else if k == EK_SLICERANGE {
        hlir_rewrite_expr(cx, x.a);
        hlir_rewrite_expr(cx, x.b);
        hlir_rewrite_expr(cx, x.c);
    } else if k == EK_MEMBER {
        hlir_rewrite_expr(cx, x.a);
    } else if k == EK_WITH {
        hlir_rewrite_expr(cx, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            hlir_rewrite_expr(cx, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
    } else if k == EK_CONSTRUCT {
        var cur = x.kid0;
        while cur >= 0 {
            hlir_rewrite_expr(cx, cx.finits[cur].value);
            cur = cx.finits[cur].next;
        }
    } else if k == EK_UNOP {
        hlir_rewrite_expr(cx, x.b);
    } else if k == EK_BINOP {
        hlir_rewrite_expr(cx, x.b);
        hlir_rewrite_expr(cx, x.c);
    } else if k == EK_ASSIGN {
        hlir_rewrite_expr(cx, x.a);
        hlir_rewrite_expr(cx, x.c);
    }
    // Pipe desugaring (bottom-up, after children) — mirrors hlir.rs.
    let now = cx.exprs[e];
    if now.kind == EK_BINOP && now.a == BO_PIPE {
        let left = now.b;
        let right = now.c;
        let re = cx.exprs[right];
        var callee = right;
        var args_head = -1;
        var args_count = 1;
        if re.kind == EK_CALL {
            callee = re.a;
            args_head = re.kid0;
            args_count = re.kidn + 1;
        }
        let nidx = cx.callargs.len;
        cx.callargs.push(CallArg { next: args_head, expr: left, inout: false });
        cx.exprs[e].kind = EK_CALL;
        cx.exprs[e].a = callee;
        cx.exprs[e].b = 0;
        cx.exprs[e].c = -1;
        cx.exprs[e].kid0 = nidx;
        cx.exprs[e].kidn = args_count;
        cx.exprs[e].id = hlir_fresh(cx);
    }
}

recursive fn hlir_count_pipes(cx: Cx&, e: i64) -> i64 {
    var n = 0;
    if cx.exprs[e].kind == EK_BINOP && cx.exprs[e].a == BO_PIPE { n += 1; }
    let x = cx.exprs[e];
    if x.kind == EK_CALL {
        n += hlir_count_pipes(cx, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            n += hlir_count_pipes(cx, cx.callargs[cur].expr);
            cur = cx.callargs[cur].next;
        }
    } else if x.kind == EK_BINOP {
        n += hlir_count_pipes(cx, x.b);
        n += hlir_count_pipes(cx, x.c);
    }
    return n;
}
