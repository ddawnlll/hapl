//! Type checking & inference (spec §3, task `type-system-semantics-contracts`).
//!
//! Pipeline position: runs only after lex/parse/resolve succeed, so this
//! checker may assume names resolve (unknown names become `Type::Error`
//! silently — the resolver already reported them).
//!
//! Produces typed tables (`expr_types: ExprId -> Type`) consumed by HLIR
//! lowering (src/hlir.rs). Nominal identity is rigid in unification.

use crate::ast::*;
use crate::diagnostic::{Diagnostic, Severity};
use crate::interner::{Interner, Symbol};
use crate::span::Span;
use crate::ty::*;
use std::collections::{HashMap, HashSet};

#[derive(Clone)]
pub struct ValueSig {
    pub ty: Type,
    /// (param symbol, bound interface symbol?) for generic functions/values.
    pub generic_params: BoundList,
}

struct RuntimeOp {
    owner: usize,
    op: &'static str,
    params: Vec<Type>,
    ret: Type,
}

/// Symbols pre-interned by the driver (the checker holds a shared interner).
#[derive(Debug, Clone, Copy)]
pub struct Specials {
    pub result: Symbol,
    pub optional: Symbol,
    pub ordering: Symbol,
    pub validation_error: Symbol,
    pub cstring: Symbol,
    pub vec: Symbol,
    pub t: Symbol,
    pub e: Symbol,
    pub ok: Symbol,
    pub err_v: Symbol,
    pub some: Symbol,
    pub none: Symbol,
    pub less: Symbol,
    pub equal: Symbol,
    pub greater: Symbol,
}

pub struct Checker<'a> {
    interner: &'a Interner,
    pub defs: Vec<NominalDef>,
    def_by_name: HashMap<Symbol, usize>,
    values: HashMap<Symbol, ValueSig>,
    runtime_ops: Vec<RuntimeOp>,
    diagnostics: Vec<Diagnostic>,
    subst: HashMap<u32, Type>,
    numeric_vars: HashSet<u32>,
    float_vars: HashSet<u32>,
    next_var: u32,
    pub expr_types: HashMap<ExprId, Type>,
    scopes: Vec<HashMap<Symbol, Type>>,
    current_type_params: HashSet<Symbol>,
    current_bounds: HashMap<Symbol, (Symbol, Vec<Type>)>,
    fn_ret_stack: Vec<Type>,
    loop_depth: usize,
    unsafe_depth: usize,
    result_def: usize,
    optional_def: usize,
    validation_error_def: usize,
    cstring_def: usize,
    vec_def: usize,
    method_impls: Vec<MethodInfo>,
    current_self: Option<usize>,
    current_module: Option<crate::span::FileId>,
}

pub struct CheckOutput {
    pub diagnostics: Vec<Diagnostic>,
    pub expr_types: HashMap<ExprId, Type>,
    /// Snapshot of nominal definitions (for memory analysis / backend).
    pub defs: Vec<NominalDef>,
    /// Top-level value signatures (for MLIR lowering).
    pub values: HashMap<Symbol, ValueSig>,
    /// Rendered type name per expression (for `haplc query type`).
    pub type_names: HashMap<ExprId, String>,
    /// Method implementations registered from type declarations.
    pub methods: Vec<MethodInfo>,
}

impl<'a> Checker<'a> {
    pub fn new(interner: &'a Interner) -> Self {
        Checker {
            interner,
            defs: Vec::new(),
            def_by_name: HashMap::new(),
            values: HashMap::new(),
            runtime_ops: Vec::new(),
            diagnostics: Vec::new(),
            subst: HashMap::new(),
            numeric_vars: HashSet::new(),
            float_vars: HashSet::new(),
            next_var: 0,
            expr_types: HashMap::new(),
            scopes: Vec::new(),
            current_type_params: HashSet::new(),
            current_bounds: HashMap::new(),
            fn_ret_stack: Vec::new(),
            loop_depth: 0,
            unsafe_depth: 0,
            result_def: 0,
            optional_def: 0,
            validation_error_def: 0,
            cstring_def: 0,
            vec_def: 0,
            method_impls: Vec::new(),
            current_self: None,
            current_module: None,
        }
    }

    fn name(&self, sym: Symbol) -> String {
        self.interner.resolve(sym).unwrap_or("<name>").to_string()
    }

    fn err(&mut self, code: &'static str, msg: impl Into<String>, span: Span) {
        let mut d = Diagnostic::error(code, msg.into()).with_span(span);
        d.severity = Severity::Error;
        self.diagnostics.push(d);
    }

    fn err_mismatch(&mut self, expected: &Type, found: &Type, span: Span, context: &str) {
        let exp = self.type_name(expected);
        let fnd = self.type_name(found);
        let mut d = Diagnostic::error(
            "HAPL_TYPE_MISMATCH",
            format!("type mismatch ({context}): expected {exp}, found {fnd}"),
        )
        .with_span(span);
        d.expected = Some(exp);
        d.found = Some(fnd);
        self.diagnostics.push(d);
    }

    pub fn type_name(&self, ty: &Type) -> String {
        match self.prune(ty) {
            Type::Void => "Void".into(),
            Type::Nothing => "Nothing".into(),
            Type::Bool => "Bool".into(),
            Type::Char => "Char".into(),
            Type::Str => "String".into(),
            Type::Int(k) => k.name().into(),
            Type::Float(k) => k.name().into(),
            Type::Fn(ps, r) => {
                let ps_s: Vec<String> = ps.iter().map(|p| self.type_name(p)).collect();
                format!("lambda({}) -> {}", ps_s.join(", "), self.type_name(&r))
            }
            Type::Tuple(ts) => {
                let parts: Vec<String> = ts.iter().map(|t| self.type_name(t)).collect();
                format!("({})", parts.join(", "))
            }
            Type::Slice(i) => format!("[{}]", self.type_name(&i)),
            Type::Array(i, n) => match n {
                Some(n) => format!("[{}; {}]", self.type_name(&i), n),
                None => format!("[{}; ?]", self.type_name(&i)),
            },
            Type::Nominal(id, args) => {
                let base = self
                    .defs
                    .get(id)
                    .map(|d| self.name(d.name))
                    .unwrap_or_else(|| "<type>".into());
                if args.is_empty() {
                    base
                } else {
                    let parts: Vec<String> = args.iter().map(|a| self.type_name(a)).collect();
                    format!("{}[{}]", base, parts.join(", "))
                }
            }
            Type::Param(s) => self.name(s),
            Type::Var(v) => format!("?t{v}"),
            Type::Inout(i) => format!("inout {}", self.type_name(&i)),
            Type::Ptr { mutable, inner } => {
                format!(
                    "*{} {}",
                    if mutable { "mut" } else { "const" },
                    self.type_name(&inner)
                )
            }
            Type::Error => "<error>".into(),
        }
    }

    // ---- inference variables ----

    fn fresh_var(&mut self) -> Type {
        let v = self.next_var;
        self.next_var += 1;
        Type::Var(v)
    }

    fn fresh_numeric_var(&mut self) -> Type {
        let v = self.next_var;
        self.next_var += 1;
        self.numeric_vars.insert(v);
        Type::Var(v)
    }

    fn fresh_float_var(&mut self) -> Type {
        let v = self.next_var;
        self.next_var += 1;
        self.float_vars.insert(v);
        Type::Var(v)
    }

    pub fn prune(&self, ty: &Type) -> Type {
        match ty {
            Type::Var(v) => match self.subst.get(v) {
                Some(t) => self.prune(&t.clone()),
                None => ty.clone(),
            },
            Type::Fn(ps, r) => Type::Fn(
                ps.iter().map(|p| self.prune(p)).collect(),
                Box::new(self.prune(r)),
            ),
            Type::Tuple(ts) => Type::Tuple(ts.iter().map(|t| self.prune(t)).collect()),
            Type::Slice(i) => Type::Slice(Box::new(self.prune(i))),
            Type::Array(i, n) => Type::Array(Box::new(self.prune(i)), *n),
            Type::Nominal(id, args) => {
                Type::Nominal(*id, args.iter().map(|a| self.prune(a)).collect())
            }
            Type::Inout(i) => Type::Inout(Box::new(self.prune(i))),
            Type::Ptr { mutable, inner } => Type::Ptr {
                mutable: *mutable,
                inner: Box::new(self.prune(inner)),
            },
            other => other.clone(),
        }
    }

    fn occurs(&self, var: u32, ty: &Type) -> bool {
        match self.prune(ty) {
            Type::Var(v) => v == var,
            Type::Fn(ps, r) => ps.iter().any(|p| self.occurs(var, p)) || self.occurs(var, &r),
            Type::Tuple(ts) => ts.iter().any(|t| self.occurs(var, t)),
            Type::Slice(i) | Type::Inout(i) => self.occurs(var, &i),
            Type::Array(i, _) => self.occurs(var, &i),
            Type::Nominal(_, args) => args.iter().any(|a| self.occurs(var, a)),
            Type::Ptr { inner, .. } => self.occurs(var, &inner),
            _ => false,
        }
    }

    fn unify(&mut self, expected: &Type, found: &Type, span: Span) -> bool {
        self.unify_ctx(expected, found, span, "type mismatch")
    }

    fn unify_ctx(&mut self, expected: &Type, found: &Type, span: Span, ctx: &str) -> bool {
        let e = self.prune(expected);
        let f = self.prune(found);
        // Error recovery: never cascade.
        if matches!(e, Type::Error) || matches!(f, Type::Error) {
            return true;
        }
        // Bottom unifies with everything (Err/panic arms).
        if matches!(e, Type::Nothing) || matches!(f, Type::Nothing) {
            return true;
        }
        match (&e, &f) {
            (Type::Var(v), t) | (t, Type::Var(v)) => {
                let v = *v;
                if matches!(t, Type::Var(v2) if *v2 == v) {
                    return true;
                }
                if self.occurs(v, t) {
                    self.err_mismatch(expected, found, span, &format!("{ctx} (occurs check)"));
                    return false;
                }
                if self.numeric_vars.contains(&v) && !t.is_numeric() && !matches!(t, Type::Var(_)) {
                    self.err_mismatch(expected, found, span, ctx);
                    return false;
                }
                if self.float_vars.contains(&v) && !t.is_float() && !matches!(t, Type::Var(_)) {
                    self.err_mismatch(expected, found, span, ctx);
                    return false;
                }
                // propagate constraint flags var->var
                if let Type::Var(v2) = t {
                    if self.numeric_vars.contains(&v) {
                        self.numeric_vars.insert(*v2);
                    }
                    if self.float_vars.contains(&v) {
                        self.float_vars.insert(*v2);
                    }
                }
                self.subst.insert(v, t.clone());
                true
            }
            (Type::Fn(ps1, r1), Type::Fn(ps2, r2)) => {
                if ps1.len() != ps2.len() {
                    self.err_mismatch(expected, found, span, ctx);
                    return false;
                }
                let mut ok = true;
                for (a, b) in ps1.iter().zip(ps2.iter()) {
                    ok &= self.unify_ctx(a, b, span, ctx);
                }
                ok &= self.unify_ctx(r1, r2, span, ctx);
                ok
            }
            (Type::Tuple(ts1), Type::Tuple(ts2)) => {
                if ts1.len() != ts2.len() {
                    self.err_mismatch(expected, found, span, ctx);
                    return false;
                }
                let mut ok = true;
                for (a, b) in ts1.iter().zip(ts2.iter()) {
                    ok &= self.unify_ctx(a, b, span, ctx);
                }
                ok
            }
            (Type::Slice(a), Type::Slice(b)) | (Type::Inout(a), Type::Inout(b)) => {
                self.unify_ctx(a, b, span, ctx)
            }
            (Type::Slice(a), Type::Array(b, _)) | (Type::Array(b, _), Type::Slice(a)) => {
                self.unify_ctx(a, b, span, ctx)
            }
            (Type::Slice(a), Type::Nominal(id, args))
            | (Type::Nominal(id, args), Type::Slice(a))
                if self.def_name_is(*id, "Vec") && args.len() == 1 =>
            {
                let b = args[0].clone();
                self.unify_ctx(a, &b, span, ctx)
            }
            (Type::Array(a, na), Type::Array(b, nb)) => {
                if let (Some(x), Some(y)) = (na, nb) {
                    if x != y {
                        self.err_mismatch(expected, found, span, ctx);
                        return false;
                    }
                }
                self.unify_ctx(a, b, span, ctx)
            }
            (
                Type::Ptr {
                    mutable: m1,
                    inner: i1,
                },
                Type::Ptr {
                    mutable: m2,
                    inner: i2,
                },
            ) => {
                if m1 != m2 {
                    self.err_mismatch(expected, found, span, ctx);
                    return false;
                }
                self.unify_ctx(i1, i2, span, ctx)
            }
            (Type::Nominal(id1, args1), Type::Nominal(id2, args2)) => {
                if id1 != id2 || args1.len() != args2.len() {
                    self.err_mismatch(expected, found, span, ctx);
                    return false;
                }
                let mut ok = true;
                for (a, b) in args1.iter().zip(args2.iter()) {
                    ok &= self.unify_ctx(a, b, span, ctx);
                }
                ok
            }
            (Type::Param(a), Type::Param(b)) if a == b => true,
            _ => {
                if e == f {
                    true
                } else {
                    self.err_mismatch(expected, found, span, ctx);
                    false
                }
            }
        }
    }

    #[allow(clippy::only_used_in_recursion)]
    fn default_unresolved(&mut self, span: Span, ty: &Type) {
        // At declaration boundaries: default numeric vars, error on the rest.
        match self.prune(ty) {
            Type::Var(v) => {
                if self.numeric_vars.contains(&v) {
                    self.subst.insert(v, Type::int64());
                } else if self.float_vars.contains(&v) {
                    self.subst.insert(v, Type::float64());
                } else {
                    self.subst.insert(v, Type::Error);
                }
            }
            Type::Fn(ps, r) => {
                for p in ps {
                    self.default_unresolved(span, &p);
                }
                self.default_unresolved(span, &r);
            }
            Type::Tuple(ts) => {
                for t in ts {
                    self.default_unresolved(span, &t);
                }
            }
            Type::Slice(i) | Type::Inout(i) => self.default_unresolved(span, &i),
            Type::Array(i, _) => self.default_unresolved(span, &i),
            Type::Nominal(_, args) => {
                for a in args {
                    self.default_unresolved(span, &a);
                }
            }
            Type::Ptr { inner, .. } => self.default_unresolved(span, &inner),
            _ => {}
        }
    }

    // ---- registration ----

    fn find_or_create_imported(&mut self, name: Symbol, span: Span) -> usize {
        if let Some(&id) = self.def_by_name.get(&name) {
            return id;
        }
        let id = self.defs.len();
        self.defs.push(NominalDef {
            name,
            params: Vec::new(),
            kind: NominalKind::Imported,
            span,
            defined_here: false,
            conforms: Vec::new(),
            module_file: None,
        });
        self.def_by_name.insert(name, id);
        id
    }

