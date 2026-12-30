//! Canonical formatter (spec §7.2): AST → deterministic source text.
//!
//! Comments recorded by the lexer are re-inserted at statement/item
//! boundaries by byte offset. Comments strictly inside expressions are
//! relocated to the next boundary (documented v1 limitation).
//! Formatting is idempotent: fmt(fmt(x)) == fmt(x) (tested).

use crate::ast::*;
use crate::interner::{Interner, Symbol};
use crate::lexer::Comment;
use crate::span::Span;

pub fn format_program(
    program: &Program,
    interner: &Interner,
    mut comments: Vec<Comment>,
) -> String {
    comments.sort_by_key(|c| c.span.start);
    let mut p = Printer {
        interner,
        out: String::new(),
        comments,
        cidx: 0,
    };
    for (i, item) in program.items.iter().enumerate() {
        p.comments_before(item_span(item).start, 0);
        if i > 0 {
            p.out.push('\n');
        }
        p.item(item, 0);
        p.out.push('\n');
    }
    p.comments_before(u32::MAX, 0);
    let mut s = p.out.trim_end().to_string();
    s.push('\n');
    s
}

fn item_span(item: &Item) -> Span {
    match item {
        Item::Import(d) => d.span,
        Item::Decl(d) => d.span,
        Item::StaticAssert { span, .. } => *span,
    }
}

struct Printer<'a> {
    interner: &'a Interner,
    out: String,
    comments: Vec<Comment>,
    cidx: usize,
}

fn indent_str(n: usize) -> String {
    "    ".repeat(n)
}

impl<'a> Printer<'a> {
    fn name(&self, s: Symbol) -> String {
        self.interner.resolve(s).unwrap_or("<name>").to_string()
    }

    fn comments_before(&mut self, before: u32, indent: usize) {
        while self.cidx < self.comments.len() && self.comments[self.cidx].span.start < before {
            self.out.push_str(&indent_str(indent));
            self.out.push_str(self.comments[self.cidx].text.trim_end());
            self.out.push('\n');
            self.cidx += 1;
        }
    }

    fn item(&mut self, item: &Item, ind: usize) {
        match item {
            Item::Import(d) => {
                self.out.push_str(&indent_str(ind));
                self.out
                    .push_str(&format!("from {} use ", crate::cgen::c_string(&d.path)));
                let names: Vec<String> = d
                    .names
                    .iter()
                    .map(|(bound, orig, _)| {
                        if bound == orig {
                            self.name(*orig)
                        } else {
                            format!("{} as {}", self.name(*orig), self.name(*bound))
                        }
                    })
                    .collect();
                self.out.push_str(&names.join(", "));
            }
            Item::StaticAssert { expr, message, .. } => {
                self.out.push_str(&indent_str(ind));
                self.out.push_str(&format!(
                    "static_assert {}, {}",
                    self.expr(expr, 0, ind),
                    crate::cgen::c_string(message)
                ));
            }
            Item::Decl(d) => self.decl(d, ind),
        }
    }

