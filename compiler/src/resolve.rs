//! Name resolution (spec §3.7): validation pass over the AST.
//!
//! Builds the top-level/import scope, checks duplicates, and verifies every
//! identifier, type name, constructor, and construction head resolves to a
//! local binder, top-level declaration, import, enum variant, or builtin.
//! Precise per-binder DefIds for locals land with the HLIR in task 4; this
//! pass guarantees "no undefined names, no surprising duplicates" early.

use crate::ast::*;
use crate::diagnostic::Diagnostic;
use crate::interner::{Interner, Symbol};
use crate::span::Span;
use std::collections::{HashMap, HashSet};

/// Primitive type names available without import.
const PRIMITIVE_TYPES: &[&str] = &[
    "Bool", "Char", "String", "Void", "Nothing", "Int8", "Int16", "Int32", "Int64", "UInt8",
    "UInt16", "UInt32", "UInt64", "ISize", "UIntSize", "Float32", "Float64",
];

/// Prelude value/type names available without import (core).
const PRELUDE: &[&str] = &[
    "Ok",
    "Err",
    "Some",
    "None",
    "Optional",
    "Result",
    "ValidationError",
    "AllocError",
    "Ordering",
    "EmptyError",
    "Vec",
    "vec_new",
    "addr_of",
    "addr_of_mut",
    "read_ptr",
    "write_ptr",
    "volatile_read",
    "volatile_write",
    "asm",
    "ptr_cast",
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
    "CString",
];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DefKind {
    Local,
    TopLevel,
    Import,
    Builtin,
    TypeParam,
    EnumVariant,
}

pub struct Resolver<'a> {
    interner: &'a Interner,
    top_level: HashMap<Symbol, (Span, bool, crate::span::FileId)>,
    imports: HashMap<Symbol, Span>,
    imports_by_file: HashMap<crate::span::FileId, HashMap<Symbol, crate::span::FileId>>,
    decl_by_module: HashMap<(crate::span::FileId, Symbol), (Span, bool)>,
    current_file: crate::span::FileId,
    enum_variants: HashSet<Symbol>,
    type_params_stack: Vec<HashSet<Symbol>>,
    scopes: Vec<HashSet<Symbol>>,
    diagnostics: Vec<Diagnostic>,
    self_sym: Symbol,
    result_sym: Symbol,
    old_sym: Symbol,
}

impl<'a> Resolver<'a> {
    pub fn new(
        interner: &'a Interner,
        self_sym: Symbol,
        result_sym: Symbol,
        old_sym: Symbol,
    ) -> Self {
        Resolver {
            interner,
            self_sym,
            result_sym,
            old_sym,
            top_level: HashMap::new(),
            imports: HashMap::new(),
            imports_by_file: HashMap::new(),
            decl_by_module: HashMap::new(),
            current_file: crate::span::FileId(0),
            enum_variants: HashSet::new(),
            type_params_stack: Vec::new(),
            scopes: Vec::new(),
            diagnostics: Vec::new(),
        }
    }

    fn name(&self, sym: Symbol) -> String {
        self.interner.resolve(sym).unwrap_or("<name>").to_string()
    }

    fn err(&mut self, code: &'static str, msg: String, span: Span) {
        self.diagnostics
            .push(Diagnostic::error(code, msg).with_span(span));
    }

    fn is_builtin(&self, sym: Symbol) -> bool {
        let n = self.interner.resolve(sym).unwrap_or("");
        PRIMITIVE_TYPES.contains(&n) || PRELUDE.contains(&n)
    }

    fn check_module_access(&mut self, sym: Symbol, span: crate::span::Span) {
        if let Some((_, is_pub, file)) = self.top_level.get(&sym).cloned() {
            if file != self.current_file {
                let imported = self
                    .imports_by_file
                    .get(&self.current_file)
                    .map(|m| m.contains_key(&sym))
                    .unwrap_or(false);
                if !imported {
                    self.diagnostics.push(
                        crate::diagnostic::Diagnostic::error(
                            "HAPL_RESOLVE_MODULE_PRIVATE",
                            if is_pub {
                                format!(
                                    "'{}' is not imported in this module (add `from ... use {}`)",
                                    self.name(sym),
                                    self.name(sym)
                                )
                            } else {
                                format!("'{}' is private to its defining module", self.name(sym))
                            },
                        )
                        .with_span(span),
                    );
                }
            }
        }
    }