    fn seed_builtins(&mut self, decls: &[&Decl], sp: &Specials) {
        let dummy_span = decls.first().map(|d| d.span).unwrap_or(Span {
            file: crate::span::FileId(0),
            start: 0,
            end: 0,
        });
        let t_sym = sp.t;
        let e_sym = sp.e;
        // Result[T, E]
        self.result_def = self.defs.len();
        self.defs.push(NominalDef {
            name: sp.result,
            params: vec![t_sym, e_sym],
            kind: NominalKind::BuiltinEnum {
                variants: vec![
                    (sp.ok, Payload::Tuple(vec![Type::Param(t_sym)])),
                    (sp.err_v, Payload::Tuple(vec![Type::Param(e_sym)])),
                ],
            },
            span: dummy_span,
            defined_here: false,
            conforms: Vec::new(),
            module_file: None,
        });
        self.def_by_name.insert(sp.result, self.result_def);
        // Optional[T]
        self.optional_def = self.defs.len();
        self.defs.push(NominalDef {
            name: sp.optional,
            params: vec![t_sym],
            kind: NominalKind::BuiltinEnum {
                variants: vec![
                    (sp.some, Payload::Tuple(vec![Type::Param(t_sym)])),
                    (sp.none, Payload::Unit),
                ],
            },
            span: dummy_span,
            defined_here: false,
            conforms: Vec::new(),
            module_file: None,
        });
        self.def_by_name.insert(sp.optional, self.optional_def);
        // Ordering
        let ord_id = self.defs.len();
        self.defs.push(NominalDef {
            name: sp.ordering,
            params: Vec::new(),
            kind: NominalKind::BuiltinEnum {
                variants: vec![
                    (sp.less, Payload::Unit),
                    (sp.equal, Payload::Unit),
                    (sp.greater, Payload::Unit),
                ],
            },
            span: dummy_span,
            defined_here: false,
            conforms: Vec::new(),
            module_file: None,
        });
        self.def_by_name.insert(sp.ordering, ord_id);
        // ValidationError stub
        self.validation_error_def = self.defs.len();
        self.defs.push(NominalDef {
            name: sp.validation_error,
            params: Vec::new(),
            kind: NominalKind::Imported,
            span: dummy_span,
            defined_here: false,
            conforms: Vec::new(),
            module_file: None,
        });
        self.def_by_name
            .insert(sp.validation_error, self.validation_error_def);
        self.cstring_def = self.defs.len();
        self.defs.push(NominalDef {
            name: sp.cstring,
            params: Vec::new(),
            kind: NominalKind::Imported,
            span: dummy_span,
            defined_here: false,
            conforms: Vec::new(),
            module_file: None,
        });
        self.def_by_name.insert(sp.cstring, self.cstring_def);
        self.vec_def = self.find_or_create_imported(sp.vec, dummy_span);
    }

    fn result_type(&self, ok: Type, err: Type) -> Type {
        Type::Nominal(self.result_def, vec![ok, err])
    }

    fn resolve_type_expr(&mut self, te: &TypeExpr) -> Type {
        match &te.kind {
            TypeKind::Named { name, args, .. } => {
                let n = self.name(*name);
                // primitives first
                if let Some(k) = IntKind::from_name(&n) {
                    return Type::Int(k);
                }
                match n.as_str() {
                    "Float32" => return Type::Float(FloatKind::F32),
                    "Float64" => return Type::Float(FloatKind::F64),
                    "Bool" => return Type::Bool,
                    "Char" => return Type::Char,
                    "String" => return Type::Str,
                    "Void" => return Type::Void,
                    "Nothing" => return Type::Nothing,
                    _ => {}
                }
                if n == "Self" {
                    if let Some(self_id) = self.current_self {
                        let params = self
                            .defs
                            .get(self_id)
                            .map(|d| d.params.clone())
                            .unwrap_or_default();
                        let args: Vec<Type> = params.iter().map(|p| Type::Param(*p)).collect();
                        return Type::Nominal(self_id, args);
                    }
                }
                if self.current_type_params.contains(name) {
                    return Type::Param(*name);
                }
                let arg_tys: Vec<Type> = args.iter().map(|a| self.resolve_type_expr(a)).collect();
                let id = self.find_or_create_imported(*name, te.span);
                Type::Nominal(id, arg_tys)
            }
            TypeKind::Fn { params, ret } => {
                let ps: Vec<Type> = params
                    .iter()
                    .map(|p| self.resolve_type_expr(&p.ty))
                    .collect();
                let r = self.resolve_type_expr(ret);
                Type::Fn(ps, Box::new(r))
            }
            TypeKind::Tuple(ts) => {
                if ts.is_empty() {
                    Type::Void
                } else {
                    Type::Tuple(ts.iter().map(|t| self.resolve_type_expr(t)).collect())
                }
            }
            TypeKind::Slice(inner) => Type::Slice(Box::new(self.resolve_type_expr(inner))),
            TypeKind::Array { elem, len } => {
                let et = self.resolve_type_expr(elem);
                let n = match &len.kind {
                    ExprKind::IntLit(raw) => {
                        let cleaned: String = raw.chars().filter(|c| *c != '_').collect();
                        cleaned.parse::<u64>().ok()
                    }
                    _ => None,
                };
                Type::Array(Box::new(et), n)
            }
            TypeKind::Pointer { mutable, inner } => Type::Ptr {
                mutable: *mutable,
                inner: Box::new(self.resolve_type_expr(inner)),
            },
            TypeKind::Inout(inner) => Type::Inout(Box::new(self.resolve_type_expr(inner))),
        }
    }

    /// Register all declarations (defs + value signatures), then check bodies.
    pub fn check_program(&mut self, program: &Program, specials: &Specials) {
        let decl_refs: Vec<&Decl> = program
            .items
            .iter()
            .filter_map(|i| if let Item::Decl(d) = i { Some(d) } else { None })
            .collect();
        self.seed_builtins(&decl_refs, specials);

        // Pass 1: register nominal def names.
        for d in &decl_refs {
            if !self.def_by_name.contains_key(&d.name) {
                let id = self.defs.len();
                self.def_by_name.insert(d.name, id);
                self.defs.push(NominalDef {
                    name: d.name,
                    params: d.type_params.iter().map(|p| p.name).collect(),
                    kind: NominalKind::Imported, // placeholder, filled in pass 2
                    span: d.name_span,
                    defined_here: true,
                    conforms: Vec::new(),
                    module_file: Some(d.span.file),
                });
            }
        }

        // Pass 2: resolve nominal kinds + value signatures.
        for d in &decl_refs {
            let saved_params = std::mem::replace(
                &mut self.current_type_params,
                d.type_params.iter().map(|p| p.name).collect(),
            );
            let saved_self = self.current_self;
            self.current_self = self.def_by_name.get(&d.name).copied();
            match &d.rhs {
                DeclRhs::Opaque {
                    repr,
                    operators,
                    contracts,
                } => {
                    let repr_ty = self.resolve_type_expr(repr);
                    let mut op_sigs = Vec::new();
                    let mut runtime = Vec::new();
                    for op in operators {
                        let oty = self.resolve_type_expr(&op.ty);
                        if let Type::Fn(ps, r) = &oty {
                            op_sigs.push(OpSig {
                                op: op.op,
                                params: ps.clone(),
                                ret: (**r).clone(),
                                has_custom_impl: op.implementation.is_some(),
                                span: op.span,
                            });
                        } else {
                            self.err(
                                "HAPL_TYPE_BAD_OPERATOR_SIG",
                                format!(
                                    "operator '{}' entry must have a function type (args) -> Ret",
                                    op.op
                                ),
                                op.span,
                            );
                        }
                    }
                    let has_contracts = contracts
                        .iter()
                        .any(|c| matches!(c.kind, ContractKind::Ensures | ContractKind::Invariant));
                    if let Some(&id) = self.def_by_name.get(&d.name) {
                        runtime = op_sigs
                            .iter()
                            .map(|o| RuntimeOp {
                                owner: id,
                                op: o.op,
                                params: o.params.clone(),
                                ret: o.ret.clone(),
                            })
                            .collect();
                        self.defs[id].kind = NominalKind::Opaque {
                            repr: repr_ty,
                            operators: op_sigs,
                            has_contracts,
                        };
                    }
                    self.runtime_ops.extend(runtime);
                }
                DeclRhs::Struct { fields, .. } => {
                    let resolved: Vec<(Symbol, Type)> = fields
                        .iter()
                        .map(|f| (f.name, self.resolve_type_expr(&f.ty)))
                        .collect();
                    if let Some(&id) = self.def_by_name.get(&d.name) {
                        self.defs[id].kind = NominalKind::Struct { fields: resolved };
                    }
                }
                DeclRhs::Enum { variants, .. } => {
                    let resolved: Vec<(Symbol, Payload)> = variants
                        .iter()
                        .map(|v| {
                            let payload = match &v.payload {
                                VariantPayload::Unit => Payload::Unit,
                                VariantPayload::Tuple(tys) => Payload::Tuple(
                                    tys.iter().map(|t| self.resolve_type_expr(t)).collect(),
                                ),
                                VariantPayload::Struct(fields) => Payload::Struct(
                                    fields
                                        .iter()
                                        .map(|f| (f.name, self.resolve_type_expr(&f.ty)))
                                        .collect(),
                                ),
                            };
                            (v.name, payload)
                        })
                        .collect();
                    if let Some(&id) = self.def_by_name.get(&d.name) {
                        self.defs[id].kind = NominalKind::Enum { variants: resolved };
                    }
                }
                DeclRhs::Interface { methods } => {
                    let resolved: Vec<(Symbol, Type)> = methods
                        .iter()
                        .map(|m| (m.name, self.resolve_type_expr(&m.ty)))
                        .collect();
                    if let Some(&id) = self.def_by_name.get(&d.name) {
                        self.defs[id].kind = NominalKind::Interface { methods: resolved };
                    }
                }
                DeclRhs::Function { sig, .. } | DeclRhs::Extern { sig, .. } => {
                    let fty = self.sig_type(sig);
                    let gps = self.generic_params_of(d);
                    self.values.insert(
                        d.name,
                        ValueSig {
                            ty: fty,
                            generic_params: gps,
                        },
                    );
                }
                DeclRhs::Value { ty, .. } => {
                    let vty = self.resolve_type_expr(ty);
                    let gps = self.generic_params_of(d);
                    self.values.insert(
                        d.name,
                        ValueSig {
                            ty: vty,
                            generic_params: gps,
                        },
                    );
                }
            }
            // Register conformances + method implementations for this type.
            if let Some(&def_id) = self.def_by_name.get(&d.name) {
                for ct in &d.conforms {
                    let resolved = self.resolve_type_expr(ct);
                    match &resolved {
                        Type::Nominal(iface_id, iargs) => {
                            // Accept Imported stubs here: the interface
                            // declaration may be processed later in pass 2
                            // (its placeholder kind is filled in then).
                            let is_iface = matches!(
                                self.defs.get(*iface_id).map(|x| &x.kind),
                                Some(NominalKind::Interface { .. } | NominalKind::Imported)
                            );
                            if is_iface {
                                if !self.defs[def_id]
                                    .conforms
                                    .iter()
                                    .any(|(c, _)| c == iface_id)
                                {
                                    self.defs[def_id].conforms.push((*iface_id, iargs.clone()));
                                }
                            } else {
                                self.err(
                                    "HAPL_TYPE_CONFORMANCE_NOT_INTERFACE",
                                    format!(
                                        "'{}' is not an interface type",
                                        self.type_name(&resolved)
                                    ),
                                    ct.span,
                                );
                            }
                        }
                        _ => {
                            self.err(
                                "HAPL_TYPE_CONFORMANCE_NOT_INTERFACE",
                                "conformance target must be an interface type".to_string(),
                                ct.span,
                            );
                        }
                    }
                }
                for m in &d.methods {
                    let mut ps: Vec<Type> = Vec::new();
                    for prm in &m.params {
                        let pt = match &prm.ty {
                            Some(te) => self.resolve_type_expr(te),
                            None => self.fresh_var(),
                        };
                        ps.push(if prm.inout {
                            Type::Inout(Box::new(pt))
                        } else {
                            pt
                        });
                    }
                    let ret_t = match &m.ret {
                        Some(te) => self.resolve_type_expr(te),
                        None => self.fresh_var(),
                    };
                    self.method_impls.push(MethodInfo {
                        def_id,
                        name: m.name,
                        sig: Type::Fn(ps, Box::new(ret_t)),
                        span: m.name_span,
                    });
                }
            }
            self.current_type_params = saved_params;
            self.current_self = saved_self;
        }

        // Pass 3: check bodies / initializers / operator impls.
        for item in &program.items {
            match item {
                Item::Decl(d) => self.check_decl_body(d),
                Item::StaticAssert { expr, message, .. } => {
                    let t = self.check_expr(expr, Some(Type::Bool));
                    self.unify(&Type::Bool, &t, expr.span);
                    if let Some(false) = self.const_eval_bool(expr) {
                        self.err(
                            "HAPL_STATIC_ASSERT_FAILED",
                            format!("static_assert failed: {message}"),
                            expr.span,
                        );
                    }
                }
                Item::Import(_) => {}
            }
        }
    }

    fn generic_params_of(&mut self, d: &Decl) -> BoundList {
        let mut out = Vec::new();
        for p in &d.type_params {
            let bound = p.bound.as_ref().and_then(|b| {
                if let TypeKind::Named { name, .. } = &b.kind {
                    let resolved = self.resolve_type_expr(b);
                    let args = match &resolved {
                        Type::Nominal(_, a) => a.clone(),
                        _ => Vec::new(),
                    };
                    Some((*name, args))
                } else {
                    None
                }
            });
            out.push((p.name, bound));
        }
        out
    }

    fn sig_type(&mut self, sig: &FnSig) -> Type {
        let mut ps = Vec::new();
        for p in &sig.params {
            let t = match &p.ty {
                Some(te) => self.resolve_type_expr(te),
                None => self.fresh_var(),
            };
            ps.push(if p.inout { Type::Inout(Box::new(t)) } else { t });
        }
        let r = self.resolve_type_expr(&sig.ret);
        Type::Fn(ps, Box::new(r))
    }

    fn const_eval_bool(&self, e: &Expr) -> Option<bool> {
        self.const_eval_int(e).map(|v| v != 0)
    }

    fn const_eval_int(&self, e: &Expr) -> Option<i128> {
        match &e.kind {
            ExprKind::IntLit(s) => s.parse::<i128>().ok(),
            ExprKind::BoolLit(b) => Some(if *b { 1 } else { 0 }),
            ExprKind::Unop { op, expr } => {
                let v = self.const_eval_int(expr)?;
                match op {
                    crate::ast::UnOp::Neg => Some(-v),
                    crate::ast::UnOp::Not => Some(if v == 0 { 1 } else { 0 }),
                }
            }
            ExprKind::BinOp { op, left, right } => {
                let l = self.const_eval_int(left)?;
                let r = self.const_eval_int(right)?;
                Some(match op {
                    crate::ast::BinOp::Add => l + r,
                    crate::ast::BinOp::Sub => l - r,
                    crate::ast::BinOp::Mul => l * r,
                    crate::ast::BinOp::Div => {
                        if r == 0 {
                            return None;
                        }
                        l / r
                    }
                    crate::ast::BinOp::Mod => {
                        if r == 0 {
                            return None;
                        }
                        l % r
                    }
                    crate::ast::BinOp::Eq => (l == r) as i128,
                    crate::ast::BinOp::NotEq => (l != r) as i128,
                    crate::ast::BinOp::Lt => (l < r) as i128,
                    crate::ast::BinOp::LtEq => (l <= r) as i128,
                    crate::ast::BinOp::Gt => (l > r) as i128,
                    crate::ast::BinOp::GtEq => (l >= r) as i128,
                    crate::ast::BinOp::And => (l != 0 && r != 0) as i128,
                    crate::ast::BinOp::Or => (l != 0 || r != 0) as i128,
                    crate::ast::BinOp::Pipe => return None,
                })
            }
            ExprKind::Call { callee, args } => {
                let ExprKind::Ident(fsym) = &callee.kind else {
                    return None;
                };
                let name = self.name(*fsym);
                if !matches!(name.as_str(), "sizeof" | "alignof" | "offsetof") {
                    return None;
                }
                let a0 = args.first()?;
                let base_ty = self.prune(&self.expr_types.get(&a0.expr.id)?.clone());
                if contains_param_or_var(&base_ty) {
                    return None;
                }
                match name.as_str() {
                    "sizeof" => Some(crate::ty::layout_of(&base_ty, &self.defs).0 as i128),
                    "alignof" => Some(crate::ty::layout_of(&base_ty, &self.defs).1 as i128),
                    _ => {
                        let ExprKind::Member { name: fname, .. } = &args.get(1)?.expr.kind else {
                            return None;
                        };
                        let fname = self.name(*fname);
                        crate::ty::field_offset(&base_ty, &fname, &self.defs, self.interner)
                            .map(|v| v as i128)
                    }
                }
            }
            _ => None,
        }
    }

