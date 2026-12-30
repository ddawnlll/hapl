//! Static stack-usage estimation (spec §5.9): per-function frame estimates
//! (parameters + bind-statement value sizes under the LP64 layout model)
//! and worst-case call-chain depth over the static call graph. This is a
//! documented lower-bound estimate from named locals, not a guarantee of
//! the C compiler's frame size (temporaries/spills are not counted).

use crate::ast::{
    Block, ContractKind, DeclRhs, Expr, ExprId, ExprKind, Item, LambdaBody, Program, Stmt,
};
use crate::check::ValueSig;
use crate::diagnostic::Diagnostic;
use crate::interner::{Interner, Symbol};
use crate::ty::{layout_of, NominalDef, Type};
use std::collections::HashMap;

pub struct StackReport {
    pub frames: Vec<(String, u64)>,
    pub worst: Option<(u64, Vec<String>)>,
    pub cycle: Option<Vec<String>>,
    pub worst_from: std::collections::HashMap<String, u64>,
    pub cyclic: Vec<String>,
}

struct Ctx<'a> {
    expr_types: &'a HashMap<ExprId, Type>,
    defs: &'a [NominalDef],
}

fn type_size(ty: &Type, ctx: &Ctx) -> u64 {
    layout_of(ty, ctx.defs).0
}

fn walk_block(
    b: &Block,
    ctx: &Ctx,
    frame: &mut u64,
    edges: &mut Vec<Symbol>,
    known: &HashMap<Symbol, ()>,
) {
    for stmt in &b.stmts {
        walk_stmt(stmt, ctx, frame, edges, known);
    }
    if let Some(fe) = &b.final_expr {
        walk_expr(fe, ctx, frame, edges, known);
    }
}

fn walk_stmt(
    stmt: &Stmt,
    ctx: &Ctx,
    frame: &mut u64,
    edges: &mut Vec<Symbol>,
    known: &HashMap<Symbol, ()>,
) {
    match stmt {
        Stmt::Bind { value, .. } => {
            if let Some(t) = ctx.expr_types.get(&value.id) {
                *frame += type_size(t, ctx);
            }
            walk_expr(value, ctx, frame, edges, known);
        }
        Stmt::Assign { target, value, .. } => {
            walk_expr(target, ctx, frame, edges, known);
            walk_expr(value, ctx, frame, edges, known);
        }
        Stmt::Return { value, .. } => {
            if let Some(v) = value {
                walk_expr(v, ctx, frame, edges, known);
            }
        }
        Stmt::Expr(e) => walk_expr(e, ctx, frame, edges, known),
        Stmt::Break { .. } | Stmt::Continue { .. } => {}
    }
}

