//! Allocation-free verification + allocation-site budgets (spec §4.1a, §5.5a).
//!
//! Conservative static analysis over the merged program AST: a function
//! is allocation-free when its body contains no allocating constructs
//! and it calls only allocation-free functions (fixpoint over the call
//! graph). The `allocation_free` clause turns any allocating site into
//! an error; `alloc_budget: N` caps the static allocation-site count.
//! Unknown callees (externs without bodies, methods, closure values)
//! count conservatively as allocating, except the print family with a
//! `String` argument and the numeric conversion intrinsics, which
//! allocate nothing.

use crate::ast::{
    Block, ContractKind, DeclRhs, Expr, ExprId, ExprKind, Item, LambdaBody, Program, Stmt,
};
use crate::diagnostic::Diagnostic;
use crate::interner::{Interner, Symbol};
use crate::span::Span;
use crate::ty::{NominalDef, Type};
use std::collections::HashMap;

const NONALLOC_INTRINSICS: &[&str] = &[
    "to_i64",
    "to_u64",
    "to_i32",
    "to_u32",
    "to_f64",
    "to_f32",
    "to_u8",
    "to_i8",
    "to_u16",
    "to_i16",
    "to_usize",
    "to_isize",
    // Kernel intrinsics that never allocate by construction (spec 5.7a/5.8/5.9).
    "addr_of",
    "addr_of_mut",
    "read_ptr",
    "write_ptr",
    "ptr_cast",
    "volatile_read",
    "volatile_write",
    "atomic_load",
    "atomic_store",
    "atomic_add",
    "atomic_compare_exchange",
    "atomic_thread_fence",
    "sizeof",
    "alignof",
    "offsetof",
    "compact_from_ptr",
    "compact_to_ptr",
    "compact_to_mut_ptr",
    "asm",
];

struct Ctx<'a> {
    interner: &'a Interner,
    expr_types: &'a HashMap<ExprId, Type>,
    defs: &'a [NominalDef],
    free: &'a HashMap<Symbol, bool>,
}

