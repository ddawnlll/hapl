//! Memory analysis over HLIR (spec §5, ADR-0004). Runs after type checking.
//!
//! What this pass enforces in v1 (each item has conformance tests):
//! - Binder `DefId`s + ident→binder resolution table for the backend.
//! - Mutability: assignment / `inout` only to `mut` binders or `inout` params.
//! - `inout` projections: place-only, pairwise disjoint within one call.
//! - Move/copy decisions per use (last-use ⇒ move, except uses inside a loop
//!   of an outer binder, which are conservatively copies) + use-after-move
//!   detection with branch-path compatibility (mutually exclusive arms do
//!   not conflict).
//! - Region escapes for closures: a lambda that leaves its region
//!   (returned / final-of-region) may not capture binders from that region;
//!   escaping closures may not capture mutable binders.
//! - Slice escapes: returning a slice whose base is a local (non-param)
//!   binder, or a slice binder created inside a `region` block.
//!
//! Documented limitations (not silently assumed away): last-use is textual
//! order refined by branch paths, not full CFG liveness; loops force copies
//! for outer binders; there is no general pointer analysis (raw pointers are
//! confined to `unsafe` by the type checker); slice-base tracking follows
//! direct binder-to-binder assignments only.

use crate::ast::*;
use crate::diagnostic::Diagnostic;
use crate::hlir::TypedProgram;
use crate::interner::{Interner, Symbol};
use crate::span::Span;
use crate::ty::*;
use std::collections::{HashMap, HashSet};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct DefId(pub u32);