fn walk_expr(
    e: &Expr,
    ctx: &Ctx,
    frame: &mut u64,
    edges: &mut Vec<Symbol>,
    known: &HashMap<Symbol, ()>,
) {
    match &e.kind {
        ExprKind::IntLit(_)
        | ExprKind::FloatLit(_)
        | ExprKind::StrLit(_)
        | ExprKind::CharLit(_)
        | ExprKind::BoolLit(_)
        | ExprKind::Ident(_) => {}
        ExprKind::Interp(parts) => {
            for p in parts {
                if let crate::ast::StrPartKind::Expr(ex) = &p.kind {
                    walk_expr(ex, ctx, frame, edges, known);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
            for x in es {
                walk_expr(x, ctx, frame, edges, known);
            }
        }
        ExprKind::Lambda { body, .. } => match body {
            LambdaBody::Expr(ex) => walk_expr(ex, ctx, frame, edges, known),
            LambdaBody::Block(b) => walk_block(b, ctx, frame, edges, known),
        },
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            walk_expr(cond, ctx, frame, edges, known);
            walk_block(then_block, ctx, frame, edges, known);
            if let Some(el) = else_expr {
                walk_expr(el, ctx, frame, edges, known);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            walk_expr(scrutinee, ctx, frame, edges, known);
            for arm in arms {
                if let Some(g) = &arm.guard {
                    walk_expr(g, ctx, frame, edges, known);
                }
                walk_expr(&arm.expr, ctx, frame, edges, known);
            }
        }
        ExprKind::While { cond, body } => {
            walk_expr(cond, ctx, frame, edges, known);
            walk_block(body, ctx, frame, edges, known);
        }
        ExprKind::For { iter, body, .. } => {
            walk_expr(iter, ctx, frame, edges, known);
            walk_block(body, ctx, frame, edges, known);
        }
        ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
            walk_block(b, ctx, frame, edges, known);
        }
        ExprKind::Comptime(inner) | ExprKind::Try(inner) => {
            walk_expr(inner, ctx, frame, edges, known)
        }
        ExprKind::Call { callee, args } => {
            if let ExprKind::Ident(fsym) = &callee.kind {
                if known.contains_key(fsym) {
                    edges.push(*fsym);
                }
            } else {
                walk_expr(callee, ctx, frame, edges, known);
            }
            for a in args {
                walk_expr(&a.expr, ctx, frame, edges, known);
            }
        }
        ExprKind::Index { base, index } => {
            walk_expr(base, ctx, frame, edges, known);
            walk_expr(index, ctx, frame, edges, known);
        }
        ExprKind::SliceRange { base, lo, hi } => {
            walk_expr(base, ctx, frame, edges, known);
            walk_expr(lo, ctx, frame, edges, known);
            walk_expr(hi, ctx, frame, edges, known);
        }
        ExprKind::Member { base, .. } => walk_expr(base, ctx, frame, edges, known),
        ExprKind::With { base, fields } => {
            walk_expr(base, ctx, frame, edges, known);
            for f in fields {
                walk_expr(&f.value, ctx, frame, edges, known);
            }
        }
        ExprKind::Construct { fields, .. } => {
            for f in fields {
                walk_expr(&f.value, ctx, frame, edges, known);
            }
        }
        ExprKind::Unop { expr, .. } => walk_expr(expr, ctx, frame, edges, known),
        ExprKind::BinOp { left, right, .. } => {
            walk_expr(left, ctx, frame, edges, known);
            walk_expr(right, ctx, frame, edges, known);
        }
        ExprKind::Assign { target, value, .. } => {
            walk_expr(target, ctx, frame, edges, known);
            walk_expr(value, ctx, frame, edges, known);
        }
    }
}

pub fn analyze_stack(
    program: &Program,
    interner: &Interner,
    expr_types: &HashMap<ExprId, Type>,
    defs: &[NominalDef],
    values: &HashMap<Symbol, ValueSig>,
) -> StackReport {
    let ctx = Ctx { expr_types, defs };
    let mut fns: Vec<(Symbol, &crate::ast::Decl)> = Vec::new();
    for item in &program.items {
        if let Item::Decl(d) = item {
            if matches!(d.rhs, DeclRhs::Function { .. }) {
                fns.push((d.name, d));
            }
        }
    }
    let known: HashMap<Symbol, ()> = fns.iter().map(|(n, _)| (*n, ())).collect();
    let mut frames: Vec<(String, u64)> = Vec::new();
    let mut frame_of: HashMap<Symbol, u64> = HashMap::new();
    let mut graph: HashMap<Symbol, Vec<Symbol>> = HashMap::new();
    for (sym, decl) in &fns {
        let DeclRhs::Function { body, .. } = &decl.rhs else {
            continue;
        };
        let mut frame: u64 = 0;
        if let Some(Type::Fn(ps, _)) = values.get(sym).map(|v| &v.ty) {
            for p in ps {
                frame += type_size(p, &ctx);
            }
        }
        let mut edges: Vec<Symbol> = Vec::new();
        walk_block(body, &ctx, &mut frame, &mut edges, &known);
        frame_of.insert(*sym, frame);
        graph.insert(*sym, edges);
        frames.push((interner.resolve(*sym).unwrap_or("?").to_string(), frame));
    }
    frames.sort_by(|a, b| a.0.cmp(&b.0));

    // Worst-case call-chain depth (frame-weighted longest path) with
    // cycle detection via DFS coloring.
    #[derive(Clone, Copy, PartialEq)]
    enum Mark {
        White,
        Gray,
        Black,
    }
    fn dfs(
        node: Symbol,
        graph: &HashMap<Symbol, Vec<Symbol>>,
        frame_of: &HashMap<Symbol, u64>,
        marks: &mut HashMap<Symbol, Mark>,
        memo: &mut HashMap<Symbol, (u64, Vec<Symbol>)>,
        stack: &mut Vec<Symbol>,
        interner: &Interner,
    ) -> Result<(u64, Vec<Symbol>), Vec<String>> {
        match marks.get(&node).copied().unwrap_or(Mark::White) {
            Mark::Black => return Ok(memo.get(&node).cloned().unwrap_or((0, Vec::new()))),
            Mark::Gray => {
                let start = stack.iter().position(|s| *s == node).unwrap_or(0);
                let mut cyc: Vec<String> = stack[start..]
                    .iter()
                    .map(|s| interner.resolve(*s).unwrap_or("?").to_string())
                    .collect();
                if let Some(first) = cyc.first().cloned() {
                    cyc.push(first);
                }
                return Err(cyc);
            }
            Mark::White => {}
        }
        marks.insert(node, Mark::Gray);
        stack.push(node);
        let mut best: (u64, Vec<Symbol>) = (frame_of.get(&node).copied().unwrap_or(0), vec![node]);
        if let Some(nexts) = graph.get(&node) {
            let mut sorted: Vec<Symbol> = nexts.clone();
            sorted.sort_by_key(|s| interner.resolve(*s).unwrap_or(""));
            sorted.dedup();
            for nxt in sorted {
                let (sub_total, sub_path) =
                    match dfs(nxt, graph, frame_of, marks, memo, stack, interner) {
                        Ok(v) => v,
                        Err(cyc) => {
                            stack.pop();
                            marks.insert(node, Mark::Black);
                            return Err(cyc);
                        }
                    };
                let total = frame_of.get(&node).copied().unwrap_or(0) + sub_total;
                if total > best.0 {
                    let mut path = vec![node];
                    path.extend(sub_path);
                    best = (total, path);
                }
            }
        }
        stack.pop();
        marks.insert(node, Mark::Black);
        memo.insert(node, best.clone());
        Ok(best)
    }

    let mut marks: HashMap<Symbol, Mark> = HashMap::new();
    let mut memo: HashMap<Symbol, (u64, Vec<Symbol>)> = HashMap::new();
    let mut stack: Vec<Symbol> = Vec::new();
    let mut worst: Option<(u64, Vec<String>)> = None;
    let mut cycle: Option<Vec<String>> = None;
    let mut sorted_fns: Vec<Symbol> = fns.iter().map(|(n, _)| *n).collect();
    sorted_fns.sort_by_key(|s| interner.resolve(*s).unwrap_or(""));
    let mut worst_from: std::collections::HashMap<String, u64> = std::collections::HashMap::new();
    let mut cyclic_set: std::collections::HashSet<String> = std::collections::HashSet::new();
    for root in &sorted_fns {
        match dfs(
            *root, &graph, &frame_of, &mut marks, &mut memo, &mut stack, interner,
        ) {
            Ok((total, path)) => {
                worst_from.insert(interner.resolve(*root).unwrap_or("?").to_string(), total);
                let named: Vec<String> = path
                    .iter()
                    .map(|s| interner.resolve(*s).unwrap_or("?").to_string())
                    .collect();
                match &worst {
                    Some((wt, _)) if *wt >= total => {}
                    _ => worst = Some((total, named)),
                }
            }
            Err(cyc) => {
                if cycle.is_none() {
                    cycle = Some(cyc.clone());
                }
                for n in cyc {
                    cyclic_set.insert(n);
                }
            }
        }
    }
    if cycle.is_some() {
        worst = None;
    }
    let mut cyclic: Vec<String> = cyclic_set.into_iter().collect();
    cyclic.sort();
    StackReport {
        frames,
        worst,
        cycle,
        worst_from,
        cyclic,
    }
}

fn count_handle_sites_in_block(b: &Block, interner: &Interner) -> usize {
    fn walk_expr(e: &Expr, interner: &Interner, n: &mut usize) {
        match &e.kind {
            ExprKind::Call { callee, args } => {
                let cname = match &callee.kind {
                    ExprKind::Ident(s) => interner.resolve(*s).unwrap_or("").to_string(),
                    ExprKind::Member { name, .. } => {
                        interner.resolve(*name).unwrap_or("").to_string()
                    }
                    _ => String::new(),
                };
                if cname == "spawn_int" || cname.contains("listen") || cname.contains("accept") {
                    *n += 1;
                }
                walk_expr(callee, interner, n);
                for a in args {
                    walk_expr(&a.expr, interner, n);
                }
            }
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let crate::ast::StrPartKind::Expr(ex) = &p.kind {
                        walk_expr(ex, interner, n);
                    }
                }
            }
            ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
                for x in es {
                    walk_expr(x, interner, n);
                }
            }
            ExprKind::Lambda { body, .. } => match body {
                LambdaBody::Expr(ex) => walk_expr(ex, interner, n),
                LambdaBody::Block(b) => walk_block(b, interner, n),
            },
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                walk_expr(cond, interner, n);
                walk_block(then_block, interner, n);
                if let Some(el) = else_expr {
                    walk_expr(el, interner, n);
                }
            }
            ExprKind::Match { scrutinee, arms } => {
                walk_expr(scrutinee, interner, n);
                for arm in arms {
                    if let Some(g) = &arm.guard {
                        walk_expr(g, interner, n);
                    }
                    walk_expr(&arm.expr, interner, n);
                }
            }
            ExprKind::While { cond, body } => {
                walk_expr(cond, interner, n);
                walk_block(body, interner, n);
            }
            ExprKind::For { iter, body, .. } => {
                walk_expr(iter, interner, n);
                walk_block(body, interner, n);
            }
            ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
                walk_block(b, interner, n)
            }
            ExprKind::Comptime(inner) | ExprKind::Try(inner) => walk_expr(inner, interner, n),
            ExprKind::Index { base, index } => {
                walk_expr(base, interner, n);
                walk_expr(index, interner, n);
            }
            ExprKind::SliceRange { base, lo, hi } => {
                walk_expr(base, interner, n);
                walk_expr(lo, interner, n);
                walk_expr(hi, interner, n);
            }
            ExprKind::Member { base, .. } => walk_expr(base, interner, n),
            ExprKind::With { base, fields } => {
                walk_expr(base, interner, n);
                for f in fields {
                    walk_expr(&f.value, interner, n);
                }
            }
            ExprKind::Construct { fields, .. } => {
                for f in fields {
                    walk_expr(&f.value, interner, n);
                }
            }
            ExprKind::Unop { expr, .. } => walk_expr(expr, interner, n),
            ExprKind::BinOp { left, right, .. } => {
                walk_expr(left, interner, n);
                walk_expr(right, interner, n);
            }
            ExprKind::Assign { target, value, .. } => {
                walk_expr(target, interner, n);
                walk_expr(value, interner, n);
            }
            _ => {}
        }
    }
    fn walk_stmt(stmt: &Stmt, interner: &Interner, n: &mut usize) {
        match stmt {
            Stmt::Bind { value, .. } => walk_expr(value, interner, n),
            Stmt::Assign { target, value, .. } => {
                walk_expr(target, interner, n);
                walk_expr(value, interner, n);
            }
            Stmt::Return { value, .. } => {
                if let Some(v) = value {
                    walk_expr(v, interner, n);
                }
            }
            Stmt::Expr(e) => walk_expr(e, interner, n),
            Stmt::Break { .. } | Stmt::Continue { .. } => {}
        }
    }
    fn walk_block(b: &Block, interner: &Interner, n: &mut usize) {
        for stmt in &b.stmts {
            walk_stmt(stmt, interner, n);
        }
        if let Some(fe) = &b.final_expr {
            walk_expr(fe, interner, n);
        }
    }
    let mut count = 0usize;
    walk_block(b, interner, &mut count);
    count
}