    fn decl(&mut self, d: &Decl, ind: usize) {
        self.out.push_str(&indent_str(ind));
        if d.thread_local {
            self.out.push_str("thread_local ");
        }
        if d.is_pub {
            self.out.push_str("pub ");
        }
        self.out
            .push_str(&format!("abstraction {}", self.name(d.name)));
        if !d.type_params.is_empty() {
            let ps: Vec<String> = d
                .type_params
                .iter()
                .map(|p| match &p.bound {
                    Some(b) => format!("{}: {}", self.name(p.name), self.ty(b)),
                    None => self.name(p.name),
                })
                .collect();
            self.out.push_str(&format!("[{}]", ps.join(", ")));
        }
        self.out.push_str(" of ");
        match &d.rhs {
            DeclRhs::Opaque {
                repr,
                operators,
                contracts,
            } => {
                self.out.push_str(&format!("{} opaque", self.ty(repr)));
                if !operators.is_empty() {
                    self.out.push('\n');
                    self.out.push_str(&indent_str(ind + 1));
                    self.out.push_str("operators {");
                    for op in operators {
                        self.out.push('\n');
                        self.out.push_str(&indent_str(ind + 2));
                        self.out
                            .push_str(&format!("{} : {}", op.op, self.ty(&op.ty)));
                        if let Some(impl_e) = &op.implementation {
                            self.out
                                .push_str(&format!(" = {}", self.expr(impl_e, 0, ind + 2)));
                        }
                        self.out.push(',');
                    }
                    self.out.push('\n');
                    self.out.push_str(&indent_str(ind + 1));
                    self.out.push('}');
                }
                for c in contracts {
                    self.out.push('\n');
                    self.out.push_str(&indent_str(ind + 1));
                    self.contract(c, ind + 1);
                }
            }
            DeclRhs::Struct {
                fields,
                contracts,
                repr_c,
            } => {
                self.out.push_str(if *repr_c {
                    "struct repr(C) {"
                } else {
                    "struct {"
                });
                for f in fields {
                    self.out.push('\n');
                    self.out.push_str(&format!(
                        "{}{}: {},",
                        indent_str(ind + 1),
                        self.name(f.name),
                        self.ty(&f.ty)
                    ));
                }
                self.out.push('\n');
                self.out.push_str(&indent_str(ind));
                self.out.push('}');
                for c in contracts {
                    self.out.push('\n');
                    self.out.push_str(&indent_str(ind + 1));
                    self.contract(c, ind + 1);
                }
            }
            DeclRhs::Enum {
                variants,
                contracts,
            } => {
                self.out.push_str("enum {");
                for v in variants {
                    self.out.push('\n');
                    self.out.push_str(&indent_str(ind + 1));
                    self.out.push_str(&self.name(v.name));
                    match &v.payload {
                        VariantPayload::Unit => {}
                        VariantPayload::Tuple(tys) => {
                            let parts: Vec<String> = tys.iter().map(|t| self.ty(t)).collect();
                            self.out.push_str(&format!("({})", parts.join(", ")));
                        }
                        VariantPayload::Struct(fields) => {
                            let parts: Vec<String> = fields
                                .iter()
                                .map(|f| format!("{}: {}", self.name(f.name), self.ty(&f.ty)))
                                .collect();
                            self.out
                                .push_str(&format!(" struct {{ {} }}", parts.join(", ")));
                        }
                    }
                    self.out.push(',');
                }
                self.out.push('\n');
                self.out.push_str(&indent_str(ind));
                self.out.push('}');
                for c in contracts {
                    self.out.push('\n');
                    self.out.push_str(&indent_str(ind + 1));
                    self.contract(c, ind + 1);
                }
            }
            DeclRhs::Interface { methods } => {
                self.out.push_str("interface {");
                for m in methods {
                    self.out.push('\n');
                    self.out.push_str(&format!(
                        "{}{}: {},",
                        indent_str(ind + 1),
                        self.name(m.name),
                        self.ty(&m.ty)
                    ));
                }
                self.out.push('\n');
                self.out.push_str(&indent_str(ind));
                self.out.push('}');
            }
            DeclRhs::Function {
                sig,
                contracts,
                body,
            } => {
                self.out.push_str(&self.fn_sig(sig));
                for c in contracts {
                    self.out.push('\n');
                    self.out.push_str(&indent_str(ind + 1));
                    self.contract(c, ind + 1);
                }
                self.out.push(' ');
                let block_s = self.block(body, ind);
                self.out.push_str(&block_s);
            }
            DeclRhs::Extern { symbol, sig } => {
                self.out.push_str(&format!(
                    "extern {} {}",
                    crate::cgen::c_string(symbol),
                    self.fn_sig(sig)
                ));
            }
            DeclRhs::Value { ty, value } => {
                self.out
                    .push_str(&format!("{} = {}", self.ty(ty), self.expr(value, 0, ind)));
            }
        }
    }

    fn contract(&mut self, c: &Contract, ind: usize) {
        self.out.push_str(&format!(
            "{} {}",
            c.kind.as_str(),
            self.expr(&c.expr, 0, ind)
        ));
        if let Some(m) = &c.message {
            self.out
                .push_str(&format!(" else {}", crate::cgen::c_string(m)));
        }
    }

    fn fn_sig(&self, sig: &FnSig) -> String {
        format!(
            "lambda({}) -> {}",
            self.params(&sig.params),
            self.ty(&sig.ret)
        )
    }