    fn lookup_value(&mut self, sym: Symbol) -> Option<DefKind> {
        for scope in self.scopes.iter().rev() {
            if scope.contains(&sym) {
                return Some(DefKind::Local);
            }
        }
        for tp in self.type_params_stack.iter().rev() {
            if tp.contains(&sym) {
                return Some(DefKind::TypeParam);
            }
        }
        if self.top_level.contains_key(&sym) {
            return Some(DefKind::TopLevel);
        }
        if self.imports.contains_key(&sym) {
            return Some(DefKind::Import);
        }
        if self.enum_variants.contains(&sym) {
            return Some(DefKind::EnumVariant);
        }
        if self.is_builtin(sym) {
            return Some(DefKind::Builtin);
        }
        None
    }

    fn lookup_type(&mut self, sym: Symbol) -> Option<DefKind> {
        for tp in self.type_params_stack.iter().rev() {
            if tp.contains(&sym) {
                return Some(DefKind::TypeParam);
            }
        }
        if self.top_level.contains_key(&sym) {
            return Some(DefKind::TopLevel);
        }
        if self.imports.contains_key(&sym) {
            return Some(DefKind::Import);
        }
        self.is_builtin(sym).then_some(DefKind::Builtin)
    }

    fn suggest_name(&self, word: &str) -> Option<String> {
        let mut candidates: Vec<String> = Vec::new();
        for scope in &self.scopes {
            for s in scope.iter() {
                candidates.push(self.name(*s));
            }
        }
        for s in self.top_level.keys() {
            candidates.push(self.name(*s));
        }
        for s in self.imports.keys() {
            candidates.push(self.name(*s));
        }
        for s in &self.enum_variants {
            candidates.push(self.name(*s));
        }
        for tp in &self.type_params_stack {
            for s in tp.iter() {
                candidates.push(self.name(*s));
            }
        }
        candidates.extend(PRIMITIVE_TYPES.iter().map(|s| s.to_string()));
        candidates.extend(PRELUDE.iter().map(|s| s.to_string()));
        candidates.sort();
        candidates.dedup();
        let mut best: Option<(usize, String)> = None;
        for cand in candidates {
            if cand == word {
                continue;
            }
            let d = edit_distance(word, &cand);
            let threshold = if word.len() <= 4 { 1 } else { 2 };
            if d <= threshold && best.as_ref().map(|(bd, _)| d < *bd).unwrap_or(true) {
                best = Some((d, cand));
            }
        }
        best.map(|(_, c)| c)
    }

    fn undefined_name_diag(&mut self, sym: Symbol, span: crate::span::Span, what: &str) {
        let word = self.name(sym);
        let mut d = Diagnostic::error(
            if what == "type" {
                "HAPL_RESOLVE_UNDEFINED_TYPE"
            } else {
                "HAPL_RESOLVE_UNDEFINED_NAME"
            },
            format!("undefined {what} '{word}'"),
        )
        .with_span(span);
        if let Some(sug) = self.suggest_name(&word) {
            d.fixes.push(crate::diagnostic::Fix {
                span,
                replacement: sug.clone(),
                confidence: crate::diagnostic::FixConfidence::MaybeCorrect,
            });
            d.children.push(format!("help: did you mean '{sug}'?"));
        }
        self.diagnostics.push(d);
    }