/// Enforce `stack_budget: N` / `handle_budget: N` clauses (spec 5.9a).
/// Stack budget compares against the frame-weighted worst-case depth
/// from the annotated function (unbounded when a recursive cycle is
/// reachable). Handle budget counts static handle-acquiring call
/// sites (`spawn_int`, `listen`/`accept` callees) in the body.
pub fn verify_resource_budgets(
    program: &Program,
    interner: &Interner,
    expr_types: &HashMap<ExprId, Type>,
    defs: &[NominalDef],
    values: &HashMap<Symbol, ValueSig>,
) -> Vec<Diagnostic> {
    let report = analyze_stack(program, interner, expr_types, defs, values);
    let cyclic_set: std::collections::HashSet<String> = report.cyclic.iter().cloned().collect();
    // A function is unbounded iff it has no finite worst-from entry
    // while a cycle exists somewhere it can reach; analyze_stack only
    // omits worst_from for cycle-involved/reaching functions, and the
    // cyclic set names the cycle members themselves. Approximate
    // reachability conservatively: any fn without worst_from is
    // treated as unbounded when budget-checking it directly.
    let mut diags = Vec::new();
    for item in &program.items {
        let Item::Decl(d) = item else { continue };
        let DeclRhs::Function {
            contracts, body, ..
        } = &d.rhs
        else {
            continue;
        };
        let fname = interner.resolve(d.name).unwrap_or("?");
        for (kind, label) in [
            (ContractKind::StackBudget, "stack_budget"),
            (ContractKind::HandleBudget, "handle_budget"),
        ] {
            let clauses: Vec<_> = contracts.iter().filter(|c| c.kind == kind).collect();
            if clauses.len() > 1 {
                diags.push(
                    Diagnostic::error(
                        "HAPL_RESOURCE_BAD_CLAUSE",
                        format!("duplicate {label} clause"),
                    )
                    .with_span(clauses[1].span),
                );
                continue;
            }
            let Some(clause) = clauses.first() else {
                continue;
            };
            let budget: u64 = match &clause.expr.kind {
                ExprKind::IntLit(s) => match s.parse::<u64>() {
                    Ok(n) => n,
                    Err(_) => {
                        diags.push(
                            Diagnostic::error(
                                "HAPL_RESOURCE_BAD_CLAUSE",
                                format!("{label} must be a non-negative integer literal"),
                            )
                            .with_span(clause.span),
                        );
                        continue;
                    }
                },
                _ => {
                    diags.push(
                        Diagnostic::error(
                            "HAPL_RESOURCE_BAD_CLAUSE",
                            format!("{label} must be a non-negative integer literal"),
                        )
                        .with_span(clause.span),
                    );
                    continue;
                }
            };
            if kind == ContractKind::StackBudget {
                if cyclic_set.contains(fname) || !report.worst_from.contains_key(fname) {
                    diags.push(
                        Diagnostic::error(
                            "HAPL_STACK_BUDGET_EXCEEDED",
                            format!(
                                "stack budget exceeded in '{fname}': worst-case stack is unbounded (recursive cycle) > budget {budget}"
                            ),
                        )
                        .with_span(d.name_span),
                    );
                } else if let Some(total) = report.worst_from.get(fname) {
                    if *total > budget {
                        diags.push(
                            Diagnostic::error(
                                "HAPL_STACK_BUDGET_EXCEEDED",
                                format!(
                                    "stack budget exceeded in '{fname}': worst-case {total} bytes > budget {budget}"
                                ),
                            )
                            .with_span(d.name_span),
                        );
                    }
                }
            } else {
                let count = count_handle_sites_in_block(body, interner) as u64;
                if count > budget {
                    diags.push(
                        Diagnostic::error(
                            "HAPL_HANDLE_BUDGET_EXCEEDED",
                            format!(
                                "handle budget exceeded in '{fname}': {count} handle site(s) > budget {budget}"
                            ),
                        )
                        .with_span(d.name_span),
                    );
                }
            }
        }
    }
    diags
}
