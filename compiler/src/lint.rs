//! Lint passes (spec §7.1): unused bindings/imports, shadowing,
//! naming conventions, and region-loop growth warnings.
//! Lints are warnings (`HAPL_LINT_*`); `--deny-warnings` promotes them.

use crate::ast::*;
use crate::diagnostic::{Diagnostic, Severity};
use crate::interner::{Interner, Symbol};
use crate::span::Span;
use std::collections::{HashMap, HashSet};

pub fn lint_program(program: &Program, interner: &Interner) -> Vec<Diagnostic> {
    let mut linter = Linter {
        interner,
        diagnostics: Vec::new(),
        scopes: Vec::new(),
        in_loop: false,
        in_region: false,
        loop_warned: false,
    };
    // Naming conventions on top-level declarations.
    for item in &program.items {
        if let Item::Decl(d) = item {
            let name = linter.name(d.name);
            let is_type_decl = matches!(
                d.rhs,
                DeclRhs::Opaque { .. }
                    | DeclRhs::Struct { .. }
                    | DeclRhs::Enum { .. }
                    | DeclRhs::Interface { .. }
            );
            if is_type_decl {
                let ok = name
                    .chars()
                    .next()
                    .map(|c| c.is_uppercase())
                    .unwrap_or(false)
                    && !name.contains('_');
                if !ok {
                    linter.warn(
                        "HAPL_LINT_NAMING",
                        format!("type name '{name}' should be UpperCamelCase without underscores"),
                        d.name_span,
                    );
                }
            } else {
                let ok = name
                    .chars()
                    .next()
                    .map(|c| c.is_lowercase() || c == '_')
                    .unwrap_or(false)
                    && !name.chars().any(|c| c.is_uppercase());
                if !ok {
                    linter.warn(
                        "HAPL_LINT_NAMING",
                        format!("value name '{name}' should be snake_case"),
                        d.name_span,
                    );
                }
            }
        }
    }
    // Unused imports (single-file view: name never referenced in this file).
    let used = collect_used_names(program);
    for item in &program.items {
        if let Item::Import(imp) = item {
            for (name, _orig, span) in &imp.names {
                if !used.contains(name) {
                    linter.warn(
                        "HAPL_LINT_UNUSED_IMPORT",
                        format!("imported name '{}' is never used", linter.name(*name)),
                        *span,
                    );
                }
            }
        }
    }
    for item in &program.items {
        match item {
            Item::Decl(d) => linter.decl(d),
            Item::StaticAssert { expr, .. } => linter.expr(expr),
            Item::Import(_) => {}
        }
    }
    linter.diagnostics
}

struct Binder {
    name: Symbol,
    span: Span,
    used: bool,
    is_param: bool,
}

struct Linter<'a> {
    interner: &'a Interner,
    diagnostics: Vec<Diagnostic>,
    scopes: Vec<HashMap<Symbol, Vec<Binder>>>,
    in_loop: bool,
    in_region: bool,
    loop_warned: bool,
}

impl<'a> Linter<'a> {
    fn name(&self, s: Symbol) -> String {
        self.interner.resolve(s).unwrap_or("<name>").to_string()
    }

    fn warn(&mut self, code: &'static str, msg: String, span: Span) {
        let mut d = Diagnostic::error(code, msg).with_span(span);
        d.severity = Severity::Warning;
        self.diagnostics.push(d);
    }

    fn bind(&mut self, name: Symbol, span: Span, is_param: bool) {
        // shadow check against any outer scope
        let shadowed = self.scopes.iter().rev().any(|s| s.contains_key(&name));
        if shadowed {
            self.warn(
                "HAPL_LINT_SHADOWING",
                format!(
                    "binding '{}' shadows an outer binding of the same name",
                    self.name(name)
                ),
                span,
            );
        }
        if let Some(scope) = self.scopes.last_mut() {
            scope.entry(name).or_default().push(Binder {
                name,
                span,
                used: false,
                is_param,
            });
        }
    }

    fn mark_used(&mut self, name: Symbol) {
        for scope in self.scopes.iter_mut().rev() {
            if let Some(binders) = scope.get_mut(&name) {
                if let Some(b) = binders.last_mut() {
                    b.used = true;
                }
                return;
            }
        }
    }