pub fn verify_allocation_free(
    program: &Program,
    interner: &Interner,
    expr_types: &HashMap<ExprId, Type>,
    defs: &[NominalDef],
) -> Vec<Diagnostic> {
    let mut fns: Vec<(Symbol, &crate::ast::Decl)> = Vec::new();
    for item in &program.items {
        if let Item::Decl(d) = item {
            if matches!(d.rhs, DeclRhs::Function { .. }) {
                fns.push((d.name, d));
            }
        }
    }
    // Fixpoint: optimistically allocation-free, demote on allocating sites.
    let mut free: HashMap<Symbol, bool> = fns.iter().map(|(n, _)| (*n, true)).collect();
    let mut counts: HashMap<Symbol, (usize, Vec<Span>)> = HashMap::new();
    for _ in 0..=fns.len() {
        let mut changed = false;
        let mut new_counts: HashMap<Symbol, (usize, Vec<Span>)> = HashMap::new();
        for (name, decl) in &fns {
            let DeclRhs::Function { body, .. } = &decl.rhs else {
                continue;
            };
            let ctx = Ctx {
                interner,
                expr_types,
                defs,
                free: &free,
            };
            let mut sites = Vec::new();
            walk_block(body, &ctx, &mut sites);
            new_counts.insert(*name, (sites.len(), sites));
        }
        for (name, _) in &fns {
            let now_free = new_counts.get(name).map(|(c, _)| *c == 0).unwrap_or(true);
            if free.get(name).copied().unwrap_or(true) != now_free {
                free.insert(*name, now_free);
                changed = true;
            }
        }
        counts = new_counts;
        if !changed {
            break;
        }
    }

    let mut diags = Vec::new();
    for (name, decl) in &fns {
        let DeclRhs::Function { contracts, .. } = &decl.rhs else {
            continue;
        };
        let has_free = contracts
            .iter()
            .any(|c| c.kind == ContractKind::AllocationFree);
        let budgets: Vec<_> = contracts
            .iter()
            .filter(|c| c.kind == ContractKind::AllocBudget)
            .collect();
        let fname = interner.resolve(*name).unwrap_or("?");
        if has_free && !budgets.is_empty() {
            diags.push(
                Diagnostic::error(
                    "HAPL_ALLOC_BAD_CLAUSE",
                    "allocation_free and alloc_budget are mutually exclusive",
                )
                .with_span(budgets[0].span),
            );
            continue;
        }
        if budgets.len() > 1 {
            diags.push(
                Diagnostic::error("HAPL_ALLOC_BAD_CLAUSE", "duplicate alloc_budget clause")
                    .with_span(budgets[1].span),
            );
            continue;
        }
        let mut budget: Option<u64> = None;
        if let Some(b) = budgets.first() {
            match &b.expr.kind {
                ExprKind::IntLit(s) => match s.parse::<u64>() {
                    Ok(n) => budget = Some(n),
                    Err(_) => diags.push(
                        Diagnostic::error(
                            "HAPL_ALLOC_BAD_CLAUSE",
                            "alloc_budget must be a non-negative integer literal",
                        )
                        .with_span(b.span),
                    ),
                },
                _ => diags.push(
                    Diagnostic::error(
                        "HAPL_ALLOC_BAD_CLAUSE",
                        "alloc_budget must be a non-negative integer literal",
                    )
                    .with_span(b.span),
                ),
            }
        }
        let Some((count, sites)) = counts.get(name) else {
            continue;
        };
        if has_free {
            for span in sites {
                diags.push(
                    Diagnostic::error(
                        "HAPL_ALLOC_IN_ALLOCATION_FREE",
                        format!("allocating expression in allocation-free function '{fname}'"),
                    )
                    .with_span(*span),
                );
            }
        } else if let Some(n) = budget {
            if (*count as u64) > n {
                diags.push(
                    Diagnostic::error(
                        "HAPL_ALLOC_BUDGET_EXCEEDED",
                        format!(
                            "allocation-site budget exceeded in '{fname}': {count} site(s) > budget {n}"
                        ),
                    )
                    .with_span(decl.name_span),
                );
            }
        }
    }
    diags
}

fn is_allocating_type(ty: &Type, defs: &[NominalDef], interner: &Interner) -> bool {
    match ty {
        Type::Str => true,
        Type::Nominal(id, _) => defs
            .get(*id)
            .map(|d| interner.resolve(d.name) == Some("Vec"))
            .unwrap_or(false),
        Type::Tuple(ts) => ts.iter().any(|t| is_allocating_type(t, defs, interner)),
        Type::Inout(inner) | Type::Slice(inner) => is_allocating_type(inner, defs, interner),
        _ => false,
    }
}

fn walk_block(b: &Block, ctx: &Ctx, sites: &mut Vec<Span>) {
    for stmt in &b.stmts {
        walk_stmt(stmt, ctx, sites);
    }
    if let Some(fe) = &b.final_expr {
        walk_expr(fe, ctx, sites);
    }
}

fn walk_stmt(stmt: &Stmt, ctx: &Ctx, sites: &mut Vec<Span>) {
    match stmt {
        Stmt::Bind { value, .. } => walk_expr(value, ctx, sites),
        Stmt::Assign { target, value, .. } => {
            walk_expr(target, ctx, sites);
            walk_expr(value, ctx, sites);
        }
        Stmt::Return { value, .. } => {
            if let Some(v) = value {
                walk_expr(v, ctx, sites);
            }
        }
        Stmt::Expr(e) => walk_expr(e, ctx, sites),
        Stmt::Break { .. } | Stmt::Continue { .. } => {}
    }
}