    fn check_decl_body(&mut self, d: &Decl) {
        if d.thread_local && !matches!(d.rhs, DeclRhs::Value { .. }) {
            self.err(
                "HAPL_TLS_BAD_DECLARATION",
                "thread_local is only supported on value declarations in v1",
                d.span,
            );
        }
        let saved_module = self.current_module;
        self.current_module = Some(d.span.file);
        let saved_params = std::mem::replace(
            &mut self.current_type_params,
            d.type_params.iter().map(|p| p.name).collect(),
        );
        let new_bounds: HashMap<Symbol, (Symbol, Vec<Type>)> = self
            .generic_params_of(d)
            .into_iter()
            .filter_map(|(p, b)| b.map(|bi| (p, bi)))
            .collect();
        let saved_bounds = std::mem::replace(&mut self.current_bounds, new_bounds);
        match &d.rhs {
            DeclRhs::Function {
                sig,
                contracts: _,
                body,
            } => {
                let sig_ty = self
                    .values
                    .get(&d.name)
                    .map(|v| v.ty.clone())
                    .unwrap_or(Type::Error);
                let (params_tys, ret_ty) = match &sig_ty {
                    Type::Fn(ps, r) => (ps.clone(), (**r).clone()),
                    _ => (Vec::new(), Type::Error),
                };
                self.scopes.push(HashMap::new());
                for (p, t) in sig.params.iter().zip(params_tys.iter()) {
                    self.scopes
                        .last_mut()
                        .unwrap()
                        .insert(p.name, strip_inout(t.clone()));
                }
                self.fn_ret_stack.push(ret_ty.clone());
                let body_ty = self.check_block(body, Some(ret_ty.clone()));
                self.fn_ret_stack.pop();
                self.unify_ctx(&ret_ty, &body_ty, body.span, "function return type");
                self.default_unresolved(d.span, &sig_ty);
                self.scopes.pop();
            }
            DeclRhs::Value { ty: _, value } => {
                let declared = self
                    .values
                    .get(&d.name)
                    .map(|v| v.ty.clone())
                    .unwrap_or(Type::Error);
                let t = self.check_expr(value, Some(declared.clone()));
                self.unify_ctx(&declared, &t, value.span, "value declaration type");
                self.default_unresolved(d.span, &declared);
            }
            DeclRhs::Opaque { operators, .. } => {
                // Check custom operator implementations against their sigs.
                for op in operators {
                    if let Some(impl_e) = &op.implementation {
                        let sig = self.resolve_type_expr(&op.ty);
                        let t = self.check_expr(impl_e, Some(sig.clone()));
                        self.unify_ctx(&sig, &t, impl_e.span, "operator implementation type");
                    }
                }
            }
            DeclRhs::Extern { .. }
            | DeclRhs::Struct { .. }
            | DeclRhs::Enum { .. }
            | DeclRhs::Interface { .. } => {}
        }
        // Check method bodies declared on this type.
        if let Some(&def_id) = self.def_by_name.get(&d.name) {
            for m in d.methods.clone() {
                let sig = self
                    .method_impls
                    .iter()
                    .find(|mi| mi.def_id == def_id && mi.name == m.name)
                    .map(|mi| mi.sig.clone());
                if let Some(Type::Fn(param_tys, ret_ty)) = sig {
                    self.scopes.push(HashMap::new());
                    for (prm, pty) in m.params.iter().zip(param_tys.iter()) {
                        self.bind_name(prm.name, strip_inout(pty.clone()));
                    }
                    self.fn_ret_stack.push((*ret_ty).clone());
                    match &m.body {
                        LambdaBody::Expr(be) => {
                            let bt = self.check_expr(be, Some((*ret_ty).clone()));
                            self.unify_ctx(&ret_ty, &bt, be.span, "method return type");
                        }
                        LambdaBody::Block(b) => {
                            let bt = self.check_block(b, Some((*ret_ty).clone()));
                            self.unify_ctx(&ret_ty, &bt, b.span, "method return type");
                        }
                    }
                    self.fn_ret_stack.pop();
                    self.scopes.pop();
                }
            }
        }
        self.current_type_params = saved_params;
        self.current_bounds = saved_bounds;
        self.current_module = saved_module;
    }

    // ---- scopes ----

    fn lookup_local(&self, sym: Symbol) -> Option<Type> {
        for scope in self.scopes.iter().rev() {
            if let Some(t) = scope.get(&sym) {
                return Some(t.clone());
            }
        }
        None
    }

    fn bind_name(&mut self, sym: Symbol, ty: Type) {
        if let Some(scope) = self.scopes.last_mut() {
            scope.insert(sym, ty);
        }
    }

    // ---- blocks & statements ----

    fn check_block(&mut self, block: &Block, expected: Option<Type>) -> Type {
        for stmt in &block.stmts {
            self.check_stmt(stmt);
        }
        match &block.final_expr {
            Some(e) => self.check_expr(e, expected),
            None => {
                // A block that returns at this level has bottom type
                // (it never falls through), unifying with any branch type.
                if block.stmts.iter().any(|s| matches!(s, Stmt::Return { .. })) {
                    Type::Nothing
                } else {
                    Type::Void
                }
            }
        }
    }

    fn check_block_scoped(&mut self, block: &Block, expected: Option<Type>) -> Type {
        self.scopes.push(HashMap::new());
        let t = self.check_block(block, expected);
        self.scopes.pop();
        t
    }

    fn check_stmt(&mut self, stmt: &Stmt) {
        match stmt {
            Stmt::Bind {
                pattern, ty, value, ..
            } => {
                let ann = ty.as_ref().map(|t| self.resolve_type_expr(t));
                let vt = self.check_expr(value, ann.clone());
                if let Some(a) = ann {
                    self.unify_ctx(&a, &vt, value.span, "bind annotation");
                    self.pattern_bind(pattern, a);
                } else {
                    self.pattern_bind(pattern, vt);
                }
            }
            Stmt::Assign {
                target, op, value, ..
            } => {
                let tt = self.check_expr(target, None);
                let vt = self.check_expr(value, Some(tt.clone()));
                if *op != AssignOp::Eq {
                    let binop = match op {
                        AssignOp::AddEq => BinOp::Add,
                        AssignOp::SubEq => BinOp::Sub,
                        AssignOp::MulEq => BinOp::Mul,
                        AssignOp::DivEq => BinOp::Div,
                        AssignOp::ModEq => BinOp::Mod,
                        AssignOp::Eq => unreachable!(),
                    };
                    let expected = tt.clone();
                    let found = self.check_binop_types(binop, tt.clone(), vt, target.span);
                    self.unify_ctx(&expected, &found, target.span, "assignment result");
                } else {
                    let e = tt.clone();
                    self.unify_ctx(&e, &vt, value.span, "assignment type");
                }
            }
            Stmt::Return { value, .. } => {
                let expected = self.fn_ret_stack.last().cloned();
                match value {
                    Some(v) => {
                        let t = self.check_expr(v, expected.clone());
                        if let Some(exp) = expected {
                            self.unify_ctx(&exp, &t, v.span, "return type");
                        }
                    }
                    None => {
                        if let Some(exp) = expected {
                            self.unify_ctx(&exp, &Type::Void, stmt_span(stmt), "return type");
                        }
                    }
                }
            }
            Stmt::Break { span } => {
                if self.loop_depth == 0 {
                    self.err(
                        "HAPL_TYPE_BREAK_OUTSIDE_LOOP",
                        "'break' outside a loop",
                        *span,
                    );
                }
            }
            Stmt::Continue { span } => {
                if self.loop_depth == 0 {
                    self.err(
                        "HAPL_TYPE_CONTINUE_OUTSIDE_LOOP",
                        "'continue' outside a loop",
                        *span,
                    );
                }
            }
            Stmt::Expr(e) => {
                self.check_expr(e, None);
            }
        }
    }

    fn pattern_bind(&mut self, pat: &Pattern, scrut: Type) {
        // recurses, binding names into the current scope; also validates
        // variant/payload shapes (shared with match checking)
        self.check_pattern(pat, scrut);
    }

    fn check_pattern(&mut self, pat: &Pattern, scrut: Type) {
        let scrut = self.prune(&scrut);
        match &pat.kind {
            PatternKind::Wildcard => {}
            PatternKind::Binder(s) => {
                self.bind_name(*s, scrut);
            }
            PatternKind::IntLit(_) => {
                let v = self.fresh_numeric_var();
                self.unify_ctx(&scrut, &v, pat.span, "integer pattern");
            }
            PatternKind::FloatLit(_) => {
                let v = self.fresh_float_var();
                self.unify_ctx(&scrut, &v, pat.span, "float pattern");
            }
            PatternKind::StrLit(_) => {
                self.unify_ctx(&scrut, &Type::Str, pat.span, "string pattern");
            }
            PatternKind::CharLit(_) => {
                self.unify_ctx(&scrut, &Type::Char, pat.span, "char pattern");
            }
            PatternKind::BoolLit(b) => {
                self.unify_ctx(&scrut, &Type::Bool, pat.span, "bool pattern");
                let _ = b;
            }
            PatternKind::Variant {
                name,
                name_span,
                args,
            } => {
                // find variant in the scrutinee enum (generic substitution)
                let (def_id, def_args) = match &scrut {
                    Type::Nominal(id, a) => (*id, a.clone()),
                    Type::Error => {
                        for a in args {
                            self.check_pattern(a, Type::Error);
                        }
                        return;
                    }
                    _ => {
                        self.err(
                            "HAPL_TYPE_PATTERN_NOT_ENUM",
                            format!(
                                "pattern '{}' requires an enum scrutinee, found {}",
                                self.name(*name),
                                self.type_name(&scrut)
                            ),
                            *name_span,
                        );
                        for a in args {
                            self.check_pattern(a, Type::Error);
                        }
                        return;
                    }
                };
                let Some(variants) = self
                    .defs
                    .get(def_id)
                    .and_then(|d| d.enum_variants().cloned())
                else {
                    self.err(
                        "HAPL_TYPE_PATTERN_NOT_ENUM",
                        format!("'{}' is not an enum type", self.type_name(&scrut)),
                        *name_span,
                    );
                    for a in args {
                        self.check_pattern(a, Type::Error);
                    }
                    return;
                };
                let Some((_, payload)) = variants.iter().find(|(n, _)| n == name) else {
                    self.err(
                        "HAPL_TYPE_UNKNOWN_VARIANT",
                        format!(
                            "type '{}' has no variant '{}'",
                            self.type_name(&scrut),
                            self.name(*name)
                        ),
                        *name_span,
                    );
                    for a in args {
                        self.check_pattern(a, Type::Error);
                    }
                    return;
                };
                let subst = self.def_param_subst(def_id, &def_args);
                match payload {
                    Payload::Unit => {
                        if !args.is_empty() {
                            self.err(
                                "HAPL_TYPE_VARIANT_ARITY",
                                format!("variant '{}' takes no payload", self.name(*name)),
                                *name_span,
                            );
                        }
                    }
                    Payload::Tuple(tys) => {
                        if tys.len() != args.len() {
                            self.err(
                                "HAPL_TYPE_VARIANT_ARITY",
                                format!(
                                    "variant '{}' expects {} payload(s), found {}",
                                    self.name(*name),
                                    tys.len(),
                                    args.len()
                                ),
                                *name_span,
                            );
                        }
                        for (p, a) in args.iter().zip(tys.iter()) {
                            let pt = a.substitute_params(&subst);
                            self.check_pattern(p, pt);
                        }
                    }
                    Payload::Struct(fields) => {
                        self.err(
                            "HAPL_TYPE_VARIANT_SHAPE",
                            format!(
                                "variant '{}' has a struct payload; use a struct pattern",
                                self.name(*name)
                            ),
                            *name_span,
                        );
                        let _ = fields;
                    }
                }
            }
            PatternKind::StructVariant {
                name,
                name_span,
                fields,
                ..
            } => {
                let (def_id, def_args) = match &scrut {
                    Type::Nominal(id, a) => (*id, a.clone()),
                    _ => {
                        self.err(
                            "HAPL_TYPE_PATTERN_NOT_ENUM",
                            format!(
                                "struct pattern '{}' requires an enum scrutinee",
                                self.name(*name)
                            ),
                            *name_span,
                        );
                        return;
                    }
                };
                let variants = self
                    .defs
                    .get(def_id)
                    .and_then(|d| d.enum_variants().cloned());
                let subst = self.def_param_subst(def_id, &def_args);
                let mut found_payload: Option<Vec<(Symbol, Type)>> = None;
                if let Some(vs) = variants {
                    for (n, p) in &vs {
                        if n == name {
                            if let Payload::Struct(fs) = p {
                                found_payload = Some(fs.clone());
                            }
                        }
                    }
                }
                match found_payload {
                    Some(fs) => {
                        for (fname, fspan, fpat) in fields {
                            match fs.iter().find(|(n, _)| n == fname) {
                                Some((_, ft)) => {
                                    let t = ft.substitute_params(&subst);
                                    self.check_pattern(fpat, t);
                                }
                                None => {
                                    self.err(
                                        "HAPL_TYPE_UNKNOWN_FIELD",
                                        format!(
                                            "variant '{}' has no field '{}'",
                                            self.name(*name),
                                            self.name(*fname)
                                        ),
                                        *fspan,
                                    );
                                }
                            }
                        }
                    }
                    None => {
                        self.err(
                            "HAPL_TYPE_UNKNOWN_VARIANT",
                            format!(
                                "'{}' is not a struct variant of '{}'",
                                self.name(*name),
                                self.type_name(&scrut)
                            ),
                            *name_span,
                        );
                    }
                }
            }
            PatternKind::Tuple(pats) => match &scrut {
                Type::Tuple(ts) => {
                    if ts.len() != pats.len() {
                        self.err_mismatch(
                            &scrut,
                            &Type::Tuple(pats.iter().map(|_| Type::Error).collect()),
                            pat.span,
                            "tuple pattern arity",
                        );
                    }
                    for (p, t) in pats.iter().zip(ts.iter()) {
                        self.check_pattern(p, t.clone());
                    }
                }
                Type::Error => {
                    for p in pats {
                        self.check_pattern(p, Type::Error);
                    }
                }
                _ => self.err(
                    "HAPL_TYPE_PATTERN_SHAPE",
                    format!(
                        "tuple pattern against non-tuple type {}",
                        self.type_name(&scrut)
                    ),
                    pat.span,
                ),
            },
            PatternKind::Array(pats) => {
                let elem = match &scrut {
                    Type::Slice(e) | Type::Array(e, _) => (**e).clone(),
                    Type::Nominal(id, args) if self.def_name_is(*id, "Vec") && !args.is_empty() => {
                        args[0].clone()
                    }
                    Type::Error => Type::Error,
                    _ => {
                        self.err(
                            "HAPL_TYPE_PATTERN_SHAPE",
                            format!("array pattern against {}", self.type_name(&scrut)),
                            pat.span,
                        );
                        Type::Error
                    }
                };
                for p in pats {
                    self.check_pattern(p, elem.clone());
                }
            }
            PatternKind::Or(alts) => {
                for a in alts {
                    self.check_pattern(a, scrut.clone());
                }
            }
            PatternKind::Range { lo, hi, .. } => {
                self.check_pattern(lo, scrut.clone());
                self.check_pattern(hi, scrut);
            }
        }
    }

    fn def_name_is(&self, id: usize, expected: &str) -> bool {
        self.defs
            .get(id)
            .map(|d| self.interner.resolve(d.name) == Some(expected))
            .unwrap_or(false)
    }

    fn def_param_subst(&self, def_id: usize, args: &[Type]) -> HashMap<Symbol, Type> {
        let mut m = HashMap::new();
        if let Some(def) = self.defs.get(def_id) {
            for (p, a) in def.params.iter().zip(args.iter()) {
                m.insert(*p, a.clone());
            }
        }
        m
    }

    // ---- expressions ----

    pub fn check_expr(&mut self, expr: &Expr, expected: Option<Type>) -> Type {
        let t = self.check_expr_inner(expr, expected);
        let pruned = self.prune(&t);
        self.expr_types.insert(expr.id, pruned.clone());
        pruned
    }

