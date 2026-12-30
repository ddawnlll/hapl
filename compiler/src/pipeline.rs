//! Shared compiler pipeline (used by the CLI driver and the LSP server).

use crate::diagnostic::Diagnostic;
use crate::mlir::MirProgram;
use crate::resolve::resolve;
use crate::span::SourceMap;
use std::path::Path;

pub struct PipelineFull {
    pub diags: Vec<Diagnostic>,
    pub mir: Option<MirProgram>,
    pub program: Option<crate::ast::Program>,
    pub interner: Option<crate::interner::Interner>,
    pub type_names: std::collections::HashMap<crate::ast::ExprId, String>,
    pub sites: Vec<crate::contracts::ClauseSite>,
    pub comments: Vec<(crate::span::FileId, crate::lexer::Comment)>,
}

pub fn run_pipeline_full(path: &str, sources: &mut SourceMap) -> PipelineFull {
    let std_root = crate::loader::find_std_root(None);
    let (loaded, load_diags) =
        crate::loader::load_program(Path::new(path), sources, std_root.as_deref());
    let mut diags = load_diags;
    let comments = loaded.comments.clone();
    let mut interner = loaded.interner;
    let program = loaded.program;
    let empty = PipelineFull {
        diags: Vec::new(),
        mir: None,
        program: None,
        interner: None,
        type_names: Default::default(),
        sites: Vec::new(),
        comments,
    };
    if diags.iter().any(Diagnostic::has_error) {
        let mut r = empty;
        r.diags = diags;
        return r;
    }
    diags.extend(resolve(&program, &mut interner));
    if diags.iter().any(Diagnostic::has_error) {
        let mut r = empty;
        r.diags = diags;
        r.program = Some(program);
        r.interner = Some(interner);
        return r;
    }
    let specials = crate::check::special_symbols(&mut interner);
    let checked = crate::check::typecheck(&program, &interner, &specials);
    let type_names = checked.type_names.clone();
    let type_diags = checked.diagnostics.clone();
    diags.extend(type_diags);
    if diags.iter().any(Diagnostic::has_error) {
        let mut r = empty;
        r.diags = diags;
        r.program = Some(program);
        r.interner = Some(interner);
        r.type_names = type_names;
        return r;
    }
    let (contract_diags, sites) = crate::contracts::analyze_contracts_full_with(
        &program,
        &interner,
        std::env::var("HAPL_VERIFY_SMT")
            .map(|v| v == "1" || v == "true")
            .unwrap_or(false),
    );
    let contracts_clean = !contract_diags.iter().any(Diagnostic::has_error);
    diags.extend(contract_diags);
    if !contracts_clean {
        let mut r = empty;
        r.diags = diags;
        r.program = Some(program);
        r.interner = Some(interner);
        r.type_names = type_names;
        r.sites = sites;
        return r;
    }
    let alloc_diags = crate::allocfree::verify_allocation_free(
        &program,
        &interner,
        &checked.expr_types,
        &checked.defs,
    );
    let alloc_clean = !alloc_diags.iter().any(Diagnostic::has_error);
    diags.extend(alloc_diags);
    if !alloc_clean {
        let mut r = empty;
        r.diags = diags;
        r.program = Some(program);
        r.interner = Some(interner);
        r.type_names = type_names;
        r.sites = sites;
        return r;
    }
    let resource_diags = crate::stackuse::verify_resource_budgets(
        &program,
        &interner,
        &checked.expr_types,
        &checked.defs,
        &checked.values,
    );
    let resource_clean = !resource_diags.iter().any(Diagnostic::has_error);
    diags.extend(resource_diags);
    if !resource_clean {
        let mut r = empty;
        r.diags = diags;
        r.program = Some(program);
        r.interner = Some(interner);
        r.type_names = type_names;
        r.sites = sites;
        return r;
    }
    let hlir = crate::hlir::lower_to_hlir(&program, checked.expr_types.clone());
    let memory = crate::memory::analyze_memory(&hlir, &interner, &checked.defs);
    let memory_clean = !memory.diagnostics.iter().any(Diagnostic::has_error);
    diags.extend(memory.diagnostics);
    if !memory_clean {
        let mut r = empty;
        r.diags = diags;
        r.program = Some(program);
        r.interner = Some(interner);
        r.type_names = type_names;
        r.sites = sites;
        return r;
    }
    let (mir, mlir_diags) = crate::mlir::lower_program(
        &hlir,
        &interner,
        &checked.defs,
        &checked.values,
        &sites,
        &checked.methods,
        &crate::loader::module_stems(sources),
    );
    diags.extend(mlir_diags);
    PipelineFull {
        diags,
        mir,
        program: Some(program),
        interner: Some(interner),
        type_names,
        sites,
        comments: {
            let r = empty;
            r.comments
        },
    }
}