    fn params(&self, params: &[Param]) -> String {
        params
            .iter()
            .map(|p| {
                let mut s = String::new();
                if p.inout {
                    s.push_str("inout ");
                }
                s.push_str(&self.name(p.name));
                if let Some(t) = &p.ty {
                    s.push_str(&format!(": {}", self.ty(t)));
                }
                s
            })
            .collect::<Vec<_>>()
            .join(", ")
    }

    fn block(&mut self, b: &Block, ind: usize) -> String {
        // Render into a fresh buffer (comments state is shared via self),
        // then restore the prefix and return the block text.
        let prefix = std::mem::take(&mut self.out);
        self.out.push('{');
        if b.stmts.is_empty() && b.final_expr.is_none() {
            self.out.push('}');
        } else {
            self.out.push('\n');
            for stmt in &b.stmts {
                self.comments_before(stmt_span(stmt).start, ind + 1);
                self.stmt(stmt, ind + 1);
                self.out.push('\n');
            }
            if let Some(fe) = &b.final_expr {
                self.comments_before(fe.span.start, ind + 1);
                self.out.push_str(&indent_str(ind + 1));
                self.out.push_str(&self.expr(fe, 0, ind + 1));
                self.out.push('\n');
            }
            self.out.push_str(&indent_str(ind));
            self.out.push('}');
        }
        let rendered = std::mem::take(&mut self.out);
        self.out = prefix;
        rendered
    }

    fn stmt(&mut self, stmt: &Stmt, ind: usize) {
        self.out.push_str(&indent_str(ind));
        match stmt {
            Stmt::Bind {
                mutable,
                pattern,
                ty,
                value,
                ..
            } => {
                self.out.push_str("bind ");
                if *mutable {
                    self.out.push_str("mut ");
                }
                self.out.push_str(&self.pattern(pattern));
                if let Some(t) = ty {
                    self.out.push_str(&format!(": {}", self.ty(t)));
                }
                self.out
                    .push_str(&format!(" = {}", self.expr(value, 0, ind)));
            }
            Stmt::Assign {
                target, op, value, ..
            } => {
                let op_s = match op {
                    AssignOp::Eq => "=",
                    AssignOp::AddEq => "+=",
                    AssignOp::SubEq => "-=",
                    AssignOp::MulEq => "*=",
                    AssignOp::DivEq => "/=",
                    AssignOp::ModEq => "%=",
                };
                self.out.push_str(&format!(
                    "{} {} {}",
                    self.expr(target, 0, ind),
                    op_s,
                    self.expr(value, 0, ind)
                ));
            }
            Stmt::Return { value, .. } => {
                self.out.push_str("return");
                if let Some(v) = value {
                    self.out.push_str(&format!(" {}", self.expr(v, 0, ind)));
                }
            }
            Stmt::Break { .. } => self.out.push_str("break"),
            Stmt::Continue { .. } => self.out.push_str("continue"),
            Stmt::Expr(e) => {
                self.out.push_str(&self.expr(e, 0, ind));
            }
        }
    }

    fn ty(&self, ty: &TypeExpr) -> String {
        match &ty.kind {
            TypeKind::Named { name, args, .. } => {
                let mut s = self.name(*name);
                if !args.is_empty() {
                    let parts: Vec<String> = args.iter().map(|a| self.ty(a)).collect();
                    s.push_str(&format!("[{}]", parts.join(", ")));
                }
                s
            }
            TypeKind::Fn { params, ret } => {
                let parts: Vec<String> = params
                    .iter()
                    .map(|p| match &p.name {
                        Some(n) => format!("{}: {}", self.name(*n), self.ty(&p.ty)),
                        None => self.ty(&p.ty),
                    })
                    .collect();
                format!("lambda({}) -> {}", parts.join(", "), self.ty(ret))
            }
            TypeKind::Tuple(ts) => {
                let parts: Vec<String> = ts.iter().map(|t| self.ty(t)).collect();
                format!("({})", parts.join(", "))
            }
            TypeKind::Slice(inner) => format!("[{}]", self.ty(inner)),
            TypeKind::Array { elem, len } => {
                format!("[{}; {}]", self.ty(elem), self.expr_clone(len))
            }
            TypeKind::Pointer { mutable, inner } => {
                format!(
                    "*{} {}",
                    if *mutable { "mut" } else { "const" },
                    self.ty(inner)
                )
            }
            TypeKind::Inout(inner) => format!("inout {}", self.ty(inner)),
        }
    }