    fn check_expr_inner(&mut self, expr: &Expr, expected: Option<Type>) -> Type {
        match &expr.kind {
            ExprKind::IntLit(_) => self.fresh_numeric_var(),
            ExprKind::FloatLit(_) => self.fresh_float_var(),
            ExprKind::StrLit(_) => Type::Str,
            ExprKind::CharLit(raw) => {
                let ok = if raw.starts_with('\\') {
                    raw.len() == 2 || raw.starts_with("\\u{")
                } else {
                    raw.chars().count() == 1
                };
                if !ok {
                    self.err(
                        "HAPL_TYPE_BAD_CHAR_LITERAL",
                        format!("invalid char literal '{raw}'"),
                        expr.span,
                    );
                }
                Type::Char
            }
            ExprKind::BoolLit(_) => Type::Bool,
            ExprKind::Ident(sym) => self.check_ident(*sym, expr.span, expected),
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let StrPartKind::Expr(e) = &p.kind {
                        let t = self.check_expr(e, None);
                        if !matches!(
                            t,
                            Type::Str
                                | Type::Char
                                | Type::Bool
                                | Type::Int(_)
                                | Type::Float(_)
                                | Type::Var(_)
                                | Type::Error
                        ) {
                            self.err(
                                "HAPL_TYPE_NOT_DISPLAY",
                                format!(
                                    "type {} cannot be interpolated into a string",
                                    self.type_name(&t)
                                ),
                                e.span,
                            );
                        }
                    }
                }
                Type::Str
            }
            ExprKind::Tuple(elems) => {
                if elems.is_empty() {
                    return Type::Void;
                }
                let mut ts = Vec::new();
                let exp_elems: Vec<Option<Type>> = match &expected {
                    Some(Type::Tuple(ts)) if ts.len() == elems.len() => {
                        ts.iter().cloned().map(Some).collect()
                    }
                    _ => vec![None; elems.len()],
                };
                for (e, exp) in elems.iter().zip(exp_elems) {
                    ts.push(self.check_expr(e, exp));
                }
                Type::Tuple(ts)
            }
            ExprKind::Array(elems) => {
                let exp_elem = match &expected {
                    Some(Type::Array(t, _)) | Some(Type::Slice(t)) => Some((**t).clone()),
                    _ => None,
                };
                let mut elem_ty = exp_elem.unwrap_or_else(|| self.fresh_var());
                for e in elems {
                    let t = self.check_expr(e, Some(elem_ty.clone()));
                    self.unify_ctx(&elem_ty, &t, e.span, "array element type");
                    elem_ty = self.prune(&elem_ty);
                }
                match &expected {
                    Some(Type::Array(_, n)) => Type::Array(Box::new(elem_ty), *n),
                    _ => Type::Array(Box::new(elem_ty), Some(elems.len() as u64)),
                }
            }
            ExprKind::VecLit(elems) => {
                let exp_elem = match &expected {
                    Some(Type::Nominal(id, args))
                        if self.def_name_is(*id, "Vec") && !args.is_empty() =>
                    {
                        Some(args[0].clone())
                    }
                    Some(Type::Slice(t)) => Some((**t).clone()),
                    _ => None,
                };
                let mut elem_ty = exp_elem.unwrap_or_else(|| self.fresh_var());
                for e in elems {
                    let t = self.check_expr(e, Some(elem_ty.clone()));
                    self.unify_ctx(&elem_ty, &t, e.span, "vec element type");
                    elem_ty = self.prune(&elem_ty);
                }
                Type::Nominal(self.vec_def, vec![elem_ty])
            }
            ExprKind::Lambda { params, ret, body } => {
                let mut param_tys = Vec::new();
                self.scopes.push(HashMap::new());
                for p in params {
                    let t = match &p.ty {
                        Some(te) => self.resolve_type_expr(te),
                        None => self.fresh_var(),
                    };
                    let stored = if p.inout {
                        Type::Inout(Box::new(t.clone()))
                    } else {
                        t.clone()
                    };
                    param_tys.push(stored);
                    self.bind_name(p.name, strip_inout(t));
                }
                let ret_ty = match ret {
                    Some(te) => self.resolve_type_expr(te),
                    None => expected
                        .as_ref()
                        .and_then(|e| match self.prune(e) {
                            Type::Fn(_, r) => Some((*r).clone()),
                            _ => None,
                        })
                        .unwrap_or_else(|| self.fresh_var()),
                };
                self.fn_ret_stack.push(ret_ty.clone());
                match body {
                    LambdaBody::Expr(e) => {
                        let t = self.check_expr(e, Some(ret_ty.clone()));
                        self.unify_ctx(&ret_ty, &t, e.span, "lambda body type");
                    }
                    LambdaBody::Block(b) => {
                        let t = self.check_block(b, Some(ret_ty.clone()));
                        self.unify_ctx(&ret_ty, &t, b.span, "lambda body type");
                    }
                }
                self.fn_ret_stack.pop();
                self.scopes.pop();
                Type::Fn(param_tys, Box::new(ret_ty))
            }
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                let ct = self.check_expr(cond, Some(Type::Bool));
                self.unify_ctx(&Type::Bool, &ct, cond.span, "if condition must be Bool");
                let result = expected.clone().unwrap_or_else(|| self.fresh_var());
                let tt = self.check_block_scoped(then_block, Some(result.clone()));
                self.unify_ctx(&result, &tt, then_block.span, "if branch type");
                match else_expr {
                    Some(e) => {
                        let et = self.check_expr(e, Some(result.clone()));
                        self.unify_ctx(&result, &et, e.span, "else branch type");
                    }
                    None => {
                        // if without else has type Void unless expected demands otherwise
                        if expected.is_none() {
                            return Type::Void;
                        }
                    }
                }
                self.prune(&result)
            }
            ExprKind::Match { scrutinee, arms } => {
                let st = self.check_expr(scrutinee, None);
                let result = expected.clone().unwrap_or_else(|| self.fresh_var());
                for arm in arms {
                    self.scopes.push(HashMap::new());
                    self.check_pattern(&arm.pattern, st.clone());
                    if let Some(g) = &arm.guard {
                        let gt = self.check_expr(g, Some(Type::Bool));
                        self.unify_ctx(&Type::Bool, &gt, g.span, "match guard must be Bool");
                    }
                    let at = self.check_expr(&arm.expr, Some(result.clone()));
                    self.unify_ctx(&result, &at, arm.expr.span, "match arm type");
                    self.scopes.pop();
                }
                self.check_exhaustiveness(&st, arms, expr.span);
                self.prune(&result)
            }
            ExprKind::While { cond, body } => {
                let ct = self.check_expr(cond, Some(Type::Bool));
                self.unify_ctx(&Type::Bool, &ct, cond.span, "while condition must be Bool");
                self.loop_depth += 1;
                self.check_block_scoped(body, Some(Type::Void));
                self.loop_depth -= 1;
                Type::Void
            }
            ExprKind::For {
                pattern,
                iter,
                body,
            } => {
                let it_raw = self.check_expr(iter, None);
                let it = self.prune(&it_raw);
                let elem = match &it {
                    Type::Slice(e) | Type::Array(e, _) => (**e).clone(),
                    Type::Nominal(id, args) if self.def_name_is(*id, "Vec") && !args.is_empty() => {
                        args[0].clone()
                    }
                    Type::Str => Type::Char,
                    Type::Error => Type::Error,
                    _ => {
                        self.err(
                            "HAPL_TYPE_NOT_ITERABLE",
                            format!("type {} is not iterable", self.type_name(&it)),
                            iter.span,
                        );
                        Type::Error
                    }
                };
                self.loop_depth += 1;
                self.scopes.push(HashMap::new());
                self.check_pattern(pattern, elem);
                self.check_block(body, Some(Type::Void));
                self.scopes.pop();
                self.loop_depth -= 1;
                Type::Void
            }
            ExprKind::Region(b) => self.check_block_scoped(b, expected),
            ExprKind::Unsafe(b) => {
                self.unsafe_depth += 1;
                let t = self.check_block_scoped(b, expected);
                self.unsafe_depth -= 1;
                t
            }
            ExprKind::Block(b) => self.check_block_scoped(b, expected),
            ExprKind::Comptime(e) => self.check_expr(e, expected),
            ExprKind::Call { callee, args } => self.check_call(expr, callee, args, expected),
            ExprKind::Index { base, index } => {
                let bt_raw = self.check_expr(base, None);
                let bt = self.prune(&bt_raw);
                let it = self.check_expr(index, Some(Type::usize_ty()));
                self.unify_ctx(&Type::usize_ty(), &it, index.span, "index must be UIntSize");
                match &bt {
                    Type::Slice(e) | Type::Array(e, _) => (**e).clone(),
                    Type::Str => Type::Char,
                    Type::Nominal(id, a) if self.def_name_is(*id, "Vec") && !a.is_empty() => {
                        a[0].clone()
                    }
                    Type::Error => Type::Error,
                    _ => {
                        self.err(
                            "HAPL_TYPE_NOT_INDEXABLE",
                            format!("type {} cannot be indexed", self.type_name(&bt)),
                            base.span,
                        );
                        Type::Error
                    }
                }
            }
            ExprKind::SliceRange { base, lo, hi } => {
                let bt_raw = self.check_expr(base, None);
                let bt = self.prune(&bt_raw);
                for bound in [lo, hi] {
                    let t = self.check_expr(bound, Some(Type::usize_ty()));
                    self.unify_ctx(
                        &Type::usize_ty(),
                        &t,
                        bound.span,
                        "slice bound must be UIntSize",
                    );
                }
                match &bt {
                    Type::Slice(e) => Type::Slice(e.clone()),
                    Type::Array(e, _) => Type::Slice(e.clone()),
                    Type::Str => Type::Str,
                    Type::Nominal(id, a) if self.def_name_is(*id, "Vec") && !a.is_empty() => {
                        Type::Slice(Box::new(a[0].clone()))
                    }
                    Type::Error => Type::Error,
                    _ => {
                        self.err(
                            "HAPL_TYPE_NOT_SLICEABLE",
                            format!("type {} cannot be sliced", self.type_name(&bt)),
                            base.span,
                        );
                        Type::Error
                    }
                }
            }
            ExprKind::Member {
                base,
                name,
                name_span,
            } => self.check_member(expr, base, *name, *name_span),
            ExprKind::Try(e) => {
                let bt_raw = self.check_expr(e, None);
                let bt = self.prune(&bt_raw);
                // `?` requires an enclosing Result/Optional-returning function
                // (or an as-yet-unresolved return type).
                if let Some(ret) = self.fn_ret_stack.last().cloned() {
                    let retp = self.prune(&ret);
                    let ok_ctx = matches!(retp, Type::Var(_) | Type::Error | Type::Nothing)
                        || matches!(&retp, Type::Nominal(rid, rargs) if (*rid == self.result_def && rargs.len() == 2) || (*rid == self.optional_def && rargs.len() == 1));
                    if !ok_ctx {
                        self.err(
                            "HAPL_TYPE_TRY_IN_NON_RESULT_FN",
                            format!("'?' propagation requires the enclosing function to return Result or Optional, not {}", self.type_name(&retp)),
                            expr.span,
                        );
                    }
                }
                match &bt {
                    Type::Nominal(id, args) if *id == self.result_def && args.len() == 2 => {
                        // unify error component with enclosing fn return if Result
                        if let Some(ret) = self.fn_ret_stack.last().cloned() {
                            let ret = self.prune(&ret);
                            if let Type::Nominal(rid, rargs) = &ret {
                                if *rid == self.result_def && rargs.len() == 2 {
                                    let err_t = args[1].clone();
                                    self.unify_ctx(
                                        &rargs[1],
                                        &err_t,
                                        expr.span,
                                        "propagated error type",
                                    );
                                }
                            }
                        }
                        args[0].clone()
                    }
                    Type::Nominal(id, args) if *id == self.optional_def && args.len() == 1 => {
                        args[0].clone()
                    }
                    Type::Error => Type::Error,
                    _ => {
                        self.err(
                            "HAPL_TYPE_TRY_NON_RESULT",
                            format!(
                                "'?' requires Result or Optional, found {}",
                                self.type_name(&bt)
                            ),
                            expr.span,
                        );
                        Type::Error
                    }
                }
            }
            ExprKind::With { base, fields } => {
                let bt_raw = self.check_expr(base, None);
                let bt = self.prune(&bt_raw);
                match &bt {
                    Type::Nominal(id, args) => {
                        let def_fields = match self.defs.get(*id).map(|d| &d.kind) {
                            Some(NominalKind::Struct { fields }) => fields.clone(),
                            _ => {
                                self.err(
                                    "HAPL_TYPE_WITH_NON_STRUCT",
                                    format!(
                                        "'with' requires a struct value, found {}",
                                        self.type_name(&bt)
                                    ),
                                    expr.span,
                                );
                                Vec::new()
                            }
                        };
                        let subst = self.def_param_subst(*id, args);
                        for f in fields {
                            match def_fields.iter().find(|(n, _)| n == &f.name) {
                                Some((_, ft)) => {
                                    let exp = ft.substitute_params(&subst);
                                    let t = self.check_expr(&f.value, Some(exp.clone()));
                                    self.unify_ctx(&exp, &t, f.value.span, "field type");
                                }
                                None => {
                                    self.err(
                                        "HAPL_TYPE_UNKNOWN_FIELD",
                                        format!(
                                            "type {} has no field '{}'",
                                            self.type_name(&bt),
                                            self.name(f.name)
                                        ),
                                        f.name_span,
                                    );
                                    self.check_expr(&f.value, None);
                                }
                            }
                        }
                        bt.clone()
                    }
                    Type::Error => Type::Error,
                    _ => {
                        self.err(
                            "HAPL_TYPE_WITH_NON_STRUCT",
                            format!(
                                "'with' requires a struct value, found {}",
                                self.type_name(&bt)
                            ),
                            expr.span,
                        );
                        Type::Error
                    }
                }
            }
            ExprKind::Construct {
                type_name,
                type_span,
                fields,
            } => self.check_construct(expr, *type_name, *type_span, fields, expected),
            ExprKind::Unop { op, expr: e } => {
                let t = self.check_expr(e, None);
                match op {
                    UnOp::Neg => {
                        let pt = self.prune(&t);
                        match &pt {
                            Type::Int(_) | Type::Float(_) => pt,
                            Type::Var(_) => {
                                // force numeric
                                let nv = self.fresh_numeric_var();
                                self.unify_ctx(&pt, &nv, e.span, "negation operand");
                                pt
                            }
                            Type::Error => Type::Error,
                            Type::Nominal(id, args) => {
                                if let Some((_, ret)) =
                                    self.lookup_operator(*id, "-", &[pt.clone(), pt.clone()], args)
                                {
                                    ret
                                } else {
                                    self.err(
                                        "HAPL_TYPE_BAD_UNOPERAND",
                                        format!("cannot negate {}", self.type_name(&pt)),
                                        e.span,
                                    );
                                    Type::Error
                                }
                            }
                            _ => {
                                self.err(
                                    "HAPL_TYPE_BAD_UNOPERAND",
                                    format!("cannot negate {}", self.type_name(&pt)),
                                    e.span,
                                );
                                Type::Error
                            }
                        }
                    }
                    UnOp::Not => {
                        self.unify_ctx(&Type::Bool, &t, e.span, "'!' operand must be Bool");
                        Type::Bool
                    }
                }
            }
            ExprKind::BinOp { op, left, right } => {
                if *op == BinOp::Pipe {
                    return self.check_pipe(expr, left, right);
                }
                let lt = self.check_expr(left, None);
                let rt = self.check_expr(right, Some(lt.clone()));
                self.check_binop_types(*op, lt, rt, expr.span)
            }
            ExprKind::Assign { target, op, value } => {
                let tt = self.check_expr(target, None);
                let vt = self.check_expr(value, Some(tt.clone()));
                if *op != AssignOp::Eq {
                    let binop = match op {
                        AssignOp::AddEq => BinOp::Add,
                        AssignOp::SubEq => BinOp::Sub,
                        AssignOp::MulEq => BinOp::Mul,
                        AssignOp::DivEq => BinOp::Div,
                        AssignOp::ModEq => BinOp::Mod,
                        AssignOp::Eq => unreachable!(),
                    };
                    let res = self.check_binop_types(binop, tt.clone(), vt, expr.span);
                    let e = tt.clone();
                    self.unify_ctx(&e, &res, expr.span, "compound assignment result");
                } else {
                    let e = tt.clone();
                    self.unify_ctx(&e, &vt, value.span, "assignment type");
                }
                Type::Void
            }
        }
    }

    fn check_ident(&mut self, sym: Symbol, span: Span, expected: Option<Type>) -> Type {
        if let Some(t) = self.lookup_local(sym) {
            return t;
        }
        // unit variant constructors (bare Variant / None etc.)
        if let Some(t) = self.try_variant_value(sym) {
            let _ = expected;
            return t;
        }
        if let Some(sig) = self.values.get(&sym) {
            let base_ty = sig.ty.clone();
            let generic_params = sig.generic_params.clone();
            let mut ty = base_ty;
            if !generic_params.is_empty() {
                let mut map = HashMap::new();
                for (p, _) in &generic_params {
                    let v = self.fresh_var();
                    map.insert(*p, v);
                }
                ty = ty.substitute_params(&map);
            }
            return ty;
        }
        let _ = span;
        Type::Error
    }

    fn variant_info(&self, name: Symbol) -> Option<(usize, Payload)> {
        for (id, def) in self.defs.iter().enumerate() {
            if let Some(variants) = def.enum_variants() {
                for (n, p) in variants {
                    if *n == name {
                        return Some((id, p.clone()));
                    }
                }
            }
        }
        None
    }

    /// Bare unit-variant value, or constructor fn type for payload variants.
    fn try_variant_value(&mut self, sym: Symbol) -> Option<Type> {
        let (def_id, payload) = self.variant_info(sym)?;
        let def = self.defs.get(def_id)?.clone();
        let mut map = HashMap::new();
        for p in &def.params {
            map.insert(*p, self.fresh_var());
        }
        let ret = Type::Nominal(def_id, def.params.iter().map(|p| map[p].clone()).collect());
        match payload {
            Payload::Unit => Some(ret),
            Payload::Tuple(tys) => {
                let ps: Vec<Type> = tys.iter().map(|t| t.substitute_params(&map)).collect();
                Some(Type::Fn(ps, Box::new(ret)))
            }
            Payload::Struct(fields) => {
                let ps: Vec<Type> = fields
                    .iter()
                    .map(|(_, t)| t.substitute_params(&map))
                    .collect();
                Some(Type::Fn(ps, Box::new(ret)))
            }
        }
    }

    fn check_conformance(&mut self, concrete: Option<&Type>, iface_sym: Symbol, span: Span) {
        let Some(concrete) = concrete else { return };
        match concrete {
            Type::Var(_) | Type::Error => {}
            Type::Param(s) => {
                if self.current_bounds.get(s).map(|(i, _)| i) != Some(&iface_sym) {
                    self.err(
                        "HAPL_TYPE_CONFORMANCE_MISSING",
                        format!(
                            "type parameter '{}' does not guarantee conformance to '{}'",
                            self.name(*s),
                            self.name(iface_sym)
                        ),
                        span,
                    );
                }
            }
            Type::Nominal(id, _) => {
                let iface_id = self.def_by_name.get(&iface_sym).copied();
                let ok = iface_id
                    .map(|iid| *id == iid || self.defs[*id].conforms.iter().any(|(c, _)| c == &iid))
                    .unwrap_or(false);
                if !ok {
                    self.err(
                        "HAPL_TYPE_CONFORMANCE_MISSING",
                        format!(
                            "type '{}' does not conform to '{}'",
                            self.type_name(concrete),
                            self.name(iface_sym)
                        ),
                        span,
                    );
                }
            }
            Type::Int(_) | Type::Float(_) | Type::Bool | Type::Char | Type::Str => {
                if self.name(iface_sym) != "Comparable" {
                    self.err(
                        "HAPL_TYPE_CONFORMANCE_MISSING",
                        format!(
                            "type {} does not conform to '{}'",
                            self.type_name(concrete),
                            self.name(iface_sym)
                        ),
                        span,
                    );
                }
            }
            _ => {
                self.err(
                    "HAPL_TYPE_CONFORMANCE_MISSING",
                    format!(
                        "type {} cannot conform to '{}'",
                        self.type_name(concrete),
                        self.name(iface_sym)
                    ),
                    span,
                );
            }
        }
    }

    fn check_call(
        &mut self,
        expr: &Expr,
        callee: &Expr,
        args: &[CallArg],
        expected: Option<Type>,
    ) -> Type {
        // Special form: Type.make(x)
        if let ExprKind::Member { base, name, .. } = &callee.kind {
            if self.name(*name) == "make" {
                if let ExprKind::Ident(tsym) = &base.kind {
                    if let Some(def_id) = self.def_by_name.get(tsym).copied() {
                        let (repr, has_contracts) = match self.defs.get(def_id).map(|d| &d.kind) {
                            Some(NominalKind::Opaque {
                                repr,
                                has_contracts,
                                ..
                            }) => (Some(repr.clone()), *has_contracts),
                            _ => (None, false),
                        };
                        if let Some(repr) = repr {
                            // fresh instantiation of def params
                            let def_params = self.defs[def_id].params.clone();
                            let mut map = HashMap::new();
                            let mut fresh_args = Vec::new();
                            for p in &def_params {
                                let v = self.fresh_var();
                                map.insert(*p, v.clone());
                                fresh_args.push(v);
                            }
                            let nom = Type::Nominal(def_id, fresh_args);
                            let exp_repr = repr.substitute_params(&map);
                            if args.len() != 1 {
                                self.err(
                                    "HAPL_TYPE_ARG_COUNT",
                                    format!(
                                        "'{}' constructor ({}.make) expects 1 argument, found {}",
                                        self.name(*tsym),
                                        self.name(*tsym),
                                        args.len()
                                    ),
                                    expr.span,
                                );
                            }
                            for a in args.iter().take(1) {
                                let t = self.check_expr(&a.expr, Some(exp_repr.clone()));
                                self.unify_ctx(&exp_repr, &t, a.expr.span, "constructor argument");
                            }
                            for a in args.iter().skip(1) {
                                self.check_expr(&a.expr, None);
                            }
                            return if has_contracts {
                                self.result_type(
                                    nom,
                                    Type::Nominal(self.validation_error_def, Vec::new()),
                                )
                            } else {
                                nom
                            };
                        }
                    }
                }
            }
            // Special form: Type.Variant(args…)
            if let ExprKind::Ident(tsym) = &base.kind {
                if let Some(def_id) = self.def_by_name.get(tsym).copied() {
                    if self
                        .defs
                        .get(def_id)
                        .and_then(|d| d.enum_variants())
                        .is_some()
                    {
                        self.check_expr(base, None);
                        return self.check_variant_call(expr, def_id, *name, args, base.span);
                    }
                }
            }
        }
        // Bare variant constructor: Variant(args…)
        if let ExprKind::Ident(vsym) = &callee.kind {
            if self.lookup_local(*vsym).is_none() && self.variant_info(*vsym).is_some() {
                let (def_id, _) = self.variant_info(*vsym).unwrap();
                return self.check_variant_call(expr, def_id, *vsym, args, callee.span);
            }
        }

        // Layout intrinsics (kernel foundation): sizeof/alignof/offsetof
        // over value expressions; concrete (non-generic) types only.
        if let ExprKind::Ident(fsym) = &callee.kind {
            let lname = self.name(*fsym);
            if matches!(lname.as_str(), "sizeof" | "alignof" | "offsetof") {
                let want = if lname == "offsetof" { 2 } else { 1 };
                if args.len() != want {
                    self.err(
                        "HAPL_TYPE_ARG_COUNT",
                        format!("'{lname}' expects {want} argument(s), found {}", args.len()),
                        expr.span,
                    );
                    return Type::Error;
                }
                let base_ty = self.check_expr(&args[0].expr, None);
                let base_pruned = self.prune(&base_ty);
                if contains_param_or_var(&base_pruned) {
                    self.err(
                        "HAPL_LAYOUT_UNKNOWN_TYPE",
                        format!("'{lname}' requires a concrete type without type parameters"),
                        args[0].expr.span,
                    );
                    return Type::Error;
                }
                if lname == "offsetof" {
                    let valid = match &args[1].expr.kind {
                        ExprKind::Member { name, .. } => {
                            let fname = self.name(*name);
                            let _ = self.check_expr(&args[1].expr, None);
                            crate::ty::field_offset(&base_pruned, &fname, &self.defs, self.interner)
                                .is_some()
                        }
                        _ => false,
                    };
                    if !valid {
                        self.err(
                            "HAPL_LAYOUT_UNKNOWN_TYPE",
                            "'offsetof' requires a field of the value's struct type as its second argument",
                            args[1].expr.span,
                        );
                    }
                }
                return Type::Int(IntKind::USize);
            }
        }
        // Atomic intrinsics (kernel foundation): raw-pointer atomics via
        // GCC/Clang __atomic builtins in codegen (documented MSVC limit).
        if let ExprKind::Ident(fsym) = &callee.kind {
            let aname = self.name(*fsym);
            if matches!(
                aname.as_str(),
                "atomic_load"
                    | "atomic_store"
                    | "atomic_add"
                    | "atomic_compare_exchange"
                    | "atomic_thread_fence"
                    | "ptr_cast"
            ) {
                if aname == "ptr_cast" {
                    if args.len() != 1 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!("'ptr_cast' expects 1 argument, found {}", args.len()),
                            expr.span,
                        );
                        return Type::Error;
                    }
                    if self.unsafe_depth == 0 {
                        self.err(
                            "HAPL_TYPE_UNSAFE_REQUIRED",
                            "'ptr_cast' requires an 'unsafe' block",
                            callee.span,
                        );
                    }
                    let t = self.check_expr(&args[0].expr, None);
                    if !matches!(self.prune(&t), Type::Ptr { .. }) {
                        self.err(
                            "HAPL_TYPE_BAD_POINTER_OPERAND",
                            "'ptr_cast' requires a raw pointer argument",
                            args[0].expr.span,
                        );
                        return Type::Error;
                    }
                    return if matches!(expected.as_ref(), Some(Type::Ptr { .. })) {
                        self.prune(expected.as_ref().unwrap())
                    } else {
                        self.err(
                            "HAPL_TYPE_BAD_POINTER_OPERAND",
                            "'ptr_cast' requires a pointer target type from context (e.g. a bind annotation)",
                            expr.span,
                        );
                        Type::Error
                    };
                }
                let order_name = args
                    .last()
                    .map(|a| match &a.expr.kind {
                        ExprKind::Member { name, .. } => self.name(*name),
                        ExprKind::Ident(s) => self.name(*s),
                        _ => String::new(),
                    })
                    .unwrap_or_default();
                if !matches!(
                    order_name.as_str(),
                    "Relaxed" | "Acquire" | "Release" | "AcqRel" | "SeqCst"
                ) {
                    self.err(
                        "HAPL_ATOMIC_BAD_ORDER",
                        format!("'{aname}' requires a MemoryOrder ordering argument (Relaxed/Acquire/Release/AcqRel/SeqCst)"),
                        args.last().map(|a| a.expr.span).unwrap_or(expr.span),
                    );
                    return Type::Error;
                }
                if aname != "atomic_thread_fence" && self.unsafe_depth == 0 {
                    self.err(
                        "HAPL_TYPE_UNSAFE_REQUIRED",
                        format!("'{aname}' requires an 'unsafe' block"),
                        callee.span,
                    );
                }
                match aname.as_str() {
                    "atomic_thread_fence" => {
                        if args.len() != 1 {
                            self.err(
                                "HAPL_TYPE_ARG_COUNT",
                                format!(
                                    "'atomic_thread_fence' expects 1 argument, found {}",
                                    args.len()
                                ),
                                expr.span,
                            );
                        }
                        if let Some(a0) = args.first() {
                            let _ = self.check_expr(&a0.expr, None);
                        }
                        return Type::Void;
                    }
                    "atomic_load" => {
                        if args.len() != 2 {
                            self.err(
                                "HAPL_TYPE_ARG_COUNT",
                                format!("'atomic_load' expects 2 arguments, found {}", args.len()),
                                expr.span,
                            );
                            return Type::Error;
                        }
                        let t = self.check_expr(&args[0].expr, None);
                        let _ = self.check_expr(&args[1].expr, None);
                        return match self.prune(&t) {
                            Type::Ptr { inner, .. } => *inner,
                            other => {
                                self.err(
                                    "HAPL_TYPE_BAD_POINTER_OPERAND",
                                    format!(
                                        "'atomic_load' requires a raw pointer argument, found {}",
                                        self.type_name(&other)
                                    ),
                                    args[0].expr.span,
                                );
                                Type::Error
                            }
                        };
                    }
                    "atomic_store" => {
                        if args.len() != 3 {
                            self.err(
                                "HAPL_TYPE_ARG_COUNT",
                                format!("'atomic_store' expects 3 arguments, found {}", args.len()),
                                expr.span,
                            );
                            return Type::Error;
                        }
                        let t = self.check_expr(&args[0].expr, None);
                        let inner = match self.prune(&t) {
                            Type::Ptr {
                                mutable: true,
                                inner,
                            } => *inner,
                            _ => {
                                self.err(
                                    "HAPL_ATOMIC_BAD_OPERAND",
                                    "'atomic_store' requires a *mut pointer",
                                    args[0].expr.span,
                                );
                                return Type::Error;
                            }
                        };
                        let vt = self.check_expr(&args[1].expr, Some(inner.clone()));
                        self.unify_ctx(&inner, &vt, args[1].expr.span, "stored value type");
                        let _ = self.check_expr(&args[2].expr, None);
                        return Type::Void;
                    }
                    "atomic_add" => {
                        if args.len() != 3 {
                            self.err(
                                "HAPL_TYPE_ARG_COUNT",
                                format!("'atomic_add' expects 3 arguments, found {}", args.len()),
                                expr.span,
                            );
                            return Type::Error;
                        }
                        let t = self.check_expr(&args[0].expr, None);
                        let inner = match self.prune(&t) {
                            Type::Ptr {
                                mutable: true,
                                inner,
                            } => *inner,
                            _ => {
                                self.err(
                                    "HAPL_ATOMIC_BAD_OPERAND",
                                    "'atomic_add' requires a *mut pointer",
                                    args[0].expr.span,
                                );
                                return Type::Error;
                            }
                        };
                        if !matches!(inner, Type::Int(_)) {
                            self.err(
                                "HAPL_ATOMIC_BAD_TYPE",
                                format!(
                                    "'atomic_add' requires an integer target, found {}",
                                    self.type_name(&inner)
                                ),
                                args[0].expr.span,
                            );
                            return Type::Error;
                        }
                        let vt = self.check_expr(&args[1].expr, Some(inner.clone()));
                        self.unify_ctx(&inner, &vt, args[1].expr.span, "atomic_add delta type");
                        let _ = self.check_expr(&args[2].expr, None);
                        return inner;
                    }
                    "atomic_compare_exchange" => {
                        if args.len() != 4 {
                            self.err(
                                "HAPL_TYPE_ARG_COUNT",
                                format!(
                                    "'atomic_compare_exchange' expects 4 arguments, found {}",
                                    args.len()
                                ),
                                expr.span,
                            );
                            return Type::Error;
                        }
                        if !args[1].inout {
                            self.err(
                                "HAPL_ATOMIC_BAD_OPERAND",
                                "'atomic_compare_exchange' expected value must be passed inout",
                                args[1].expr.span,
                            );
                            return Type::Error;
                        }
                        let t = self.check_expr(&args[0].expr, None);
                        let inner = match self.prune(&t) {
                            Type::Ptr {
                                mutable: true,
                                inner,
                            } => *inner,
                            _ => {
                                self.err(
                                    "HAPL_ATOMIC_BAD_OPERAND",
                                    "'atomic_compare_exchange' requires a *mut pointer",
                                    args[0].expr.span,
                                );
                                return Type::Error;
                            }
                        };
                        let et = self.check_expr(&args[1].expr, Some(inner.clone()));
                        self.unify_ctx(&inner, &et, args[1].expr.span, "expected value type");
                        let dt = self.check_expr(&args[2].expr, Some(inner.clone()));
                        self.unify_ctx(&inner, &dt, args[2].expr.span, "desired value type");
                        let _ = self.check_expr(&args[3].expr, None);
                        return Type::Bool;
                    }
                    _ => unreachable!(),
                }
            }
        }
        // Raw-pointer / volatile / inline-asm intrinsics (kernel foundation).
        if let ExprKind::Ident(fsym) = &callee.kind {
            let cname = self.name(*fsym);
            match cname.as_str() {
                "addr_of" | "addr_of_mut" => {
                    if args.len() != 1 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!("'{cname}' expects 1 argument, found {}", args.len()),
                            expr.span,
                        );
                        return Type::Error;
                    }
                    if cname == "addr_of_mut" && self.unsafe_depth == 0 {
                        self.err(
                            "HAPL_TYPE_UNSAFE_REQUIRED",
                            "'addr_of_mut' requires an 'unsafe' block",
                            callee.span,
                        );
                    }
                    let t = self.check_expr(&args[0].expr, None);
                    match &args[0].expr.kind {
                        ExprKind::Ident(_) | ExprKind::Member { .. } | ExprKind::Index { .. } => {}
                        _ => self.err(
                            "HAPL_TYPE_BAD_POINTER_OPERAND",
                            format!(
                                "'{cname}' requires a place expression (local, field, or index)"
                            ),
                            args[0].expr.span,
                        ),
                    }
                    let pt = self.prune(&t);
                    return Type::Ptr {
                        mutable: cname == "addr_of_mut",
                        inner: Box::new(pt),
                    };
                }
                "read_ptr" | "volatile_read" => {
                    if args.len() != 1 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!("'{cname}' expects 1 argument, found {}", args.len()),
                            expr.span,
                        );
                        return Type::Error;
                    }
                    if self.unsafe_depth == 0 {
                        self.err(
                            "HAPL_TYPE_UNSAFE_REQUIRED",
                            format!("'{cname}' requires an 'unsafe' block"),
                            callee.span,
                        );
                    }
                    let t = self.check_expr(&args[0].expr, None);
                    return match self.prune(&t) {
                        Type::Ptr { inner, .. } => *inner,
                        other => {
                            self.err(
                                "HAPL_TYPE_BAD_POINTER_OPERAND",
                                format!(
                                    "'{cname}' requires a raw pointer argument, found {}",
                                    self.type_name(&other)
                                ),
                                args[0].expr.span,
                            );
                            Type::Error
                        }
                    };
                }
                "write_ptr" | "volatile_write" => {
                    if args.len() != 2 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!("'{cname}' expects 2 arguments, found {}", args.len()),
                            expr.span,
                        );
                        return Type::Error;
                    }
                    if self.unsafe_depth == 0 {
                        self.err(
                            "HAPL_TYPE_UNSAFE_REQUIRED",
                            format!("'{cname}' requires an 'unsafe' block"),
                            callee.span,
                        );
                    }
                    let t = self.check_expr(&args[0].expr, None);
                    let inner = match self.prune(&t) {
                        Type::Ptr {
                            mutable: true,
                            inner,
                        } => *inner,
                        Type::Ptr { .. } => {
                            self.err(
                                "HAPL_TYPE_BAD_POINTER_OPERAND",
                                format!("'{cname}' requires a *mut pointer"),
                                args[0].expr.span,
                            );
                            return Type::Error;
                        }
                        other => {
                            self.err(
                                "HAPL_TYPE_BAD_POINTER_OPERAND",
                                format!(
                                    "'{cname}' requires a raw pointer argument, found {}",
                                    self.type_name(&other)
                                ),
                                args[0].expr.span,
                            );
                            return Type::Error;
                        }
                    };
                    let vt = self.check_expr(&args[1].expr, Some(inner.clone()));
                    self.unify_ctx(&inner, &vt, args[1].expr.span, "written value type");
                    return Type::Void;
                }
                "compact_from_ptr" => {
                    if args.len() != 1 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!(
                                "'compact_from_ptr' expects 1 argument, found {}",
                                args.len()
                            ),
                            expr.span,
                        );
                        return Type::Error;
                    }
                    let t = self.check_expr(&args[0].expr, None);
                    let inner = match self.prune(&t) {
                        Type::Ptr { inner, .. } => *inner,
                        other => {
                            self.err(
                                "HAPL_TYPE_BAD_POINTER_OPERAND",
                                format!(
                                    "'compact_from_ptr' requires a raw pointer argument, found {}",
                                    self.type_name(&other)
                                ),
                                args[0].expr.span,
                            );
                            return Type::Error;
                        }
                    };
                    let compact_id = self
                        .defs
                        .iter()
                        .position(|d| self.interner.resolve(d.name) == Some("CompactPtr"));
                    return match compact_id {
                        Some(id) => Type::Nominal(id, vec![inner]),
                        None => {
                            self.err(
                                "HAPL_TYPE_BAD_POINTER_OPERAND",
                                "'compact_from_ptr' requires CompactPtr from std/core (import it)",
                                args[0].expr.span,
                            );
                            Type::Error
                        }
                    };
                }
                "compact_to_ptr" | "compact_to_mut_ptr" => {
                    if args.len() != 1 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!("'{cname}' expects 1 argument, found {}", args.len()),
                            expr.span,
                        );
                        return Type::Error;
                    }
                    if self.unsafe_depth == 0 {
                        self.err(
                            "HAPL_TYPE_UNSAFE_REQUIRED",
                            format!("'{cname}' requires an 'unsafe' block"),
                            callee.span,
                        );
                    }
                    let t = self.check_expr(&args[0].expr, None);
                    let pt = self.prune(&t);
                    let inner = match &pt {
                        Type::Nominal(id, aargs)
                            if self.interner.resolve(self.defs[*id].name) == Some("CompactPtr")
                                && !aargs.is_empty() =>
                        {
                            aargs[0].clone()
                        }
                        _ => {
                            self.err(
                                "HAPL_TYPE_BAD_POINTER_OPERAND",
                                format!("'{cname}' requires a CompactPtr argument"),
                                args[0].expr.span,
                            );
                            return Type::Error;
                        }
                    };
                    return Type::Ptr {
                        mutable: cname == "compact_to_mut_ptr",
                        inner: Box::new(inner),
                    };
                }
                "asm" => {
                    if self.unsafe_depth == 0 {
                        self.err(
                            "HAPL_TYPE_UNSAFE_REQUIRED",
                            "'asm' requires an 'unsafe' block",
                            callee.span,
                        );
                    }
                    if args.is_empty() {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            "'asm' expects at least a template argument",
                            expr.span,
                        );
                        return Type::Void;
                    }
                    if !matches!(&args[0].expr.kind, ExprKind::StrLit(_)) {
                        self.err(
                            "HAPL_ASM_TEMPLATE_NOT_LITERAL",
                            "'asm' template must be a string literal",
                            args[0].expr.span,
                        );
                    }
                    for a in &args[1..] {
                        let t = self.check_expr(&a.expr, None);
                        let pt = self.prune(&t);
                        let ok = matches!(
                            pt,
                            Type::Int(_)
                                | Type::Float(_)
                                | Type::Bool
                                | Type::Char
                                | Type::Ptr { .. }
                                | Type::Var(_)
                                | Type::Error
                        );
                        if !ok {
                            self.err(
                                "HAPL_ASM_BAD_OPERAND",
                                format!(
                                    "'asm' operand has unsupported type {}",
                                    self.type_name(&pt)
                                ),
                                a.expr.span,
                            );
                        }
                    }
                    return Type::Void;
                }
                _ => {}
            }
        }
        // Intrinsic numeric conversions to_i64/to_u64/... (wrapping C-cast semantics).
        if let ExprKind::Ident(fsym) = &callee.kind {
            let cname = self.name(*fsym);
            let target: Option<Type> = match cname.as_str() {
                "to_i64" => Some(Type::Int(IntKind::I64)),
                "to_u64" => Some(Type::Int(IntKind::U64)),
                "to_i32" => Some(Type::Int(IntKind::I32)),
                "to_u32" => Some(Type::Int(IntKind::U32)),
                "to_f64" => Some(Type::Float(FloatKind::F64)),
                "to_f32" => Some(Type::Float(FloatKind::F32)),
                "to_u8" => Some(Type::Int(IntKind::U8)),
                "to_i8" => Some(Type::Int(IntKind::I8)),
                "to_u16" => Some(Type::Int(IntKind::U16)),
                "to_i16" => Some(Type::Int(IntKind::I16)),
                "to_usize" => Some(Type::Int(IntKind::USize)),
                "to_isize" => Some(Type::Int(IntKind::ISize)),
                _ => None,
            };
            if let Some(target_ty) = target {
                if args.len() != 1 {
                    self.err(
                        "HAPL_TYPE_ARG_COUNT",
                        format!(
                            "conversion '{cname}' expects 1 argument, found {}",
                            args.len()
                        ),
                        expr.span,
                    );
                }
                for a in args {
                    let t = self.check_expr(&a.expr, None);
                    let pt = self.prune(&t);
                    if !(pt.is_numeric() || matches!(pt, Type::Var(_) | Type::Error)) {
                        self.err(
                            "HAPL_TYPE_MISMATCH",
                            format!(
                                "conversion '{cname}' requires a numeric argument, found {}",
                                self.type_name(&pt)
                            ),
                            a.expr.span,
                        );
                    }
                }
                if let Some(exp) = &expected {
                    let e2 = exp.clone();
                    self.unify_ctx(&e2, &target_ty, expr.span, "conversion result type");
                }
                return target_ty;
            }
        }
        // Intrinsic vec_new(): fresh Vec[T] (T from expected type or a fresh var).
        if let ExprKind::Ident(fsym) = &callee.kind {
            if self.name(*fsym) == "vec_new" && args.is_empty() {
                let elem = self.fresh_var();
                let ty = Type::Nominal(self.vec_def, vec![elem]);
                if let Some(exp) = &expected {
                    let e2 = exp.clone();
                    self.unify_ctx(&e2, &ty, expr.span, "vec_new result type");
                }
                return ty;
            }
        }
        // Intrinsic println/print: Display-polymorphic (spec §7 intrinsics).
        if let ExprKind::Ident(fsym) = &callee.kind {
            let fname = self.name(*fsym);
            if fname == "println" || fname == "print" {
                for a in args {
                    self.check_expr(&a.expr, None);
                }
                return Type::Void;
            }
        }
        // Generic function call: instantiate + enforce bounds.
        if let ExprKind::Ident(fsym) = &callee.kind {
            if let Some(sig_info) = self.values.get(fsym).cloned() {
                if !sig_info.generic_params.is_empty() {
                    // (vec_new / println intrinsics handled above)
                    let mut subst_map: HashMap<Symbol, Type> = HashMap::new();
                    for (p, _) in &sig_info.generic_params {
                        let v = self.fresh_var();
                        subst_map.insert(*p, v);
                    }
                    let fty = sig_info.ty.substitute_params(&subst_map);
                    if let Type::Fn(params, ret) = &fty {
                        if params.len() != args.len() {
                            self.err(
                                "HAPL_TYPE_ARG_COUNT",
                                format!(
                                    "expected {} argument(s), found {}",
                                    params.len(),
                                    args.len()
                                ),
                                expr.span,
                            );
                        }
                        for (i, a) in args.iter().enumerate() {
                            let exp = params.get(i).map(|p| strip_inout(p.clone()));
                            let at = self.check_expr(&a.expr, exp.clone());
                            if let Some(e) = exp {
                                self.unify_ctx(&e, &at, a.expr.span, "argument type");
                            }
                        }
                        for (p, bound) in &sig_info.generic_params {
                            if let Some(iface_sym) = bound {
                                let concrete = subst_map.get(p).map(|v| self.prune(v));
                                self.check_conformance(concrete.as_ref(), iface_sym.0, callee.span);
                            }
                        }
                        return (**ret).clone();
                    }
                }
            }
        }
        // Method call dispatch (Member callee on a value)
        if let ExprKind::Member {
            base,
            name,
            name_span,
        } = &callee.kind
        {
            let base_ty = self.check_expr(base, None);
            if let Some(t) = self.check_method_call(
                expr,
                base_ty.clone(),
                *name,
                *name_span,
                args,
                expected.clone(),
            ) {
                return t;
            }
            // fall through to generic callable handling with recomputed expr type:
            // (member value type was not a known method; treat as field fn value)
            let mt = self.member_type(&base_ty, *name, *name_span);
            return self.apply_callable(expr, mt, callee.span, args);
        }

        let ct = self.check_expr(callee, None);
        self.apply_callable(expr, ct, callee.span, args)
    }

    fn apply_callable(&mut self, expr: &Expr, ct: Type, span: Span, args: &[CallArg]) -> Type {
        let ct = self.prune(&ct);
        match &ct {
            Type::Fn(params, ret) => {
                if params.len() != args.len() {
                    self.err(
                        "HAPL_TYPE_ARG_COUNT",
                        format!(
                            "expected {} argument(s), found {}",
                            params.len(),
                            args.len()
                        ),
                        expr.span,
                    );
                }
                for (i, a) in args.iter().enumerate() {
                    let exp = params.get(i).map(|p| strip_inout(p.clone()));
                    let t = self.check_expr(&a.expr, exp.clone());
                    if let Some(e) = exp {
                        self.unify_ctx(&e, &t, a.expr.span, "argument type");
                    }
                }
                (**ret).clone()
            }
            Type::Error => {
                for a in args {
                    self.check_expr(&a.expr, None);
                }
                Type::Error
            }
            Type::Param(p) => {
                // calling a value of a type-parameter type: only via bounds,
                // which method dispatch handles; bare call is an error.
                for a in args {
                    self.check_expr(&a.expr, None);
                }
                self.err(
                    "HAPL_TYPE_NOT_CALLABLE",
                    format!(
                        "type parameter '{}' is not callable directly (use a bounded method)",
                        self.name(*p)
                    ),
                    span,
                );
                Type::Error
            }
            _ => {
                for a in args {
                    self.check_expr(&a.expr, None);
                }
                self.err(
                    "HAPL_TYPE_NOT_CALLABLE",
                    format!("{} is not callable", self.type_name(&ct)),
                    span,
                );
                Type::Error
            }
        }
    }

    fn check_variant_call(
        &mut self,
        expr: &Expr,
        def_id: usize,
        variant: Symbol,
        args: &[CallArg],
        span: Span,
    ) -> Type {
        let def = match self.defs.get(def_id) {
            Some(d) => d.clone(),
            None => return Type::Error,
        };
        let variants = match def.enum_variants() {
            Some(v) => v.clone(),
            None => return Type::Error,
        };
        let Some((_, payload)) = variants.iter().find(|(n, _)| n == &variant) else {
            self.err(
                "HAPL_TYPE_UNKNOWN_VARIANT",
                format!(
                    "type '{}' has no variant '{}'",
                    self.name(def.name),
                    self.name(variant)
                ),
                span,
            );
            for a in args {
                self.check_expr(&a.expr, None);
            }
            return Type::Error;
        };
        let mut map = HashMap::new();
        let mut fresh_args = Vec::new();
        for p in &def.params {
            let v = self.fresh_var();
            map.insert(*p, v.clone());
            fresh_args.push(v);
        }
        let ret = Type::Nominal(def_id, fresh_args);
        let payload_tys: Vec<Type> = match payload {
            Payload::Unit => Vec::new(),
            Payload::Tuple(ts) => ts.clone(),
            Payload::Struct(fs) => fs.iter().map(|(_, t)| t.clone()).collect(),
        };
        if payload_tys.len() != args.len() {
            self.err(
                "HAPL_TYPE_ARG_COUNT",
                format!(
                    "variant '{}' expects {} argument(s), found {}",
                    self.name(variant),
                    payload_tys.len(),
                    args.len()
                ),
                expr.span,
            );
        }
        for (i, a) in args.iter().enumerate() {
            let exp = payload_tys.get(i).map(|t| t.substitute_params(&map));
            let t = self.check_expr(&a.expr, exp.clone());
            if let Some(e) = exp {
                self.unify_ctx(&e, &t, a.expr.span, "variant payload type");
            }
        }
        ret
    }

    fn check_method_call(
        &mut self,
        expr: &Expr,
        base_ty: Type,
        name: Symbol,
        name_span: Span,
        args: &[CallArg],
        _expected: Option<Type>,
    ) -> Option<Type> {
        let base_pruned = self.prune(&base_ty);
        let mname = self.name(name);
        // Interface bound method on a type parameter: x.compare(best)
        if let Type::Param(p) = &base_pruned {
            if let Some((iface_sym, bound_args)) = self.current_bounds.get(p).cloned() {
                if let Some(&iface_id) = self.def_by_name.get(&iface_sym) {
                    if let Some(NominalKind::Interface { methods }) =
                        self.defs.get(iface_id).map(|d| &d.kind)
                    {
                        for (mn, mty) in methods.clone() {
                            if mn == name {
                                if let Type::Fn(params, ret) = &mty {
                                    if params.is_empty() {
                                        self.err(
                                            "HAPL_TYPE_BAD_METHOD_SIG",
                                            format!(
                                                "interface method '{}' has no receiver parameter",
                                                mname
                                            ),
                                            name_span,
                                        );
                                        return Some(Type::Error);
                                    }
                                    let subst = params[0].substitute_params(&HashMap::from([(
                                        *p,
                                        base_pruned.clone(),
                                    )]));
                                    let _ = subst;
                                    // remaining params are the explicit args
                                    if params.len() - 1 != args.len() {
                                        self.err("HAPL_TYPE_ARG_COUNT", format!("method '{}' expects {} argument(s) besides the receiver, found {}", mname, params.len() - 1, args.len()), expr.span);
                                    }
                                    let mut map = HashMap::new();
                                    map.insert(*p, base_pruned.clone());
                                    if let Some(iface_def) = self.defs.get(iface_id) {
                                        for (iparam, barg) in
                                            iface_def.params.iter().zip(bound_args.iter())
                                        {
                                            let substituted = barg.substitute_params(
                                                &HashMap::from([(*p, base_pruned.clone())]),
                                            );
                                            map.insert(*iparam, substituted);
                                        }
                                    }
                                    for (i, a) in args.iter().enumerate() {
                                        let exp =
                                            params.get(i + 1).map(|t| t.substitute_params(&map));
                                        let t = self.check_expr(&a.expr, exp.clone());
                                        if let Some(e) = exp {
                                            self.unify_ctx(
                                                &e,
                                                &t,
                                                a.expr.span,
                                                "method argument type",
                                            );
                                        }
                                    }
                                    return Some(ret.substitute_params(&map));
                                }
                            }
                        }
                    }
                }
            }
            // unknown method on type param
            for a in args {
                self.check_expr(&a.expr, None);
            }
            self.err(
                "HAPL_TYPE_UNKNOWN_METHOD",
                format!(
                    "type parameter '{}' has no method '{}' (no bound provides it)",
                    self.name(*p),
                    mname
                ),
                name_span,
            );
            return Some(Type::Error);
        }
        // Builtin methods by base category
        // Concrete nominal method implementations (declared with the type).
        if let Type::Nominal(def_id, def_args) = &base_pruned {
            if let Some(mi) = self
                .method_impls
                .iter()
                .find(|m| m.def_id == *def_id && m.name == name)
                .cloned()
            {
                if let Type::Fn(params, ret) = &mi.sig {
                    let subst = self.def_param_subst(*def_id, def_args);
                    if params.is_empty() {
                        self.err(
                            "HAPL_TYPE_BAD_METHOD_SIG",
                            format!("method '{}' has no receiver parameter", mname),
                            name_span,
                        );
                        return Some(Type::Error);
                    }
                    let recv = strip_inout(params[0].substitute_params(&subst));
                    self.unify_ctx(&recv, &base_pruned, name_span, "method receiver type");
                    if params.len() - 1 != args.len() {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!(
                                "method '{}' expects {} argument(s) besides the receiver, found {}",
                                mname,
                                params.len() - 1,
                                args.len()
                            ),
                            expr.span,
                        );
                    }
                    for (i, a) in args.iter().enumerate() {
                        let exp = params
                            .get(i + 1)
                            .map(|t| strip_inout(t.substitute_params(&subst)));
                        let at = self.check_expr(&a.expr, exp.clone());
                        if let Some(e) = exp {
                            self.unify_ctx(&e, &at, a.expr.span, "method argument type");
                        }
                    }
                    return Some(ret.substitute_params(&subst));
                }
            }
        }
        let is_str = matches!(base_pruned, Type::Str);
        let is_int = matches!(base_pruned, Type::Int(_));
        let is_float = matches!(base_pruned, Type::Float(_));
        let is_bool = matches!(base_pruned, Type::Bool);
        let is_char = matches!(base_pruned, Type::Char);
        match mname.as_str() {
            "to_string" if is_int || is_float || is_bool || is_char || is_str => {
                self.check_no_args(expr, args, &mname);
                Some(Type::Str)
            }
            "to_upper" | "to_lower" if is_str => {
                self.check_no_args(expr, args, &mname);
                Some(Type::Str)
            }
            "to_cstring" if is_str => {
                self.check_no_args(expr, args, &mname);
                Some(Type::Nominal(self.cstring_def, Vec::new()))
            }
            "to_bytes" if is_str => {
                self.check_no_args(expr, args, &mname);
                Some(Type::Slice(Box::new(Type::Int(IntKind::U8))))
            }
            "push" => {
                let is_vec =
                    matches!(&base_pruned, Type::Nominal(id, _) if self.def_name_is(*id, "Vec"));
                if is_vec {
                    let elem = match &base_pruned {
                        Type::Nominal(_, a) if !a.is_empty() => a[0].clone(),
                        _ => Type::Error,
                    };
                    if args.len() != 1 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!("'push' expects 1 argument, found {}", args.len()),
                            expr.span,
                        );
                    }
                    for a in args {
                        let t = self.check_expr(&a.expr, Some(elem.clone()));
                        self.unify_ctx(&elem, &t, a.expr.span, "push argument type");
                    }
                    return Some(Type::Void);
                }
                None
            }
            "pop" => {
                let is_vec =
                    matches!(&base_pruned, Type::Nominal(id, _) if self.def_name_is(*id, "Vec"));
                if is_vec {
                    self.check_no_args(expr, args, &mname);
                    let elem = match &base_pruned {
                        Type::Nominal(_, a) if !a.is_empty() => a[0].clone(),
                        _ => Type::Error,
                    };
                    return Some(Type::Nominal(self.optional_def, vec![elem]));
                }
                None
            }
            "compare" if is_int || is_float || is_bool || is_char || is_str => {
                if args.len() != 1 {
                    self.err(
                        "HAPL_TYPE_ARG_COUNT",
                        format!("'compare' expects 1 argument, found {}", args.len()),
                        expr.span,
                    );
                }
                for a in args {
                    let t = self.check_expr(&a.expr, Some(base_pruned.clone()));
                    let bt2 = base_pruned.clone();
                    self.unify_ctx(&bt2, &t, a.expr.span, "compare argument type");
                }
                let ord_id = self.def_by_name.values().copied().find(|id| {
                    self.defs
                        .get(*id)
                        .map(|d| self.name(d.name) == "Ordering")
                        .unwrap_or(false)
                });
                match ord_id {
                    Some(id) => Some(Type::Nominal(id, Vec::new())),
                    None => Some(Type::Error),
                }
            }
            "get" => {
                let elem = match &base_pruned {
                    Type::Slice(e) | Type::Array(e, _) => Some((**e).clone()),
                    Type::Nominal(id, a) if self.def_name_is(*id, "Vec") && !a.is_empty() => {
                        Some(a[0].clone())
                    }
                    _ => None,
                };
                if let Some(elem) = elem {
                    if args.len() != 1 {
                        self.err(
                            "HAPL_TYPE_ARG_COUNT",
                            format!("'get' expects 1 argument, found {}", args.len()),
                            expr.span,
                        );
                    }
                    for a in args {
                        let t = self.check_expr(&a.expr, Some(Type::usize_ty()));
                        self.unify_ctx(&Type::usize_ty(), &t, a.expr.span, "index type");
                    }
                    return Some(Type::Nominal(self.optional_def, vec![elem]));
                }
                None
            }
            _ => None,
        }
    }

    fn check_no_args(&mut self, expr: &Expr, args: &[CallArg], mname: &str) {
        if !args.is_empty() {
            self.err(
                "HAPL_TYPE_ARG_COUNT",
                format!(
                    "method '{mname}' expects no arguments, found {}",
                    args.len()
                ),
                expr.span,
            );
        }
        for a in args {
            self.check_expr(&a.expr, None);
        }
    }

    fn member_type(&mut self, base_ty: &Type, name: Symbol, name_span: Span) -> Type {
        let bt = self.prune(base_ty);
        match &bt {
            Type::Error => Type::Error,
            Type::Nominal(id, args) => {
                let def = match self.defs.get(*id) {
                    Some(d) => d.clone(),
                    None => return Type::Error,
                };
                if self.name(name) == "raw"
                    && def.module_file != self.current_module
                    && matches!(def.kind, NominalKind::Opaque { .. } | NominalKind::Imported)
                {
                    self.err(
                        "HAPL_TYPE_RAW_PRIVATE",
                        format!(
                            "'.raw' of '{}' is private to its defining module",
                            self.name(def.name)
                        ),
                        name_span,
                    );
                    return Type::Error;
                }
                match &def.kind {
                    NominalKind::Struct { fields } => {
                        let subst = self.def_param_subst(*id, args);
                        match fields.iter().find(|(n, _)| n == &name) {
                            Some((_, ft)) => ft.substitute_params(&subst),
                            None => {
                                self.err(
                                    "HAPL_TYPE_UNKNOWN_FIELD",
                                    format!(
                                        "type '{}' has no field '{}'",
                                        self.name(def.name),
                                        self.name(name)
                                    ),
                                    name_span,
                                );
                                Type::Error
                            }
                        }
                    }
                    NominalKind::Opaque { repr, .. } => {
                        if self.name(name) == "raw" {
                            if def.module_file != self.current_module {
                                self.err(
                                    "HAPL_TYPE_RAW_PRIVATE",
                                    format!(
                                        "'.raw' of '{}' is private to its defining module",
                                        self.name(def.name)
                                    ),
                                    name_span,
                                );
                                return Type::Error;
                            }
                            let subst = self.def_param_subst(*id, args);
                            return repr.substitute_params(&subst);
                        }
                        self.err(
                            "HAPL_TYPE_UNKNOWN_MEMBER",
                            format!(
                                "opaque type '{}' has no member '{}' outside its operator table",
                                self.name(def.name),
                                self.name(name)
                            ),
                            name_span,
                        );
                        Type::Error
                    }
                    NominalKind::Enum { .. } | NominalKind::BuiltinEnum { .. } => {
                        self.err("HAPL_TYPE_UNKNOWN_MEMBER", format!("'{}' accessed on enum type '{}' is not a value (expected a variant)", self.name(name), self.name(def.name)), name_span);
                        Type::Error
                    }
                    NominalKind::Interface { .. } | NominalKind::Imported => {
                        if self.name(name) == "length" && self.def_name_is(*id, "Vec") {
                            return Type::usize_ty();
                        }
                        self.err(
                            "HAPL_TYPE_UNKNOWN_MEMBER",
                            format!(
                                "type '{}' has no member '{}'",
                                self.name(def.name),
                                self.name(name)
                            ),
                            name_span,
                        );
                        Type::Error
                    }
                }
            }
            Type::Slice(elem) => match self.name(name).as_str() {
                "length" => Type::usize_ty(),
                "ptr" => Type::Ptr {
                    mutable: false,
                    inner: elem.clone(),
                },
                _ => {
                    self.err(
                        "HAPL_TYPE_UNKNOWN_MEMBER",
                        format!("slice has no member '{}'", self.name(name)),
                        name_span,
                    );
                    Type::Error
                }
            },
            Type::Array(_, _) | Type::Str => {
                if self.name(name) == "length" {
                    Type::usize_ty()
                } else {
                    self.err(
                        "HAPL_TYPE_UNKNOWN_MEMBER",
                        format!(
                            "type {} has no member '{}'",
                            self.type_name(&bt),
                            self.name(name)
                        ),
                        name_span,
                    );
                    Type::Error
                }
            }
            Type::Tuple(elems) => {
                let n = self.name(name);
                match n.parse::<usize>() {
                    Ok(idx) if idx < elems.len() => elems[idx].clone(),
                    _ => {
                        self.err(
                            "HAPL_TYPE_UNKNOWN_MEMBER",
                            format!("tuple has no component '{}'", n),
                            name_span,
                        );
                        Type::Error
                    }
                }
            }
            Type::Ptr { inner, .. } => {
                if self.unsafe_depth == 0 {
                    self.err(
                        "HAPL_TYPE_UNSAFE_REQUIRED",
                        "dereferencing a raw pointer requires an 'unsafe' block",
                        name_span,
                    );
                    return Type::Error;
                }
                self.member_type(inner, name, name_span)
            }
            _ => {
                self.err(
                    "HAPL_TYPE_UNKNOWN_MEMBER",
                    format!(
                        "type {} has no member '{}'",
                        self.type_name(&bt),
                        self.name(name)
                    ),
                    name_span,
                );
                Type::Error
            }
        }
    }

    fn check_member(&mut self, expr: &Expr, base: &Expr, name: Symbol, name_span: Span) -> Type {
        // Type.Variant (unit) construction and Type.make as values
        if let ExprKind::Ident(tsym) = &base.kind {
            if self.lookup_local(*tsym).is_none() {
                if let Some(def_id) = self.def_by_name.get(tsym).copied() {
                    if let Some(variants) = self
                        .defs
                        .get(def_id)
                        .and_then(|d| d.enum_variants().cloned())
                    {
                        for (vname, payload) in &variants {
                            if *vname == name {
                                return match payload {
                                    Payload::Unit => {
                                        let def = self.defs[def_id].clone();
                                        let mut args = Vec::new();
                                        for _ in &def.params {
                                            args.push(self.fresh_var());
                                        }
                                        Type::Nominal(def_id, args)
                                    }
                                    _ => {
                                        self.err(
                                            "HAPL_TYPE_VARIANT_NEEDS_ARGS",
                                            format!(
                                                "variant '{}' requires arguments (use '{}({})')",
                                                self.name(name),
                                                self.name(*tsym),
                                                "…"
                                            ),
                                            name_span,
                                        );
                                        Type::Error
                                    }
                                };
                            }
                        }
                        self.err(
                            "HAPL_TYPE_UNKNOWN_VARIANT",
                            format!(
                                "type '{}' has no variant '{}'",
                                self.name(*tsym),
                                self.name(name)
                            ),
                            name_span,
                        );
                        return Type::Error;
                    }
                }
            }
        }
        let bt = self.check_expr(base, None);
        let _ = expr;
        self.member_type(&bt, name, name_span)
    }

    fn check_construct(
        &mut self,
        expr: &Expr,
        type_name: Symbol,
        type_span: Span,
        fields: &[FieldInit],
        _expected: Option<Type>,
    ) -> Type {
        let Some(def_id) = self.def_by_name.get(&type_name).copied() else {
            for f in fields {
                self.check_expr(&f.value, None);
            }
            return Type::Error;
        };
        let def = self.defs[def_id].clone();
        let def_fields = match &def.kind {
            NominalKind::Struct { fields } => fields.clone(),
            _ => {
                self.err(
                    "HAPL_TYPE_CONSTRUCT_NON_STRUCT",
                    format!(
                        "'{} which {{…}}' requires a struct type, found '{}'",
                        self.name(type_name),
                        self.name(def.name)
                    ),
                    type_span,
                );
                for f in fields {
                    self.check_expr(&f.value, None);
                }
                return Type::Error;
            }
        };
        // fresh instantiation for generic structs
        let mut map = HashMap::new();
        let mut fresh_args = Vec::new();
        for p in &def.params {
            let v = self.fresh_var();
            map.insert(*p, v.clone());
            fresh_args.push(v);
        }
        let mut seen: HashSet<Symbol> = HashSet::new();
        for f in fields {
            match def_fields.iter().find(|(n, _)| n == &f.name) {
                Some((_, ft)) => {
                    if !seen.insert(f.name) {
                        self.err(
                            "HAPL_TYPE_DUPLICATE_FIELD",
                            format!("field '{}' initialized twice", self.name(f.name)),
                            f.name_span,
                        );
                    }
                    let exp = ft.substitute_params(&map);
                    let t = self.check_expr(&f.value, Some(exp.clone()));
                    self.unify_ctx(&exp, &t, f.value.span, "field type");
                }
                None => {
                    self.err(
                        "HAPL_TYPE_UNKNOWN_FIELD",
                        format!(
                            "type '{}' has no field '{}'",
                            self.name(type_name),
                            self.name(f.name)
                        ),
                        f.name_span,
                    );
                    self.check_expr(&f.value, None);
                }
            }
        }
        for (fname, _) in &def_fields {
            if !seen.contains(fname) {
                self.err("HAPL_TYPE_MISSING_FIELD", format!("construction of '{}' is missing field '{}' (use 'which' for exhaustive construction)", self.name(type_name), self.name(*fname)), type_span);
            }
        }
        let _ = expr;
        Type::Nominal(def_id, fresh_args)
    }

    fn lookup_operator(
        &mut self,
        def_id: usize,
        op: &str,
        arg_tys: &[Type],
        def_args: &[Type],
    ) -> Option<(Vec<Type>, Type)> {
        let subst = self.def_param_subst(def_id, def_args);
        let candidates: Vec<(Vec<Type>, Type)> = self
            .runtime_ops
            .iter()
            .filter(|o| o.owner == def_id && o.op == op && o.params.len() == arg_tys.len())
            .map(|o| {
                (
                    o.params
                        .iter()
                        .map(|p| p.substitute_params(&subst))
                        .collect(),
                    o.ret.substitute_params(&subst),
                )
            })
            .collect();
        // Prefer an exact param match (after pruning); fall back to first
        // candidate whose params unify (checking happens at the call site
        // via expected types in most cases).
        for (ps, ret) in &candidates {
            let mut exact = ps.len() == arg_tys.len();
            for (p, a) in ps.iter().zip(arg_tys.iter()) {
                if self.prune(p) != self.prune(a) {
                    exact = false;
                }
            }
            if exact {
                return Some((ps.clone(), ret.clone()));
            }
        }
        candidates.into_iter().next()
    }

    fn check_binop_types(&mut self, op: BinOp, lt: Type, rt: Type, span: Span) -> Type {
        let lt = self.prune(&lt);
        let rt = self.prune(&rt);
        // Nominal operator table first
        if let Type::Nominal(def_id, def_args) = &lt {
            let op_str = binop_spelling(op);
            if let Some((params, ret)) =
                self.lookup_operator(*def_id, op_str, &[lt.clone(), rt.clone()], def_args)
            {
                for (pt, at) in params.iter().zip([lt.clone(), rt.clone()].iter()) {
                    self.unify_ctx(pt, at, span, "operator operand");
                }
                return ret;
            }
            if matches!(op, BinOp::Eq | BinOp::NotEq) {
                // equality only if declared (table above); otherwise error below
            } else {
                self.err(
                    "HAPL_TYPE_UNKNOWN_OPERATOR",
                    format!("operator '{op_str}' is not defined for type {} (not in its operator table)", self.type_name(&lt)),
                    span,
                );
                return Type::Error;
            }
        }
        match op {
            BinOp::And | BinOp::Or => {
                self.unify_ctx(&Type::Bool, &lt, span, "logical operand");
                self.unify_ctx(&Type::Bool, &rt, span, "logical operand");
                Type::Bool
            }
            BinOp::Eq | BinOp::NotEq => {
                let l = lt.clone();
                self.unify_ctx(&l, &rt, span, "equality operands");
                Type::Bool
            }
            BinOp::Lt | BinOp::LtEq | BinOp::Gt | BinOp::GtEq => {
                if lt.is_numeric() || matches!(lt, Type::Var(_) | Type::Str | Type::Char) {
                    let l = lt.clone();
                    self.unify_ctx(&l, &rt, span, "comparison operands");
                    Type::Bool
                } else if matches!(lt, Type::Error) {
                    Type::Bool
                } else {
                    self.err(
                        "HAPL_TYPE_BAD_COMPARISON",
                        format!("type {} is not ordered", self.type_name(&lt)),
                        span,
                    );
                    Type::Bool
                }
            }
            BinOp::Add | BinOp::Sub | BinOp::Mul | BinOp::Div | BinOp::Mod => {
                if matches!(lt, Type::Str) && matches!(rt, Type::Str) && op == BinOp::Add {
                    return Type::Str;
                }
                if matches!(lt, Type::Ptr { .. }) || matches!(rt, Type::Ptr { .. }) {
                    if self.unsafe_depth == 0 {
                        self.err(
                            "HAPL_TYPE_UNSAFE_REQUIRED",
                            "pointer arithmetic requires an 'unsafe' block",
                            span,
                        );
                        return Type::Error;
                    }
                    let ptr_l = matches!(lt, Type::Ptr { .. });
                    let ptr_r = matches!(rt, Type::Ptr { .. });
                    if ptr_l && ptr_r {
                        if op == BinOp::Sub {
                            return Type::Int(IntKind::I64);
                        }
                        self.err(
                            "HAPL_TYPE_BAD_POINTER_OPERAND",
                            "cannot add two raw pointers",
                            span,
                        );
                        return Type::Error;
                    }
                    if matches!(op, BinOp::Mul | BinOp::Div | BinOp::Mod) {
                        self.err(
                            "HAPL_TYPE_BAD_POINTER_OPERAND",
                            "pointer arithmetic supports only + and - with an integer",
                            span,
                        );
                        return Type::Error;
                    }
                    let (pty, oty) = if ptr_l {
                        (lt.clone(), rt.clone())
                    } else {
                        (rt.clone(), lt.clone())
                    };
                    let op_pruned = self.prune(&oty);
                    if !(op_pruned.is_numeric() || matches!(op_pruned, Type::Var(_) | Type::Error))
                    {
                        self.err(
                            "HAPL_TYPE_BAD_POINTER_OPERAND",
                            "pointer arithmetic requires an integer operand",
                            span,
                        );
                        return Type::Error;
                    }
                    return self.prune(&pty);
                }
                if lt.is_numeric() || matches!(lt, Type::Var(_)) || matches!(lt, Type::Error) {
                    let l = lt.clone();
                    self.unify_ctx(&l, &rt, span, "arithmetic operands");
                    // numeric var default handled at boundaries; constrain:
                    if matches!(self.prune(&lt), Type::Var(_)) {
                        let v = self.fresh_numeric_var();
                        let l2 = lt.clone();
                        self.unify_ctx(&l2, &v, span, "arithmetic operands");
                    }
                    self.prune(&lt)
                } else {
                    self.err(
                        "HAPL_TYPE_BAD_ARITHMETIC",
                        format!(
                            "arithmetic operator cannot be applied to {} and {}",
                            self.type_name(&lt),
                            self.type_name(&rt)
                        ),
                        span,
                    );
                    Type::Error
                }
            }
            BinOp::Pipe => unreachable!("pipe handled in check_pipe"),
        }
    }

    fn check_pipe(&mut self, expr: &Expr, left: &Expr, right: &Expr) -> Type {
        // x |> f  ≡ f(x) ;  x |> f(a) ≡ f(x, a)
        let lt = self.check_expr(left, None);
        if let ExprKind::Call { callee, args } = &right.kind {
            let ct = self.check_expr(callee, None);
            let ct = self.prune(&ct);
            if let Type::Fn(params, ret) = &ct {
                if params.is_empty() {
                    self.err(
                        "HAPL_TYPE_ARG_COUNT",
                        "piped function expects at least the piped argument",
                        expr.span,
                    );
                }
                let exp0 = params.first().map(|p| strip_inout(p.clone()));
                if let Some(e0) = &exp0 {
                    self.unify_ctx(e0, &lt, left.span, "piped argument type");
                }
                for (i, a) in args.iter().enumerate() {
                    let exp = params.get(i + 1).map(|p| strip_inout(p.clone()));
                    let t = self.check_expr(&a.expr, exp.clone());
                    if let Some(e) = exp {
                        self.unify_ctx(&e, &t, a.expr.span, "pipe argument type");
                    }
                }
                return (**ret).clone();
            }
            self.err(
                "HAPL_TYPE_NOT_CALLABLE",
                format!("{} is not callable in pipe", self.type_name(&ct)),
                right.span,
            );
            return Type::Error;
        }
        let ct_raw = self.check_expr(right, None);
        let ct = self.prune(&ct_raw);
        match &ct {
            Type::Fn(params, ret) => {
                if params.len() != 1 {
                    self.err(
                        "HAPL_TYPE_ARG_COUNT",
                        format!(
                            "piped function must take exactly 1 argument here, it takes {}",
                            params.len()
                        ),
                        expr.span,
                    );
                }
                if let Some(p0) = params.first() {
                    let e0 = strip_inout(p0.clone());
                    self.unify_ctx(&e0, &lt, left.span, "piped argument type");
                }
                (**ret).clone()
            }
            Type::Error => Type::Error,
            _ => {
                self.err(
                    "HAPL_TYPE_NOT_CALLABLE",
                    format!("{} is not callable in pipe", self.type_name(&ct)),
                    right.span,
                );
                Type::Error
            }
        }
    }

    fn check_exhaustiveness(&mut self, scrut: &Type, arms: &[MatchArm], span: Span) {
        let scrut = self.prune(scrut);
        // wildcard / binder covers everything
        for arm in arms {
            if arm.guard.is_none() {
                match &arm.pattern.kind {
                    PatternKind::Wildcard | PatternKind::Binder(_) => return,
                    _ => {}
                }
            }
        }
        match &scrut {
            Type::Nominal(id, _) => {
                let Some(variants) = self.defs.get(*id).and_then(|d| d.enum_variants().cloned())
                else {
                    return;
                };
                let mut covered: HashSet<Symbol> = HashSet::new();
                for arm in arms {
                    if arm.guard.is_some() {
                        continue;
                    }
                    collect_covered(&arm.pattern, &mut covered);
                }
                let missing: Vec<String> = variants
                    .iter()
                    .filter(|(n, _)| !covered.contains(n))
                    .map(|(n, _)| self.name(*n))
                    .collect();
                if !missing.is_empty() {
                    self.err(
                        "HAPL_TYPE_NONEXHAUSTIVE_MATCH",
                        format!(
                            "non-exhaustive match on {}: missing {}",
                            self.type_name(&scrut),
                            missing.join(", ")
                        ),
                        span,
                    );
                }
            }
            Type::Bool => {
                let mut t = false;
                let mut f = false;
                for arm in arms {
                    if arm.guard.is_some() {
                        continue;
                    }
                    match &arm.pattern.kind {
                        PatternKind::BoolLit(true) => t = true,
                        PatternKind::BoolLit(false) => f = true,
                        PatternKind::Or(ps) => {
                            for p in ps {
                                if let PatternKind::BoolLit(true) = p.kind {
                                    t = true;
                                }
                                if let PatternKind::BoolLit(false) = p.kind {
                                    f = true;
                                }
                            }
                        }
                        _ => {}
                    }
                }
                if !(t && f) {
                    self.err(
                        "HAPL_TYPE_NONEXHAUSTIVE_MATCH",
                        format!(
                            "non-exhaustive match on Bool: missing {}",
                            if !t { "true" } else { "false" }
                        ),
                        span,
                    );
                }
            }
            _ => {}
        }
    }
}