    fn pop_scope(&mut self) {
        if let Some(scope) = self.scopes.pop() {
            for binders in scope.values() {
                let _ = binders;
            }
            // Report unused in creation order across the popped scope:
            // flatten (HashMap order is irrelevant to correctness of the set).
            let mut all: Vec<&Binder> = Vec::new();
            for binders in scope.values() {
                all.extend(binders.iter());
            }
            all.sort_by_key(|b| b.span.start);
            let mut out: Vec<(String, Span)> = Vec::new();
            for b in all {
                if !b.used {
                    let n = self.name(b.name);
                    if n != "_" {
                        out.push((n, b.span));
                    }
                }
            }
            for (n, span) in out {
                self.warn(
                    "HAPL_LINT_UNUSED_BINDING",
                    format!("unused binding '{n}'"),
                    span,
                );
            }
        }
    }

    fn bind_pattern(&mut self, pat: &Pattern, is_param: bool) {
        let mut binders = Vec::new();
        pattern_binders(pat, &mut binders);
        for (sym, span) in binders {
            if is_param {
                self.mark_used(sym); // params handled by caller scope; placeholder no-op
            }
            self.bind(sym, span, is_param);
        }
    }

    fn decl(&mut self, d: &Decl) {
        match &d.rhs {
            DeclRhs::Function {
                sig,
                contracts,
                body,
            } => {
                self.scopes.push(HashMap::new());
                for p in &sig.params {
                    self.bind(p.name, p.name_span, true);
                }
                for c in contracts {
                    self.expr(&c.expr);
                }
                self.block(body);
                self.pop_scope();
            }
            DeclRhs::Value { value, .. } => self.expr(value),
            DeclRhs::Opaque {
                operators,
                contracts,
                ..
            } => {
                for op in operators {
                    if let Some(ie) = &op.implementation {
                        self.expr(ie);
                    }
                }
                for c in contracts {
                    self.expr(&c.expr);
                }
            }
            DeclRhs::Struct { contracts, .. } | DeclRhs::Enum { contracts, .. } => {
                for c in contracts {
                    self.expr(&c.expr);
                }
            }
            _ => {}
        }
    }

    fn block(&mut self, b: &Block) {
        for stmt in &b.stmts {
            self.stmt(stmt);
        }
        if let Some(fe) = &b.final_expr {
            self.expr(fe);
        }
    }

    fn block_scoped(&mut self, b: &Block) {
        self.scopes.push(HashMap::new());
        self.block(b);
        self.pop_scope();
    }

    fn stmt(&mut self, stmt: &Stmt) {
        match stmt {
            Stmt::Bind { pattern, value, .. } => {
                self.expr(value);
                let mut binders = Vec::new();
                pattern_binders(pattern, &mut binders);
                for (sym, span) in binders {
                    self.bind(sym, span, false);
                }
            }
            Stmt::Assign { target, value, .. } => {
                self.expr(target);
                self.expr(value);
            }
            Stmt::Return { value, .. } => {
                if let Some(v) = value {
                    self.expr(v);
                }
            }
            Stmt::Expr(e) => self.expr(e),
            _ => {}
        }
    }

    fn alloc_check(&mut self, e: &Expr) {
        if !self.in_loop || self.in_region || self.loop_warned {
            return;
        }
        let allocy = match &e.kind {
            ExprKind::Call { callee, .. } => match &callee.kind {
                ExprKind::Ident(s) => matches!(
                    self.name(*s).as_str(),
                    "vec_new" | "vec_push" | "read_file" | "string_from_bytes" | "str_from_bytes"
                ),
                ExprKind::Member { name, .. } => matches!(
                    self.name(*name).as_str(),
                    "push" | "to_bytes" | "to_cstring"
                ),
                _ => false,
            },
            ExprKind::BinOp { op: BinOp::Add, .. } => true,
            _ => false,
        };
        if allocy {
            self.loop_warned = true;
            self.warn(
                "HAPL_LINT_REGION_LOOP_GROWTH",
                "allocation inside a loop without an inner `region` block may grow memory until the enclosing region exits".to_string(),
                e.span,
            );
        }
    }