pub fn collect_exprs(
    program: &crate::ast::Program,
    out: &mut Vec<(
        crate::ast::ExprId,
        crate::span::Span,
        Option<crate::interner::Symbol>,
    )>,
) {
    fn expr(
        e: &crate::ast::Expr,
        out: &mut Vec<(
            crate::ast::ExprId,
            crate::span::Span,
            Option<crate::interner::Symbol>,
        )>,
    ) {
        let ident = if let crate::ast::ExprKind::Ident(s) = &e.kind {
            Some(*s)
        } else {
            None
        };
        out.push((e.id, e.span, ident));
        match &e.kind {
            crate::ast::ExprKind::Interp(parts) => {
                for p in parts {
                    if let crate::ast::StrPartKind::Expr(inner) = &p.kind {
                        expr(inner, out);
                    }
                }
            }
            crate::ast::ExprKind::Tuple(es) | crate::ast::ExprKind::Array(es) => {
                for x in es {
                    expr(x, out);
                }
            }
            crate::ast::ExprKind::Lambda { body, .. } => match body {
                crate::ast::LambdaBody::Expr(be) => expr(be, out),
                crate::ast::LambdaBody::Block(b) => block(b, out),
            },
            crate::ast::ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                expr(cond, out);
                block(then_block, out);
                if let Some(el) = else_expr {
                    expr(el, out);
                }
            }
            crate::ast::ExprKind::Match { scrutinee, arms } => {
                expr(scrutinee, out);
                for a in arms {
                    if let Some(g) = &a.guard {
                        expr(g, out);
                    }
                    expr(&a.expr, out);
                }
            }
            crate::ast::ExprKind::While { cond, body } => {
                expr(cond, out);
                block(body, out);
            }
            crate::ast::ExprKind::For { iter, body, .. } => {
                expr(iter, out);
                block(body, out);
            }
            crate::ast::ExprKind::Region(b)
            | crate::ast::ExprKind::Unsafe(b)
            | crate::ast::ExprKind::Block(b) => block(b, out),
            crate::ast::ExprKind::Comptime(i) | crate::ast::ExprKind::Try(i) => expr(i, out),
            crate::ast::ExprKind::Call { callee, args } => {
                expr(callee, out);
                for a in args {
                    expr(&a.expr, out);
                }
            }
            crate::ast::ExprKind::Index { base, index } => {
                expr(base, out);
                expr(index, out);
            }
            crate::ast::ExprKind::SliceRange { base, lo, hi } => {
                expr(base, out);
                expr(lo, out);
                expr(hi, out);
            }
            crate::ast::ExprKind::Member { base, .. } => expr(base, out),
            crate::ast::ExprKind::With { base, fields } => {
                expr(base, out);
                for f in fields {
                    expr(&f.value, out);
                }
            }
            crate::ast::ExprKind::Construct { fields, .. } => {
                for f in fields {
                    expr(&f.value, out);
                }
            }
            crate::ast::ExprKind::Unop { expr: inner, .. } => expr(inner, out),
            crate::ast::ExprKind::BinOp { left, right, .. } => {
                expr(left, out);
                expr(right, out);
            }
            crate::ast::ExprKind::Assign { target, value, .. } => {
                expr(target, out);
                expr(value, out);
            }
            _ => {}
        }
    }
    fn block(
        b: &crate::ast::Block,
        out: &mut Vec<(
            crate::ast::ExprId,
            crate::span::Span,
            Option<crate::interner::Symbol>,
        )>,
    ) {
        for s in &b.stmts {
            match s {
                crate::ast::Stmt::Bind { value, .. } => expr(value, out),
                crate::ast::Stmt::Assign { target, value, .. } => {
                    expr(target, out);
                    expr(value, out);
                }
                crate::ast::Stmt::Return { value: Some(v), .. } => expr(v, out),
                crate::ast::Stmt::Return { .. } => {}
                crate::ast::Stmt::Expr(e) => expr(e, out),
                _ => {}
            }
        }
        if let Some(fe) = &b.final_expr {
            expr(fe, out);
        }
    }
    for item in &program.items {
        match item {
            crate::ast::Item::Decl(d) => match &d.rhs {
                crate::ast::DeclRhs::Function {
                    body, contracts, ..
                } => {
                    for c in contracts {
                        expr(&c.expr, out);
                    }
                    block(body, out);
                }
                crate::ast::DeclRhs::Value { value, .. } => expr(value, out),
                crate::ast::DeclRhs::Opaque {
                    operators,
                    contracts,
                    ..
                } => {
                    for op in operators {
                        if let Some(ie) = &op.implementation {
                            expr(ie, out);
                        }
                    }
                    for c in contracts {
                        expr(&c.expr, out);
                    }
                }
                _ => {}
            },
            crate::ast::Item::StaticAssert { expr: e, .. } => expr(e, out),
            crate::ast::Item::Import(_) => {}
        }
    }
}