#[derive(Debug, Clone)]
pub struct BinderInfo {
    pub def: DefId,
    pub name: Symbol,
    pub span: Span,
    pub ty: Option<Type>,
    pub mutable: bool,
    pub is_param: bool,
    pub param_inout: bool,
    pub region_depth: u32,
    pub loop_depth: u32,
    pub scope_depth: usize,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UseKind {
    Consuming,
    Reading,
    Writing,
    Projecting,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UseDecision {
    Move,
    Copy,
    Read,
    Write,
    Project,
}

#[derive(Debug, Clone)]
pub struct UseSite {
    pub expr_id: ExprId,
    pub def: DefId,
    pub span: Span,
    pub kind: UseKind,
    pub decision: UseDecision,
    pub loop_depth: u32,
    pub region_depth: u32,
    pub branch_path: Vec<u32>,
}

#[derive(Debug, Clone)]
pub struct LambdaCapture {
    pub lambda_id: ExprId,
    pub span: Span,
    pub captures: Vec<DefId>,
    pub escapes: bool,
    pub region_depth: u32,
}

pub struct MemoryOutput {
    pub diagnostics: Vec<Diagnostic>,
    pub binders: Vec<BinderInfo>,
    pub resolutions: HashMap<ExprId, DefId>,
    pub uses: Vec<UseSite>,
    pub captures: Vec<LambdaCapture>,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Ctx {
    /// Value is consumed by its parent (call arg, return, RHS, final, field).
    Consume,
    /// Value is only read.
    Read,
    /// `inout` projection argument.
    Project,
    /// Assignment target root.
    WriteRoot,
    /// Direct RHS of a `bind` (a lambda here does not escape by itself).
    BindLocal,
}

pub fn analyze_memory(
    typed: &TypedProgram,
    interner: &Interner,
    defs: &[NominalDef],
) -> MemoryOutput {
    let mut walker = Walker {
        interner,
        defs,
        expr_types: &typed.expr_types,
        next_def: 0,
        binders: Vec::new(),
        resolutions: HashMap::new(),
        uses: Vec::new(),
        captures: Vec::new(),
        diagnostics: Vec::new(),
        scopes: Vec::new(),
        region_depth: 0,
        loop_depth: 0,
        branch_path: Vec::new(),
        slice_base: HashMap::new(),
        returned_binders: Vec::new(),
        region_final_lambdas: Vec::new(),
        current_type_params: HashSet::new(),
    };
    // top-level names for skipping type/value idents that are not locals
    for item in &typed.program.items {
        match item {
            Item::Decl(d) => walker.decl(d),
            Item::StaticAssert { expr, .. } => {
                walker.walk_expr(expr, Ctx::Read);
            }
            Item::Import(_) => {}
        }
    }
    walker.finish();
    MemoryOutput {
        diagnostics: walker.diagnostics,
        binders: walker.binders,
        resolutions: walker.resolutions,
        uses: walker.uses,
        captures: walker.captures,
    }
}

struct Walker<'a> {
    interner: &'a Interner,
    defs: &'a [NominalDef],
    expr_types: &'a HashMap<ExprId, Type>,
    next_def: u32,
    binders: Vec<BinderInfo>,
    resolutions: HashMap<ExprId, DefId>,
    uses: Vec<UseSite>,
    captures: Vec<LambdaCapture>,
    diagnostics: Vec<Diagnostic>,
    scopes: Vec<HashMap<Symbol, DefId>>,
    region_depth: u32,
    loop_depth: u32,
    branch_path: Vec<u32>,
    slice_base: HashMap<DefId, DefId>,
    returned_binders: Vec<(DefId, Span)>,
    region_final_lambdas: Vec<ExprId>,
    current_type_params: HashSet<Symbol>,
}

impl<'a> Walker<'a> {
    fn name(&self, s: Symbol) -> String {
        self.interner.resolve(s).unwrap_or("<name>").to_string()
    }

    fn err(&mut self, code: &'static str, msg: String, span: Span) {
        self.diagnostics
            .push(Diagnostic::error(code, msg).with_span(span));
    }

    fn new_binder(
        &mut self,
        name: Symbol,
        span: Span,
        ty: Option<Type>,
        mutable: bool,
        is_param: bool,
        param_inout: bool,
    ) -> DefId {
        let def = DefId(self.next_def);
        self.next_def += 1;
        self.binders.push(BinderInfo {
            def,
            name,
            span,
            ty,
            mutable,
            is_param,
            param_inout,
            region_depth: self.region_depth,
            loop_depth: self.loop_depth,
            scope_depth: self.scopes.len(),
        });
        if let Some(scope) = self.scopes.last_mut() {
            scope.insert(name, def);
        }
        def
    }

    fn lookup(&self, sym: Symbol) -> Option<DefId> {
        for scope in self.scopes.iter().rev() {
            if let Some(d) = scope.get(&sym) {
                return Some(*d);
            }
        }
        None
    }

    fn binder(&self, def: DefId) -> Option<&BinderInfo> {
        self.binders.iter().find(|b| b.def == def)
    }

    fn record_use(&mut self, expr: &Expr, def: DefId, kind: UseKind) {
        self.resolutions.insert(expr.id, def);
        self.uses.push(UseSite {
            expr_id: expr.id,
            def,
            span: expr.span,
            kind,
            decision: UseDecision::Read, // provisional; finish() decides
            loop_depth: self.loop_depth,
            region_depth: self.region_depth,
            branch_path: self.branch_path.clone(),
        });
    }

    // ---------- declarations ----------

    fn decl(&mut self, d: &Decl) {
        let saved_params = std::mem::replace(
            &mut self.current_type_params,
            d.type_params.iter().map(|p| p.name).collect(),
        );
        let saved_region = self.region_depth;
        let saved_loop = self.loop_depth;
        self.region_depth = 0;
        self.loop_depth = 0;
        match &d.rhs {
            DeclRhs::Function {
                sig,
                contracts,
                body,
            } => {
                self.scopes.push(HashMap::new());
                for p in &sig.params {
                    let ty = p.ty.as_ref().map(|t| self.resolve_ann(t));
                    let pinout = p.inout || matches!(ty, Some(Type::Inout(_)));
                    self.new_binder(p.name, p.name_span, ty, pinout, true, pinout);
                }
                for c in contracts {
                    self.walk_expr(&c.expr, Ctx::Read);
                }
                self.walk_block(body, Ctx::Consume, true);
                self.scopes.pop();
            }
            DeclRhs::Value { value, .. } => {
                self.walk_expr(value, Ctx::Consume);
            }
            DeclRhs::Opaque {
                operators,
                contracts,
                ..
            } => {
                for op in operators {
                    if let Some(impl_e) = &op.implementation {
                        self.walk_expr(impl_e, Ctx::Consume);
                    }
                }
                for c in contracts {
                    self.walk_expr(&c.expr, Ctx::Read);
                }
            }
            DeclRhs::Struct { contracts, .. } | DeclRhs::Enum { contracts, .. } => {
                for c in contracts {
                    self.walk_expr(&c.expr, Ctx::Read);
                }
            }
            DeclRhs::Interface { .. } | DeclRhs::Extern { .. } => {}
        }
        self.current_type_params = saved_params;
        self.region_depth = saved_region;
        self.loop_depth = saved_loop;
    }

    fn resolve_ann(&self, te: &TypeExpr) -> Type {
        match &te.kind {
            TypeKind::Named { name, args, .. } => {
                let n = self.name(*name);
                if let Some(k) = IntKind::from_name(&n) {
                    return Type::Int(k);
                }
                match n.as_str() {
                    "Float32" => Type::Float(FloatKind::F32),
                    "Float64" => Type::Float(FloatKind::F64),
                    "Bool" => Type::Bool,
                    "Char" => Type::Char,
                    "String" => Type::Str,
                    "Void" => Type::Void,
                    "Nothing" => Type::Nothing,
                    _ => {
                        if self.current_type_params.contains(name) {
                            return Type::Param(*name);
                        }
                        match self.defs.iter().position(|d| d.name == *name) {
                            Some(idx) => Type::Nominal(
                                idx,
                                args.iter().map(|a| self.resolve_ann(a)).collect(),
                            ),
                            None => Type::Error,
                        }
                    }
                }
            }
            TypeKind::Fn { params, ret } => Type::Fn(
                params.iter().map(|p| self.resolve_ann(&p.ty)).collect(),
                Box::new(self.resolve_ann(ret)),
            ),
            TypeKind::Tuple(ts) => {
                if ts.is_empty() {
                    Type::Void
                } else {
                    Type::Tuple(ts.iter().map(|t| self.resolve_ann(t)).collect())
                }
            }
            TypeKind::Slice(i) => Type::Slice(Box::new(self.resolve_ann(i))),
            TypeKind::Array { elem, .. } => Type::Array(Box::new(self.resolve_ann(elem)), None),
            TypeKind::Pointer { mutable, inner } => Type::Ptr {
                mutable: *mutable,
                inner: Box::new(self.resolve_ann(inner)),
            },
            TypeKind::Inout(i) => Type::Inout(Box::new(self.resolve_ann(i))),
        }
    }

    fn type_of_expr(&self, e: &Expr) -> Option<Type> {
        self.expr_types.get(&e.id).cloned()
    }

    // ---------- blocks / statements ----------

    fn walk_block(&mut self, block: &Block, final_ctx: Ctx, is_fn_body: bool) {
        for stmt in &block.stmts {
            self.walk_stmt(stmt);
        }
        if let Some(fe) = &block.final_expr {
            if is_fn_body {
                if let ExprKind::Ident(sym) = &fe.kind {
                    if let Some(def) = self.lookup(*sym) {
                        self.returned_binders.push((def, fe.span));
                    }
                }
            }
            self.walk_expr(fe, final_ctx);
        }
    }

    fn walk_block_scoped(&mut self, block: &Block, final_ctx: Ctx) {
        self.scopes.push(HashMap::new());
        self.walk_block(block, final_ctx, false);
        self.scopes.pop();
    }

    fn walk_stmt(&mut self, stmt: &Stmt) {
        match stmt {
            Stmt::Bind {
                pattern,
                ty,
                value,
                mutable,
                ..
            } => {
                // Lambda directly bound locally does not escape by this bind.
                if matches!(value.kind, ExprKind::Lambda { .. }) {
                    self.walk_expr(value, Ctx::BindLocal);
                } else {
                    self.walk_expr(value, Ctx::Consume);
                }
                let ann_ty = ty.as_ref().map(|t| self.resolve_ann(t));
                let val_ty = ann_ty.clone().or_else(|| self.type_of_expr(value));
                let binder_tys = self.pattern_types(pattern, val_ty);
                let mut binders_v = Vec::new();
                pattern_binders(pattern, &mut binders_v);
                for (i, (sym, span)) in binders_v.iter().enumerate() {
                    let bty = binder_tys.get(i).cloned().flatten();
                    let def = self.new_binder(*sym, *span, bty, *mutable, false, false);
                    // slice-base tracking: `bind s: [T] = base` (direct)
                    if let Some(bt) = &self.binder(def).and_then(|b| b.ty.clone()) {
                        if matches!(bt, Type::Slice(_)) {
                            if let Some(base_def) = self.root_ident_def(value) {
                                self.slice_base.insert(def, base_def);
                            }
                        }
                    }
                }
            }
            Stmt::Assign { target, value, .. } => {
                self.check_assign_target(target);
                self.walk_expr(target, Ctx::WriteRoot);
                self.walk_expr(value, Ctx::Consume);
            }
            Stmt::Return { value, span } => {
                if let Some(v) = value {
                    if let ExprKind::Ident(sym) = &v.kind {
                        if let Some(def) = self.lookup(*sym) {
                            self.returned_binders.push((def, v.span));
                        }
                    }
                    self.walk_expr(v, Ctx::Consume);
                }
                let _ = span;
            }
            Stmt::Expr(e) => self.walk_expr(e, Ctx::Read),
            Stmt::Break { .. } | Stmt::Continue { .. } => {}
        }
    }

    fn root_ident_def(&self, e: &Expr) -> Option<DefId> {
        match &e.kind {
            ExprKind::Ident(s) => self.lookup(*s),
            ExprKind::Member { base, .. } => self.root_ident_def(base),
            ExprKind::Index { base, .. } => self.root_ident_def(base),
            _ => None,
        }
    }

    fn check_assign_target(&mut self, target: &Expr) {
        if let Some(def) = self.root_ident_def(target) {
            if let Some(b) = self.binder(def).cloned() {
                if !b.mutable && !b.param_inout {
                    self.err(
                        "HAPL_MEMORY_ASSIGN_IMMUTABLE",
                        format!("cannot assign to immutable binding '{}'", self.name(b.name)),
                        target.span,
                    );
                }
            }
        }
    }

    fn pattern_types(&self, pat: &Pattern, scrut: Option<Type>) -> Vec<Option<Type>> {
        let mut out = Vec::new();
        self.pattern_types_rec(pat, scrut, &mut out);
        out
    }

    fn pattern_types_rec(&self, pat: &Pattern, scrut: Option<Type>, out: &mut Vec<Option<Type>>) {
        match &pat.kind {
            PatternKind::Binder(_) => out.push(scrut),
            PatternKind::Variant { name, args, .. } => {
                let payload_tys = self.variant_payload_types(*name, &scrut);
                for (i, a) in args.iter().enumerate() {
                    let t = payload_tys.as_ref().and_then(|v| v.get(i).cloned());
                    self.pattern_types_rec(a, t, out);
                }
                if args.is_empty() {
                    // unit variant: no binders
                }
            }
            PatternKind::StructVariant { fields, .. } => {
                for (_, _, p) in fields {
                    self.pattern_types_rec(p, None, out);
                }
            }
            PatternKind::Tuple(ps) => {
                let elems = match &scrut {
                    Some(Type::Tuple(ts)) => ts.clone(),
                    _ => Vec::new(),
                };
                for (i, p) in ps.iter().enumerate() {
                    self.pattern_types_rec(p, elems.get(i).cloned().or(scrut.clone()), out);
                }
            }
            PatternKind::Array(ps) => {
                let elem = match &scrut {
                    Some(Type::Slice(e)) | Some(Type::Array(e, _)) => Some((**e).clone()),
                    _ => None,
                };
                for p in ps {
                    self.pattern_types_rec(p, elem.clone(), out);
                }
            }
            PatternKind::Or(ps) => {
                if let Some(first) = ps.first() {
                    self.pattern_types_rec(first, scrut, out);
                }
            }
            PatternKind::Range { lo, hi, .. } => {
                self.pattern_types_rec(lo, scrut.clone(), out);
                self.pattern_types_rec(hi, scrut, out);
            }
            _ => {}
        }
    }

    fn variant_payload_types(&self, name: Symbol, scrut: &Option<Type>) -> Option<Vec<Type>> {
        let (def_id, def_args) = match scrut {
            Some(Type::Nominal(id, args)) => (*id, args.clone()),
            _ => {
                // search any enum def (for Error-typed scrutinees)
                let mut found = None;
                for (i, d) in self.defs.iter().enumerate() {
                    if let Some(vars) = d.enum_variants() {
                        if vars.iter().any(|(n, _)| *n == name) {
                            found = Some(i);
                            break;
                        }
                    }
                }
                (found?, Vec::new())
            }
        };
        let def = self.defs.get(def_id)?;
        let subst: HashMap<Symbol, Type> = def
            .params
            .iter()
            .zip(def_args.iter())
            .map(|(p, a)| (*p, a.clone()))
            .collect();
        let vars = def.enum_variants()?;
        for (n, payload) in vars {
            if *n == name {
                return Some(match payload {
                    Payload::Unit => Vec::new(),
                    Payload::Tuple(ts) => ts.iter().map(|t| t.substitute_params(&subst)).collect(),
                    Payload::Struct(fs) => fs
                        .iter()
                        .map(|(_, t)| t.substitute_params(&subst))
                        .collect(),
                });
            }
        }
        None
    }

    // ---------- expressions ----------

    fn walk_expr(&mut self, e: &Expr, ctx: Ctx) {
        match &e.kind {
            ExprKind::Ident(sym) => {
                if let Some(def) = self.lookup(*sym) {
                    let kind = match ctx {
                        Ctx::Consume | Ctx::BindLocal => UseKind::Consuming,
                        Ctx::Project => UseKind::Projecting,
                        Ctx::WriteRoot => UseKind::Writing,
                        Ctx::Read => UseKind::Reading,
                    };
                    self.record_use(e, def, kind);
                }
            }
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let StrPartKind::Expr(inner) = &p.kind {
                        self.walk_expr(inner, Ctx::Read);
                    }
                }
            }
            ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
                for x in es {
                    self.walk_expr(x, Ctx::Consume);
                }
            }
            ExprKind::Lambda { params, ret, body } => {
                self.walk_lambda(e, params, ret, body, ctx);
            }
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                self.walk_expr(cond, Ctx::Read);
                self.branch_path.push(0);
                self.walk_block_scoped(then_block, ctx);
                self.branch_path.pop();
                if let Some(el) = else_expr {
                    self.branch_path.push(1);
                    self.scopes.push(HashMap::new());
                    self.walk_expr(el, ctx);
                    self.scopes.pop();
                    self.branch_path.pop();
                }
            }
            ExprKind::Match { scrutinee, arms } => {
                self.walk_expr(scrutinee, Ctx::Read);
                let scrut_ty = self.type_of_expr(scrutinee);
                for (idx, arm) in arms.iter().enumerate() {
                    self.branch_path.push(idx as u32 + 2);
                    self.scopes.push(HashMap::new());
                    let binder_tys = self.pattern_types(&arm.pattern, scrut_ty.clone());
                    let mut binders_v = Vec::new();
                    pattern_binders(&arm.pattern, &mut binders_v);
                    for (i, (sym, span)) in binders_v.iter().enumerate() {
                        let bty = binder_tys.get(i).cloned().flatten();
                        self.new_binder(*sym, *span, bty, false, false, false);
                    }
                    if let Some(g) = &arm.guard {
                        self.walk_expr(g, Ctx::Read);
                    }
                    self.walk_expr(&arm.expr, ctx);
                    self.scopes.pop();
                    self.branch_path.pop();
                }
            }
            ExprKind::While { cond, body } => {
                self.walk_expr(cond, Ctx::Read);
                self.loop_depth += 1;
                self.walk_block_scoped(body, Ctx::Read);
                self.loop_depth -= 1;
            }
            ExprKind::For {
                pattern,
                iter,
                body,
            } => {
                let iter_ty = self.type_of_expr(iter);
                self.walk_expr(iter, Ctx::Read);
                let elem_ty = match &iter_ty {
                    Some(Type::Slice(t)) | Some(Type::Array(t, _)) => Some((**t).clone()),
                    _ => None,
                };
                self.loop_depth += 1;
                self.scopes.push(HashMap::new());
                let binder_tys = self.pattern_types(pattern, elem_ty);
                let mut binders_v = Vec::new();
                pattern_binders(pattern, &mut binders_v);
                for (i, (sym, span)) in binders_v.iter().enumerate() {
                    let bty = binder_tys.get(i).cloned().flatten();
                    self.new_binder(*sym, *span, bty, false, false, false);
                }
                self.walk_block(body, Ctx::Read, false);
                self.scopes.pop();
                self.loop_depth -= 1;
            }
            ExprKind::Region(b) => {
                if let Some(fe) = &b.final_expr {
                    if matches!(fe.kind, ExprKind::Lambda { .. }) {
                        self.region_final_lambdas.push(fe.id);
                    }
                }
                self.region_depth += 1;
                self.walk_block_scoped(b, ctx);
                self.region_depth -= 1;
            }
            ExprKind::Unsafe(b) => {
                self.walk_block_scoped(b, ctx);
            }
            ExprKind::Block(b) => {
                self.walk_block_scoped(b, ctx);
            }
            ExprKind::Comptime(inner) => self.walk_expr(inner, Ctx::Read),
            ExprKind::Try(inner) => self.walk_expr(inner, ctx),
            ExprKind::Call { callee, args } => {
                self.check_inout_args(args);
                self.walk_expr(callee, Ctx::Read);
                for a in args {
                    if a.inout {
                        self.walk_expr(&a.expr, Ctx::Project);
                    } else {
                        self.walk_expr(&a.expr, Ctx::Consume);
                    }
                }
            }
            ExprKind::Index { base, index } => {
                self.walk_expr(base, Ctx::Read);
                self.walk_expr(index, Ctx::Read);
            }
            ExprKind::SliceRange { base, lo, hi } => {
                self.walk_expr(base, Ctx::Read);
                self.walk_expr(lo, Ctx::Read);
                self.walk_expr(hi, Ctx::Read);
            }
            ExprKind::Member { base, .. } => {
                self.walk_expr(base, Ctx::Read);
            }
            ExprKind::With { base, fields } => {
                self.walk_expr(base, ctx);
                for f in fields {
                    self.walk_expr(&f.value, Ctx::Consume);
                }
            }
            ExprKind::Construct { fields, .. } => {
                for f in fields {
                    self.walk_expr(&f.value, Ctx::Consume);
                }
            }
            ExprKind::Unop { expr, .. } => self.walk_expr(expr, Ctx::Read),
            ExprKind::BinOp { left, right, .. } => {
                self.walk_expr(left, Ctx::Read);
                self.walk_expr(right, Ctx::Read);
            }
            ExprKind::Assign { target, value, .. } => {
                self.check_assign_target(target);
                self.walk_expr(target, Ctx::WriteRoot);
                self.walk_expr(value, Ctx::Consume);
            }
            ExprKind::IntLit(_)
            | ExprKind::FloatLit(_)
            | ExprKind::StrLit(_)
            | ExprKind::CharLit(_)
            | ExprKind::BoolLit(_) => {}
        }
    }

    fn walk_lambda(
        &mut self,
        e: &Expr,
        params: &[Param],
        ret: &Option<Box<TypeExpr>>,
        body: &LambdaBody,
        ctx: Ctx,
    ) {
        let escapes = matches!(ctx, Ctx::Consume);
        let lambda_scope_depth = self.scopes.len();
        let uses_before = self.uses.len();
        self.scopes.push(HashMap::new());
        for p in params {
            let ty = p.ty.as_ref().map(|t| self.resolve_ann(t));
            let pinout = p.inout || matches!(ty, Some(Type::Inout(_)));
            self.new_binder(p.name, p.name_span, ty, pinout, true, pinout);
        }
        if let Some(r) = ret {
            let _ = self.resolve_ann(r);
        }
        match body {
            // Uses inside the body are reads/captures w.r.t. outer binders;
            // walk with Read ctx for outer idents but locals' final/returns
            // are handled by walk_block with Consume for the lambda body.
            LambdaBody::Expr(be) => self.walk_expr(be, Ctx::Consume),
            LambdaBody::Block(b) => self.walk_block(b, Ctx::Consume, false),
        }
        self.scopes.pop();
        // Captures: uses recorded during the body whose binder was defined
        // outside this lambda's scope.
        let mut captured: Vec<DefId> = Vec::new();
        for u in &self.uses[uses_before..] {
            if let Some(b) = self.binder(u.def) {
                if b.scope_depth <= lambda_scope_depth && !captured.contains(&u.def) {
                    captured.push(u.def);
                }
            }
        }
        self.captures.push(LambdaCapture {
            lambda_id: e.id,
            span: e.span,
            captures: captured,
            escapes,
            region_depth: self.region_depth,
        });
    }

    fn check_inout_args(&mut self, args: &[CallArg]) {
        let mut paths: Vec<(Vec<String>, Span)> = Vec::new();
        for a in args.iter().filter(|a| a.inout) {
            let Some(path) = self.place_path(&a.expr) else {
                self.err(
                    "HAPL_MEMORY_INOUT_NOT_PLACE",
                    "'inout' argument must be a place (a variable, field, or index expression)"
                        .to_string(),
                    a.expr.span,
                );
                continue;
            };
            // mutability of the root binder
            if let Some(root_def) = self.root_ident_def(&a.expr) {
                if let Some(b) = self.binder(root_def).cloned() {
                    if !b.mutable && !b.param_inout {
                        self.err(
                            "HAPL_MEMORY_INOUT_IMMUTABLE",
                            format!(
                                "cannot project 'inout' from immutable binding '{}'",
                                self.name(b.name)
                            ),
                            a.expr.span,
                        );
                    }
                }
            }
            for (prev, prev_span) in &paths {
                if paths_overlap(prev, &path) {
                    let _ = prev_span;
                    self.err(
                        "HAPL_MEMORY_INOUT_OVERLAP",
                        "overlapping 'inout' projections in one call: the same (or a containing) place is projected twice".to_string(),
                        a.expr.span,
                    );
                }
            }
            paths.push((path, a.expr.span));
        }
    }

    fn place_path(&self, e: &Expr) -> Option<Vec<String>> {
        match &e.kind {
            ExprKind::Ident(s) => {
                // must be a local binder (checked by caller for mutability;
                // top-level names are not places)
                if self.lookup(*s).is_some() {
                    Some(vec![format!("v:{}", s.0)])
                } else {
                    None
                }
            }
            ExprKind::Member { base, name, .. } => {
                let mut p = self.place_path(base)?;
                p.push(format!("f:{}", name.0));
                Some(p)
            }
            ExprKind::Index { base, .. } => {
                let mut p = self.place_path(base)?;
                p.push("i:*".to_string());
                Some(p)
            }
            _ => None,
        }
    }

    // ---------- finishing: decisions + escape/after-move checks ----------

    fn finish(&mut self) {
        // Index uses per binder in textual (span) order.
        let mut order: Vec<usize> = (0..self.uses.len()).collect();
        order.sort_by_key(|&i| (self.uses[i].span.start, self.uses[i].expr_id.0));

        let mut by_def: HashMap<DefId, Vec<usize>> = HashMap::new();
        for &i in &order {
            by_def.entry(self.uses[i].def).or_default().push(i);
        }

        let mut moved_uses: Vec<(DefId, usize)> = Vec::new();
        for (def, idxs) in &by_def {
            let binder = match self.binder(*def) {
                Some(b) => b.clone(),
                None => continue,
            };
            let last_pos = idxs.len() - 1;
            for (pos, &ui) in idxs.iter().enumerate() {
                let use_site = self.uses[ui].clone();
                let decision = match use_site.kind {
                    UseKind::Consuming => {
                        let is_last = pos == last_pos;
                        let in_deeper_loop = use_site.loop_depth > binder.loop_depth;
                        if is_last && !in_deeper_loop {
                            moved_uses.push((*def, ui));
                            UseDecision::Move
                        } else {
                            UseDecision::Copy
                        }
                    }
                    UseKind::Reading => UseDecision::Read,
                    UseKind::Writing => UseDecision::Write,
                    UseKind::Projecting => UseDecision::Project,
                };
                self.uses[ui].decision = decision;
            }
        }

        // Use-after-move: a later use (textually) on a compatible branch path.
        let mut reported: HashSet<DefId> = HashSet::new();
        for (def, mui) in &moved_uses {
            let m = &self.uses[*mui];
            for &ui in by_def.get(def).map(|v| v.as_slice()).unwrap_or(&[]) {
                let u = &self.uses[ui];
                if u.span.start <= m.span.start {
                    continue;
                }
                if branch_compatible(&m.branch_path, &u.branch_path) {
                    if reported.insert(*def) {
                        let bname = self
                            .binder(*def)
                            .map(|b| self.name(b.name))
                            .unwrap_or_default();
                        self.err(
                            "HAPL_MEMORY_USE_AFTER_MOVE",
                            format!("value '{bname}' was moved here and is used afterwards"),
                            u.span,
                        );
                    }
                    break;
                }
            }
        }

        // Closure escape checks.
        let region_final: HashSet<ExprId> = self.region_final_lambdas.iter().copied().collect();
        for cap in self.captures.clone() {
            let leaves_region = cap.escapes || region_final.contains(&cap.lambda_id);
            for def in &cap.captures {
                let Some(b) = self.binder(*def).cloned() else {
                    continue;
                };
                if leaves_region && cap.region_depth > 0 && b.region_depth == cap.region_depth {
                    self.err(
                        "HAPL_MEMORY_REGION_ESCAPE",
                        format!(
                            "closure captures '{}' from its region and escapes that region",
                            self.name(b.name)
                        ),
                        cap.span,
                    );
                }
                if cap.escapes && (b.mutable || b.param_inout) {
                    self.err(
                        "HAPL_MEMORY_MUTABLE_CAPTURE_ESCAPES",
                        format!(
                            "escaping closure captures mutable binding '{}' by value; mutable capture is only allowed for non-escaping closures",
                            self.name(b.name)
                        ),
                        cap.span,
                    );
                }
            }
        }

        // Slice escapes.
        for (def, span) in self.returned_binders.clone() {
            let Some(b) = self.binder(def).cloned() else {
                continue;
            };
            let is_slice = matches!(b.ty, Some(Type::Slice(_)));
            if !is_slice {
                continue;
            }
            if b.region_depth > 0 {
                self.err(
                    "HAPL_MEMORY_REGION_ESCAPE",
                    format!(
                        "slice '{}' created inside a region is returned out of it",
                        self.name(b.name)
                    ),
                    span,
                );
                continue;
            }
            if let Some(base_def) = self.slice_base.get(&def).copied() {
                if let Some(base) = self.binder(base_def).cloned() {
                    if !base.is_param {
                        self.err(
                            "HAPL_MEMORY_SLICE_ESCAPE",
                            format!("returned slice '{}' points into local '{}', which does not outlive this function", self.name(b.name), self.name(base.name)),
                            span,
                        );
                    }
                }
            }
        }
    }
}

fn paths_overlap(a: &[String], b: &[String]) -> bool {
    // overlap if one is a prefix of the other (index segments are wildcards:
    // same-position index segments always count as overlapping, since we
    // cannot prove distinct indices in v1)
    let n = a.len().min(b.len());
    for i in 0..n {
        if a[i] != b[i] {
            return false;
        }
    }
    // all shared segments equal up to the shorter path
    true
}

fn branch_compatible(a: &[u32], b: &[u32]) -> bool {
    // compatible if neither path diverges (one is a prefix of the other)
    let n = a.len().min(b.len());
    for i in 0..n {
        if a[i] != b[i] {
            return false;
        }
    }
    true
}