    fn expr(&mut self, e: &Expr) {
        self.alloc_check(e);
        match &e.kind {
            ExprKind::Ident(s) => self.mark_used(*s),
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let StrPartKind::Expr(inner) = &p.kind {
                        self.expr(inner);
                    }
                }
            }
            ExprKind::Tuple(es) | ExprKind::Array(es) => {
                for x in es {
                    self.expr(x);
                }
            }
            ExprKind::Lambda { params, body, .. } => {
                self.scopes.push(HashMap::new());
                for p in params {
                    self.bind(p.name, p.name_span, true);
                }
                match body {
                    LambdaBody::Expr(be) => self.expr(be),
                    LambdaBody::Block(b) => self.block(b),
                }
                self.pop_scope();
            }
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                self.expr(cond);
                self.block_scoped(then_block);
                if let Some(el) = else_expr {
                    self.expr(el);
                }
            }
            ExprKind::Match { scrutinee, arms } => {
                self.expr(scrutinee);
                for arm in arms {
                    self.scopes.push(HashMap::new());
                    self.bind_pattern(&arm.pattern, false);
                    if let Some(g) = &arm.guard {
                        self.expr(g);
                    }
                    self.expr(&arm.expr);
                    self.pop_scope();
                }
            }
            ExprKind::While { cond, body } => {
                self.expr(cond);
                let prev_loop = self.in_loop;
                let prev_warned = self.loop_warned;
                self.in_loop = true;
                self.block_scoped(body);
                self.in_loop = prev_loop;
                self.loop_warned = prev_warned;
            }
            ExprKind::For {
                pattern,
                iter,
                body,
            } => {
                self.expr(iter);
                let prev_loop = self.in_loop;
                let prev_warned = self.loop_warned;
                self.in_loop = true;
                self.scopes.push(HashMap::new());
                self.bind_pattern(pattern, false);
                self.block(body);
                self.pop_scope();
                self.in_loop = prev_loop;
                self.loop_warned = prev_warned;
            }
            ExprKind::Region(b) => {
                let prev_region = self.in_region;
                self.in_region = true;
                self.block_scoped(b);
                self.in_region = prev_region;
            }
            ExprKind::Unsafe(b) | ExprKind::Block(b) => {
                self.block_scoped(b);
            }
            ExprKind::Comptime(inner) | ExprKind::Try(inner) => self.expr(inner),
            ExprKind::Call { callee, args } => {
                self.expr(callee);
                for a in args {
                    self.expr(&a.expr);
                }
            }
            ExprKind::Index { base, index } => {
                self.expr(base);
                self.expr(index);
            }
            ExprKind::SliceRange { base, lo, hi } => {
                self.expr(base);
                self.expr(lo);
                self.expr(hi);
            }
            ExprKind::Member { base, .. } => self.expr(base),
            ExprKind::With { base, fields } => {
                self.expr(base);
                for f in fields {
                    self.expr(&f.value);
                }
            }
            ExprKind::Construct { fields, .. } => {
                for f in fields {
                    self.expr(&f.value);
                }
            }
            ExprKind::Unop { expr, .. } => self.expr(expr),
            ExprKind::BinOp { left, right, .. } => {
                self.expr(left);
                self.expr(right);
            }
            ExprKind::Assign { target, value, .. } => {
                self.expr(target);
                self.expr(value);
            }
            _ => {}
        }
    }
}

