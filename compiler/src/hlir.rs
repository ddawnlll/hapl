//! High-level IR (HLIR): the typed, lightly-lowered program that later
//! phases (memory analysis, C backend) consume.
//!
//! HLIR v0 = the AST after (a) type checking has attached a pruned [`Type`]
//! to every expression id, and (b) pipe operators are desugared into plain
//! calls (`x |> f` → `f(x)`, `x |> f(a)` → `f(x, a)`). This mirrors the
//! legacy compiler's "typed envelope" Core IR idea (audit §2.6) in modern
//! form: names are still symbols here; DefId resolution for locals lands
//! with the memory analysis (task 5), which rewrites binders.

use crate::ast::*;
use crate::ty::Type;
use std::collections::HashMap;

pub struct TypedProgram {
    /// Pipe-desugared program (a clone; the AST is untouched).
    pub program: Program,
    /// Pruned type of every AST expression (by `ExprId`), from the checker.
    pub expr_types: HashMap<ExprId, Type>,
}

pub fn lower_to_hlir(program: &Program, expr_types: HashMap<ExprId, Type>) -> TypedProgram {
    let mut hlir = program.clone();
    let mut next_id: u32 = 1 << 30;
    rewrite_program(&mut hlir, &mut next_id);
    TypedProgram {
        program: hlir,
        expr_types,
    }
}

fn fresh(next: &mut u32) -> ExprId {
    let id = ExprId(*next);
    *next += 1;
    id
}

fn rewrite_program(p: &mut Program, next: &mut u32) {
    for item in &mut p.items {
        match item {
            Item::Import(_) => {}
            Item::StaticAssert { expr, .. } => rewrite_expr(expr, next),
            Item::Decl(d) => rewrite_decl(d, next),
        }
    }
}

fn rewrite_decl(d: &mut Decl, next: &mut u32) {
    for tp in &mut d.type_params {
        if let Some(b) = &mut tp.bound {
            rewrite_type(b, next);
        }
    }
    match &mut d.rhs {
        DeclRhs::Opaque {
            repr,
            operators,
            contracts,
        } => {
            rewrite_type(repr, next);
            for op in operators.iter_mut() {
                rewrite_type(&mut op.ty, next);
                if let Some(e) = &mut op.implementation {
                    rewrite_expr(e, next);
                }
            }
            for c in contracts.iter_mut() {
                rewrite_expr(&mut c.expr, next);
            }
        }
        DeclRhs::Struct {
            fields, contracts, ..
        } => {
            for f in fields.iter_mut() {
                rewrite_type(&mut f.ty, next);
            }
            for c in contracts.iter_mut() {
                rewrite_expr(&mut c.expr, next);
            }
        }
        DeclRhs::Enum {
            variants,
            contracts,
        } => {
            for v in variants.iter_mut() {
                match &mut v.payload {
                    VariantPayload::Tuple(tys) => {
                        for t in tys.iter_mut() {
                            rewrite_type(t, next);
                        }
                    }
                    VariantPayload::Struct(fields) => {
                        for f in fields.iter_mut() {
                            rewrite_type(&mut f.ty, next);
                        }
                    }
                    VariantPayload::Unit => {}
                }
            }
            for c in contracts.iter_mut() {
                rewrite_expr(&mut c.expr, next);
            }
        }
        DeclRhs::Interface { methods } => {
            for m in methods.iter_mut() {
                rewrite_type(&mut m.ty, next);
            }
        }
        DeclRhs::Function {
            sig,
            contracts,
            body,
        } => {
            rewrite_sig(sig, next);
            for c in contracts.iter_mut() {
                rewrite_expr(&mut c.expr, next);
            }
            rewrite_block(body, next);
        }
        DeclRhs::Extern { sig, .. } => rewrite_sig(sig, next),
        DeclRhs::Value { ty, value } => {
            rewrite_type(ty, next);
            rewrite_expr(value, next);
        }
    }
}

fn rewrite_sig(sig: &mut FnSig, next: &mut u32) {
    for p in &mut sig.params {
        if let Some(t) = &mut p.ty {
            rewrite_type(t, next);
        }
    }
    rewrite_type(&mut sig.ret, next);
}

fn rewrite_type(t: &mut TypeExpr, next: &mut u32) {
    match &mut t.kind {
        TypeKind::Named { args, .. } => {
            for a in args.iter_mut() {
                rewrite_type(a, next);
            }
        }
        TypeKind::Fn { params, ret } => {
            for p in params.iter_mut() {
                rewrite_type(&mut p.ty, next);
            }
            rewrite_type(ret, next);
        }
        TypeKind::Tuple(ts) => {
            for x in ts.iter_mut() {
                rewrite_type(x, next);
            }
        }
        TypeKind::Slice(i) | TypeKind::Inout(i) => rewrite_type(i, next),
        TypeKind::Array { elem, len } => {
            rewrite_type(elem, next);
            rewrite_expr(len, next);
        }
        TypeKind::Pointer { inner, .. } => rewrite_type(inner, next),
    }
}