    pub fn resolve_program(&mut self, program: &Program) -> Vec<Diagnostic> {
        // Pass 1: collect top-level names, imports, enum variants.
        for item in &program.items {
            match item {
                Item::Import(imp) => {
                    // Merged-program semantics (loader v1): an import binding
                    // and the defining declaration are the same entity, and
                    // repeated imports of one name are idempotent. Genuine
                    // conflicts (two definitions) are caught below.
                    for (bound, _orig, span) in &imp.names {
                        self.imports.entry(*bound).or_insert(*span);
                        self.imports_by_file
                            .entry(imp.span.file)
                            .or_default()
                            .entry(*bound)
                            .or_insert(imp.resolved_file.unwrap_or(imp.span.file));
                    }
                }
                Item::Decl(d) => {
                    use std::collections::hash_map::Entry;
                    match self.top_level.entry(d.name) {
                        Entry::Vacant(e) => {
                            e.insert((d.name_span, d.is_pub, d.span.file));
                            self.decl_by_module
                                .insert((d.span.file, d.name), (d.name_span, d.is_pub));
                        }
                        Entry::Occupied(_) => {
                            self.err(
                                "HAPL_RESOLVE_DUPLICATE_DEFINITION",
                                format!("duplicate definition of '{}'", self.name(d.name)),
                                d.name_span,
                            );
                        }
                    }
                    if let DeclRhs::Enum { variants, .. } = &d.rhs {
                        for v in variants {
                            self.enum_variants.insert(v.name);
                        }
                    }
                }
                Item::StaticAssert { .. } => {}
            }
        }

        // Import validation: imported names must be pub declarations of the
        // resolved module (builtins/intrinsics exempt).
        for item in &program.items {
            if let Item::Import(imp) = item {
                if let Some(mfile) = imp.resolved_file {
                    if mfile != imp.span.file {
                        for (_bound, orig, span) in &imp.names {
                            match self.decl_by_module.get(&(mfile, *orig)) {
                                Some((_, false)) => {
                                    self.err(
                                        "HAPL_RESOLVE_MODULE_PRIVATE",
                                        format!(
                                            "'{}' is private to its defining module",
                                            self.name(*orig)
                                        ),
                                        *span,
                                    );
                                }
                                Some((_, true)) => {}
                                None => {
                                    if !self.is_builtin(*orig) {
                                        self.err(
                                            "HAPL_RESOLVE_IMPORT_NOT_FOUND",
                                            format!(
                                                "module has no declaration '{}' to import",
                                                self.name(*orig)
                                            ),
                                            *span,
                                        );
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // Pass 2: walk bodies.
        for item in &program.items {
            match item {
                Item::Import(_) => {}
                Item::StaticAssert { span, expr, .. } => {
                    let prev = self.current_file;
                    self.current_file = span.file;
                    self.resolve_expr(expr);
                    self.current_file = prev;
                }
                Item::Decl(d) => {
                    let prev = self.current_file;
                    self.current_file = d.span.file;
                    self.resolve_decl(d);
                    self.current_file = prev;
                }
            }
        }
        std::mem::take(&mut self.diagnostics)
    }

    fn with_type_params<R>(&mut self, params: &[TypeParam], f: impl FnOnce(&mut Self) -> R) -> R {
        let set: HashSet<Symbol> = params.iter().map(|p| p.name).collect();
        self.type_params_stack.push(set);
        // bounds may reference params themselves / earlier params
        for p in params {
            if let Some(b) = &p.bound {
                self.resolve_type(b);
            }
        }
        let r = f(self);
        self.type_params_stack.pop();
        r
    }

    fn resolve_decl(&mut self, d: &Decl) {
        self.with_type_params(&d.type_params, |r| match &d.rhs {
            DeclRhs::Opaque {
                repr,
                operators,
                contracts,
            } => {
                r.resolve_type(repr);
                for op in operators {
                    r.resolve_type(&op.ty);
                    if let Some(impl_e) = &op.implementation {
                        r.resolve_expr(impl_e);
                    }
                }
                for c in contracts {
                    r.resolve_type_contract(c);
                }
            }
            DeclRhs::Struct {
                fields, contracts, ..
            } => {
                for f in fields {
                    r.resolve_type(&f.ty);
                }
                for c in contracts {
                    r.resolve_type_contract(c);
                }
            }
            DeclRhs::Enum {
                variants,
                contracts,
            } => {
                for v in variants {
                    match &v.payload {
                        VariantPayload::Unit => {}
                        VariantPayload::Tuple(tys) => {
                            for t in tys {
                                r.resolve_type(t);
                            }
                        }
                        VariantPayload::Struct(fields) => {
                            for f in fields {
                                r.resolve_type(&f.ty);
                            }
                        }
                    }
                }
                for c in contracts {
                    r.resolve_type_contract(c);
                }
            }
            DeclRhs::Interface { methods } => {
                for m in methods {
                    r.resolve_type(&m.ty);
                }
            }
            DeclRhs::Function {
                sig,
                contracts,
                body,
            } => {
                r.resolve_fn_sig_types(sig);
                r.scopes.push(HashSet::new());
                for p in &sig.params {
                    r.bind_local(p.name);
                }
                for c in contracts {
                    match c.kind {
                        ContractKind::Requires => r.resolve_expr(&c.expr),
                        ContractKind::Ensures => {
                            // result / old are bound in ensures scope
                            let result_sym = r.result_sym;
                            let old_sym = r.old_sym;
                            let added_result = r.scopes.last_mut().unwrap().insert(result_sym);
                            let added_old = r.scopes.last_mut().unwrap().insert(old_sym);
                            r.resolve_expr(&c.expr);
                            if added_result {
                                r.scopes.last_mut().unwrap().remove(&result_sym);
                            }
                            if added_old {
                                r.scopes.last_mut().unwrap().remove(&old_sym);
                            }
                        }
                        ContractKind::Invariant
                        | ContractKind::AllocationFree
                        | ContractKind::AllocBudget
                        | ContractKind::StackBudget
                        | ContractKind::HandleBudget => {}
                    }
                }
                r.resolve_block(body);
                r.scopes.pop();
            }
            DeclRhs::Extern { sig, .. } => {
                r.resolve_fn_sig_types(sig);
            }
            DeclRhs::Value { ty, value } => {
                r.resolve_type(ty);
                r.resolve_expr(value);
            }
        });
    }

    fn resolve_type_contract(&mut self, c: &Contract) {
        // `self` is bound on types (spec §4.1)
        let self_sym = self.self_sym;
        self.scopes.push(HashSet::new());
        self.scopes.last_mut().unwrap().insert(self_sym);
        self.resolve_expr(&c.expr);
        self.scopes.pop();
    }

    fn resolve_fn_sig_types(&mut self, sig: &FnSig) {
        for p in &sig.params {
            if let Some(t) = &p.ty {
                self.resolve_type(t);
            }
        }
        self.resolve_type(&sig.ret);
    }

    fn bind_local(&mut self, sym: Symbol) {
        if let Some(scope) = self.scopes.last_mut() {
            scope.insert(sym);
        }
    }

    fn resolve_block(&mut self, block: &Block) {
        for stmt in &block.stmts {
            self.resolve_stmt(stmt);
        }
        if let Some(e) = &block.final_expr {
            self.resolve_expr(e);
        }
    }

    fn resolve_block_scoped(&mut self, block: &Block) {
        self.scopes.push(HashSet::new());
        self.resolve_block(block);
        self.scopes.pop();
    }

    fn resolve_stmt(&mut self, stmt: &Stmt) {
        match stmt {
            Stmt::Bind {
                pattern, ty, value, ..
            } => {
                if let Some(t) = ty {
                    self.resolve_type(t);
                }
                self.resolve_expr(value);
                self.resolve_pattern(pattern, true);
                let mut binders = Vec::new();
                pattern_binders(pattern, &mut binders);
                for (s, _) in binders {
                    self.bind_local(s);
                }
            }
            Stmt::Assign { target, value, .. } => {
                self.resolve_expr(target);
                self.resolve_expr(value);
            }
            Stmt::Return { value, .. } => {
                if let Some(v) = value {
                    self.resolve_expr(v);
                }
            }
            Stmt::Break { .. } | Stmt::Continue { .. } => {}
            Stmt::Expr(e) => self.resolve_expr(e),
        }
    }

    fn resolve_pattern(&mut self, pat: &Pattern, _binder_position: bool) {
        match &pat.kind {
            PatternKind::Variant {
                name,
                name_span,
                args,
            } => {
                // variant constructors resolve against enum variants / builtins / top-level
                if self.lookup_value(*name).is_some() {
                    self.check_module_access(*name, *name_span);
                }
                if self.lookup_value(*name).is_none() {
                    self.err(
                        "HAPL_RESOLVE_UNDEFINED_VARIANT",
                        format!("undefined variant '{}'", self.name(*name)),
                        *name_span,
                    );
                }
                for a in args {
                    self.resolve_pattern(a, true);
                }
            }
            PatternKind::StructVariant { fields, .. } => {
                for (_, _, p) in fields {
                    self.resolve_pattern(p, true);
                }
            }
            PatternKind::Tuple(ps) | PatternKind::Array(ps) | PatternKind::Or(ps) => {
                for p in ps {
                    self.resolve_pattern(p, true);
                }
            }
            PatternKind::Range { lo, hi, .. } => {
                self.resolve_pattern(lo, false);
                self.resolve_pattern(hi, false);
            }
            _ => {}
        }
    }

    fn resolve_type(&mut self, ty: &TypeExpr) {
        match &ty.kind {
            TypeKind::Named {
                name,
                name_span,
                args,
            } => {
                if self.lookup_type(*name).is_none() {
                    self.undefined_name_diag(*name, *name_span, "type");
                } else {
                    self.check_module_access(*name, *name_span);
                }
                for a in args {
                    self.resolve_type(a);
                }
            }
            TypeKind::Fn { params, ret } => {
                for p in params {
                    self.resolve_type(&p.ty);
                }
                self.resolve_type(ret);
            }
            TypeKind::Tuple(tys) => {
                for t in tys {
                    self.resolve_type(t);
                }
            }
            TypeKind::Slice(inner) | TypeKind::Pointer { inner, .. } | TypeKind::Inout(inner) => {
                self.resolve_type(inner);
            }
            TypeKind::Array { elem, len } => {
                self.resolve_type(elem);
                self.resolve_expr(len);
            }
        }
    }

    fn resolve_expr(&mut self, expr: &Expr) {
        match &expr.kind {
            ExprKind::Ident(sym) => {
                if self.lookup_value(*sym).is_none() {
                    self.undefined_name_diag(*sym, expr.span, "name");
                } else {
                    self.check_module_access(*sym, expr.span);
                }
            }
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let StrPartKind::Expr(e) = &p.kind {
                        self.resolve_expr(e);
                    }
                }
            }
            ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
                for e in es {
                    self.resolve_expr(e);
                }
            }
            ExprKind::Lambda { params, ret, body } => {
                if let Some(r) = ret {
                    self.resolve_type(r);
                }
                for p in params {
                    if let Some(t) = &p.ty {
                        self.resolve_type(t);
                    }
                }
                self.scopes.push(HashSet::new());
                for p in params {
                    self.bind_local(p.name);
                }
                match body {
                    LambdaBody::Expr(e) => self.resolve_expr(e),
                    LambdaBody::Block(b) => self.resolve_block(b),
                }
                self.scopes.pop();
            }
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                self.resolve_expr(cond);
                self.resolve_block_scoped(then_block);
                if let Some(e) = else_expr {
                    self.resolve_expr(e);
                }
            }
            ExprKind::Match { scrutinee, arms } => {
                self.resolve_expr(scrutinee);
                for arm in arms {
                    self.scopes.push(HashSet::new());
                    self.resolve_pattern(&arm.pattern, true);
                    let mut binders = Vec::new();
                    pattern_binders(&arm.pattern, &mut binders);
                    for (s, _) in binders {
                        self.bind_local(s);
                    }
                    if let Some(g) = &arm.guard {
                        self.resolve_expr(g);
                    }
                    self.resolve_expr(&arm.expr);
                    self.scopes.pop();
                }
            }
            ExprKind::While { cond, body } => {
                self.resolve_expr(cond);
                self.resolve_block_scoped(body);
            }
            ExprKind::For {
                pattern,
                iter,
                body,
            } => {
                self.resolve_expr(iter);
                self.scopes.push(HashSet::new());
                self.resolve_pattern(pattern, true);
                let mut binders = Vec::new();
                pattern_binders(pattern, &mut binders);
                for (s, _) in binders {
                    self.bind_local(s);
                }
                self.resolve_block(body);
                self.scopes.pop();
            }
            ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
                self.resolve_block_scoped(b);
            }
            ExprKind::Comptime(e) | ExprKind::Try(e) => self.resolve_expr(e),
            ExprKind::Call { callee, args } => {
                self.resolve_expr(callee);
                for a in args {
                    self.resolve_expr(&a.expr);
                }
            }
            ExprKind::Index { base, index } => {
                self.resolve_expr(base);
                self.resolve_expr(index);
            }
            ExprKind::SliceRange { base, lo, hi } => {
                self.resolve_expr(base);
                self.resolve_expr(lo);
                self.resolve_expr(hi);
            }
            ExprKind::Member { base, .. } => self.resolve_expr(base),
            ExprKind::With { base, fields } => {
                self.resolve_expr(base);
                for f in fields {
                    self.resolve_expr(&f.value);
                }
            }
            ExprKind::Construct {
                type_name,
                type_span,
                fields,
            } => {
                if self.lookup_type(*type_name).is_some() {
                    self.check_module_access(*type_name, *type_span);
                }
                if self.lookup_type(*type_name).is_none() {
                    self.err(
                        "HAPL_RESOLVE_UNDEFINED_TYPE",
                        format!("undefined type '{}' in construction", self.name(*type_name)),
                        *type_span,
                    );
                }
                for f in fields {
                    self.resolve_expr(&f.value);
                }
            }
            ExprKind::Unop { expr, .. } => self.resolve_expr(expr),
            ExprKind::BinOp { left, right, .. } => {
                self.resolve_expr(left);
                self.resolve_expr(right);
            }
            ExprKind::Assign { target, value, .. } => {
                self.resolve_expr(target);
                self.resolve_expr(value);
            }
            ExprKind::IntLit(_)
            | ExprKind::FloatLit(_)
            | ExprKind::StrLit(_)
            | ExprKind::CharLit(_)
            | ExprKind::BoolLit(_) => {}
        }
    }
}

/// Append "did you mean" children for near-miss undefined names is future work;
/// this pass intentionally reports plain undefined-name errors with spans.
pub fn resolve(program: &Program, interner: &mut Interner) -> Vec<Diagnostic> {
    let self_sym = interner.intern("self");
    let result_sym = interner.intern("result");
    let old_sym = interner.intern("old");
    let mut r = Resolver::new(interner, self_sym, result_sym, old_sym);
    r.resolve_program(program)
}

/// Levenshtein edit distance over chars (small inputs only).
fn edit_distance(a: &str, b: &str) -> usize {
    let a: Vec<char> = a.chars().collect();
    let b: Vec<char> = b.chars().collect();
    let mut prev: Vec<usize> = (0..=b.len()).collect();
    let mut cur: Vec<usize> = vec![0; b.len() + 1];
    for i in 1..=a.len() {
        cur[0] = i;
        for j in 1..=b.len() {
            let cost = if a[i - 1] == b[j - 1] { 0 } else { 1 };
            cur[j] = (prev[j] + 1).min(cur[j - 1] + 1).min(prev[j - 1] + cost);
        }
        std::mem::swap(&mut prev, &mut cur);
    }
    prev[b.len()]
}