    fn expr_clone(&self, e: &Expr) -> String {
        // length expressions in types are simple (ints/names); render read-only
        match &e.kind {
            ExprKind::IntLit(r) => r.clone(),
            ExprKind::Ident(s) => self.name(*s),
            _ => "<expr>".to_string(),
        }
    }

    fn pattern(&self, pat: &Pattern) -> String {
        match &pat.kind {
            PatternKind::Wildcard => "_".into(),
            PatternKind::Binder(s) => self.name(*s),
            PatternKind::IntLit(r) | PatternKind::FloatLit(r) => r.clone(),
            PatternKind::StrLit(s) => crate::cgen::c_string(s),
            PatternKind::CharLit(r) => format!("'{r}'"),
            PatternKind::BoolLit(b) => b.to_string(),
            PatternKind::Variant { name, args, .. } => {
                if args.is_empty() {
                    self.name(*name)
                } else {
                    let parts: Vec<String> = args.iter().map(|a| self.pattern(a)).collect();
                    format!("{}({})", self.name(*name), parts.join(", "))
                }
            }
            PatternKind::StructVariant {
                name, fields, rest, ..
            } => {
                let mut parts: Vec<String> = fields
                    .iter()
                    .map(|(n, _, p)| format!("{}: {}", self.name(*n), self.pattern(p)))
                    .collect();
                if *rest {
                    parts.push("..".into());
                }
                format!("{} struct {{ {} }}", self.name(*name), parts.join(", "))
            }
            PatternKind::Tuple(ps) => {
                let parts: Vec<String> = ps.iter().map(|p| self.pattern(p)).collect();
                format!("({})", parts.join(", "))
            }
            PatternKind::Array(ps) => {
                let parts: Vec<String> = ps.iter().map(|p| self.pattern(p)).collect();
                format!("[{}]", parts.join(", "))
            }
            PatternKind::Or(ps) => {
                let parts: Vec<String> = ps.iter().map(|p| self.pattern(p)).collect();
                parts.join(" | ")
            }
            PatternKind::Range { lo, hi, inclusive } => {
                format!(
                    "{}{}{}",
                    self.pattern(lo),
                    if *inclusive { "..=" } else { ".." },
                    self.pattern(hi)
                )
            }
        }
    }

    fn expr(&self, e: &Expr, ctx_prec: u8, ind: usize) -> String {
        // Block-bearing expressions need &mut self for comment flushing;
        // route through a clone-based rendering that renders blocks via
        // a fresh Printer sharing comments by value clone is wasteful but
        // correct for typical sizes; instead we render blocks inline here
        // without comment flushing (comments at stmt boundaries are handled
        // by stmt()/block()).
        let (prec, s) = self.expr_inner(e, ind);
        if prec < ctx_prec {
            format!("({s})")
        } else {
            s
        }
    }

