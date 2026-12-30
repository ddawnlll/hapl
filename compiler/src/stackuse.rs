//! Static stack-usage estimation (spec §5.9): per-function frame estimates
//! (parameters + bind-statement value sizes under the LP64 layout model)
//! and worst-case call-chain depth over the static call graph. This is a
//! documented lower-bound estimate from named locals, not a guarantee of
//! the C compiler's frame size (temporaries/spills are not counted).

use crate::ast::{Block, DeclRhs, Expr, ExprId, ExprKind, Item, LambdaBody, Program, Stmt};
use crate::check::ValueSig;
use crate::interner::{Interner, Symbol};
use crate::ty::{layout_of, NominalDef, Type};
use std::collections::HashMap;

pub struct StackReport {
    pub frames: Vec<(String, u64)>,
    pub worst: Option<(u64, Vec<String>)>,
    pub cycle: Option<Vec<String>>,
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
                    dfs(nxt, graph, frame_of, marks, memo, stack, interner)?;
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
    for root in &sorted_fns {
        match dfs(
            *root, &graph, &frame_of, &mut marks, &mut memo, &mut stack, interner,
        ) {
            Ok((total, path)) => {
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
                cycle = Some(cyc);
                break;
            }
        }
    }
    if cycle.is_some() {
        worst = None;
    }
    StackReport {
        frames,
        worst,
        cycle,
    }
}