fn walk_expr(e: &Expr, ctx: &Ctx, sites: &mut Vec<Span>) {
    match &e.kind {
        ExprKind::IntLit(_)
        | ExprKind::FloatLit(_)
        | ExprKind::StrLit(_)
        | ExprKind::CharLit(_)
        | ExprKind::BoolLit(_)
        | ExprKind::Ident(_) => {}
        ExprKind::Interp(parts) => {
            sites.push(e.span);
            for p in parts {
                if let crate::ast::StrPartKind::Expr(ex) = &p.kind {
                    walk_expr(ex, ctx, sites);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) => {
            for x in es {
                walk_expr(x, ctx, sites);
            }
        }
        ExprKind::VecLit(es) => {
            sites.push(e.span);
            for x in es {
                walk_expr(x, ctx, sites);
            }
        }
        ExprKind::Lambda { body, .. } => {
            // Closure creation counts conservatively; the body is walked
            // so immediately-invoked lambdas cannot hide allocations.
            sites.push(e.span);
            match body {
                LambdaBody::Expr(ex) => walk_expr(ex, ctx, sites),
                LambdaBody::Block(b) => walk_block(b, ctx, sites),
            }
        }
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            walk_expr(cond, ctx, sites);
            walk_block(then_block, ctx, sites);
            if let Some(el) = else_expr {
                walk_expr(el, ctx, sites);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            walk_expr(scrutinee, ctx, sites);
            for arm in arms {
                if let Some(g) = &arm.guard {
                    walk_expr(g, ctx, sites);
                }
                walk_expr(&arm.expr, ctx, sites);
            }
        }
        ExprKind::While { cond, body } => {
            walk_expr(cond, ctx, sites);
            walk_block(body, ctx, sites);
        }
        ExprKind::For { iter, body, .. } => {
            walk_expr(iter, ctx, sites);
            walk_block(body, ctx, sites);
        }
        ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
            walk_block(b, ctx, sites);
        }
        ExprKind::Comptime(inner) | ExprKind::Try(inner) => walk_expr(inner, ctx, sites),
        ExprKind::Call { callee, args } => {
            match &callee.kind {
                ExprKind::Ident(sym) => {
                    let cname = ctx.interner.resolve(*sym).unwrap_or("");
                    if cname == "println" || cname == "print" {
                        let arg_allocates = match args.first() {
                            Some(a0) => !matches!(ctx.expr_types.get(&a0.expr.id), Some(Type::Str)),
                            None => false,
                        };
                        if arg_allocates {
                            sites.push(e.span);
                        }
                    } else if NONALLOC_INTRINSICS.contains(&cname) {
                        // Numeric conversion: no allocation.
                    } else if let Some(f) = ctx.free.get(sym) {
                        if !*f {
                            sites.push(e.span);
                        }
                    } else {
                        sites.push(e.span);
                    }
                }
                ExprKind::Member { base, .. } => {
                    sites.push(e.span);
                    walk_expr(base, ctx, sites);
                }
                _ => {
                    sites.push(e.span);
                    walk_expr(callee, ctx, sites);
                }
            }
            for a in args {
                walk_expr(&a.expr, ctx, sites);
            }
        }
        ExprKind::Index { base, index } => {
            walk_expr(base, ctx, sites);
            walk_expr(index, ctx, sites);
        }
        ExprKind::SliceRange { base, lo, hi } => {
            walk_expr(base, ctx, sites);
            walk_expr(lo, ctx, sites);
            walk_expr(hi, ctx, sites);
        }
        ExprKind::Member { base, .. } => walk_expr(base, ctx, sites),
        ExprKind::With { base, fields } => {
            walk_expr(base, ctx, sites);
            for f in fields {
                walk_expr(&f.value, ctx, sites);
            }
        }
        ExprKind::Construct { fields, .. } => {
            for f in fields {
                walk_expr(&f.value, ctx, sites);
            }
        }
        ExprKind::Unop { expr, .. } => walk_expr(expr, ctx, sites),
        ExprKind::BinOp { op, left, right } => {
            if *op != crate::ast::BinOp::Pipe {
                if let Some(ty) = ctx.expr_types.get(&e.id) {
                    if is_allocating_type(ty, ctx.defs, ctx.interner) {
                        sites.push(e.span);
                    }
                }
            }
            walk_expr(left, ctx, sites);
            walk_expr(right, ctx, sites);
        }
        ExprKind::Assign { target, value, .. } => {
            walk_expr(target, ctx, sites);
            walk_expr(value, ctx, sites);
        }
    }
}