fn collect_covered(pat: &Pattern, covered: &mut HashSet<Symbol>) {
    match &pat.kind {
        PatternKind::Variant { name, .. } | PatternKind::StructVariant { name, .. } => {
            covered.insert(*name);
        }
        PatternKind::Or(ps) => {
            for p in ps {
                collect_covered(p, covered);
            }
        }
        _ => {}
    }
}

fn strip_inout(t: Type) -> Type {
    match t {
        Type::Inout(inner) => *inner,
        other => other,
    }
}

fn binop_spelling(op: BinOp) -> &'static str {
    match op {
        BinOp::Add => "+",
        BinOp::Sub => "-",
        BinOp::Mul => "*",
        BinOp::Div => "/",
        BinOp::Mod => "%",
        BinOp::Eq => "==",
        BinOp::NotEq => "!=",
        BinOp::Lt => "<",
        BinOp::LtEq => "<=",
        BinOp::Gt => ">",
        BinOp::GtEq => ">=",
        BinOp::And => "&&",
        BinOp::Or => "||",
        BinOp::Pipe => "|>",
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

/// Pre-intern the special names the checker needs (shared interner).
pub fn special_symbols(interner: &mut Interner) -> Specials {
    Specials {
        result: interner.intern("Result"),
        optional: interner.intern("Optional"),
        ordering: interner.intern("Ordering"),
        validation_error: interner.intern("ValidationError"),
        cstring: interner.intern("CString"),
        vec: interner.intern("Vec"),
        t: interner.intern("T"),
        e: interner.intern("E"),
        ok: interner.intern("Ok"),
        err_v: interner.intern("Err"),
        some: interner.intern("Some"),
        none: interner.intern("None"),
        less: interner.intern("Less"),
        equal: interner.intern("Equal"),
        greater: interner.intern("Greater"),
    }
}

pub fn typecheck(program: &Program, interner: &Interner, specials: &Specials) -> CheckOutput {
    let mut checker = Checker::new(interner);
    checker.check_program(program, specials);
    // Final pruning: later unifications may have bound variables that were
    // still open when individual expressions were recorded. Default any
    // remaining numeric inference vars (literal positions) to Int64/Float64,
    // mirroring declaration-boundary defaulting.
    let dummy = Span {
        file: crate::span::FileId(0),
        start: 0,
        end: 0,
    };
    let ids: Vec<ExprId> = checker.expr_types.keys().copied().collect();
    for id in ids {
        if let Some(t) = checker.expr_types.get(&id).cloned() {
            checker.default_unresolved(dummy, &t);
        }
    }
    let ids: Vec<ExprId> = checker.expr_types.keys().copied().collect();
    for id in ids {
        if let Some(t) = checker.expr_types.get(&id).cloned() {
            let pruned = checker.prune(&t);
            checker.expr_types.insert(id, pruned);
        }
    }
    let type_names: HashMap<ExprId, String> = checker
        .expr_types
        .iter()
        .map(|(id, ty)| (*id, checker.type_name(ty)))
        .collect();
    CheckOutput {
        diagnostics: checker.diagnostics,
        expr_types: checker.expr_types,
        type_names,
        defs: checker.defs.clone(),
        values: checker.values.clone(),
        methods: checker.method_impls.clone(),
    }
}

fn contains_param_or_var(ty: &Type) -> bool {
    match ty {
        Type::Param(_) | Type::Var(_) => true,
        Type::Nominal(_, args) => args.iter().any(contains_param_or_var),
        Type::Fn(ps, r) => ps.iter().any(contains_param_or_var) || contains_param_or_var(r),
        Type::Tuple(ts) => ts.iter().any(contains_param_or_var),
        Type::Slice(i) | Type::Inout(i) | Type::Ptr { inner: i, .. } => contains_param_or_var(i),
        Type::Array(i, _) => contains_param_or_var(i),
        _ => false,
    }
}