    fn expr_inner(&self, e: &Expr, ind: usize) -> (u8, String) {
        match &e.kind {
            ExprKind::IntLit(r) | ExprKind::FloatLit(r) => (11, r.clone()),
            ExprKind::StrLit(s) => (11, crate::cgen::c_string(s)),
            ExprKind::CharLit(r) => (11, format!("'{r}'")),
            ExprKind::BoolLit(b) => (11, b.to_string()),
            ExprKind::Ident(s) => (11, self.name(*s)),
            ExprKind::Interp(parts) => {
                let mut s = String::from("\"");
                for p in parts {
                    match &p.kind {
                        StrPartKind::Text(t) => s.push_str(&escape_interp_text(t)),
                        StrPartKind::Expr(inner) => {
                            s.push('{');
                            s.push_str(&self.expr(inner, 0, ind));
                            s.push('}');
                        }
                    }
                }
                s.push('"');
                (11, s)
            }
            ExprKind::Tuple(elems) => {
                let parts: Vec<String> = elems.iter().map(|x| self.expr(x, 0, ind)).collect();
                (11, format!("({})", parts.join(", ")))
            }
            ExprKind::Array(elems) => {
                let parts: Vec<String> = elems.iter().map(|x| self.expr(x, 0, ind)).collect();
                (11, format!("[{}]", parts.join(", ")))
            }
            ExprKind::VecLit(elems) => {
                let parts: Vec<String> = elems.iter().map(|x| self.expr(x, 0, ind)).collect();
                (11, format!("vec![{}]", parts.join(", ")))
            }
            ExprKind::Lambda { params, ret, body } => {
                let mut s = format!("lambda({})", self.params(params));
                if let Some(r) = ret {
                    s.push_str(&format!(" -> {}", self.ty(r)));
                }
                match body {
                    LambdaBody::Expr(be) => {
                        s.push_str(&format!(": {}", self.expr(be, 0, ind)));
                    }
                    LambdaBody::Block(b) => {
                        s.push(' ');
                        // render block without comment flushing (shared &self)
                        s.push_str(&self.block_pure(b, ind));
                    }
                }
                (11, s)
            }
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                let mut s = format!(
                    "if {} {}",
                    self.expr(cond, 0, ind),
                    self.block_pure(then_block, ind)
                );
                if let Some(el) = else_expr {
                    match &el.kind {
                        ExprKind::Block(b) => {
                            s.push_str(&format!(" else {}", self.block_pure(b, ind)));
                        }
                        ExprKind::If { .. } => {
                            s.push_str(&format!(" else {}", self.expr(el, 0, ind)));
                        }
                        _ => {
                            s.push_str(&format!(" else {}", self.expr(el, 0, ind)));
                        }
                    }
                }
                (11, s)
            }
            ExprKind::Match { scrutinee, arms } => {
                let mut s = format!("match {} {{\n", self.expr(scrutinee, 0, ind));
                for arm in arms {
                    s.push_str(&indent_str(ind + 1));
                    s.push_str(&self.pattern(&arm.pattern));
                    if let Some(g) = &arm.guard {
                        s.push_str(&format!(" if {}", self.expr(g, 0, ind + 1)));
                    }
                    s.push_str(&format!(" => {},\n", self.expr(&arm.expr, 0, ind + 1)));
                }
                s.push_str(&indent_str(ind));
                s.push('}');
                (11, s)
            }
            ExprKind::While { cond, body } => (
                11,
                format!(
                    "while {} {}",
                    self.expr(cond, 0, ind),
                    self.block_pure(body, ind)
                ),
            ),
            ExprKind::For {
                pattern,
                iter,
                body,
            } => (
                11,
                format!(
                    "for {} in {} {}",
                    self.pattern(pattern),
                    self.expr(iter, 0, ind),
                    self.block_pure(body, ind)
                ),
            ),
            ExprKind::Region(b) => (11, format!("region {}", self.block_pure(b, ind))),
            ExprKind::Unsafe(b) => (11, format!("unsafe {}", self.block_pure(b, ind))),
            ExprKind::Block(b) => (11, self.block_pure(b, ind)),
            ExprKind::Comptime(inner) => (9, format!("comptime {}", self.expr(inner, 9, ind))),
            ExprKind::Call { callee, args } => {
                let mut s = self.expr(callee, 10, ind);
                let parts: Vec<String> = args
                    .iter()
                    .map(|a| {
                        if a.inout {
                            format!("inout {}", self.expr(&a.expr, 0, ind))
                        } else {
                            self.expr(&a.expr, 0, ind)
                        }
                    })
                    .collect();
                s.push_str(&format!("({})", parts.join(", ")));
                (10, s)
            }
            ExprKind::Index { base, index } => (
                10,
                format!("{}[{}]", self.expr(base, 10, ind), self.expr(index, 0, ind)),
            ),
            ExprKind::SliceRange { base, lo, hi } => (
                10,
                format!(
                    "{}[{}..{}]",
                    self.expr(base, 10, ind),
                    self.expr(lo, 0, ind),
                    self.expr(hi, 0, ind)
                ),
            ),
            ExprKind::Member { base, name, .. } => (
                10,
                format!("{}.{}", self.expr(base, 10, ind), self.name(*name)),
            ),
            ExprKind::Try(inner) => (10, format!("{}?", self.expr(inner, 10, ind))),
            ExprKind::With { base, fields } => {
                let parts: Vec<String> = fields
                    .iter()
                    .map(|f| format!("{}: {}", self.name(f.name), self.expr(&f.value, 0, ind)))
                    .collect();
                (
                    10,
                    format!(
                        "{} with {{ {} }}",
                        self.expr(base, 10, ind),
                        parts.join(", ")
                    ),
                )
            }
            ExprKind::Construct {
                type_name, fields, ..
            } => {
                let parts: Vec<String> = fields
                    .iter()
                    .map(|f| format!("{}: {}", self.name(f.name), self.expr(&f.value, 0, ind)))
                    .collect();
                (
                    11,
                    format!("{} which {{ {} }}", self.name(*type_name), parts.join(", ")),
                )
            }
            ExprKind::Unop { op, expr } => {
                let p = match op {
                    UnOp::Neg => "-",
                    UnOp::Not => "!",
                };
                (9, format!("{p}{}", self.expr(expr, 9, ind)))
            }
            ExprKind::BinOp { op, left, right } => {
                let (prec, sym) = match op {
                    BinOp::Pipe => (2, "|>"),
                    BinOp::Or => (3, "||"),
                    BinOp::And => (4, "&&"),
                    BinOp::Eq => (5, "=="),
                    BinOp::NotEq => (5, "!="),
                    BinOp::Lt => (6, "<"),
                    BinOp::LtEq => (6, "<="),
                    BinOp::Gt => (6, ">"),
                    BinOp::GtEq => (6, ">="),
                    BinOp::Add => (7, "+"),
                    BinOp::Sub => (7, "-"),
                    BinOp::Mul => (8, "*"),
                    BinOp::Div => (8, "/"),
                    BinOp::Mod => (8, "%"),
                };
                (
                    prec,
                    format!(
                        "{} {} {}",
                        self.expr(left, prec, ind),
                        sym,
                        self.expr(right, prec + 1, ind)
                    ),
                )
            }
            ExprKind::Assign { target, op, value } => {
                let op_s = match op {
                    AssignOp::Eq => "=",
                    AssignOp::AddEq => "+=",
                    AssignOp::SubEq => "-=",
                    AssignOp::MulEq => "*=",
                    AssignOp::DivEq => "/=",
                    AssignOp::ModEq => "%=",
                };
                (
                    1,
                    format!(
                        "{} {} {}",
                        self.expr(target, 10, ind),
                        op_s,
                        self.expr(value, 1, ind)
                    ),
                )
            }
        }
    }

    /// Render a block without comment flushing (used inside expressions).
    fn block_pure(&self, b: &Block, ind: usize) -> String {
        if b.stmts.is_empty() && b.final_expr.is_none() {
            return "{}".to_string();
        }
        let mut s = String::from("{\n");
        for stmt in &b.stmts {
            s.push_str(&self.stmt_pure(stmt, ind + 1));
            s.push('\n');
        }
        if let Some(fe) = &b.final_expr {
            s.push_str(&indent_str(ind + 1));
            s.push_str(&self.expr(fe, 0, ind + 1));
            s.push('\n');
        }
        s.push_str(&indent_str(ind));
        s.push('}');
        s
    }

    fn stmt_pure(&self, stmt: &Stmt, ind: usize) -> String {
        let mut p = Printer {
            interner: self.interner,
            out: String::new(),
            comments: Vec::new(),
            cidx: 0,
        };
        p.stmt(stmt, ind);
        p.out
    }
}

fn stmt_span(stmt: &Stmt) -> Span {
    match stmt {
        Stmt::Bind { span, .. }
        | Stmt::Assign { span, .. }
        | Stmt::Return { span, .. }
        | Stmt::Break { span }
        | Stmt::Continue { span } => *span,
        Stmt::Expr(e) => e.span,
    }
}

fn escape_interp_text(t: &str) -> String {
    let mut out = String::new();
    for &b in t.as_bytes() {
        match b {
            b'"' => out.push_str("\\\""),
            b'\\' => out.push_str("\\\\"),
            b'\n' => out.push_str("\\n"),
            b'\r' => out.push_str("\\r"),
            b'\t' => out.push_str("\\t"),
            b'{' => out.push_str("{{"),
            b'}' => out.push_str("}}"),
            0x20..=0x7e => out.push(b as char),
            _ => out.push_str(&format!("\\{:03o}", b)),
        }
    }
    out
}