fn collect_used_names(program: &Program) -> HashSet<Symbol> {
    let mut used = HashSet::new();
    fn walk_expr(e: &Expr, mut used: &mut HashSet<Symbol>) {
        match &e.kind {
            ExprKind::Ident(s) => {
                used.insert(*s);
            }
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let StrPartKind::Expr(inner) = &p.kind {
                        walk_expr(inner, &mut used);
                    }
                }
            }
            ExprKind::Tuple(es) | ExprKind::Array(es) => {
                for x in es {
                    walk_expr(x, &mut used);
                }
            }
            ExprKind::Lambda { body, .. } => match body {
                LambdaBody::Expr(be) => walk_expr(be, &mut used),
                LambdaBody::Block(b) => walk_block(b, &mut used),
            },
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                walk_expr(cond, &mut used);
                walk_block(then_block, &mut used);
                if let Some(el) = else_expr {
                    walk_expr(el, &mut used);
                }
            }
            ExprKind::Match { scrutinee, arms } => {
                walk_expr(scrutinee, &mut used);
                for a in arms {
                    if let Some(g) = &a.guard {
                        walk_expr(g, &mut used);
                    }
                    walk_expr(&a.expr, &mut used);
                }
            }
            ExprKind::While { cond, body } => {
                walk_expr(cond, &mut used);
                walk_block(body, &mut used);
            }
            ExprKind::For { iter, body, .. } => {
                walk_expr(iter, &mut used);
                walk_block(body, &mut used);
            }
            ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
                walk_block(b, &mut used)
            }
            ExprKind::Comptime(i) | ExprKind::Try(i) => walk_expr(i, &mut used),
            ExprKind::Call { callee, args } => {
                walk_expr(callee, &mut used);
                for a in args {
                    walk_expr(&a.expr, &mut used);
                }
            }
            ExprKind::Index { base, index } => {
                walk_expr(base, &mut used);
                walk_expr(index, &mut used);
            }
            ExprKind::SliceRange { base, lo, hi } => {
                walk_expr(base, &mut used);
                walk_expr(lo, &mut used);
                walk_expr(hi, &mut used);
            }
            ExprKind::Member { base, .. } => walk_expr(base, &mut used),
            ExprKind::With { base, fields } => {
                walk_expr(base, &mut used);
                for f in fields {
                    walk_expr(&f.value, &mut used);
                }
            }
            ExprKind::Construct {
                type_name, fields, ..
            } => {
                used.insert(*type_name);
                for f in fields {
                    walk_expr(&f.value, &mut used);
                }
            }
            ExprKind::Unop { expr, .. } => walk_expr(expr, &mut used),
            ExprKind::BinOp { left, right, .. } => {
                walk_expr(left, &mut used);
                walk_expr(right, &mut used);
            }
            ExprKind::Assign { target, value, .. } => {
                walk_expr(target, &mut used);
                walk_expr(value, &mut used);
            }
            _ => {}
        }
    }
    fn walk_block(b: &Block, mut used: &mut HashSet<Symbol>) {
        for s in &b.stmts {
            match s {
                Stmt::Bind { value, .. } => walk_expr(value, &mut used),
                Stmt::Assign { target, value, .. } => {
                    walk_expr(target, &mut used);
                    walk_expr(value, &mut used);
                }
                Stmt::Return { value, .. } => {
                    if let Some(v) = value {
                        walk_expr(v, &mut used);
                    }
                }
                Stmt::Expr(e) => walk_expr(e, &mut used),
                _ => {}
            }
        }
        if let Some(fe) = &b.final_expr {
            walk_expr(fe, &mut used);
        }
    }
    fn walk_type(t: &TypeExpr, mut used: &mut HashSet<Symbol>) {
        match &t.kind {
            TypeKind::Named { name, args, .. } => {
                used.insert(*name);
                for a in args {
                    walk_type(a, &mut used);
                }
            }
            TypeKind::Fn { params, ret } => {
                for p in params {
                    walk_type(&p.ty, &mut used);
                }
                walk_type(ret, &mut used);
            }
            TypeKind::Tuple(ts) => {
                for x in ts {
                    walk_type(x, &mut used);
                }
            }
            TypeKind::Slice(i) | TypeKind::Inout(i) => walk_type(i, &mut used),
            TypeKind::Array { elem, len } => {
                walk_type(elem, &mut used);
                walk_expr(len, &mut used);
            }
            TypeKind::Pointer { inner, .. } => walk_type(inner, &mut used),
        }
    }
    for item in &program.items {
        match item {
            Item::Decl(d) => match &d.rhs {
                DeclRhs::Function {
                    sig,
                    contracts,
                    body,
                } => {
                    for p in &sig.params {
                        if let Some(t) = &p.ty {
                            walk_type(t, &mut used);
                        }
                    }
                    walk_type(&sig.ret, &mut used);
                    for c in contracts {
                        walk_expr(&c.expr, &mut used);
                    }
                    walk_block(body, &mut used);
                }
                DeclRhs::Value { ty, value } => {
                    walk_type(ty, &mut used);
                    walk_expr(value, &mut used);
                }
                DeclRhs::Opaque {
                    repr,
                    operators,
                    contracts,
                } => {
                    walk_type(repr, &mut used);
                    for op in operators {
                        walk_type(&op.ty, &mut used);
                        if let Some(ie) = &op.implementation {
                            walk_expr(ie, &mut used);
                        }
                    }
                    for c in contracts {
                        walk_expr(&c.expr, &mut used);
                    }
                }
                DeclRhs::Struct {
                    fields, contracts, ..
                } => {
                    for f in fields {
                        walk_type(&f.ty, &mut used);
                    }
                    for c in contracts {
                        walk_expr(&c.expr, &mut used);
                    }
                }
                DeclRhs::Enum {
                    variants,
                    contracts,
                } => {
                    for v in variants {
                        match &v.payload {
                            VariantPayload::Tuple(tys) => {
                                for t in tys {
                                    walk_type(t, &mut used);
                                }
                            }
                            VariantPayload::Struct(fs) => {
                                for f in fs {
                                    walk_type(&f.ty, &mut used);
                                }
                            }
                            VariantPayload::Unit => {}
                        }
                    }
                    for c in contracts {
                        walk_expr(&c.expr, &mut used);
                    }
                }
                DeclRhs::Interface { methods } => {
                    for m in methods {
                        walk_type(&m.ty, &mut used);
                    }
                }
                DeclRhs::Extern { sig, .. } => {
                    for p in &sig.params {
                        if let Some(t) = &p.ty {
                            walk_type(t, &mut used);
                        }
                    }
                    walk_type(&sig.ret, &mut used);
                }
            },
            Item::StaticAssert { expr, .. } => walk_expr(expr, &mut used),
            Item::Import(_) => {}
        }
    }
    used
}