fn rewrite_block(b: &mut Block, next: &mut u32) {
    for s in &mut b.stmts {
        rewrite_stmt(s, next);
    }
    if let Some(e) = &mut b.final_expr {
        rewrite_expr(e, next);
    }
}

fn rewrite_stmt(s: &mut Stmt, next: &mut u32) {
    match s {
        Stmt::Bind { ty, value, .. } => {
            if let Some(t) = ty {
                rewrite_type(t, next);
            }
            rewrite_expr(value, next);
        }
        Stmt::Assign { target, value, .. } => {
            rewrite_expr(target, next);
            rewrite_expr(value, next);
        }
        Stmt::Return { value, .. } => {
            if let Some(v) = value {
                rewrite_expr(v, next);
            }
        }
        Stmt::Expr(e) => rewrite_expr(e, next),
        Stmt::Break { .. } | Stmt::Continue { .. } => {}
    }
}

fn rewrite_expr(e: &mut Expr, next: &mut u32) {
    // children first (bottom-up), then this node's pipe desugaring
    match &mut e.kind {
        ExprKind::Interp(parts) => {
            for p in parts.iter_mut() {
                if let StrPartKind::Expr(inner) = &mut p.kind {
                    rewrite_expr(inner, next);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
            for x in es.iter_mut() {
                rewrite_expr(x, next);
            }
        }
        ExprKind::Lambda { ret, body, .. } => {
            if let Some(r) = ret {
                rewrite_type(r, next);
            }
            match body {
                LambdaBody::Expr(be) => rewrite_expr(be, next),
                LambdaBody::Block(b) => rewrite_block(b, next),
            }
        }
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            rewrite_expr(cond, next);
            rewrite_block(then_block, next);
            if let Some(el) = else_expr {
                rewrite_expr(el, next);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            rewrite_expr(scrutinee, next);
            for a in arms.iter_mut() {
                if let Some(g) = &mut a.guard {
                    rewrite_expr(g, next);
                }
                rewrite_expr(&mut a.expr, next);
            }
        }
        ExprKind::While { cond, body } => {
            rewrite_expr(cond, next);
            rewrite_block(body, next);
        }
        ExprKind::For { iter, body, .. } => {
            rewrite_expr(iter, next);
            rewrite_block(body, next);
        }
        ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => rewrite_block(b, next),
        ExprKind::Comptime(inner) | ExprKind::Try(inner) => rewrite_expr(inner, next),
        ExprKind::Call { callee, args } => {
            rewrite_expr(callee, next);
            for a in args.iter_mut() {
                rewrite_expr(&mut a.expr, next);
            }
        }
        ExprKind::Index { base, index } => {
            rewrite_expr(base, next);
            rewrite_expr(index, next);
        }
        ExprKind::SliceRange { base, lo, hi } => {
            rewrite_expr(base, next);
            rewrite_expr(lo, next);
            rewrite_expr(hi, next);
        }
        ExprKind::Member { base, .. } => rewrite_expr(base, next),
        ExprKind::With { base, fields } => {
            rewrite_expr(base, next);
            for f in fields.iter_mut() {
                rewrite_expr(&mut f.value, next);
            }
        }
        ExprKind::Construct { fields, .. } => {
            for f in fields.iter_mut() {
                rewrite_expr(&mut f.value, next);
            }
        }
        ExprKind::Unop { expr, .. } => rewrite_expr(expr, next),
        ExprKind::BinOp { left, right, .. } => {
            rewrite_expr(left, next);
            rewrite_expr(right, next);
        }
        ExprKind::Assign { target, value, .. } => {
            rewrite_expr(target, next);
            rewrite_expr(value, next);
        }
        ExprKind::Ident(_)
        | ExprKind::IntLit(_)
        | ExprKind::FloatLit(_)
        | ExprKind::StrLit(_)
        | ExprKind::CharLit(_)
        | ExprKind::BoolLit(_) => {}
    }

    if let ExprKind::BinOp {
        op: BinOp::Pipe,
        left: _,
        right: _,
    } = &mut e.kind
    {
        let placeholder = ExprKind::BoolLit(false);
        let taken = std::mem::replace(&mut e.kind, placeholder);
        if let ExprKind::BinOp {
            left: l, right: r, ..
        } = taken
        {
            let (rid, rspan) = (r.id, r.span);
            let (callee, args): (Expr, Vec<CallArg>) = match r.kind {
                ExprKind::Call { callee: c, args: a } => (*c, a),
                other => (
                    Expr {
                        id: rid,
                        span: rspan,
                        kind: other,
                    },
                    Vec::new(),
                ),
            };
            let mut new_args: Vec<CallArg> = Vec::with_capacity(args.len() + 1);
            new_args.push(CallArg {
                inout: false,
                expr: Box::new(*l),
            });
            new_args.extend(args);
            let id = fresh(next);
            e.kind = ExprKind::Call {
                callee: Box::new(callee),
                args: new_args,
            };
            e.id = id;
        }
    }
}
