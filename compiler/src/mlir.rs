//! Mid-level IR (MLIR) lowering: typed AST (HLIR) → C-ready IR (spec §8).
//!
//! MLIR is deliberately close to C but language-neutral enough to target a
//! second backend later: explicit temps for match/if values, checked
//! arithmetic ops (never bare signed ops on unproven values), contract
//! checks as statements, tagged-union enums, fat closures.
//!
//! Honest v1 limitations (each surfaces as `HAPL_BACKEND_UNSUPPORTED`
//! diagnostics rather than wrong code):
//! - Lambdas only in bind/return/call-arg positions that lower through
//!   statement contexts; deeply nested lambda values in arbitrary
//!   expression positions are rejected.
//! - Interface-bound method calls (e.g. `Comparable.compare` on a generic
//!   receiver) have no v1 conformance implementations to call.
//! - `Vec[T]` methods, slice `get`, and imported-stub functions beyond the
//!   intrinsic table (`println`, `print`, `args`) are unsupported.
//! - `with` on a complex base expression duplicates its evaluation.
//! - Drop glue is not emitted (arena allocation; no per-value frees).

use crate::ast::*;
use crate::check::ValueSig;
use crate::contracts::ClauseSite;
use crate::diagnostic::ContractState;
use crate::diagnostic::Diagnostic;
use crate::hlir::TypedProgram;
use crate::interner::{Interner, Symbol};
use crate::span::Span;
use crate::ty::*;
use std::collections::{BTreeMap, HashMap, HashSet};

#[derive(Debug, Clone)]
pub struct MirTypedef {
    pub c_name: String,
    pub kind: MirTypeKind,
}

#[derive(Debug, Clone)]
pub enum MirTypeKind {
    Struct {
        fields: Vec<(String, String)>,
    },
    Enum {
        variants: Vec<(String, Option<String>)>,
    },
    Opaque {
        repr: String,
    },
    Closure {
        params: Vec<String>,
        ret: String,
    },
    Slice {
        elem: String,
    },
    ArrayDef {
        elem: String,
        len: u64,
    },
    TupleDef {
        elems: Vec<String>,
    },
    VecOf {
        elem: String,
    },
}

#[derive(Debug, Clone)]
pub struct MirFn {
    pub module: String,
    pub c_name: String,
    pub params: Vec<(String, String)>,
    pub ret: String,
    pub body: Vec<MirStmt>,
    pub is_extern: bool,
    pub is_pub: bool,
    pub extern_symbol: Option<String>,
    pub comment: String,
}

#[derive(Debug, Clone)]
pub struct MirGlobal {
    pub module: String,
    pub c_name: String,
    pub ty: String,
    pub init: Option<MirExpr>,
    pub thread_local: bool,
}

#[derive(Debug, Default)]
pub struct MirProgram {
    pub typedefs: Vec<MirTypedef>,
    pub functions: Vec<MirFn>,
    pub globals: Vec<MirGlobal>,
    pub init_stmts: Vec<MirStmt>,
    pub static_asserts: Vec<(String, MirExpr, String)>,
    pub has_main: bool,
    pub main_name: String,
    pub modules: Vec<String>,
    pub main_module: Option<String>,
}

#[derive(Debug, Clone)]
pub struct MirExpr {
    pub ty: String,
    pub kind: MirExprKind,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum AtomicKind {
    Load,
    Store,
    Add,
    Cas,
    Fence,
}

#[derive(Debug, Clone)]
pub enum MirExprKind {
    AddrOf(Box<MirExpr>),
    VolatileDeref {
        ptr: Box<MirExpr>,
    },
    WritePtr {
        ptr: Box<MirExpr>,
        val: Box<MirExpr>,
        volatile: bool,
    },
    Asm {
        template: String,
        args: Vec<MirExpr>,
    },
    SizeofType {
        ty: String,
    },
    AlignofType {
        ty: String,
    },
    OffsetofType {
        ty: String,
        field: String,
    },
    Atomic {
        kind: AtomicKind,
        ptr: Option<Box<MirExpr>>,
        val: Option<Box<MirExpr>>,
        expected: Option<Box<MirExpr>>,
        order: String,
    },
    IntLit(String),
    FloatLit(String),
    BoolLit(bool),
    StrLit(String),
    CharLit(u32),
    Var(String),
    ZeroInit,
    CheckedBinOp {
        op: String,
        helper: String,
        left: Box<MirExpr>,
        right: Box<MirExpr>,
    },
    RawBinOp {
        op: String,
        left: Box<MirExpr>,
        right: Box<MirExpr>,
    },
    UnaryOp {
        op: String,
        expr: Box<MirExpr>,
    },
    CallFn {
        name: String,
        args: Vec<MirCallArg>,
    },
    CallValue {
        callee: Box<MirExpr>,
        args: Vec<MirCallArg>,
    },
    Member {
        base: Box<MirExpr>,
        field: String,
    },
    IndexChecked {
        base: Box<MirExpr>,
        index: Box<MirExpr>,
    },
    StructInit {
        c_name: String,
        fields: Vec<(String, MirExpr)>,
    },
    ArrayInit {
        c_name: String,
        elems: Vec<MirExpr>,
    },
    VecLit {
        elems: Vec<MirExpr>,
    },
    EnumInit {
        c_name: String,
        tag: u32,
        payload: Option<Box<MirExpr>>,
    },
    OpaqueInit {
        c_name: String,
        value: Box<MirExpr>,
    },
    ClosureInit {
        fn_name: String,
        closure_ty: String,
        env: Option<Box<MirExpr>>,
    },
    StringConcat {
        parts: Vec<MirExpr>,
    },
    ToString {
        helper: String,
        expr: Box<MirExpr>,
    },
    ToCString {
        expr: Box<MirExpr>,
    },
    Cast {
        expr: Box<MirExpr>,
        to: String,
    },
    Deref {
        expr: Box<MirExpr>,
    },
    CheckExpr {
        cond: Box<MirExpr>,
        value: Box<MirExpr>,
        label: String,
    },
    AllocCopy {
        expr: Box<MirExpr>,
    },
    Ternary {
        cond: Box<MirExpr>,
        then_expr: Box<MirExpr>,
        else_expr: Box<MirExpr>,
    },
}

#[derive(Debug, Clone)]
pub struct MirCallArg {
    pub inout: bool,
    pub expr: MirExpr,
}

#[derive(Debug, Clone)]
pub enum MirStmt {
    Let {
        name: String,
        ty: String,
        init: Option<MirExpr>,
    },
    Assign {
        target: MirExpr,
        value: MirExpr,
    },
    Return(Option<MirExpr>),
    If {
        cond: MirExpr,
        then_body: Vec<MirStmt>,
        else_body: Vec<MirStmt>,
    },
    While {
        cond: MirExpr,
        body: Vec<MirStmt>,
    },
    Break,
    Continue,
    Expr(MirExpr),
    Block(Vec<MirStmt>),
    Check {
        cond: MirExpr,
        label: String,
    },
    Drop {
        target: MirExpr,
        ty: String,
    },
    Match {
        scrut_name: String,
        arms: Vec<MirArm>,
    },
}

#[derive(Debug, Clone)]
pub struct MirArm {
    pub conds: Vec<MirExpr>,
    pub binds: Vec<MirStmt>,
    pub body: Vec<MirStmt>,
}

// ---------------- lowering ----------------

#[derive(Clone)]
enum Place {
    Local(String),
    InoutParam(String),
    EnvField {
        env_var: String,
        field: String,
        env_ty: String,
    },
    Template(Box<MirExpr>),
}

#[derive(Clone)]
struct DropCand {
    sym: Symbol,
    cname: String,
    ty: String,
}

#[derive(Clone)]
struct ScopeVar {
    place: Place,
    ty: Type,
    fresh_owned: bool,
    transferred: bool,
}

struct FnCtx {
    fn_name: String,
    ret_c: String,
    ret_ty: Type,
    bounds: HashMap<Symbol, Symbol>,
    subst: HashMap<Symbol, Type>,
    result_var: Option<String>,
    old_map: HashMap<String, String>, // param name -> snapshot cname
    check_ensures: bool,
}

#[derive(Clone)]
enum WorkItem {
    FnDecl {
        name: Symbol,
        subst: HashMap<Symbol, Type>,
        c_name: String,
    },
    OpImpl {
        def_id: usize,
        op: &'static str,
    },
    MethodImpl {
        def_id: usize,
        name: Symbol,
        subst: HashMap<Symbol, Type>,
        c_name: String,
    },
    BuiltinCompare {
        c_name: String,
        ctype: String,
        ret_c: String,
    },
    Lambda {
        fn_name: String,
        expr: Box<Expr>,
        captures: Vec<(Symbol, Type, Place)>,
        subst: HashMap<Symbol, Type>,
        bounds: HashMap<Symbol, Symbol>,
    },
}

type GenericFnInfo = (BoundList, Type);

pub struct Lowerer<'a> {
    fn_param_escapes: HashMap<Symbol, Vec<bool>>,
    ident_counts: HashMap<Symbol, usize>,
    in_static_assert: bool,
    static_asserts: Vec<(String, MirExpr, String)>,
    suppress_transfer_mark: bool,
    interner: &'a Interner,
    defs: &'a [NominalDef],
    values: HashMap<Symbol, ValueSig>,
    expr_types: &'a HashMap<ExprId, Type>,
    decls_by_name: HashMap<Symbol, &'a Decl>,
    typedefs: BTreeMap<String, MirTypeKind>,
    functions: Vec<MirFn>,
    globals: Vec<MirGlobal>,
    init_stmts: Vec<MirStmt>,
    diagnostics: Vec<Diagnostic>,
    counter: usize,
    fn_sigs: HashMap<String, (Vec<String>, String)>, // cname -> (params, ret)
    generic_fns: HashMap<Symbol, GenericFnInfo>,
    pending_inst: HashSet<String>,
    queue: Vec<WorkItem>,
    scopes: Vec<HashMap<Symbol, ScopeVar>>,
    fn_ctx: Option<FnCtx>,
    site_requires: HashMap<String, Vec<ClauseSite>>, // fn name -> sites
    site_ensures: HashMap<String, Vec<ClauseSite>>,
    site_type_clauses: HashMap<String, Vec<ClauseSite>>, // type name -> sites
    op_impl_fns: HashMap<(usize, &'static str), String>,
    methods: Vec<MethodInfo>,
    module_stems: HashMap<crate::span::FileId, String>,
    current_module: String,
    drop_scopes: Vec<Vec<DropCand>>,
    loop_drop_depths: Vec<usize>,
    has_main: bool,
    main_name: String,
}

pub fn lower_program(
    typed: &TypedProgram,
    interner: &Interner,
    defs: &[NominalDef],
    values: &HashMap<Symbol, ValueSig>,
    sites: &[ClauseSite],
    methods: &[MethodInfo],
    module_stems: &HashMap<crate::span::FileId, String>,
) -> (Option<MirProgram>, Vec<Diagnostic>) {
    let mut lw = Lowerer {
        interner,
        defs,
        values: values.clone(),
        expr_types: &typed.expr_types,
        decls_by_name: HashMap::new(),
        typedefs: BTreeMap::new(),
        functions: Vec::new(),
        globals: Vec::new(),
        init_stmts: Vec::new(),
        diagnostics: Vec::new(),
        counter: 0,
        in_static_assert: false,
        static_asserts: Vec::new(),
        suppress_transfer_mark: false,
        fn_param_escapes: HashMap::new(),
        ident_counts: HashMap::new(),
        fn_sigs: HashMap::new(),
        generic_fns: HashMap::new(),
        pending_inst: HashSet::new(),
        queue: Vec::new(),
        scopes: Vec::new(),
        fn_ctx: None,
        site_requires: HashMap::new(),
        site_ensures: HashMap::new(),
        site_type_clauses: HashMap::new(),
        op_impl_fns: HashMap::new(),
        has_main: false,
        main_name: String::new(),
        methods: methods.to_vec(),
        module_stems: module_stems.clone(),
        current_module: String::new(),
        drop_scopes: Vec::new(),
        loop_drop_depths: Vec::new(),
    };
    for item in &typed.program.items {
        if let Item::Decl(d) = item {
            lw.decls_by_name.insert(d.name, d);
        }
    }
    for s in sites {
        if !s.fn_name.is_empty() {
            if s.kind == "requires" {
                lw.site_requires
                    .entry(s.fn_name.clone())
                    .or_default()
                    .push(s.clone());
            } else if s.kind == "ensures" {
                lw.site_ensures
                    .entry(s.fn_name.clone())
                    .or_default()
                    .push(s.clone());
            }
        }
        if !s.type_name.is_empty() {
            lw.site_type_clauses
                .entry(s.type_name.clone())
                .or_default()
                .push(s.clone());
        }
    }
    lw.run(&typed.program);
    let diags = lw.diagnostics;
    if diags.iter().any(|d| d.has_error()) {
        return (None, diags);
    }
    let mut modules: Vec<String> = Vec::new();
    for f in &lw.functions {
        if !f.module.is_empty() && !modules.contains(&f.module) {
            modules.push(f.module.clone());
        }
    }
    for g in &lw.globals {
        if !g.module.is_empty() && !modules.contains(&g.module) {
            modules.push(g.module.clone());
        }
    }
    let main_module = if lw.has_main {
        lw.functions
            .iter()
            .find(|f| f.c_name == lw.main_name)
            .map(|f| f.module.clone())
            .filter(|m| !m.is_empty())
    } else {
        None
    };
    let prog = MirProgram {
        typedefs: lw
            .typedefs
            .into_iter()
            .map(|(c_name, kind)| MirTypedef { c_name, kind })
            .collect(),
        functions: lw.functions,
        globals: lw.globals,
        init_stmts: lw.init_stmts,
        static_asserts: lw.static_asserts,
        has_main: lw.has_main,
        main_name: lw.main_name,
        modules,
        main_module,
    };
    (Some(prog), diags)
}

fn const_fold_assert(e: MirExpr) -> MirExpr {
    let ty = e.ty.clone();
    let kind = match e.kind {
        MirExprKind::CheckedBinOp {
            op, left, right, ..
        } => MirExprKind::RawBinOp {
            op,
            left: Box::new(const_fold_assert(*left)),
            right: Box::new(const_fold_assert(*right)),
        },
        MirExprKind::RawBinOp { op, left, right } => MirExprKind::RawBinOp {
            op,
            left: Box::new(const_fold_assert(*left)),
            right: Box::new(const_fold_assert(*right)),
        },
        MirExprKind::Cast { expr, to } => MirExprKind::Cast {
            expr: Box::new(const_fold_assert(*expr)),
            to,
        },
        MirExprKind::UnaryOp { op, expr } => MirExprKind::UnaryOp {
            op,
            expr: Box::new(const_fold_assert(*expr)),
        },
        other => other,
    };
    MirExpr { ty, kind }
}

impl<'a> Lowerer<'a> {
    fn name(&self, s: Symbol) -> String {
        self.interner.resolve(s).unwrap_or("<name>").to_string()
    }

    fn err(&mut self, code: &'static str, msg: String, span: Span) {
        self.diagnostics
            .push(Diagnostic::error(code, msg).with_span(span));
    }

    fn unsupported(&mut self, msg: impl Into<String>, span: Span) {
        self.err("HAPL_BACKEND_UNSUPPORTED", msg.into(), span);
    }

    fn fresh(&mut self, prefix: &str) -> String {
        let n = self.counter;
        self.counter += 1;
        format!("{prefix}{n}")
    }

    fn run(&mut self, program: &Program) {
        for item in &program.items {
            if let crate::ast::Item::StaticAssert { expr, message, .. } = item {
                self.in_static_assert = true;
                let lowered = self.lower_value_expr(expr);
                self.in_static_assert = false;
                let folded = const_fold_assert(lowered);
                self.static_asserts
                    .push((self.stem_for(expr.span.file), folded, message.clone()));
            }
        }
        // Register function signatures (non-generic first; generics on demand).
        for item in &program.items {
            let Item::Decl(d) = item else { continue };
            match &d.rhs {
                DeclRhs::Function { sig, .. } => {
                    let name = self.name(d.name);
                    let sig_ty = self.values.get(&d.name).map(|v| v.ty.clone());
                    let generic_params = d.type_params.iter().map(|p| p.name).collect::<Vec<_>>();
                    if generic_params.is_empty() {
                        if let Some(Type::Fn(ps, r)) = &sig_ty {
                            let cname = format!("hapl__{}", sanitize(&name));
                            let mut subst = HashMap::new();
                            let param_tys: Vec<String> =
                                ps.iter().map(|p| self.mt(p, &mut subst)).collect();
                            let ret_c = self.mt(r, &mut subst);
                            self.fn_sigs
                                .insert(cname.clone(), (param_tys, ret_c.clone()));
                            if name == "main" {
                                self.has_main = true;
                                self.main_name = cname.clone();
                            }
                            self.queue.push(WorkItem::FnDecl {
                                name: d.name,
                                subst: HashMap::new(),
                                c_name: cname,
                            });
                        }
                    } else if let Some(fty) = &sig_ty {
                        let gps: BoundList = self
                            .values
                            .get(&d.name)
                            .map(|v| v.generic_params.clone())
                            .unwrap_or_default();
                        self.generic_fns.insert(d.name, (gps, fty.clone()));
                    }
                    let _ = sig;
                }
                DeclRhs::Extern { symbol, sig } => {
                    let _ = sig;
                    let cname = symbol.clone();
                    if !cname.chars().all(|c| c.is_alphanumeric() || c == '_') || cname.is_empty() {
                        self.err(
                            "HAPL_BACKEND_BAD_EXTERN_SYMBOL",
                            format!("extern symbol '{symbol}' is not a valid C identifier"),
                            d.span,
                        );
                        continue;
                    }
                    if let Some(Type::Fn(ps, r)) = self.values.get(&d.name).map(|v| v.ty.clone()) {
                        let mut subst = HashMap::new();
                        let param_tys: Vec<String> =
                            ps.iter().map(|p| self.mt(p, &mut subst)).collect();
                        let ret_c = self.mt(&r, &mut subst);
                        self.fn_sigs.insert(cname.clone(), (param_tys, ret_c));
                    }
                    self.functions.push(MirFn {
                        is_pub: false,
                        module: self.stem_for(d.span.file),
                        c_name: cname.clone(),
                        params: Vec::new(),
                        ret: String::new(),
                        body: Vec::new(),
                        is_extern: true,
                        extern_symbol: Some(cname.clone()),
                        comment: format!("extern {}", self.name(d.name)),
                    });
                    // store sig params for emitter via fn_sigs (params filled there)
                    if let Some((ps, ret)) = self.fn_sigs.get(&cname).cloned() {
                        if let Some(f) = self
                            .functions
                            .iter_mut()
                            .find(|f| f.c_name == cname && f.is_extern)
                        {
                            f.params = ps
                                .iter()
                                .enumerate()
                                .map(|(i, t)| (format!("a{i}"), t.clone()))
                                .collect();
                            f.ret = ret;
                        }
                    }
                }
                DeclRhs::Value { ty, value } => {
                    let declared = self
                        .values
                        .get(&d.name)
                        .map(|v| v.ty.clone())
                        .unwrap_or(Type::Error);
                    let mut subst = HashMap::new();
                    let ty_c = self.mt(&declared, &mut subst);
                    let _ = ty;
                    let cname = format!("hapl__{}", sanitize(&self.name(d.name)));
                    self.scopes.push(HashMap::new());
                    // value decls may reference earlier globals only (checker-gated order not guaranteed; const-ish inits handled in init fn)
                    let init_expr = self.lower_value_expr(value);
                    self.scopes.pop();
                    let constish = self.is_const_expr(&init_expr);
                    self.globals.push(MirGlobal {
                        thread_local: d.thread_local,
                        module: self.stem_for(d.span.file),
                        c_name: cname.clone(),
                        ty: ty_c.clone(),
                        init: if constish {
                            Some(init_expr.clone())
                        } else {
                            None
                        },
                    });
                    if !constish {
                        {
                            let ie = init_expr.clone();
                            self.init_stmts.push(MirStmt::Assign {
                                target: MirExpr {
                                    ty: ty_c.clone(),
                                    kind: MirExprKind::Var(cname.clone()),
                                },
                                value: ie,
                            });
                        }
                    }
                    self.register_global_name(d.name, cname, declared);
                }
                DeclRhs::Opaque { operators, .. } => {
                    let def_id = self.defs.iter().position(|x| x.name == d.name);
                    if let Some(def_id) = def_id {
                        for op in operators.iter().filter(|o| o.implementation.is_some()) {
                            self.queue.push(WorkItem::OpImpl { def_id, op: op.op });
                        }
                    }
                }
                _ => {}
            }
        }
        for mi in self.methods.clone() {
            let generic = self
                .defs
                .get(mi.def_id)
                .map(|d| !d.params.is_empty())
                .unwrap_or(false);
            if !generic {
                self.queue.push(WorkItem::MethodImpl {
                    def_id: mi.def_id,
                    name: mi.name,
                    subst: HashMap::new(),
                    c_name: format!(
                        "hapl__{}__{}",
                        sanitize(&self.name(self.defs[mi.def_id].name)),
                        sanitize(&self.name(mi.name))
                    ),
                });
            }
        }
        self.fn_param_escapes = param_escape_map(program);
        // Process worklist (instantiations and lambdas append).
        let mut idx = 0;
        while idx < self.queue.len() {
            let item = self.queue[idx].clone();
            idx += 1;
            match item {
                WorkItem::FnDecl {
                    name,
                    subst,
                    c_name,
                } => {
                    self.lower_fn_decl(name, &subst, &c_name);
                }
                WorkItem::OpImpl { def_id, op } => self.lower_op_impl(def_id, op),
                WorkItem::MethodImpl {
                    def_id,
                    name,
                    subst,
                    c_name,
                } => self.lower_method_impl(def_id, name, &subst, &c_name),
                WorkItem::BuiltinCompare {
                    c_name,
                    ctype,
                    ret_c,
                } => self.lower_builtin_compare(&c_name, &ctype, &ret_c),
                WorkItem::Lambda {
                    fn_name,
                    expr,
                    captures,
                    subst,
                    bounds,
                } => {
                    self.lower_lambda_fn(&fn_name, *expr, &captures, &subst, &bounds);
                }
            }
        }
    }

    fn register_global_name(&mut self, _sym: Symbol, _cname: String, _ty: Type) {
        // Globals are resolved by name in lower_value_expr via `values` +
        // decls_by_name; no extra table needed.
    }

    fn is_const_expr(&self, e: &MirExpr) -> bool {
        match &e.kind {
            MirExprKind::IntLit(_)
            | MirExprKind::FloatLit(_)
            | MirExprKind::BoolLit(_)
            | MirExprKind::StrLit(_)
            | MirExprKind::CharLit(_) => true,
            MirExprKind::StructInit { fields, .. } => {
                fields.iter().all(|(_, f)| self.is_const_expr(f))
            }
            MirExprKind::EnumInit { payload, .. } => payload
                .as_ref()
                .map(|p| self.is_const_expr(p))
                .unwrap_or(true),
            MirExprKind::OpaqueInit { value, .. } => self.is_const_expr(value),
            MirExprKind::ArrayInit { elems, .. } => elems.iter().all(|e| self.is_const_expr(e)),
            MirExprKind::Cast { expr, .. } => self.is_const_expr(expr),
            MirExprKind::UnaryOp { expr, .. } => self.is_const_expr(expr),
            _ => false,
        }
    }

    // ---------- type conversion ----------

    fn mt(&mut self, ty: &Type, subst: &mut HashMap<Symbol, Type>) -> String {
        match ty {
            Type::Void | Type::Nothing => "void".into(),
            Type::Bool => "bool".into(),
            Type::Char => "uint32_t".into(),
            Type::Str => "hapl_String".into(),
            Type::Int(k) => int_c_name(*k).into(),
            Type::Float(FloatKind::F32) => "float".into(),
            Type::Float(FloatKind::F64) => "double".into(),
            Type::Param(sym) => {
                if let Some(actual) = subst.get(sym).cloned() {
                    // avoid Param->Param loops: if actual is the same param, fall through
                    if !matches!(&actual, Type::Param(s2) if s2 == sym) {
                        return self.mt(&actual, subst);
                    }
                }
                self.unsupported(
                    format!("unresolved type parameter '{}' in backend", self.name(*sym)),
                    Span {
                        file: crate::span::FileId(0),
                        start: 0,
                        end: 0,
                    },
                );
                "int64_t".into()
            }
            Type::Var(_) => {
                self.unsupported(
                    "inference variable reached backend (ambiguous type)",
                    Span {
                        file: crate::span::FileId(0),
                        start: 0,
                        end: 0,
                    },
                );
                "int64_t".into()
            }
            Type::Error => "int64_t".into(),
            Type::Fn(params, ret) => {
                let mut ps: Vec<String> = vec!["void*".to_string()];
                for p in params {
                    ps.push(self.mt(p, subst));
                }
                let r = self.mt(ret, subst);
                let key = format!("fn({})->{}", ps.join(","), r);
                let cname = format!("hapl__fn_{}", stable_hash(&key));
                if !self.typedefs.contains_key(&cname) {
                    self.typedefs
                        .insert(cname.clone(), MirTypeKind::Closure { params: ps, ret: r });
                }
                cname
            }
            Type::Tuple(elems) => {
                if elems.is_empty() {
                    return "void".into();
                }
                let ets: Vec<String> = elems.iter().map(|t| self.mt_field(t, subst)).collect();
                let cname = format!(
                    "hapl__tuple_{}",
                    ets.iter()
                        .map(|t| sanitize(t))
                        .collect::<Vec<_>>()
                        .join("_")
                );
                if !self.typedefs.contains_key(&cname) {
                    let fields: Vec<(String, String)> = ets
                        .iter()
                        .enumerate()
                        .map(|(i, t)| (format!("f{i}"), t.clone()))
                        .collect();
                    self.typedefs
                        .insert(cname.clone(), MirTypeKind::TupleDef { elems: ets });
                    let _ = fields;
                }
                cname
            }
            Type::Slice(elem) => {
                let et = self.mt(elem, subst);
                let cname = format!("hapl__slice_{}", sanitize(&et));
                if !self.typedefs.contains_key(&cname) {
                    self.typedefs
                        .insert(cname.clone(), MirTypeKind::Slice { elem: et });
                }
                cname
            }
            Type::Array(elem, len) => {
                let et = self.mt(elem, subst);
                match len {
                    Some(n) => {
                        let cname = format!("hapl__array_{}_{}", sanitize(&et), n);
                        if !self.typedefs.contains_key(&cname) {
                            self.typedefs
                                .insert(cname.clone(), MirTypeKind::ArrayDef { elem: et, len: *n });
                        }
                        cname
                    }
                    None => {
                        self.unsupported(
                            "array type with non-constant length",
                            Span {
                                file: crate::span::FileId(0),
                                start: 0,
                                end: 0,
                            },
                        );
                        format!("{}*", et)
                    }
                }
            }
            Type::Inout(inner) => format!("{}*", self.mt(inner, subst)),
            Type::Ptr { mutable, inner } => {
                let it = self.mt(inner, subst);
                if *mutable {
                    format!("{}*", it)
                } else {
                    format!("const {}*", it)
                }
            }
            Type::Nominal(id, args) => self.mt_nominal(*id, args, subst),
        }
    }

    fn mt_field(&mut self, ty: &Type, subst: &mut HashMap<Symbol, Type>) -> String {
        // Void has no C member representation; unit payloads/fields use uint8_t.
        let substituted = ty.substitute_params(subst);
        if matches!(substituted, Type::Void) {
            return "uint8_t".into();
        }
        self.mt(ty, subst)
    }

    fn mt_nominal(
        &mut self,
        id: usize,
        args: &[Type],
        subst: &mut HashMap<Symbol, Type>,
    ) -> String {
        let Some(def) = self.defs.get(id).cloned() else {
            return "int64_t".into();
        };
        let def_name = self.name(def.name);
        // FFI-boundary structs shared with the C runtime (identical layout;
        // the program typedef must be the runtime type name).
        if def_name == "EnvResult" {
            return "hapl_EnvResult".into();
        }
        if def_name == "RawBuffer" {
            return "hapl_RawBuffer".into();
        }
        if def_name == "F64Result" {
            return "hapl_F64Result".into();
        }
        if def_name == "I64Result" {
            return "hapl_I64Result".into();
        }
        // special imported names
        if !def.defined_here && def_name == "CString" {
            return "const char*".into();
        }
        if !def.defined_here && def_name == "Vec" {
            let elem_ty = args.first().cloned().unwrap_or(Type::Error);
            if matches!(elem_ty.substitute_params(subst), Type::Str) {
                return "hapl_VecStr".into();
            }
            let et = self.mt(&elem_ty, subst);
            let cname = format!("hapl_Vec_{}", sanitize(&et));
            if !self.typedefs.contains_key(&cname) {
                self.typedefs
                    .insert(cname.clone(), MirTypeKind::VecOf { elem: et });
            }
            return cname;
        }
        if !def.defined_here && matches!(def.kind, NominalKind::Imported) {
            // Unknown imported nominal: placeholder struct typedef (backend
            // diagnostics will already fire at use sites needing layout).
            let cname = format!("hapl__{}", sanitize(&def_name));
            if !self.typedefs.contains_key(&cname) {
                self.typedefs
                    .insert(cname.clone(), MirTypeKind::Struct { fields: Vec::new() });
            }
            return cname;
        }
        // concrete arg types
        let arg_tys: Vec<Type> = args.iter().map(|a| a.substitute_params(subst)).collect();
        let mut local_subst: HashMap<Symbol, Type> = HashMap::new();
        for (p, a) in def.params.iter().zip(arg_tys.iter()) {
            local_subst.insert(*p, a.clone());
        }
        let suffix = arg_tys
            .iter()
            .map(|a| sanitize(&self.mt(a, subst)))
            .collect::<Vec<_>>()
            .join("__");
        let cname = if suffix.is_empty() {
            format!("hapl__{}", sanitize(&def_name))
        } else {
            format!("hapl__{}__{}", sanitize(&def_name), suffix)
        };
        if self.typedefs.contains_key(&cname) {
            return cname;
        }
        // insert placeholder first to break recursive types
        self.typedefs
            .insert(cname.clone(), MirTypeKind::Struct { fields: Vec::new() });
        let kind = match &def.kind {
            NominalKind::Opaque { repr, .. } => {
                let r = self.mt(repr, &mut local_subst);
                MirTypeKind::Opaque { repr: r }
            }
            NominalKind::Struct { fields } => {
                let fs: Vec<(String, String)> = fields
                    .iter()
                    .map(|(n, t)| {
                        let substituted = t.substitute_params(&local_subst);
                        let base = self.mt_field(&substituted, &mut local_subst);
                        let cty = if contains_nominal(&substituted, id) {
                            format!("{base}*")
                        } else {
                            base
                        };
                        (field_name(&self.name(*n)), cty)
                    })
                    .collect();
                MirTypeKind::Struct { fields: fs }
            }
            NominalKind::Enum { variants } | NominalKind::BuiltinEnum { variants } => {
                let mut vs = Vec::new();
                for (vname, payload) in variants {
                    let vn = self.name(*vname);
                    let payload_ty = match payload {
                        Payload::Unit => None,
                        Payload::Tuple(tys) if tys.len() == 1 => {
                            let substituted = tys[0].substitute_params(&local_subst);
                            let base = self.mt_field(&substituted, &mut local_subst);
                            Some(if contains_nominal(&substituted, id) {
                                format!("{base}*")
                            } else {
                                base
                            })
                        }
                        Payload::Tuple(tys) => {
                            let ets: Vec<String> = tys
                                .iter()
                                .map(|t| {
                                    let substituted = t.substitute_params(&local_subst);
                                    let base = self.mt_field(&substituted, &mut local_subst);
                                    if contains_nominal(&substituted, id) {
                                        format!("{base}*")
                                    } else {
                                        base
                                    }
                                })
                                .collect();
                            let pcname = format!("{}__{}", cname, sanitize(&vn));
                            if !self.typedefs.contains_key(&pcname) {
                                self.typedefs.insert(
                                    pcname.clone(),
                                    MirTypeKind::TupleDef { elems: ets.clone() },
                                );
                            }
                            Some(pcname)
                        }
                        Payload::Struct(fields) => {
                            let pcname = format!("{}__{}", cname, sanitize(&vn));
                            if !self.typedefs.contains_key(&pcname) {
                                let fs: Vec<(String, String)> = fields
                                    .iter()
                                    .map(|(n, t)| {
                                        let substituted = t.substitute_params(&local_subst);
                                        let base = self.mt_field(&substituted, &mut local_subst);
                                        let cty = if contains_nominal(&substituted, id) {
                                            format!("{base}*")
                                        } else {
                                            base
                                        };
                                        (field_name(&self.name(*n)), cty)
                                    })
                                    .collect();
                                self.typedefs
                                    .insert(pcname.clone(), MirTypeKind::Struct { fields: fs });
                            }
                            Some(pcname)
                        }
                    };
                    vs.push((vn, payload_ty));
                }
                MirTypeKind::Enum { variants: vs }
            }
            NominalKind::Interface { .. } => MirTypeKind::Struct { fields: Vec::new() },
            NominalKind::Imported => MirTypeKind::Struct { fields: Vec::new() },
        };
        self.typedefs.insert(cname.clone(), kind);
        cname
    }

    // ---------- function lowering ----------

    fn bounds_of(&self, d: &Decl) -> HashMap<Symbol, Symbol> {
        d.type_params
            .iter()
            .filter_map(|p| {
                p.bound.as_ref().and_then(|b| {
                    if let TypeKind::Named { name, .. } = &b.kind {
                        Some((p.name, *name))
                    } else {
                        None
                    }
                })
            })
            .collect()
    }

    fn stem_for(&self, file: crate::span::FileId) -> String {
        self.module_stems
            .get(&file)
            .cloned()
            .unwrap_or_else(|| "main".to_string())
    }

    fn lower_fn_decl(&mut self, name: Symbol, subst: &HashMap<Symbol, Type>, c_name: &str) {
        let Some(decl) = self.decls_by_name.get(&name).cloned() else {
            return;
        };
        let DeclRhs::Function { sig, body, .. } = &decl.rhs else {
            return;
        };
        {
            let mut counts = HashMap::new();
            count_idents_block(body, &mut counts);
            self.ident_counts = counts;
        }
        let fname = self.name(name);
        let stem_val = self.stem_for(decl.span.file);
        let saved_module = std::mem::replace(&mut self.current_module, stem_val);
        let sig_ty = self
            .values
            .get(&name)
            .map(|v| v.ty.clone())
            .unwrap_or(Type::Error);
        let (param_tys_ast, ret_ty_ast) = match &sig_ty {
            Type::Fn(ps, r) => (ps.clone(), (**r).clone()),
            _ => (Vec::new(), Type::Error),
        };
        let mut subst_c = subst.clone();
        let ret_c = self.mt(&ret_ty_ast, &mut subst_c);
        self.fn_ctx = Some(FnCtx {
            fn_name: fname.clone(),
            ret_c: ret_c.clone(),
            ret_ty: ret_ty_ast.clone(),
            bounds: self.bounds_of(decl),
            subst: subst.clone(),
            result_var: None,
            old_map: HashMap::new(),
            check_ensures: false,
        });
        self.scopes.push(HashMap::new());
        self.push_drop_scope();
        let mut mir_params: Vec<(String, String)> = Vec::new();
        let mut param_cnames: Vec<String> = Vec::new();
        for (p, pty) in sig.params.iter().zip(param_tys_ast.iter()) {
            let cname_p = format!("a_{}", sanitize(&self.name(p.name)));
            let mut s2 = subst.clone();
            let pty_c = self.mt(pty, &mut s2);
            mir_params.push((cname_p.clone(), pty_c));
            param_cnames.push(cname_p.clone());
            let (place, stored_ty) = place_for_param(&cname_p, pty, p.inout);
            self.bind_scope(
                p.name,
                ScopeVar {
                    fresh_owned: false,
                    transferred: false,
                    place,
                    ty: stored_ty,
                },
            );
        }
        let mut stmts: Vec<MirStmt> = Vec::new();
        // requires checks + old snapshots
        let requires = self.site_requires.get(&fname).cloned().unwrap_or_default();
        let ensures_sites = self.site_ensures.get(&fname).cloned().unwrap_or_default();
        let check_ensures = ensures_sites
            .iter()
            .any(|s| s.state != ContractState::Proven);
        if let Some(ctx) = &mut self.fn_ctx {
            ctx.check_ensures = check_ensures;
        }
        // old snapshots for params referenced via old.<name> in ensures to emit
        let mut old_needed: Vec<Symbol> = Vec::new();
        if check_ensures {
            for site in &ensures_sites {
                collect_old_fields(&site.expr, &mut old_needed);
            }
        }
        old_needed.dedup();
        for (param, cname_p) in sig.params.iter().zip(param_cnames.iter()) {
            if old_needed.contains(&param.name) {
                let snap = format!("{cname_p}_old");
                let ty_c = mir_params
                    .iter()
                    .find(|(n, _)| n == cname_p)
                    .map(|(_, t)| strip_ptr(t))
                    .unwrap_or_else(|| "int64_t".into());
                let pname_s = self.name(param.name);
                stmts.push(MirStmt::Let {
                    name: snap.clone(),
                    ty: ty_c,
                    init: Some(self.var_expr(&param.name)),
                });
                if let Some(ctx) = &mut self.fn_ctx {
                    ctx.old_map.insert(pname_s, snap);
                }
            }
        }
        let mut seen_clause_spans: HashSet<u32> = HashSet::new();
        for site in &requires {
            if site.state == ContractState::Proven {
                continue;
            }
            if !seen_clause_spans.insert(site.clause_span.start) {
                continue;
            }
            if let Some(cond) = self.lower_clause(&site.expr) {
                stmts.push(MirStmt::Check {
                    cond,
                    label: format!("requires {} (span {})", fname, site.clause_span.start),
                });
            }
        }
        // body
        let body_stmts = self.lower_block_stmts(body);
        stmts.extend(body_stmts);
        if let Some(fe) = &body.final_expr {
            let tail = self.lower_tail(fe, TailMode::Return);
            stmts.extend(tail);
        } else if ret_c != "void" {
            stmts.push(MirStmt::Return(Some(MirExpr {
                ty: ret_c.clone(),
                kind: MirExprKind::ZeroInit,
            })));
        } else {
            stmts.push(MirStmt::Return(None));
        }
        self.pop_drop_scope(&mut stmts);
        self.scopes.pop();
        self.fn_ctx = None;
        let is_pub = decl.is_pub && subst.is_empty() && !self.generic_fns.contains_key(&name);
        self.functions.push(MirFn {
            is_pub,
            module: self.current_module.clone(),
            c_name: c_name.to_string(),
            params: mir_params,
            ret: ret_c,
            body: stmts,
            is_extern: false,
            extern_symbol: None,
            comment: format!("{}.{}", "hapl", fname),
        });
        self.current_module = saved_module;
    }

    fn lower_method_impl(
        &mut self,
        def_id: usize,
        name: Symbol,
        subst_in: &HashMap<Symbol, Type>,
        c_name: &str,
    ) {
        let def = self.defs[def_id].clone();
        let type_name = self.name(def.name);
        let cname = c_name.to_string();
        if self.functions.iter().any(|f| f.c_name == cname) {
            return;
        }
        let Some(mi) = self
            .methods
            .iter()
            .find(|m| m.def_id == def_id && m.name == name)
            .cloned()
        else {
            return;
        };
        let Some(decl) = self.decls_by_name.get(&def.name).cloned() else {
            return;
        };
        let stem_val = self.stem_for(decl.span.file);
        let saved_module = std::mem::replace(&mut self.current_module, stem_val);
        let Some(m_ast) = decl.methods.iter().find(|m| m.name == name).cloned() else {
            return;
        };
        {
            let mut counts = HashMap::new();
            match &m_ast.body {
                LambdaBody::Expr(e) => count_idents_expr(e, &mut counts),
                LambdaBody::Block(b) => count_idents_block(b, &mut counts),
            }
            self.ident_counts = counts;
        }
        let Type::Fn(param_tys, ret_ty) = &mi.sig else {
            return;
        };
        let mut subst: HashMap<Symbol, Type> = subst_in.clone();
        let ret_c = self.mt(ret_ty, &mut subst);
        self.fn_ctx = Some(FnCtx {
            fn_name: format!("{}::{}", type_name, self.name(name)),
            ret_c: ret_c.clone(),
            ret_ty: (**ret_ty).clone(),
            bounds: HashMap::new(),
            subst: subst_in.clone(),
            result_var: None,
            old_map: HashMap::new(),
            check_ensures: false,
        });
        self.scopes.push(HashMap::new());
        self.push_drop_scope();
        let mut mir_params = Vec::new();
        for (prm, pty) in m_ast.params.iter().zip(param_tys.iter()) {
            let cname_p = format!("a_{}", sanitize(&self.name(prm.name)));
            let mut s2: HashMap<Symbol, Type> = subst.clone();
            mir_params.push((cname_p.clone(), self.mt(pty, &mut s2)));
            let (place, stored) = place_for_param(&cname_p, pty, prm.inout);
            self.bind_scope(
                prm.name,
                ScopeVar {
                    fresh_owned: false,
                    transferred: false,
                    place,
                    ty: stored,
                },
            );
        }
        let mut stmts = Vec::new();
        match &m_ast.body {
            LambdaBody::Expr(be) => stmts.extend(self.lower_tail(be, TailMode::Return)),
            LambdaBody::Block(b) => {
                stmts.extend(self.lower_block_stmts(b));
                if let Some(fe) = &b.final_expr {
                    stmts.extend(self.lower_tail(fe, TailMode::Return));
                } else {
                    stmts.push(MirStmt::Return(None));
                }
            }
        }
        self.pop_drop_scope(&mut stmts);
        self.scopes.pop();
        self.fn_ctx = None;
        self.functions.push(MirFn {
            is_pub: true,
            module: self.current_module.clone(),
            c_name: cname,
            params: mir_params,
            ret: ret_c,
            body: stmts,
            is_extern: false,
            extern_symbol: None,
            comment: format!("method {}::{}", type_name, self.name(name)),
        });
        self.current_module = saved_module;
    }

    fn lower_builtin_compare(&mut self, c_name: &str, ctype: &str, ret_c: &str) {
        self.ident_counts = HashMap::new();
        if self.functions.iter().any(|f| f.c_name == c_name) {
            return;
        }
        let ord_id = self
            .defs
            .iter()
            .position(|d| self.name(d.name) == "Ordering")
            .unwrap_or(0);
        let ord_ty = Type::Nominal(ord_id, Vec::new());
        let tag = |v: &str| self.variant_tag_of(&ord_ty, v);
        let enum_init = |tagv: u32| MirExpr {
            ty: ret_c.to_string(),
            kind: MirExprKind::EnumInit {
                c_name: ret_c.to_string(),
                tag: tagv,
                payload: None,
            },
        };
        let var = |n: &str| MirExpr {
            ty: ctype.to_string(),
            kind: MirExprKind::Var(n.to_string()),
        };
        let body = if ctype == "hapl_String" {
            let cmp = MirExpr {
                ty: "int32_t".into(),
                kind: MirExprKind::CallFn {
                    name: "hapl_str_cmp".into(),
                    args: vec![
                        MirCallArg {
                            inout: false,
                            expr: var("a_x"),
                        },
                        MirCallArg {
                            inout: false,
                            expr: var("a_y"),
                        },
                    ],
                },
            };
            vec![
                MirStmt::Let {
                    name: "t_cmp".into(),
                    ty: "int32_t".into(),
                    init: Some(cmp),
                },
                MirStmt::If {
                    cond: MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::RawBinOp {
                            op: "<".into(),
                            left: Box::new(MirExpr {
                                ty: "int32_t".into(),
                                kind: MirExprKind::Var("t_cmp".into()),
                            }),
                            right: Box::new(MirExpr {
                                ty: "int32_t".into(),
                                kind: MirExprKind::IntLit("0".into()),
                            }),
                        },
                    },
                    then_body: vec![MirStmt::Return(Some(enum_init(tag("Less"))))],
                    else_body: vec![],
                },
                MirStmt::If {
                    cond: MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::RawBinOp {
                            op: ">".into(),
                            left: Box::new(MirExpr {
                                ty: "int32_t".into(),
                                kind: MirExprKind::Var("t_cmp".into()),
                            }),
                            right: Box::new(MirExpr {
                                ty: "int32_t".into(),
                                kind: MirExprKind::IntLit("0".into()),
                            }),
                        },
                    },
                    then_body: vec![MirStmt::Return(Some(enum_init(tag("Greater"))))],
                    else_body: vec![],
                },
                MirStmt::Return(Some(enum_init(tag("Equal")))),
            ]
        } else {
            vec![
                MirStmt::If {
                    cond: MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::RawBinOp {
                            op: "<".into(),
                            left: Box::new(var("a_x")),
                            right: Box::new(var("a_y")),
                        },
                    },
                    then_body: vec![MirStmt::Return(Some(enum_init(tag("Less"))))],
                    else_body: vec![],
                },
                MirStmt::If {
                    cond: MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::RawBinOp {
                            op: ">".into(),
                            left: Box::new(var("a_x")),
                            right: Box::new(var("a_y")),
                        },
                    },
                    then_body: vec![MirStmt::Return(Some(enum_init(tag("Greater"))))],
                    else_body: vec![],
                },
                MirStmt::Return(Some(enum_init(tag("Equal")))),
            ]
        };
        self.functions.push(MirFn {
            is_pub: true,
            module: self.current_module.clone(),
            c_name: c_name.to_string(),
            params: vec![
                ("a_x".to_string(), ctype.to_string()),
                ("a_y".to_string(), ctype.to_string()),
            ],
            ret: ret_c.to_string(),
            body,
            is_extern: false,
            extern_symbol: None,
            comment: "builtin compare".to_string(),
        });
    }

    fn lower_op_impl(&mut self, def_id: usize, op: &'static str) {
        self.ident_counts = HashMap::new();
        let def = self.defs[def_id].clone();
        let type_name = self.name(def.name);
        let cname = format!("hapl__{}__op_{}", sanitize(&type_name), sanitize(op));
        if self.op_impl_fns.contains_key(&(def_id, op)) {
            return;
        }
        self.op_impl_fns.insert((def_id, op), cname.clone());
        let Some(ops) = (match &def.kind {
            NominalKind::Opaque { operators, .. } => Some(operators.clone()),
            _ => None,
        }) else {
            return;
        };
        let Some(sig) = ops.iter().find(|o| o.op == op) else {
            return;
        };
        let Some(decl) = self.decls_by_name.get(&def.name).cloned() else {
            return;
        };
        let stem_val = self.stem_for(decl.span.file);
        let saved_module = std::mem::replace(&mut self.current_module, stem_val);
        let DeclRhs::Opaque { operators, .. } = &decl.rhs else {
            return;
        };
        let Some(entry) = operators.iter().find(|o| o.op == op) else {
            return;
        };
        let Some(impl_e) = &entry.implementation else {
            return;
        };
        let ExprKind::Lambda { params, body, .. } = &impl_e.kind else {
            self.unsupported(
                format!("operator '{op}' implementation for '{type_name}' is not a lambda"),
                entry.span,
            );
            return;
        };
        let mut subst: HashMap<Symbol, Type> = HashMap::new();
        let ret_c = self.mt(&sig.ret, &mut subst);
        self.fn_ctx = Some(FnCtx {
            fn_name: type_name.clone(),
            ret_c: ret_c.clone(),
            ret_ty: sig.ret.clone(),
            bounds: HashMap::new(),
            subst: HashMap::new(),
            result_var: None,
            old_map: HashMap::new(),
            check_ensures: false,
        });
        self.scopes.push(HashMap::new());
        self.push_drop_scope();
        let mut mir_params = Vec::new();
        for (p, pty_ast) in params.iter().zip(sig.params.iter()) {
            let cname_p = format!("a_{}", sanitize(&self.name(p.name)));
            mir_params.push((cname_p.clone(), self.mt(pty_ast, &mut subst.clone())));
            let (place, stored) = place_for_param(&cname_p, pty_ast, p.inout);
            self.bind_scope(
                p.name,
                ScopeVar {
                    fresh_owned: false,
                    transferred: false,
                    place,
                    ty: stored,
                },
            );
        }
        let mut stmts = Vec::new();
        match body {
            LambdaBody::Expr(be) => {
                stmts.extend(self.lower_tail(be, TailMode::Return));
            }
            LambdaBody::Block(b) => {
                stmts.extend(self.lower_block_stmts(b));
                if let Some(fe) = &b.final_expr {
                    stmts.extend(self.lower_tail(fe, TailMode::Return));
                } else {
                    stmts.push(MirStmt::Return(None));
                }
            }
        }
        self.pop_drop_scope(&mut stmts);
        self.scopes.pop();
        self.fn_ctx = None;
        self.functions.push(MirFn {
            is_pub: true,
            module: self.current_module.clone(),
            c_name: cname.clone(),
            params: mir_params,
            ret: ret_c,
            body: stmts,
            is_extern: false,
            extern_symbol: None,
            comment: format!("operator {op} for {type_name}"),
        });
        self.current_module = saved_module;
    }

    fn lower_lambda_fn(
        &mut self,
        fn_name: &str,
        expr: Expr,
        captures: &[(Symbol, Type, Place)],
        subst: &HashMap<Symbol, Type>,
        bounds: &HashMap<Symbol, Symbol>,
    ) {
        let ExprKind::Lambda {
            params,
            ret: _,
            body,
        } = expr.kind.clone()
        else {
            return;
        };
        {
            let mut counts = HashMap::new();
            match &body {
                LambdaBody::Expr(e) => count_idents_expr(e, &mut counts),
                LambdaBody::Block(b) => count_idents_block(b, &mut counts),
            }
            self.ident_counts = counts;
        }
        let lambda_ty = self
            .expr_types
            .get(&expr.id)
            .cloned()
            .unwrap_or(Type::Error);
        let (param_tys, ret_ty) = match &lambda_ty {
            Type::Fn(ps, r) => (ps.clone(), (**r).clone()),
            _ => (Vec::new(), Type::Void),
        };
        let fn_name = fn_name.to_string();
        let mut subst_c = subst.clone();
        let ret_c = self.mt(&ret_ty, &mut subst_c);
        // env struct
        let (env_cname, env_fields): (String, Vec<(String, String)>) = if captures.is_empty() {
            (String::new(), Vec::new())
        } else {
            let env_name = format!("hapl__env_{}", stable_hash(&format!("{:?}", expr.id.0)));
            let mut fields = Vec::new();
            for (sym, ty, _) in captures {
                let mut s2 = subst.clone();
                fields.push((
                    format!("f_{}", sanitize(&self.name(*sym))),
                    self.mt(ty, &mut s2),
                ));
            }
            if !self.typedefs.contains_key(&env_name) {
                self.typedefs.insert(
                    env_name.clone(),
                    MirTypeKind::Struct {
                        fields: fields.clone(),
                    },
                );
            }
            (env_name, fields)
        };
        self.fn_ctx = Some(FnCtx {
            fn_name: String::new(),
            ret_c: ret_c.clone(),
            ret_ty: ret_ty.clone(),
            bounds: bounds.clone(),
            subst: subst.clone(),
            result_var: None,
            old_map: HashMap::new(),
            check_ensures: false,
        });
        self.scopes.push(HashMap::new());
        self.push_drop_scope();
        let mut mir_params: Vec<(String, String)> = Vec::new();
        mir_params.push((
            "__env".into(),
            if env_cname.is_empty() {
                "void*".into()
            } else {
                format!("{env_cname}*")
            },
        ));
        // captures as env fields
        for (sym, ty, _) in captures {
            let field = format!("f_{}", sanitize(&self.name(*sym)));
            self.bind_scope(
                *sym,
                ScopeVar {
                    fresh_owned: false,
                    transferred: false,
                    place: Place::EnvField {
                        env_var: "__env".into(),
                        field,
                        env_ty: env_cname.clone(),
                    },
                    ty: ty.clone(),
                },
            );
        }
        for (p, pty) in params.iter().zip(param_tys.iter()) {
            let cname_p = format!("a_{}", sanitize(&self.name(p.name)));
            let mut s2 = subst.clone();
            mir_params.push((cname_p.clone(), self.mt(pty, &mut s2)));
            let (place, stored) = place_for_param(&cname_p, pty, p.inout);
            self.bind_scope(
                p.name,
                ScopeVar {
                    fresh_owned: false,
                    transferred: false,
                    place,
                    ty: stored,
                },
            );
        }
        let mut stmts = Vec::new();
        match &body {
            LambdaBody::Expr(be) => stmts.extend(self.lower_tail(be, TailMode::Return)),
            LambdaBody::Block(b) => {
                stmts.extend(self.lower_block_stmts(b));
                if let Some(fe) = &b.final_expr {
                    stmts.extend(self.lower_tail(fe, TailMode::Return));
                } else {
                    stmts.push(MirStmt::Return(None));
                }
            }
        }
        self.pop_drop_scope(&mut stmts);
        self.scopes.pop();
        self.fn_ctx = None;
        // register signature for closure typedef consistency
        let mut ps_c: Vec<String> = vec!["void*".into()];
        for pty in &param_tys {
            let mut s2 = subst.clone();
            ps_c.push(self.mt(pty, &mut s2));
        }
        let _ = env_fields;
        let closure_key = format!("fn({})->{}", ps_c.join(","), ret_c);
        let closure_cname = format!("hapl__fn_{}", stable_hash(&closure_key));
        if !self.typedefs.contains_key(&closure_cname) {
            self.typedefs.insert(
                closure_cname.clone(),
                MirTypeKind::Closure {
                    params: ps_c,
                    ret: ret_c.clone(),
                },
            );
        }
        self.functions.push(MirFn {
            is_pub: true,
            module: self.current_module.clone(),
            c_name: fn_name.clone(),
            params: mir_params,
            ret: ret_c,
            body: stmts,
            is_extern: false,
            extern_symbol: None,
            comment: "lambda".into(),
        });
    }

    // ---------- scopes ----------

    fn mark_transferred(&mut self, sym: Symbol) {
        for scope in self.scopes.iter_mut().rev() {
            if let Some(sv) = scope.get_mut(&sym) {
                sv.transferred = true;
                return;
            }
        }
    }

    fn mark_fresh(&mut self, sym: Symbol) {
        for scope in self.scopes.iter_mut().rev() {
            if let Some(sv) = scope.get_mut(&sym) {
                sv.fresh_owned = true;
                return;
            }
        }
    }

    fn scope_flags(&self, sym: Symbol) -> (bool, bool) {
        for scope in self.scopes.iter().rev() {
            if let Some(sv) = scope.get(&sym) {
                return (sv.fresh_owned, sv.transferred);
            }
        }
        (false, true)
    }

    fn scope_var_mut(&mut self, sym: Symbol) -> Option<&mut ScopeVar> {
        for scope in self.scopes.iter_mut().rev() {
            if let Some(sv) = scope.get_mut(&sym) {
                return Some(sv);
            }
        }
        None
    }

    fn scope_var_place_name(&self, sym: Symbol) -> Option<String> {
        self.lookup_scope(sym).and_then(|sv| match sv.place {
            Place::Local(n) => Some(n),
            _ => None,
        })
    }

    fn push_drop_scope(&mut self) {
        self.drop_scopes.push(Vec::new());
    }

    fn pop_drop_scope(&mut self, out: &mut Vec<MirStmt>) {
        let Some(cands) = self.drop_scopes.pop() else {
            return;
        };
        for cand in cands.iter().rev() {
            let (fresh, transferred) = self.scope_flags(cand.sym);
            if fresh && !transferred {
                out.push(MirStmt::Drop {
                    target: MirExpr {
                        ty: cand.ty.clone(),
                        kind: MirExprKind::Var(cand.cname.clone()),
                    },
                    ty: cand.ty.clone(),
                });
            }
        }
    }

    fn emit_return_drops(&mut self) -> Vec<MirStmt> {
        let mut out = Vec::new();
        for scope in self.drop_scopes.iter().rev() {
            for cand in scope.iter().rev() {
                let (fresh, transferred) = self.scope_flags(cand.sym);
                if fresh && !transferred {
                    out.push(MirStmt::Drop {
                        target: MirExpr {
                            ty: cand.ty.clone(),
                            kind: MirExprKind::Var(cand.cname.clone()),
                        },
                        ty: cand.ty.clone(),
                    });
                }
            }
        }
        out
    }

    fn emit_break_drops(&mut self) -> Vec<MirStmt> {
        let depth = self.loop_drop_depths.last().copied().unwrap_or(0);
        let mut out = Vec::new();
        for scope in self.drop_scopes.iter().skip(depth).rev() {
            for cand in scope.iter().rev() {
                let (fresh, transferred) = self.scope_flags(cand.sym);
                if fresh && !transferred {
                    out.push(MirStmt::Drop {
                        target: MirExpr {
                            ty: cand.ty.clone(),
                            kind: MirExprKind::Var(cand.cname.clone()),
                        },
                        ty: cand.ty.clone(),
                    });
                }
            }
        }
        out
    }

    fn ty_is_owning(&self, cname: &str) -> bool {
        self.ty_is_owning_seen(cname, &mut std::collections::HashSet::new())
    }

    fn ty_is_owning_seen(&self, cname: &str, seen: &mut std::collections::HashSet<String>) -> bool {
        if cname == "hapl_String" || cname == "hapl_VecStr" {
            return true;
        }
        if !seen.insert(cname.to_string()) {
            return false;
        }
        match self.typedefs.get(cname) {
            Some(MirTypeKind::Struct { fields }) => {
                fields.iter().any(|(_, t)| self.ty_is_owning_seen(t, seen))
            }
            Some(MirTypeKind::TupleDef { elems }) => {
                elems.iter().any(|t| self.ty_is_owning_seen(t, seen))
            }
            Some(MirTypeKind::Enum { variants }) => variants.iter().any(|(_, p)| {
                p.as_ref()
                    .map(|pt| self.ty_is_owning_seen(pt, seen))
                    .unwrap_or(false)
            }),
            Some(MirTypeKind::Opaque { repr }) => self.ty_is_owning_seen(repr, seen),
            Some(MirTypeKind::VecOf { .. }) => true,
            Some(MirTypeKind::ArrayDef { elem, .. }) => self.ty_is_owning_seen(elem, seen),
            _ => false,
        }
    }

    fn mir_fresh(&self, e: &MirExpr) -> bool {
        match &e.kind {
            MirExprKind::StringConcat { .. } | MirExprKind::ToString { .. } => true,
            MirExprKind::CallFn { .. } => self.ty_is_owning(&e.ty),
            MirExprKind::StructInit { fields, .. } => {
                self.ty_is_owning(&e.ty)
                    && fields
                        .iter()
                        .all(|(_, f)| self.mir_fresh(f) || !self.ty_is_owning(&f.ty))
            }
            MirExprKind::EnumInit { payload, .. } => {
                self.ty_is_owning(&e.ty)
                    && match payload {
                        None => true,
                        Some(p) => self.mir_fresh(p) || !self.ty_is_owning(&p.ty),
                    }
            }
            MirExprKind::OpaqueInit { value, .. } => {
                self.ty_is_owning(&e.ty) && (self.mir_fresh(value) || !self.ty_is_owning(&value.ty))
            }
            MirExprKind::ArrayInit { elems, .. } => {
                self.ty_is_owning(&e.ty)
                    && elems
                        .iter()
                        .all(|el| self.mir_fresh(el) || !self.ty_is_owning(&el.ty))
            }
            MirExprKind::AllocCopy { expr } => self.mir_fresh(expr),
            MirExprKind::Cast { expr, .. } => self.mir_fresh(expr),
            MirExprKind::Ternary {
                then_expr,
                else_expr,
                ..
            } => self.mir_fresh(then_expr) && self.mir_fresh(else_expr),
            MirExprKind::CheckExpr { value, .. } => self.mir_fresh(value),
            _ => false,
        }
    }

    fn bind_scope(&mut self, sym: Symbol, v: ScopeVar) {
        if let Some(scope) = self.scopes.last_mut() {
            scope.insert(sym, v);
        }
    }

    fn lookup_scope(&self, sym: Symbol) -> Option<ScopeVar> {
        for scope in self.scopes.iter().rev() {
            if let Some(v) = scope.get(&sym) {
                return Some(v.clone());
            }
        }
        None
    }

    fn subst_now(&self) -> HashMap<Symbol, Type> {
        self.fn_ctx
            .as_ref()
            .map(|c| c.subst.clone())
            .unwrap_or_default()
    }

    fn expr_ty_c(&mut self, e: &Expr) -> String {
        let t = self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error);
        let mut subst = self.subst_now();
        self.mt(&t, &mut subst)
    }

    fn var_expr(&mut self, sym: &Symbol) -> MirExpr {
        // used only for old-snapshot param copies where sym is a param name:
        // resolve through scope if present, else a_ prefixed guess is avoided
        // by caller passing via scope_var_expr with the Expr; here we look up.
        if let Some(sv) = self.lookup_scope(*sym) {
            return self.access_expr(sv);
        }
        MirExpr {
            ty: "int64_t".into(),
            kind: MirExprKind::Var(format!("a_{}", sanitize(&self.name(*sym)))),
        }
    }

    fn access_expr(&mut self, sv: ScopeVar) -> MirExpr {
        let mut subst = self.subst_now();
        let ty_c = self.mt(&sv.ty, &mut subst);
        match sv.place {
            Place::Local(name) => MirExpr {
                ty: ty_c,
                kind: MirExprKind::Var(name),
            },
            Place::InoutParam(name) => MirExpr {
                ty: ty_c.clone(),
                kind: MirExprKind::Deref {
                    expr: Box::new(MirExpr {
                        ty: format!("{ty_c}*"),
                        kind: MirExprKind::Var(name),
                    }),
                },
            },
            Place::EnvField {
                env_var,
                field,
                env_ty,
            } => MirExpr {
                ty: ty_c.clone(),
                kind: MirExprKind::Member {
                    base: Box::new(MirExpr {
                        ty: env_ty.clone(),
                        kind: MirExprKind::Deref {
                            expr: Box::new(MirExpr {
                                ty: format!("{env_ty}*"),
                                kind: MirExprKind::Var(env_var),
                            }),
                        },
                    }),
                    field,
                },
            },
            Place::Template(e) => *e,
        }
    }

    // ---------- blocks / statements ----------

    fn lower_block_stmts(&mut self, block: &Block) -> Vec<MirStmt> {
        let mut out = Vec::new();
        for stmt in &block.stmts {
            out.extend(self.lower_stmt(stmt));
        }
        out
    }

    fn lower_stmt(&mut self, stmt: &Stmt) -> Vec<MirStmt> {
        match stmt {
            Stmt::Bind {
                pattern, ty, value, ..
            } => self.lower_bind(pattern, ty.as_deref(), value),
            Stmt::Assign {
                target, op, value, ..
            } => self.lower_assign(target, *op, value),
            Stmt::Return { value, .. } => match value {
                Some(v) => self.lower_tail(v, TailMode::Return),
                None => {
                    let mut out = self.emit_return_drops();
                    out.push(MirStmt::Return(None));
                    out
                }
            },
            Stmt::Break { .. } => {
                let mut out = self.emit_break_drops();
                out.push(MirStmt::Break);
                out
            }
            Stmt::Continue { .. } => {
                let mut out = self.emit_break_drops();
                out.push(MirStmt::Continue);
                out
            }
            Stmt::Expr(e) => {
                // Last-use drop: a fresh-owned local whose only use is as an
                // argument to a known top-level function whose parameter
                // provably does not escape is freed right after the call.
                let mut last_use_drops: Vec<MirStmt> = Vec::new();
                if let ExprKind::Call { callee, args } = &e.kind {
                    if let ExprKind::Ident(fsym) = &callee.kind {
                        if let Some(esc) = self.fn_param_escapes.get(fsym).cloned() {
                            for (i, a) in args.iter().enumerate() {
                                if a.inout || esc.get(i).copied().unwrap_or(true) {
                                    continue;
                                }
                                if let ExprKind::Ident(s) = &a.expr.kind {
                                    if self.ident_counts.get(s).copied().unwrap_or(0) != 1 {
                                        continue;
                                    }
                                    let (fresh, transferred) = self.scope_flags(*s);
                                    if !fresh || transferred {
                                        continue;
                                    }
                                    if let (Some(cname), Some(sv)) =
                                        (self.scope_var_place_name(*s), self.lookup_scope(*s))
                                    {
                                        let mut subst = self.subst_now();
                                        let ty_c = self.mt(&sv.ty, &mut subst);
                                        last_use_drops.push(MirStmt::Drop {
                                            target: MirExpr {
                                                ty: ty_c.clone(),
                                                kind: MirExprKind::Var(cname),
                                            },
                                            ty: ty_c,
                                        });
                                    }
                                }
                            }
                        }
                    }
                }
                let mut out = self.lower_tail(e, TailMode::Discard);
                out.extend(last_use_drops);
                out
            }
        }
    }

    fn lower_bind(
        &mut self,
        pattern: &Pattern,
        ann: Option<&TypeExpr>,
        value: &Expr,
    ) -> Vec<MirStmt> {
        let mut subst = self.subst_now();
        let ann_ty = ann.map(|t| {
            // resolve annotation TypeExpr through checker types when possible:
            // values not available here; fall back to expr_types of value
            let _ = t;
            None::<Type>
        });
        let val_ty = self
            .expr_types
            .get(&value.id)
            .cloned()
            .unwrap_or(Type::Error);
        let _ = ann_ty;
        let _ = &mut subst;
        // Special routes producing statements:
        match &value.kind {
            ExprKind::Lambda { .. } => {
                let temp = self.fresh("v_closure_");
                let mut stmts = self.lower_closure_to_var(value, &temp);
                // bind pattern (single binder expected; destructure via temp)
                stmts.extend(self.bind_pattern_from_var(pattern, &temp, val_ty.clone()));
                stmts
            }
            ExprKind::Match { .. }
            | ExprKind::Try(_)
            | ExprKind::If { .. }
            | ExprKind::Block(_)
            | ExprKind::Region(_)
            | ExprKind::Unsafe(_) => {
                let temp = self.fresh("t_val_");
                let ty_c = self.mt(&val_ty, &mut subst);
                let mut stmts = vec![MirStmt::Let {
                    name: temp.clone(),
                    ty: ty_c,
                    init: None,
                }];
                stmts.extend(self.lower_tail(value, TailMode::AssignTo(temp.clone())));
                stmts.extend(self.bind_pattern_from_var(pattern, &temp, val_ty));
                stmts
            }
            _ => {
                if let ExprKind::Ident(s) = &value.kind {
                    self.mark_transferred(*s);
                }
                let init = self.lower_value_expr(value);
                self.bind_pattern_from_expr(pattern, init, val_ty)
            }
        }
    }

    fn bind_pattern_from_var(&mut self, pattern: &Pattern, var: &str, ty: Type) -> Vec<MirStmt> {
        let mut subst = self.subst_now();
        let ty_c = self.mt(&ty, &mut subst);
        let access = MirExpr {
            ty: ty_c,
            kind: MirExprKind::Var(var.to_string()),
        };
        self.bind_pattern_from_expr(pattern, access, ty)
    }

    fn bind_pattern_from_expr(
        &mut self,
        pattern: &Pattern,
        value: MirExpr,
        ty: Type,
    ) -> Vec<MirStmt> {
        // temp-ize the value so member paths are stable
        let fresh_owned = self.mir_fresh(&value) && self.ty_is_owning(&value.ty);
        let temp = self.fresh("t_bind_");
        let value_ty_str = value.ty.clone();
        let scrut_ty_c = value_ty_str.clone();
        let mut stmts = vec![MirStmt::Let {
            name: temp.clone(),
            ty: value_ty_str,
            init: Some(value),
        }];
        let scrut = MirExpr {
            ty: scrut_ty_c.clone(),
            kind: MirExprKind::Var(temp),
        };
        self.pattern_bind_stmts(&scrut, pattern, &ty, &mut stmts);
        // Register drop candidate for a single-binder pattern over a fresh
        // owning value (destructuring binds are shallow aliases: no drop).
        if fresh_owned {
            if let PatternKind::Binder(binder_sym) = &pattern.kind {
                self.mark_fresh(*binder_sym);
                let cname = match self.lookup_scope(*binder_sym).map(|sv| sv.place) {
                    Some(Place::Local(n)) => Some(n),
                    _ => None,
                };
                if let (Some(cname), Some(top)) = (cname, self.drop_scopes.last_mut()) {
                    top.push(DropCand {
                        sym: *binder_sym,
                        cname,
                        ty: scrut_ty_c.clone(),
                    });
                }
            }
        }
        stmts
    }

    fn pattern_bind_stmts(
        &mut self,
        scrut: &MirExpr,
        pat: &Pattern,
        scrut_ty: &Type,
        out: &mut Vec<MirStmt>,
    ) {
        match &pat.kind {
            PatternKind::Binder(sym) => {
                let cname = self.fresh_var_name(sym);
                let mut subst = self.subst_now();
                let ty_c = self.mt(scrut_ty, &mut subst);
                out.push(MirStmt::Let {
                    name: cname.clone(),
                    ty: ty_c,
                    init: Some(scrut.clone()),
                });
                self.bind_scope(
                    *sym,
                    ScopeVar {
                        fresh_owned: false,
                        transferred: false,
                        place: Place::Local(cname),
                        ty: scrut_ty.clone(),
                    },
                );
            }
            PatternKind::Variant { args, .. } => {
                let payloads = self.payload_accesses(scrut, scrut_ty, pat);
                for (i, a) in args.iter().enumerate() {
                    if let Some((acc, aty)) = payloads.get(i) {
                        self.pattern_bind_stmts(acc, a, aty, out);
                    }
                }
            }
            PatternKind::StructVariant { name, fields, .. } => {
                let (def_id, def_args) = match scrut_ty {
                    Type::Nominal(id, a) => (*id, a.clone()),
                    _ => (usize::MAX, Vec::new()),
                };
                let subst_map = self.def_subst_map(def_id, &def_args);
                for (fname, _, fpat) in fields {
                    let (ftype, access) =
                        self.struct_variant_field_access(scrut, *fname, def_id, &subst_map, *name);
                    self.pattern_bind_stmts(&access, fpat, &ftype, out);
                }
            }
            PatternKind::Tuple(ps) => {
                let elems = match scrut_ty {
                    Type::Tuple(ts) => ts.clone(),
                    _ => vec![Type::Error; ps.len()],
                };
                for (i, p) in ps.iter().enumerate() {
                    let et = elems.get(i).cloned().unwrap_or(Type::Error);
                    let mut subst = self.subst_now();
                    let et_c = self.mt(&et, &mut subst);
                    let acc = MirExpr {
                        ty: et_c,
                        kind: MirExprKind::Member {
                            base: Box::new(scrut.clone()),
                            field: format!("f{i}"),
                        },
                    };
                    self.pattern_bind_stmts(&acc, p, &et, out);
                }
            }
            PatternKind::Array(ps) => {
                let elem = match scrut_ty {
                    Type::Slice(e) | Type::Array(e, _) => (**e).clone(),
                    _ => Type::Error,
                };
                for (i, p) in ps.iter().enumerate() {
                    let mut subst = self.subst_now();
                    let et_c = self.mt(&elem, &mut subst);
                    let acc = MirExpr {
                        ty: et_c,
                        kind: MirExprKind::IndexChecked {
                            base: Box::new(scrut.clone()),
                            index: Box::new(MirExpr {
                                ty: "uint64_t".into(),
                                kind: MirExprKind::IntLit(i.to_string()),
                            }),
                        },
                    };
                    self.pattern_bind_stmts(&acc, p, &elem, out);
                }
            }
            PatternKind::Or(alts) => {
                if let Some(first) = alts.first() {
                    self.pattern_bind_stmts(scrut, first, scrut_ty, out);
                }
            }
            PatternKind::Range { .. }
            | PatternKind::Wildcard
            | PatternKind::IntLit(_)
            | PatternKind::FloatLit(_)
            | PatternKind::StrLit(_)
            | PatternKind::CharLit(_)
            | PatternKind::BoolLit(_) => {}
        }
    }

    fn fresh_var_name(&mut self, sym: &Symbol) -> String {
        let n = self.counter;
        self.counter += 1;
        format!("v_{}_{n}", sanitize(&self.name(*sym)))
    }

    fn def_subst_map(&self, def_id: usize, args: &[Type]) -> HashMap<Symbol, Type> {
        let mut m = HashMap::new();
        if let Some(def) = self.defs.get(def_id) {
            for (p, a) in def.params.iter().zip(args.iter()) {
                m.insert(*p, a.clone());
            }
        }
        m
    }

    fn payload_accesses(
        &mut self,
        scrut: &MirExpr,
        scrut_ty: &Type,
        pat: &Pattern,
    ) -> Vec<(MirExpr, Type)> {
        // scrut.u.f<tag> (single payload) or scrut.u.f<tag>.f<i> (multi payload);
        // recursive payloads are pointer-wrapped in C and dereferenced here.
        let (def_id, def_args) = match scrut_ty {
            Type::Nominal(id, a) => (*id, a.clone()),
            _ => return Vec::new(),
        };
        let Some(vname) = (match &pat.kind {
            PatternKind::Variant { name, .. } => Some(*name),
            _ => None,
        }) else {
            return Vec::new();
        };
        let payload_tys = self.variant_payloads(def_id, vname, &def_args);
        let tag = self.variant_tag_of(scrut_ty, &self.name(vname));
        let enum_c = scrut.ty.clone();
        let mut accesses = Vec::new();
        for (i, t) in payload_tys.iter().enumerate() {
            let mut subst = self.subst_now();
            let tc = self.mt(t, &mut subst);
            let u_access = MirExpr {
                ty: enum_c.clone(),
                kind: MirExprKind::Member {
                    base: Box::new(scrut.clone()),
                    field: "u".into(),
                },
            };
            let tagged = MirExpr {
                ty: tc.clone(),
                kind: MirExprKind::Member {
                    base: Box::new(u_access),
                    field: format!("f{tag}"),
                },
            };
            let mut access = if payload_tys.len() == 1 {
                tagged
            } else {
                let payload_struct_c = format!("{enum_c}__{}", sanitize(&self.name(vname)));
                let inner = MirExpr {
                    ty: payload_struct_c,
                    kind: MirExprKind::Member {
                        base: Box::new(MirExpr {
                            ty: enum_c.clone(),
                            kind: MirExprKind::Member {
                                base: Box::new(scrut.clone()),
                                field: "u".into(),
                            },
                        }),
                        field: format!("f{tag}"),
                    },
                };
                MirExpr {
                    ty: tc.clone(),
                    kind: MirExprKind::Member {
                        base: Box::new(inner),
                        field: format!("f{i}"),
                    },
                }
            };
            if contains_nominal(t, def_id) {
                access = MirExpr {
                    ty: tc.clone(),
                    kind: MirExprKind::Deref {
                        expr: Box::new(access),
                    },
                };
            }
            accesses.push((access, t.clone()));
        }
        accesses
    }

    fn variant_payloads(&self, def_id: usize, vname: Symbol, def_args: &[Type]) -> Vec<Type> {
        let Some(def) = self.defs.get(def_id) else {
            return Vec::new();
        };
        let subst = self.def_subst_map(def_id, def_args);
        let Some(variants) = def.enum_variants() else {
            return Vec::new();
        };
        for (n, payload) in variants {
            if *n == vname {
                return match payload {
                    Payload::Unit => Vec::new(),
                    Payload::Tuple(ts) => ts.iter().map(|t| t.substitute_params(&subst)).collect(),
                    Payload::Struct(fs) => fs
                        .iter()
                        .map(|(_, t)| t.substitute_params(&subst))
                        .collect(),
                };
            }
        }
        Vec::new()
    }

    fn lower_assign(&mut self, target: &Expr, op: AssignOp, value: &Expr) -> Vec<MirStmt> {
        let target_sym = match &target.kind {
            ExprKind::Ident(s) => Some(*s),
            _ => None,
        };
        // Overwriting a fresh-owned, never-transferred local: free its old
        // buffer after the new value is evaluated (the value may read the
        // old contents), then the local owns the new value. Self-assignment
        // (`s = s`) is excluded.
        let self_assign = matches!(&value.kind, ExprKind::Ident(vs) if Some(*vs) == target_sym);
        if self_assign && matches!(op, AssignOp::Eq) {
            // `s = s` is a no-op: emit nothing (also avoids -Wself-assign
            // in generated C) and keep ownership flags unchanged.
            return Vec::new();
        }
        let drop_candidate: Option<(String, String)> = if self_assign {
            None
        } else {
            target_sym.and_then(|s| {
                let (fresh, transferred) = self.scope_flags(s);
                if fresh && !transferred {
                    let cname = self.scope_var_place_name(s)?;
                    let tty = self.lookup_scope(s)?.ty;
                    let mut subst = self.subst_now();
                    let ty_c = self.mt(&tty, &mut subst);
                    Some((cname, ty_c))
                } else {
                    None
                }
            })
        };
        let target_access = self.lower_place(target);
        if drop_candidate.is_none() {
            if let Some(s) = target_sym {
                self.mark_transferred(s);
            }
        }
        let result_expr = match op {
            AssignOp::Eq => self.lower_value_expr(value),
            _ => {
                let binop = match op {
                    AssignOp::AddEq => BinOp::Add,
                    AssignOp::SubEq => BinOp::Sub,
                    AssignOp::MulEq => BinOp::Mul,
                    AssignOp::DivEq => BinOp::Div,
                    AssignOp::ModEq => BinOp::Mod,
                    AssignOp::Eq => unreachable!(),
                };
                let v = self.lower_value_expr(value);
                self.checked_binop_expr(
                    binop,
                    MirExpr {
                        ty: target_access.ty.clone(),
                        kind: target_access.kind.clone(),
                    },
                    v,
                    value.span,
                )
            }
        };
        let result_ty = result_expr.ty.clone();
        let result_fresh = self.mir_fresh(&result_expr) && self.ty_is_owning(&result_ty);
        // If evaluating the new value transferred the target (e.g. `s = f(s)`
        // where f may retain its argument), freeing the old buffer is unsafe.
        let transferred_after = target_sym.map(|s| self.scope_flags(s).1).unwrap_or(false);
        let do_drop = drop_candidate.is_some() && !transferred_after;
        let mut out: Vec<MirStmt> = Vec::new();
        if do_drop {
            let (cname, ty_c) = drop_candidate.clone().unwrap();
            let tmp = self.fresh("t_assign_");
            out.push(MirStmt::Let {
                name: tmp.clone(),
                ty: result_ty.clone(),
                init: Some(result_expr),
            });
            out.push(MirStmt::Drop {
                target: MirExpr {
                    ty: ty_c.clone(),
                    kind: MirExprKind::Var(cname),
                },
                ty: ty_c,
            });
            out.push(MirStmt::Assign {
                target: target_access,
                value: MirExpr {
                    ty: result_ty,
                    kind: MirExprKind::Var(tmp),
                },
            });
            if let Some(s) = target_sym {
                if let Some(sv) = self.scope_var_mut(s) {
                    sv.fresh_owned = result_fresh;
                    sv.transferred = false;
                }
            }
        } else {
            out.push(MirStmt::Assign {
                target: target_access,
                value: result_expr,
            });
        }
        out
    }

    fn lower_place(&mut self, e: &Expr) -> MirExpr {
        match &e.kind {
            ExprKind::Ident(sym) => {
                if let Some(sv) = self.lookup_scope(*sym) {
                    return self.access_expr(sv);
                }
                if let Some(decl) = self.decls_by_name.get(sym) {
                    if matches!(decl.rhs, DeclRhs::Value { .. }) {
                        return MirExpr {
                            ty: self.expr_ty_c(e),
                            kind: MirExprKind::Var(format!("hapl__{}", sanitize(&self.name(*sym)))),
                        };
                    }
                }
                let ty = self.expr_ty_c(e);
                MirExpr {
                    ty,
                    kind: MirExprKind::Var(format!("a_{}", sanitize(&self.name(*sym)))),
                }
            }
            ExprKind::Member { base, name, .. } => {
                let b = self.lower_place(base);
                let ty = self.expr_ty_c(e);
                MirExpr {
                    ty,
                    kind: MirExprKind::Member {
                        base: Box::new(b),
                        field: field_name(&self.name(*name)),
                    },
                }
            }
            ExprKind::Index { base, index } => {
                let b = self.lower_value_expr(base);
                let i = self.lower_value_expr(index);
                MirExpr {
                    ty: self.expr_ty_c(e),
                    kind: MirExprKind::IndexChecked {
                        base: Box::new(b),
                        index: Box::new(i),
                    },
                }
            }
            _ => {
                self.unsupported("assignment target is not a place", e.span);
                self.lower_value_expr(e)
            }
        }
    }

    // ---------- tail-position lowering ----------

    fn lower_tail(&mut self, e: &Expr, mode: TailMode) -> Vec<MirStmt> {
        if matches!(mode, TailMode::Return | TailMode::AssignTo(_)) {
            if let ExprKind::Ident(s) = &e.kind {
                self.mark_transferred(*s);
            }
        }
        match &e.kind {
            ExprKind::Match { scrutinee, arms } => self.lower_match_tail(e, scrutinee, arms, mode),
            ExprKind::Try(inner) => self.lower_try_tail(e, inner, mode),
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                let cond_m = self.lower_value_expr(cond);
                let then_stmts = self.lower_block_tail(then_block, mode.clone());
                let else_stmts = match else_expr {
                    Some(el) => {
                        self.scopes.push(HashMap::new());
                        let s = self.lower_tail(el, mode.clone());
                        self.scopes.pop();
                        s
                    }
                    None => Vec::new(),
                };
                vec![MirStmt::If {
                    cond: cond_m,
                    then_body: then_stmts,
                    else_body: else_stmts,
                }]
            }
            ExprKind::Block(b) => {
                self.scopes.push(HashMap::new());
                self.push_drop_scope();
                let mut out = self.lower_block_stmts(b);
                if let Some(fe) = &b.final_expr {
                    out.extend(self.lower_tail(fe, mode.clone()));
                }
                self.pop_drop_scope(&mut out);
                self.scopes.pop();
                out
            }
            ExprKind::Region(b) | ExprKind::Unsafe(b) => {
                self.scopes.push(HashMap::new());
                self.push_drop_scope();
                let mut out = self.lower_block_stmts(b);
                if let Some(fe) = &b.final_expr {
                    out.extend(self.lower_tail(fe, mode.clone()));
                }
                self.pop_drop_scope(&mut out);
                self.scopes.pop();
                out
            }
            ExprKind::While { cond, body } => {
                let cond_m = self.lower_value_expr(cond);
                self.loop_drop_depths.push(self.drop_scopes.len());
                let body_stmts = self.lower_block_tail(body, TailMode::Discard);
                self.loop_drop_depths.pop();
                let mut out = vec![MirStmt::While {
                    cond: cond_m,
                    body: body_stmts,
                }];
                let ret_is_void = self
                    .fn_ctx
                    .as_ref()
                    .map(|c| c.ret_c == "void")
                    .unwrap_or(false);
                if matches!(mode, TailMode::Return) && !ret_is_void {
                    out.push(MirStmt::Check {
                        cond: MirExpr {
                            ty: "bool".into(),
                            kind: MirExprKind::BoolLit(false),
                        },
                        label: "while used as a value".into(),
                    });
                }
                out
            }
            ExprKind::For {
                pattern,
                iter,
                body,
            } => {
                let ret_is_void = self
                    .fn_ctx
                    .as_ref()
                    .map(|c| c.ret_c == "void")
                    .unwrap_or(false);
                let eff_mode = if matches!(mode, TailMode::Return) && ret_is_void {
                    TailMode::Discard
                } else {
                    mode
                };
                self.lower_for_tail(pattern, iter, body, eff_mode)
            }
            ExprKind::Lambda { .. } => {
                let temp = self.fresh("v_closure_");
                let mut out = self.lower_closure_to_var(e, &temp);
                let ty = self.expr_ty_c(e);
                let v = MirExpr {
                    ty,
                    kind: MirExprKind::Var(temp),
                };
                out.extend(self.emit_mode_value(v, mode));
                out
            }
            _ => {
                let v = self.lower_value_expr(e);
                self.emit_mode_value(v, mode)
            }
        }
    }

    fn emit_mode_value(&mut self, v: MirExpr, mode: TailMode) -> Vec<MirStmt> {
        match mode {
            TailMode::Discard => {
                if matches!(
                    v.kind,
                    MirExprKind::Var(_) | MirExprKind::IntLit(_) | MirExprKind::StrLit(_)
                ) {
                    Vec::new()
                } else {
                    vec![MirStmt::Expr(v)]
                }
            }
            TailMode::AssignTo(name) => vec![MirStmt::Assign {
                target: MirExpr {
                    ty: v.ty.clone(),
                    kind: MirExprKind::Var(name),
                },
                value: v,
            }],
            TailMode::Return => {
                let ret_c = self
                    .fn_ctx
                    .as_ref()
                    .map(|c| c.ret_c.clone())
                    .unwrap_or_default();
                let v = if ret_c.is_empty() {
                    v
                } else {
                    self.convert_to_slice(v, &ret_c)
                };
                let check = self
                    .fn_ctx
                    .as_ref()
                    .map(|c| c.check_ensures)
                    .unwrap_or(false);
                if v.ty == "void" {
                    // Void-valued tail: evaluate for side effects, then bare return.
                    let mut out = vec![MirStmt::Expr(v)];
                    if check {
                        let temp = self.fresh("t_result_");
                        out.push(MirStmt::Let {
                            name: temp.clone(),
                            ty: "uint8_t".into(),
                            init: Some(MirExpr {
                                ty: "uint8_t".into(),
                                kind: MirExprKind::IntLit("0".into()),
                            }),
                        });
                        out.extend(self.ensures_checks_for_result(&temp));
                    }
                    out.extend(self.emit_return_drops());
                    out.push(MirStmt::Return(None));
                    return out;
                }
                if check {
                    let temp = self.fresh("t_result_");
                    let ty = v.ty.clone();
                    let mut out = vec![MirStmt::Let {
                        name: temp.clone(),
                        ty: ty.clone(),
                        init: Some(v),
                    }];
                    out.extend(self.ensures_checks_for_result(&temp));
                    out.extend(self.emit_return_drops());
                    out.push(MirStmt::Return(Some(MirExpr {
                        ty,
                        kind: MirExprKind::Var(temp),
                    })));
                    out
                } else {
                    // Temp-ize first: drops must not run before the return
                    // expression has been evaluated (it may read locals).
                    let temp = self.fresh("t_result_");
                    let ty = v.ty.clone();
                    let mut out = vec![MirStmt::Let {
                        name: temp.clone(),
                        ty: ty.clone(),
                        init: Some(v),
                    }];
                    out.extend(self.emit_return_drops());
                    out.push(MirStmt::Return(Some(MirExpr {
                        ty,
                        kind: MirExprKind::Var(temp),
                    })));
                    out
                }
            }
        }
    }

    fn lower_block_tail(&mut self, block: &Block, mode: TailMode) -> Vec<MirStmt> {
        self.scopes.push(HashMap::new());
        self.push_drop_scope();
        let mut out = self.lower_block_stmts(block);
        if let Some(fe) = &block.final_expr {
            out.extend(self.lower_tail(fe, mode));
        }
        self.pop_drop_scope(&mut out);
        self.scopes.pop();
        out
    }

    fn lower_for_tail(
        &mut self,
        pattern: &Pattern,
        iter: &Expr,
        body: &Block,
        mode: TailMode,
    ) -> Vec<MirStmt> {
        let iter_ty = self
            .expr_types
            .get(&iter.id)
            .cloned()
            .unwrap_or(Type::Error);
        let iter_mir = self.lower_value_expr(iter);
        let temp = self.fresh("t_iter_");
        let mut subst = self.subst_now();
        let iter_ty_c = self.mt(&iter_ty, &mut subst);
        let idx_name = self.fresh("v_idx_");
        let mut out = vec![
            MirStmt::Let {
                name: temp.clone(),
                ty: iter_ty_c.clone(),
                init: Some(iter_mir),
            },
            MirStmt::Let {
                name: idx_name.clone(),
                ty: "uint64_t".into(),
                init: Some(MirExpr {
                    ty: "uint64_t".into(),
                    kind: MirExprKind::IntLit("0".into()),
                }),
            },
        ];
        let len_expr = match &iter_ty {
            Type::Array(_, Some(n)) => MirExpr {
                ty: "uint64_t".into(),
                kind: MirExprKind::IntLit(n.to_string()),
            },
            _ => MirExpr {
                ty: "uint64_t".into(),
                kind: MirExprKind::Member {
                    base: Box::new(MirExpr {
                        ty: iter_ty_c.clone(),
                        kind: MirExprKind::Var(temp.clone()),
                    }),
                    field: "len".into(),
                },
            },
        };
        let cond = MirExpr {
            ty: "bool".into(),
            kind: MirExprKind::RawBinOp {
                op: "<".into(),
                left: Box::new(MirExpr {
                    ty: "uint64_t".into(),
                    kind: MirExprKind::Var(idx_name.clone()),
                }),
                right: Box::new(len_expr),
            },
        };
        let elem_ty = match &iter_ty {
            Type::Slice(e) | Type::Array(e, _) => (**e).clone(),
            Type::Nominal(id, a) if self.def_name_is(*id, "Vec") && !a.is_empty() => a[0].clone(),
            Type::Str => Type::Char,
            _ => Type::Error,
        };
        self.loop_drop_depths.push(self.drop_scopes.len());
        self.scopes.push(HashMap::new());
        self.push_drop_scope();
        // element access: string indexing goes through the runtime helper in
        // value lowering, but here the temp is already materialised; use a
        // direct IndexChecked for slices/arrays/vecs and the helper call for strings.
        let elem_access = if matches!(iter_ty, Type::Str) {
            MirExpr {
                ty: "uint32_t".into(),
                kind: MirExprKind::CallFn {
                    name: "hapl_str_char_at".into(),
                    args: vec![
                        MirCallArg {
                            inout: false,
                            expr: MirExpr {
                                ty: iter_ty_c.clone(),
                                kind: MirExprKind::Var(temp.clone()),
                            },
                        },
                        MirCallArg {
                            inout: false,
                            expr: MirExpr {
                                ty: "uint64_t".into(),
                                kind: MirExprKind::Var(idx_name.clone()),
                            },
                        },
                    ],
                },
            }
        } else {
            let mut s2 = self.subst_now();
            let et_c = self.mt(&elem_ty, &mut s2);
            MirExpr {
                ty: et_c,
                kind: MirExprKind::IndexChecked {
                    base: Box::new(MirExpr {
                        ty: iter_ty_c.clone(),
                        kind: MirExprKind::Var(temp.clone()),
                    }),
                    index: Box::new(MirExpr {
                        ty: "uint64_t".into(),
                        kind: MirExprKind::Var(idx_name.clone()),
                    }),
                },
            }
        };
        let mut body_stmts: Vec<MirStmt> = Vec::new();
        // bind pattern from a named temp holding the element would copy twice;
        // bind directly from the access expr via a temp let for stability
        let elem_temp = self.fresh("t_elem_");
        let mut s3 = self.subst_now();
        let elem_c = self.mt(&elem_ty, &mut s3);
        let elem_c2 = elem_c.clone();
        body_stmts.push(MirStmt::Let {
            name: elem_temp.clone(),
            ty: elem_c,
            init: Some(elem_access),
        });
        let elem_var = MirExpr {
            ty: elem_c2,
            kind: MirExprKind::Var(elem_temp),
        };
        self.pattern_bind_stmts(&elem_var, pattern, &elem_ty, &mut body_stmts);
        body_stmts.extend(self.lower_block_stmts(body));
        if let Some(fe) = &body.final_expr {
            body_stmts.extend(self.lower_tail(fe, TailMode::Discard));
        }
        self.pop_drop_scope(&mut body_stmts);
        self.scopes.pop();
        self.loop_drop_depths.pop();
        let inc_stmt = MirStmt::Assign {
            target: MirExpr {
                ty: "uint64_t".into(),
                kind: MirExprKind::Var(idx_name.clone()),
            },
            value: MirExpr {
                ty: "uint64_t".into(),
                kind: MirExprKind::CheckedBinOp {
                    op: "+".into(),
                    helper: "hapl_add_u64".into(),
                    left: Box::new(MirExpr {
                        ty: "uint64_t".into(),
                        kind: MirExprKind::Var(idx_name),
                    }),
                    right: Box::new(MirExpr {
                        ty: "uint64_t".into(),
                        kind: MirExprKind::IntLit("1".into()),
                    }),
                },
            },
        };
        body_stmts = rewrite_for_continues(body_stmts, inc_stmt.clone());
        body_stmts.push(inc_stmt);
        out.push(MirStmt::While {
            cond,
            body: body_stmts,
        });
        if matches!(mode, TailMode::Return | TailMode::AssignTo(_)) {
            out.push(MirStmt::Check {
                cond: MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::BoolLit(false),
                },
                label: "for used as a value".into(),
            });
        }
        out
    }

    fn lower_match_tail(
        &mut self,
        expr: &Expr,
        scrutinee: &Expr,
        arms: &[MatchArm],
        mode: TailMode,
    ) -> Vec<MirStmt> {
        let scrut_ty = self
            .expr_types
            .get(&scrutinee.id)
            .cloned()
            .unwrap_or(Type::Error);
        let scrut_init = self.lower_value_expr(scrutinee);
        let scrut_name = self.fresh("t_scrut_");
        let mut subst = self.subst_now();
        let scrut_ty_c = self.mt(&scrut_ty, &mut subst);
        let mut out = vec![MirStmt::Let {
            name: scrut_name.clone(),
            ty: scrut_ty_c.clone(),
            init: Some(scrut_init),
        }];
        let scrut_access = MirExpr {
            ty: scrut_ty_c,
            kind: MirExprKind::Var(scrut_name.clone()),
        };

        // Build if/else-if chain from the last arm backwards.
        let mut else_stmts: Vec<MirStmt> = vec![MirStmt::Check {
            cond: MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::BoolLit(false),
            },
            label: "unreachable match fallthrough".into(),
        }];
        for arm in arms.iter().rev() {
            self.scopes.push(HashMap::new());
            self.push_drop_scope();
            let mut binds: Vec<MirStmt> = Vec::new();
            self.pattern_bind_stmts(&scrut_access, &arm.pattern, &scrut_ty, &mut binds);
            let conds = self.pattern_conds(&scrut_access, &arm.pattern, &scrut_ty);
            let mut cond_m = flatten_conds(conds);
            if let Some(g) = &arm.guard {
                let gm = self.lower_value_expr(g);
                cond_m = MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::RawBinOp {
                        op: "&&".into(),
                        left: Box::new(cond_m),
                        right: Box::new(gm),
                    },
                };
            }
            let mut body: Vec<MirStmt> = Vec::new();
            body.extend(binds);
            body.extend(self.lower_tail(&arm.expr, mode.clone()));
            self.pop_drop_scope(&mut body);
            self.scopes.pop();
            else_stmts = vec![MirStmt::If {
                cond: cond_m,
                then_body: body,
                else_body: else_stmts,
            }];
        }
        out.extend(else_stmts);
        let _ = expr;
        out
    }

    fn lower_try_tail(&mut self, expr: &Expr, inner: &Expr, mode: TailMode) -> Vec<MirStmt> {
        let inner_ty = self
            .expr_types
            .get(&inner.id)
            .cloned()
            .unwrap_or(Type::Error);
        let temp = self.fresh("t_try_");
        let mut subst = self.subst_now();
        let inner_ty_c = self.mt(&inner_ty, &mut subst);
        let tv = self.lower_value_expr(inner);
        let mut out = vec![MirStmt::Let {
            name: temp.clone(),
            ty: inner_ty_c.clone(),
            init: Some(tv),
        }];
        let temp_expr = MirExpr {
            ty: inner_ty_c.clone(),
            kind: MirExprKind::Var(temp.clone()),
        };
        let (is_result, ok_ty, err_ty, result_id, optional_id) = match &inner_ty {
            Type::Nominal(id, args) => {
                let dname = self
                    .defs
                    .get(*id)
                    .map(|d| self.name(d.name))
                    .unwrap_or_default();
                if dname == "Result" && args.len() == 2 {
                    (
                        true,
                        Some(args[0].clone()),
                        Some(args[1].clone()),
                        *id,
                        usize::MAX,
                    )
                } else if dname == "Optional" && args.len() == 1 {
                    (false, Some(args[0].clone()), None, usize::MAX, *id)
                } else {
                    (false, None, None, usize::MAX, usize::MAX)
                }
            }
            _ => (false, None, None, usize::MAX, usize::MAX),
        };
        let _ = (result_id, optional_id);
        if is_result {
            let ret_ty = self
                .fn_ctx
                .as_ref()
                .map(|c| c.ret_ty.clone())
                .unwrap_or(Type::Error);
            let err_tag = self.variant_tag_of(&inner_ty, "Err");
            let cond = MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::RawBinOp {
                    op: "==".into(),
                    left: Box::new(MirExpr {
                        ty: "uint32_t".into(),
                        kind: MirExprKind::Member {
                            base: Box::new(temp_expr.clone()),
                            field: "tag".into(),
                        },
                    }),
                    right: Box::new(MirExpr {
                        ty: "uint32_t".into(),
                        kind: MirExprKind::IntLit(err_tag.to_string()),
                    }),
                },
            };
            let payload = MirExpr {
                ty: err_ty
                    .as_ref()
                    .map(|t| {
                        let mut s = self.subst_now();
                        self.mt(t, &mut s)
                    })
                    .unwrap_or_else(|| "int64_t".into()),
                kind: MirExprKind::Member {
                    base: Box::new(MirExpr {
                        ty: inner_ty_c.clone(),
                        kind: MirExprKind::Member {
                            base: Box::new(temp_expr.clone()),
                            field: "u".into(),
                        },
                    }),
                    field: format!("f{err_tag}"),
                },
            };
            let mut s2 = self.subst_now();
            let ret_c = self.mt(&ret_ty, &mut s2);
            let err_init = MirExpr {
                ty: ret_c.clone(),
                kind: MirExprKind::EnumInit {
                    c_name: ret_c,
                    tag: err_tag,
                    payload: Some(Box::new(payload)),
                },
            };
            let then_body = self.emit_mode_value(err_init, TailMode::Return);
            out.push(MirStmt::If {
                cond,
                then_body,
                else_body: Vec::new(),
            });
            let ok_tag = self.variant_tag_of(&inner_ty, "Ok");
            let ok_access = MirExpr {
                ty: ok_ty
                    .as_ref()
                    .map(|t| {
                        let mut s = self.subst_now();
                        self.mt(t, &mut s)
                    })
                    .unwrap_or_else(|| "int64_t".into()),
                kind: MirExprKind::Member {
                    base: Box::new(MirExpr {
                        ty: inner_ty_c,
                        kind: MirExprKind::Member {
                            base: Box::new(temp_expr),
                            field: "u".into(),
                        },
                    }),
                    field: format!("f{ok_tag}"),
                },
            };
            out.extend(self.emit_mode_value(ok_access, mode));
            let _ = expr;
            out
        } else if ok_ty.is_some() {
            // Optional
            let none_tag = self.variant_tag_of(&inner_ty, "None");
            let cond = MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::RawBinOp {
                    op: "==".into(),
                    left: Box::new(MirExpr {
                        ty: "uint32_t".into(),
                        kind: MirExprKind::Member {
                            base: Box::new(temp_expr.clone()),
                            field: "tag".into(),
                        },
                    }),
                    right: Box::new(MirExpr {
                        ty: "uint32_t".into(),
                        kind: MirExprKind::IntLit(none_tag.to_string()),
                    }),
                },
            };
            let ret_ty = self
                .fn_ctx
                .as_ref()
                .map(|c| c.ret_ty.clone())
                .unwrap_or(Type::Error);
            let mut s2 = self.subst_now();
            let ret_c = self.mt(&ret_ty, &mut s2);
            let none_init = MirExpr {
                ty: ret_c.clone(),
                kind: MirExprKind::EnumInit {
                    c_name: ret_c,
                    tag: none_tag,
                    payload: None,
                },
            };
            let then_body = self.emit_mode_value(none_init, TailMode::Return);
            out.push(MirStmt::If {
                cond,
                then_body,
                else_body: Vec::new(),
            });
            let some_tag = self.variant_tag_of(&inner_ty, "Some");
            let some_access = MirExpr {
                ty: ok_ty
                    .as_ref()
                    .map(|t| {
                        let mut s = self.subst_now();
                        self.mt(t, &mut s)
                    })
                    .unwrap_or_else(|| "int64_t".into()),
                kind: MirExprKind::Member {
                    base: Box::new(MirExpr {
                        ty: inner_ty_c,
                        kind: MirExprKind::Member {
                            base: Box::new(temp_expr),
                            field: "u".into(),
                        },
                    }),
                    field: format!("f{some_tag}"),
                },
            };
            out.extend(self.emit_mode_value(some_access, mode));
            out
        } else {
            self.unsupported(
                "'?' requires Result or Optional at this position",
                expr.span,
            );
            out
        }
    }

    fn variant_tag_of(&self, ty: &Type, variant: &str) -> u32 {
        if let Type::Nominal(id, _) = ty {
            if let Some(def) = self.defs.get(*id) {
                if let Some(vars) = def.enum_variants() {
                    for (i, (n, _)) in vars.iter().enumerate() {
                        if self.name(*n) == variant {
                            return i as u32;
                        }
                    }
                }
            }
        }
        0
    }

    fn pattern_conds(&mut self, scrut: &MirExpr, pat: &Pattern, scrut_ty: &Type) -> Vec<MirExpr> {
        match &pat.kind {
            PatternKind::Wildcard | PatternKind::Binder(_) => vec![MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::BoolLit(true),
            }],
            PatternKind::BoolLit(b) => vec![eq_expr(
                scrut.clone(),
                MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::BoolLit(*b),
                },
            )],
            PatternKind::IntLit(raw) => vec![eq_expr(
                scrut.clone(),
                MirExpr {
                    ty: scrut.ty.clone(),
                    kind: MirExprKind::IntLit(raw.clone()),
                },
            )],
            PatternKind::FloatLit(raw) => vec![eq_expr(
                scrut.clone(),
                MirExpr {
                    ty: scrut.ty.clone(),
                    kind: MirExprKind::FloatLit(raw.clone()),
                },
            )],
            PatternKind::StrLit(s) => vec![MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::CallFn {
                    name: "hapl_str_equal".into(),
                    args: vec![
                        MirCallArg {
                            inout: false,
                            expr: scrut.clone(),
                        },
                        MirCallArg {
                            inout: false,
                            expr: MirExpr {
                                ty: "hapl_String".into(),
                                kind: MirExprKind::StrLit(s.clone()),
                            },
                        },
                    ],
                },
            }],
            PatternKind::CharLit(raw) => vec![eq_expr(
                scrut.clone(),
                MirExpr {
                    ty: "uint32_t".into(),
                    kind: MirExprKind::CharLit(char_raw_value(raw)),
                },
            )],
            PatternKind::Variant { name, args, .. } => {
                let tag = self.variant_tag_of(scrut_ty, &self.name(*name));
                let mut conds = vec![MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::RawBinOp {
                        op: "==".into(),
                        left: Box::new(MirExpr {
                            ty: "uint32_t".into(),
                            kind: MirExprKind::Member {
                                base: Box::new(scrut.clone()),
                                field: "tag".into(),
                            },
                        }),
                        right: Box::new(MirExpr {
                            ty: "uint32_t".into(),
                            kind: MirExprKind::IntLit(tag.to_string()),
                        }),
                    },
                }];
                let payloads = self.payload_accesses(scrut, scrut_ty, pat);
                for (i, a) in args.iter().enumerate() {
                    if let Some((acc, aty)) = payloads.get(i) {
                        conds.extend(self.pattern_conds(acc, a, aty));
                    }
                }
                conds
            }
            PatternKind::StructVariant { name, fields, .. } => {
                let tag = self.variant_tag_of(scrut_ty, &self.name(*name));
                let mut conds = vec![MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::RawBinOp {
                        op: "==".into(),
                        left: Box::new(MirExpr {
                            ty: "uint32_t".into(),
                            kind: MirExprKind::Member {
                                base: Box::new(scrut.clone()),
                                field: "tag".into(),
                            },
                        }),
                        right: Box::new(MirExpr {
                            ty: "uint32_t".into(),
                            kind: MirExprKind::IntLit(tag.to_string()),
                        }),
                    },
                }];
                let (def_id, def_args) = match scrut_ty {
                    Type::Nominal(id, a) => (*id, a.clone()),
                    _ => (usize::MAX, Vec::new()),
                };
                let subst_map = self.def_subst_map(def_id, &def_args);
                for (fname, _, fpat) in fields {
                    let (ftype, access) =
                        self.struct_variant_field_access(scrut, *fname, def_id, &subst_map, *name);
                    conds.extend(self.pattern_conds(&access, fpat, &ftype));
                }
                conds
            }
            PatternKind::Tuple(ps) => {
                let mut conds = Vec::new();
                let elems = match scrut_ty {
                    Type::Tuple(ts) => ts.clone(),
                    _ => vec![Type::Error; ps.len()],
                };
                for (i, p) in ps.iter().enumerate() {
                    let et = elems.get(i).cloned().unwrap_or(Type::Error);
                    let mut subst = self.subst_now();
                    let et_c = self.mt(&et, &mut subst);
                    let acc = MirExpr {
                        ty: et_c,
                        kind: MirExprKind::Member {
                            base: Box::new(scrut.clone()),
                            field: format!("f{i}"),
                        },
                    };
                    conds.extend(self.pattern_conds(&acc, p, &et));
                }
                conds
            }
            PatternKind::Array(ps) => {
                let elem = match scrut_ty {
                    Type::Slice(e) | Type::Array(e, _) => (**e).clone(),
                    _ => Type::Error,
                };
                let mut conds = Vec::new();
                for (i, p) in ps.iter().enumerate() {
                    let mut subst = self.subst_now();
                    let et_c = self.mt(&elem, &mut subst);
                    let acc = MirExpr {
                        ty: et_c,
                        kind: MirExprKind::IndexChecked {
                            base: Box::new(scrut.clone()),
                            index: Box::new(MirExpr {
                                ty: "uint64_t".into(),
                                kind: MirExprKind::IntLit(i.to_string()),
                            }),
                        },
                    };
                    conds.extend(self.pattern_conds(&acc, p, &elem));
                }
                conds
            }
            PatternKind::Or(alts) => {
                let mut result: Option<MirExpr> = None;
                for alt in alts {
                    let cs = self.pattern_conds(scrut, alt, scrut_ty);
                    let flat = flatten_conds(cs);
                    result = Some(match result {
                        None => flat,
                        Some(prev) => MirExpr {
                            ty: "bool".into(),
                            kind: MirExprKind::RawBinOp {
                                op: "||".into(),
                                left: Box::new(prev),
                                right: Box::new(flat),
                            },
                        },
                    });
                }
                vec![result.unwrap_or(MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::BoolLit(false),
                })]
            }
            PatternKind::Range { lo, hi, inclusive } => {
                let lo_c = pattern_lit_expr(lo, scrut);
                let hi_c = pattern_lit_expr(hi, scrut);
                let ge = MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::RawBinOp {
                        op: ">=".into(),
                        left: Box::new(scrut.clone()),
                        right: Box::new(lo_c),
                    },
                };
                let hi_op = if *inclusive { "<=" } else { "<" };
                let le = MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::RawBinOp {
                        op: hi_op.into(),
                        left: Box::new(scrut.clone()),
                        right: Box::new(hi_c),
                    },
                };
                vec![ge, le]
            }
        }
    }

    fn struct_variant_field_access(
        &mut self,
        scrut: &MirExpr,
        fname: Symbol,
        def_id: usize,
        subst_map: &HashMap<Symbol, Type>,
        vname: Symbol,
    ) -> (Type, MirExpr) {
        let fname_s = self.name(fname);
        let mut subst = subst_map.clone();
        for (k, v) in self.subst_now() {
            subst.entry(k).or_insert(v);
        }
        let mut fty = Type::Error;
        if let Some(def) = self.defs.get(def_id) {
            if let Some(vars) = def.enum_variants() {
                for (n, payload) in vars {
                    if *n == vname {
                        if let Payload::Struct(fs) = payload {
                            for (fn_, ft) in fs {
                                if *fn_ == fname {
                                    fty = ft.substitute_params(subst_map);
                                }
                            }
                        }
                    }
                }
            }
        }
        let mut s2 = subst.clone();
        let fc = self.mt(&fty, &mut s2);
        let enum_c = scrut.ty.clone();
        let payload_struct_c = format!("{enum_c}__{}", sanitize(&self.name(vname)));
        let tag = self.variant_tag_of(&Type::Nominal(def_id, Vec::new()), &self.name(vname));
        let tagged = MirExpr {
            ty: payload_struct_c.clone(),
            kind: MirExprKind::Member {
                base: Box::new(MirExpr {
                    ty: enum_c,
                    kind: MirExprKind::Member {
                        base: Box::new(scrut.clone()),
                        field: "u".into(),
                    },
                }),
                field: format!("f{tag}"),
            },
        };
        let mut access = MirExpr {
            ty: fc.clone(),
            kind: MirExprKind::Member {
                base: Box::new(tagged),
                field: field_name(fname_s.as_str()),
            },
        };
        if contains_nominal(&fty, def_id) {
            access = MirExpr {
                ty: fc,
                kind: MirExprKind::Deref {
                    expr: Box::new(access),
                },
            };
        }
        (fty, access)
    }

    // ---------- value expressions ----------

    fn lower_value_expr(&mut self, e: &Expr) -> MirExpr {
        let ty_c = self.expr_ty_c(e);
        match &e.kind {
            ExprKind::IntLit(raw) => MirExpr {
                ty: ty_c,
                kind: MirExprKind::IntLit(raw.clone()),
            },
            ExprKind::FloatLit(raw) => MirExpr {
                ty: ty_c,
                kind: MirExprKind::FloatLit(raw.clone()),
            },
            ExprKind::StrLit(s) => MirExpr {
                ty: "hapl_String".into(),
                kind: MirExprKind::StrLit(s.clone()),
            },
            ExprKind::CharLit(raw) => MirExpr {
                ty: "uint32_t".into(),
                kind: MirExprKind::CharLit(char_raw_value(raw)),
            },
            ExprKind::BoolLit(b) => MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::BoolLit(*b),
            },
            ExprKind::Ident(sym) => self.lower_ident_value(e, *sym),
            ExprKind::Interp(parts) => {
                let mut mir_parts = Vec::new();
                for p in parts {
                    match &p.kind {
                        StrPartKind::Text(t) => mir_parts.push(MirExpr {
                            ty: "hapl_String".into(),
                            kind: MirExprKind::StrLit(t.clone()),
                        }),
                        StrPartKind::Expr(inner) => {
                            let v = self.lower_value_expr(inner);
                            let ht = self
                                .expr_types
                                .get(&inner.id)
                                .cloned()
                                .unwrap_or(Type::Error);
                            mir_parts.push(self.stringify_expr(v, &ht));
                        }
                    }
                }
                MirExpr {
                    ty: "hapl_String".into(),
                    kind: MirExprKind::StringConcat { parts: mir_parts },
                }
            }
            ExprKind::Tuple(elems) => {
                if elems.is_empty() {
                    return MirExpr {
                        ty: "uint8_t".into(),
                        kind: MirExprKind::IntLit("0".into()),
                    };
                }
                let fields = elems
                    .iter()
                    .enumerate()
                    .map(|(i, el)| {
                        if let ExprKind::Ident(s) = &el.kind {
                            self.mark_transferred(*s);
                        }
                        (format!("f{i}"), self.lower_value_expr(el))
                    })
                    .collect();
                MirExpr {
                    ty: ty_c.clone(),
                    kind: MirExprKind::StructInit {
                        c_name: ty_c,
                        fields,
                    },
                }
            }
            ExprKind::VecLit(elems) => {
                let vals: Vec<MirExpr> = elems
                    .iter()
                    .map(|el| {
                        if let ExprKind::Ident(s) = &el.kind {
                            self.mark_transferred(*s);
                        }
                        self.lower_value_expr(el)
                    })
                    .collect();
                MirExpr {
                    ty: ty_c.clone(),
                    kind: MirExprKind::VecLit { elems: vals },
                }
            }
            ExprKind::Array(elems) => {
                let vals: Vec<MirExpr> = elems
                    .iter()
                    .map(|el| {
                        if let ExprKind::Ident(s) = &el.kind {
                            self.mark_transferred(*s);
                        }
                        self.lower_value_expr(el)
                    })
                    .collect();
                MirExpr {
                    ty: ty_c.clone(),
                    kind: MirExprKind::ArrayInit {
                        c_name: ty_c,
                        elems: vals,
                    },
                }
            }
            ExprKind::Call { callee, args } => self.lower_call(e, callee, args),
            ExprKind::Index { base, index } => {
                // String indexing is byte-indexed scalar access (runtime helper)
                let bt = self
                    .expr_types
                    .get(&base.id)
                    .cloned()
                    .unwrap_or(Type::Error);
                if matches!(bt, Type::Str) {
                    let b = self.lower_value_expr(base);
                    let i = self.lower_value_expr(index);
                    return MirExpr {
                        ty: "uint32_t".into(),
                        kind: MirExprKind::CallFn {
                            name: "hapl_str_char_at".into(),
                            args: vec![
                                MirCallArg {
                                    inout: false,
                                    expr: b,
                                },
                                MirCallArg {
                                    inout: false,
                                    expr: MirExpr {
                                        ty: "uint64_t".into(),
                                        kind: MirExprKind::Cast {
                                            expr: Box::new(i),
                                            to: "uint64_t".into(),
                                        },
                                    },
                                },
                            ],
                        },
                    };
                }
                let b = self.lower_value_expr(base);
                let i = self.lower_value_expr(index);
                MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::IndexChecked {
                        base: Box::new(b),
                        index: Box::new(i),
                    },
                }
            }
            ExprKind::SliceRange { base, lo, hi } => {
                let bt = self
                    .expr_types
                    .get(&base.id)
                    .cloned()
                    .unwrap_or(Type::Error);
                let b = self.lower_value_expr(base);
                let lo_m = self.lower_value_expr(lo);
                let hi_m = self.lower_value_expr(hi);
                let lo64 = MirExpr {
                    ty: "uint64_t".into(),
                    kind: MirExprKind::Cast {
                        expr: Box::new(lo_m),
                        to: "uint64_t".into(),
                    },
                };
                let hi64 = MirExpr {
                    ty: "uint64_t".into(),
                    kind: MirExprKind::Cast {
                        expr: Box::new(hi_m),
                        to: "uint64_t".into(),
                    },
                };
                if matches!(bt, Type::Str) {
                    return MirExpr {
                        ty: "hapl_String".into(),
                        kind: MirExprKind::CallFn {
                            name: "hapl_str_slice".into(),
                            args: vec![
                                MirCallArg {
                                    inout: false,
                                    expr: b,
                                },
                                MirCallArg {
                                    inout: false,
                                    expr: lo64,
                                },
                                MirCallArg {
                                    inout: false,
                                    expr: hi64,
                                },
                            ],
                        },
                    };
                }
                let elem_ty = match &bt {
                    Type::Slice(e2) | Type::Array(e2, _) => (**e2).clone(),
                    Type::Nominal(_, a) if !a.is_empty() => a[0].clone(),
                    _ => Type::Error,
                };
                let mut subst2 = self.subst_now();
                let elem_c = self.mt(&elem_ty, &mut subst2);
                let lo64_for_len = lo64.clone();
                let ptr_expr = match &bt {
                    Type::Array(_, _) => MirExpr {
                        ty: format!("{elem_c}*"),
                        kind: MirExprKind::Cast {
                            expr: Box::new(MirExpr {
                                ty: format!("{elem_c}*"),
                                kind: MirExprKind::RawBinOp {
                                    op: "+".into(),
                                    left: Box::new(MirExpr {
                                        ty: format!("{elem_c}*"),
                                        kind: MirExprKind::Member {
                                            base: Box::new(b.clone()),
                                            field: "elems".into(),
                                        },
                                    }),
                                    right: Box::new(lo64),
                                },
                            }),
                            to: format!("{elem_c}*"),
                        },
                    },
                    _ => MirExpr {
                        ty: format!("{elem_c}*"),
                        kind: MirExprKind::Cast {
                            expr: Box::new(MirExpr {
                                ty: format!("{elem_c}*"),
                                kind: MirExprKind::RawBinOp {
                                    op: "+".into(),
                                    left: Box::new(MirExpr {
                                        ty: format!("{elem_c}*"),
                                        kind: MirExprKind::Member {
                                            base: Box::new(b.clone()),
                                            field: "ptr".into(),
                                        },
                                    }),
                                    right: Box::new(lo64),
                                },
                            }),
                            to: format!("{elem_c}*"),
                        },
                    },
                };
                let len_expr = MirExpr {
                    ty: "uint64_t".into(),
                    kind: MirExprKind::CheckedBinOp {
                        op: "-".into(),
                        helper: "hapl_sub_u64".into(),
                        left: Box::new(hi64),
                        right: Box::new(lo64_for_len),
                    },
                };
                MirExpr {
                    ty: ty_c.clone(),
                    kind: MirExprKind::StructInit {
                        c_name: ty_c,
                        fields: vec![("ptr".to_string(), ptr_expr), ("len".to_string(), len_expr)],
                    },
                }
            }
            ExprKind::Member {
                base,
                name,
                name_span,
            } => self.lower_member_value(e, base, *name, *name_span),
            ExprKind::With { base, fields } => {
                let bt = self
                    .expr_types
                    .get(&base.id)
                    .cloned()
                    .unwrap_or(Type::Error);
                let mut subst = self.subst_now();
                let ty_c2 = self.mt(&bt, &mut subst);
                if let ExprKind::Ident(s) = &base.kind {
                    self.mark_transferred(*s);
                }
                let base_m = self.lower_value_expr(base);
                let def_fields = self.struct_fields_of(&bt);
                let mut inits = Vec::new();
                for (fname, fty) in &def_fields {
                    let fname_s = self.name(*fname);
                    let found = fields.iter().find(|f| f.name == *fname);
                    let v = match found {
                        Some(f) => {
                            if let ExprKind::Ident(s) = &f.value.kind {
                                self.mark_transferred(*s);
                            }
                            self.lower_value_expr(&f.value)
                        }
                        None => {
                            let mut s2 = self.subst_now();
                            let fc = self.mt(fty, &mut s2);
                            MirExpr {
                                ty: fc,
                                kind: MirExprKind::Member {
                                    base: Box::new(base_m.clone()),
                                    field: field_name(fname_s.as_str()),
                                },
                            }
                        }
                    };
                    inits.push((field_name(fname_s.as_str()), v));
                }
                MirExpr {
                    ty: ty_c2.clone(),
                    kind: MirExprKind::StructInit {
                        c_name: ty_c2,
                        fields: inits,
                    },
                }
            }
            ExprKind::Construct {
                type_name, fields, ..
            } => {
                let bt = self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error);
                let mut subst = self.subst_now();
                let ty_c2 = self.mt(&bt, &mut subst);
                let def_fields = self.struct_fields_of(&bt);
                let mut inits = Vec::new();
                for (fname, _) in &def_fields {
                    let fname_s = self.name(*fname);
                    let found = fields.iter().find(|f| f.name == *fname);
                    let v = match found {
                        Some(f) => {
                            if let ExprKind::Ident(s) = &f.value.kind {
                                self.mark_transferred(*s);
                            }
                            self.lower_value_expr(&f.value)
                        }
                        None => MirExpr {
                            ty: "int64_t".into(),
                            kind: MirExprKind::ZeroInit,
                        },
                    };
                    inits.push((field_name(fname_s.as_str()), v));
                }
                let _ = type_name;
                MirExpr {
                    ty: ty_c2.clone(),
                    kind: MirExprKind::StructInit {
                        c_name: ty_c2,
                        fields: inits,
                    },
                }
            }
            ExprKind::Unop { op, expr } => {
                let v = self.lower_value_expr(expr);
                match op {
                    UnOp::Not => MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::UnaryOp {
                            op: "!".into(),
                            expr: Box::new(v),
                        },
                    },
                    UnOp::Neg => {
                        let vt = self
                            .expr_types
                            .get(&expr.id)
                            .cloned()
                            .unwrap_or(Type::Error);
                        let mut subst = self.subst_now();
                        let vc = self.mt(&vt, &mut subst);
                        match vc.as_str() {
                            "float" | "double" => MirExpr {
                                ty: vc,
                                kind: MirExprKind::UnaryOp {
                                    op: "-".into(),
                                    expr: Box::new(v),
                                },
                            },
                            _ => {
                                let helper = format!("hapl_sub_{}", int_suffix(&vc));
                                let zero = MirExpr {
                                    ty: vc.clone(),
                                    kind: MirExprKind::IntLit("0".into()),
                                };
                                MirExpr {
                                    ty: vc.clone(),
                                    kind: MirExprKind::CallFn {
                                        name: helper,
                                        args: vec![
                                            MirCallArg {
                                                inout: false,
                                                expr: zero,
                                            },
                                            MirCallArg {
                                                inout: false,
                                                expr: v,
                                            },
                                        ],
                                    },
                                }
                            }
                        }
                    }
                }
            }
            ExprKind::BinOp { op, left, right } => {
                let l = self.lower_value_expr(left);
                let r = self.lower_value_expr(right);
                self.binop_expr(*op, l, r, e, left, right)
            }
            ExprKind::Comptime(inner) => self.lower_value_expr(inner),
            ExprKind::Lambda { .. } => self.lambda_closure_expr(e),
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                let simple_final = |b: &Block| -> Option<Expr> {
                    if b.stmts.is_empty() {
                        b.final_expr.as_ref().map(|e| (**e).clone())
                    } else {
                        None
                    }
                };
                let then_final = simple_final(then_block);
                let else_simple: Option<Box<Expr>> = match else_expr {
                    Some(el) => match &el.kind {
                        ExprKind::Block(b) => simple_final(b).map(Box::new),
                        ExprKind::If { .. } => Some(el.clone()),
                        _ => None,
                    },
                    None => None,
                };
                if let (Some(tf), Some(el)) = (then_final, else_simple) {
                    let cond_m = self.lower_value_expr(cond);
                    let then_m = self.lower_value_expr(&tf);
                    let else_m = self.lower_value_expr(&el);
                    let ty2 = then_m.ty.clone();
                    return MirExpr {
                        ty: ty2,
                        kind: MirExprKind::Ternary {
                            cond: Box::new(cond_m),
                            then_expr: Box::new(then_m),
                            else_expr: Box::new(else_m),
                        },
                    };
                }
                self.unsupported(
                    "complex if/match expressions are only supported in statement/tail position in the v1 backend (bind them to a variable first)",
                    e.span,
                );
                MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::ZeroInit,
                }
            }
            ExprKind::Try(_)
            | ExprKind::Match { .. }
            | ExprKind::Block(_)
            | ExprKind::Region(_)
            | ExprKind::Unsafe(_)
            | ExprKind::While { .. }
            | ExprKind::For { .. } => {
                self.unsupported("this expression form is only supported in statement/tail position in the v1 backend", e.span);
                MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::ZeroInit,
                }
            }
            ExprKind::Assign { .. } => {
                self.unsupported(
                    "assignment as a value is not supported by the v1 backend",
                    e.span,
                );
                MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::ZeroInit,
                }
            }
        }
    }

    fn struct_fields_of(&self, ty: &Type) -> Vec<(Symbol, Type)> {
        let Type::Nominal(id, args) = ty else {
            return Vec::new();
        };
        let Some(def) = self.defs.get(*id) else {
            return Vec::new();
        };
        let subst = self.def_subst_map(*id, args);
        match &def.kind {
            NominalKind::Struct { fields } => fields
                .iter()
                .map(|(n, t)| (*n, t.substitute_params(&subst)))
                .collect(),
            _ => Vec::new(),
        }
    }

    fn lower_ident_value(&mut self, e: &Expr, sym: Symbol) -> MirExpr {
        if let Some(sv) = self.lookup_scope(sym) {
            return self.access_expr(sv);
        }
        let ty_c = self.expr_ty_c(e);
        // globals
        if self.values.contains_key(&sym) {
            let cname = format!("hapl__{}", sanitize(&self.name(sym)));
            let is_fn = matches!(self.values.get(&sym).map(|v| &v.ty), Some(Type::Fn(_, _)));
            if is_fn {
                // function as value → closure init with NULL env (generic handled at call sites;
                // a bare generic fn value instantiation is unsupported in v1)
                let gps: BoundList = self
                    .generic_fns
                    .get(&sym)
                    .map(|v| v.0.clone())
                    .unwrap_or_default();
                if gps.is_empty() {
                    let fn_c = format!("hapl__{}", sanitize(&self.name(sym)));
                    // closure typedef from fn sig
                    let (ps, ret) = self.fn_sigs.get(&fn_c).cloned().unwrap_or_default();
                    let mut all = vec!["void*".to_string()];
                    all.extend(ps.iter().cloned());
                    let key = format!("fn({})->{}", all.join(","), ret);
                    let closure_ty = format!("hapl__fn_{}", stable_hash(&key));
                    if !self.typedefs.contains_key(&closure_ty) {
                        self.typedefs.insert(
                            closure_ty.clone(),
                            MirTypeKind::Closure {
                                params: all,
                                ret: ret.clone(),
                            },
                        );
                    }
                    let fn_name = self.env_adapter_for(&fn_c, &ps, &ret);
                    return MirExpr {
                        ty: closure_ty.clone(),
                        kind: MirExprKind::ClosureInit {
                            fn_name,
                            closure_ty,
                            env: None,
                        },
                    };
                }
                self.unsupported(
                    "generic function used as a value is not supported in the v1 backend",
                    e.span,
                );
                return MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::ZeroInit,
                };
            }
            return MirExpr {
                ty: ty_c,
                kind: MirExprKind::Var(cname),
            };
        }
        // unit variant constructors
        if let Some((def_id, vname, _payload)) = self.find_variant(sym) {
            let tag = self.variant_tag_of(&Type::Nominal(def_id, Vec::new()), &self.name(vname));
            let ty_t = self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error);
            let mut subst = self.subst_now();
            let ty_c2 = self.mt(&ty_t, &mut subst);
            return MirExpr {
                ty: ty_c2.clone(),
                kind: MirExprKind::EnumInit {
                    c_name: ty_c2,
                    tag,
                    payload: None,
                },
            };
        }
        // `result` pseudo-variable in ensures clauses
        if self.name(sym) == "result" {
            if let Some(ctx) = &self.fn_ctx {
                if let Some(rv) = &ctx.result_var {
                    return MirExpr {
                        ty: ctx.ret_c.clone(),
                        kind: MirExprKind::Var(rv.clone()),
                    };
                }
            }
        }
        self.unsupported(
            format!(
                "name '{}' cannot be lowered (not a local, global, or function)",
                self.name(sym)
            ),
            e.span,
        );
        MirExpr {
            ty: ty_c,
            kind: MirExprKind::ZeroInit,
        }
    }

    fn find_variant(&self, sym: Symbol) -> Option<(usize, Symbol, Payload)> {
        for (id, def) in self.defs.iter().enumerate() {
            if let Some(vars) = def.enum_variants() {
                for (n, p) in vars {
                    if *n == sym {
                        return Some((id, *n, p.clone()));
                    }
                }
            }
        }
        None
    }

    fn lower_member_value(
        &mut self,
        e: &Expr,
        base: &Expr,
        name: Symbol,
        name_span: Span,
    ) -> MirExpr {
        let mname = self.name(name);
        let ty_c = self.expr_ty_c(e);
        // Type.Variant unit values
        if let ExprKind::Ident(tsym) = &base.kind {
            if self.lookup_scope(*tsym).is_none() {
                if let Some(def_id) = self.defs.iter().position(|d| d.name == *tsym) {
                    if let Some(vars) = self
                        .defs
                        .get(def_id)
                        .and_then(|d| d.enum_variants().cloned())
                    {
                        for (vn, payload) in &vars {
                            if self.name(*vn) == mname && matches!(payload, Payload::Unit) {
                                let tag =
                                    self.variant_tag_of(&Type::Nominal(def_id, Vec::new()), &mname);
                                return MirExpr {
                                    ty: ty_c.clone(),
                                    kind: MirExprKind::EnumInit {
                                        c_name: ty_c,
                                        tag,
                                        payload: None,
                                    },
                                };
                            }
                        }
                    }
                }
            }
        }
        // old.<field> snapshots
        if let ExprKind::Ident(bsym) = &base.kind {
            if self.name(*bsym) == "old" {
                if let Some(ctx) = &self.fn_ctx {
                    if let Some(snap) = ctx.old_map.get(&mname) {
                        return MirExpr {
                            ty: ty_c,
                            kind: MirExprKind::Var(snap.clone()),
                        };
                    }
                }
            }
        }
        let bt = self
            .expr_types
            .get(&base.id)
            .cloned()
            .unwrap_or(Type::Error);
        let b = self.lower_value_expr(base);
        if mname == "length" {
            return MirExpr {
                ty: "uint64_t".into(),
                kind: MirExprKind::Cast {
                    expr: Box::new(MirExpr {
                        ty: "uint64_t".into(),
                        kind: MirExprKind::Member {
                            base: Box::new(b),
                            field: "len".into(),
                        },
                    }),
                    to: "uint64_t".into(),
                },
            };
        }
        if mname == "raw" {
            return MirExpr {
                ty: ty_c,
                kind: MirExprKind::Member {
                    base: Box::new(b),
                    field: "v".into(),
                },
            };
        }
        let _ = name_span;
        let field = if !mname.is_empty() && mname.chars().all(|c| c.is_ascii_digit()) {
            format!("f{mname}")
        } else {
            field_name(&mname)
        };
        let member = MirExpr {
            ty: ty_c.clone(),
            kind: MirExprKind::Member {
                base: Box::new(b),
                field,
            },
        };
        if let Type::Nominal(def_id, _) = &bt {
            let result_ty = self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error);
            if contains_nominal(&result_ty, *def_id)
                && matches!(result_ty, Type::Nominal(r, _) if r == *def_id)
            {
                return MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::Deref {
                        expr: Box::new(member),
                    },
                };
            }
        }
        member
    }

    fn stringify_expr(&mut self, v: MirExpr, hapl_ty: &Type) -> MirExpr {
        let (helper, cast_to): (&'static str, Option<&'static str>) = match hapl_ty {
            Type::Str => return v,
            Type::Int(k) => {
                if k.is_signed() {
                    (
                        "hapl_to_string_i64",
                        if v.ty == "int64_t" {
                            None
                        } else {
                            Some("int64_t")
                        },
                    )
                } else {
                    (
                        "hapl_to_string_u64",
                        if v.ty == "uint64_t" {
                            None
                        } else {
                            Some("uint64_t")
                        },
                    )
                }
            }
            Type::Float(FloatKind::F32) => ("hapl_to_string_f32", None),
            Type::Float(FloatKind::F64) => ("hapl_to_string_f64", None),
            Type::Bool => ("hapl_to_string_bool", None),
            Type::Char => ("hapl_to_string_char", None),
            _ => {
                self.unsupported(
                    format!(
                        "to_string on type {} is not supported by the v1 backend",
                        self.type_desc(hapl_ty)
                    ),
                    Span {
                        file: crate::span::FileId(0),
                        start: 0,
                        end: 0,
                    },
                );
                ("hapl_to_string_i64", Some("int64_t"))
            }
        };
        let inner = match cast_to {
            Some(to) => MirExpr {
                ty: to.to_string(),
                kind: MirExprKind::Cast {
                    expr: Box::new(v),
                    to: to.to_string(),
                },
            },
            None => v,
        };
        MirExpr {
            ty: "hapl_String".into(),
            kind: MirExprKind::ToString {
                helper: helper.to_string(),
                expr: Box::new(inner),
            },
        }
    }

    fn binop_expr(
        &mut self,
        op: BinOp,
        l: MirExpr,
        r: MirExpr,
        e: &Expr,
        left: &Expr,
        _right: &Expr,
    ) -> MirExpr {
        let lt = self
            .expr_types
            .get(&left.id)
            .cloned()
            .unwrap_or(Type::Error);
        let mut subst = self.subst_now();
        let lt_c = self.mt(&lt, &mut subst);
        let ty_c = self.expr_ty_c(e);
        match op {
            BinOp::And => MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::RawBinOp {
                    op: "&&".into(),
                    left: Box::new(l),
                    right: Box::new(r),
                },
            },
            BinOp::Or => MirExpr {
                ty: "bool".into(),
                kind: MirExprKind::RawBinOp {
                    op: "||".into(),
                    left: Box::new(l),
                    right: Box::new(r),
                },
            },
            BinOp::Eq | BinOp::NotEq => {
                let eq_helper: Option<String> = match self.typedefs.get(&lt_c) {
                    Some(
                        MirTypeKind::Enum { .. }
                        | MirTypeKind::Struct { .. }
                        | MirTypeKind::TupleDef { .. }
                        | MirTypeKind::Opaque { .. }
                        | MirTypeKind::Closure { .. },
                    ) => Some(format!("hapl_eq_{}", sanitize(&lt_c))),
                    Some(MirTypeKind::VecOf { elem }) => {
                        Some(format!("hapl_vec_eq_{}", sanitize(elem)))
                    }
                    Some(MirTypeKind::Slice { elem }) => {
                        Some(format!("hapl_slice_eq_{}", sanitize(elem)))
                    }
                    Some(MirTypeKind::ArrayDef { elem, len }) => {
                        Some(format!("hapl_array_eq_{}_{}", sanitize(elem), len))
                    }
                    _ => None,
                };
                let base = if lt_c == "hapl_String" {
                    MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::CallFn {
                            name: "hapl_str_equal".into(),
                            args: vec![
                                MirCallArg {
                                    inout: false,
                                    expr: l,
                                },
                                MirCallArg {
                                    inout: false,
                                    expr: r,
                                },
                            ],
                        },
                    }
                } else if let Some(helper) = eq_helper.clone() {
                    MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::CallFn {
                            name: helper,
                            args: vec![
                                MirCallArg {
                                    inout: false,
                                    expr: l,
                                },
                                MirCallArg {
                                    inout: false,
                                    expr: r,
                                },
                            ],
                        },
                    }
                } else {
                    MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::RawBinOp {
                            op: if op == BinOp::Eq {
                                "==".into()
                            } else {
                                "!=".into()
                            },
                            left: Box::new(l),
                            right: Box::new(r),
                        },
                    }
                };
                if op == BinOp::NotEq && eq_helper.is_none() && lt_c != "hapl_String" {
                    base
                } else if op == BinOp::NotEq {
                    MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::UnaryOp {
                            op: "!".into(),
                            expr: Box::new(base),
                        },
                    }
                } else {
                    base
                }
            }
            BinOp::Lt | BinOp::LtEq | BinOp::Gt | BinOp::GtEq => {
                if lt_c == "hapl_String" {
                    let cmp = MirExpr {
                        ty: "int32_t".into(),
                        kind: MirExprKind::CallFn {
                            name: "hapl_str_cmp".into(),
                            args: vec![
                                MirCallArg {
                                    inout: false,
                                    expr: l,
                                },
                                MirCallArg {
                                    inout: false,
                                    expr: r,
                                },
                            ],
                        },
                    };
                    return MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::RawBinOp {
                            op: binop_str(op).into(),
                            left: Box::new(cmp),
                            right: Box::new(MirExpr {
                                ty: "int32_t".into(),
                                kind: MirExprKind::IntLit("0".into()),
                            }),
                        },
                    };
                }
                // nominal comparison via operator table (custom or generated)
                if let Type::Nominal(def_id, def_args) = &lt {
                    let op_s = binop_str(op);
                    if let Some(m) = self.op_call_expr(
                        *def_id,
                        op_s,
                        &[l.clone(), r.clone()],
                        def_args,
                        lt.clone(),
                    ) {
                        return m;
                    }
                    // generated comparison on repr
                    let (lraw, rraw) = (self.raw_of(l, &lt), self.raw_of(r, &lt));
                    return MirExpr {
                        ty: "bool".into(),
                        kind: MirExprKind::RawBinOp {
                            op: op_s.into(),
                            left: Box::new(lraw),
                            right: Box::new(rraw),
                        },
                    };
                }
                MirExpr {
                    ty: "bool".into(),
                    kind: MirExprKind::RawBinOp {
                        op: binop_str(op).into(),
                        left: Box::new(l),
                        right: Box::new(r),
                    },
                }
            }
            BinOp::Add | BinOp::Sub | BinOp::Mul | BinOp::Div | BinOp::Mod => {
                if lt_c == "hapl_String" && op == BinOp::Add {
                    return MirExpr {
                        ty: "hapl_String".into(),
                        kind: MirExprKind::StringConcat { parts: vec![l, r] },
                    };
                }
                if let Type::Nominal(def_id, def_args) = &lt {
                    let op_s = binop_str(op);
                    if let Some(m) = self.op_call_expr(
                        *def_id,
                        op_s,
                        &[l.clone(), r.clone()],
                        def_args,
                        lt.clone(),
                    ) {
                        return m;
                    }
                    let (lraw, rraw) = (self.raw_of(l, &lt), self.raw_of(r, &lt));
                    let checked = self.checked_binop_expr(op, lraw, rraw, e.span);
                    let mut s2 = self.subst_now();
                    let ty_c2 = self.mt(&lt, &mut s2);
                    return MirExpr {
                        ty: ty_c2.clone(),
                        kind: MirExprKind::OpaqueInit {
                            c_name: ty_c2,
                            value: Box::new(checked),
                        },
                    };
                }
                self.checked_binop_expr(op, l, r, e.span)
            }
            BinOp::Pipe => {
                self.unsupported(
                    "pipe operator reached MLIR (HLIR desugaring missed a pipe)",
                    e.span,
                );
                MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::ZeroInit,
                }
            }
        }
    }

    fn raw_of(&mut self, v: MirExpr, ty: &Type) -> MirExpr {
        let mut subst = self.subst_now();
        let repr_c = match ty {
            Type::Nominal(id, args) => {
                let def = &self.defs[*id];
                let map = self.def_subst_map(*id, args);
                match &def.kind {
                    NominalKind::Opaque { repr, .. } => {
                        let r = repr.substitute_params(&map);
                        self.mt(&r, &mut subst)
                    }
                    _ => v.ty.clone(),
                }
            }
            _ => v.ty.clone(),
        };
        MirExpr {
            ty: repr_c,
            kind: MirExprKind::Member {
                base: Box::new(v),
                field: "v".into(),
            },
        }
    }

    fn op_call_expr(
        &mut self,
        def_id: usize,
        op: &str,
        args_mir: &[MirExpr],
        def_args: &[Type],
        left_ty: Type,
    ) -> Option<MirExpr> {
        // custom impl?
        if let Some(cname) = self.op_impl_fns.get(&(def_id, op)).cloned() {
            let mut subst = self.subst_now();
            let ty_c = self.mt(&left_ty, &mut subst);
            return Some(MirExpr {
                ty: ty_c,
                kind: MirExprKind::CallFn {
                    name: cname,
                    args: args_mir
                        .iter()
                        .cloned()
                        .map(|a| MirCallArg {
                            inout: false,
                            expr: a,
                        })
                        .collect(),
                },
            });
        }
        let def = self.defs.get(def_id)?;
        let NominalKind::Opaque { operators, .. } = &def.kind else {
            return None;
        };
        let subst_map = self.def_subst_map(def_id, def_args);
        for osig in operators {
            if osig.op == op && !osig.has_custom_impl {
                // generated: caller handles via raw_of + wrap (return None here
                // only when comparison semantics need the table entry to exist;
                // signal existence by returning generated marker via None is
                // ambiguous, so handle generated ops in caller instead)
                let _ = subst_map;
                return None;
            }
        }
        let _ = def_args;
        None
    }

    fn env_adapter_for(&mut self, fn_c: &str, ps: &[String], ret: &str) -> String {
        if ret.is_empty() {
            return fn_c.to_string();
        }
        let adapter = format!("{fn_c}__env_adapter");
        if self.fn_sigs.contains_key(&adapter) {
            return adapter;
        }
        let mut params: Vec<(String, String)> = vec![("a_env".into(), "void*".into())];
        for (i, ty) in ps.iter().enumerate() {
            params.push((format!("a{i}"), ty.clone()));
        }
        let call_args: Vec<MirCallArg> = ps
            .iter()
            .enumerate()
            .map(|(i, ty)| MirCallArg {
                inout: false,
                expr: MirExpr {
                    ty: ty.clone(),
                    kind: MirExprKind::Var(format!("a{i}")),
                },
            })
            .collect();
        self.functions.push(MirFn {
            is_pub: true,
            module: self.current_module.clone(),
            c_name: adapter.clone(),
            params: params.clone(),
            ret: ret.to_string(),
            body: vec![MirStmt::Return(Some(MirExpr {
                ty: ret.to_string(),
                kind: MirExprKind::CallFn {
                    name: fn_c.to_string(),
                    args: call_args,
                },
            }))],
            is_extern: false,
            extern_symbol: None,
            comment: format!("env adapter for {fn_c}"),
        });
        let mut sig_params: Vec<String> = vec!["void*".into()];
        sig_params.extend(ps.iter().cloned());
        self.fn_sigs
            .insert(adapter.clone(), (sig_params, ret.to_string()));
        adapter
    }

    fn plain_adapter_for(
        &mut self,
        fn_name: &str,
        arg_expr: &Expr,
        is_lambda_literal: bool,
    ) -> String {
        let adapter = format!("{fn_name}__plain");
        if self.fn_sigs.contains_key(&adapter) {
            return adapter;
        }
        let (param_tys, ret_ty) = match self.expr_types.get(&arg_expr.id) {
            Some(Type::Fn(ps, r)) => (ps.clone(), (**r).clone()),
            _ => (Vec::new(), Type::Void),
        };
        let mut subst = self.subst_now();
        let param_tys_c: Vec<String> = param_tys.iter().map(|pt| self.mt(pt, &mut subst)).collect();
        let ret_c = self.mt(&ret_ty, &mut subst);
        let params: Vec<(String, String)> = param_tys_c
            .iter()
            .enumerate()
            .map(|(i, ty)| (format!("a{i}"), ty.clone()))
            .collect();
        let fn_sig_extra_env = matches!(
            self.fn_sigs.get(fn_name),
            Some((ps, _)) if ps.len() == param_tys.len() + 1
        );
        let needs_env_arg = is_lambda_literal || fn_sig_extra_env;
        let mut call_args: Vec<MirCallArg> = Vec::new();
        if needs_env_arg {
            call_args.push(MirCallArg {
                inout: false,
                expr: MirExpr {
                    ty: "void*".into(),
                    kind: MirExprKind::ZeroInit,
                },
            });
        }
        for (pname, pty) in &params {
            call_args.push(MirCallArg {
                inout: false,
                expr: MirExpr {
                    ty: pty.clone(),
                    kind: MirExprKind::Var(pname.clone()),
                },
            });
        }
        self.functions.push(MirFn {
            is_pub: false,
            module: self.current_module.clone(),
            c_name: adapter.clone(),
            params: params.clone(),
            ret: ret_c.clone(),
            body: vec![MirStmt::Return(Some(MirExpr {
                ty: ret_c.clone(),
                kind: MirExprKind::CallFn {
                    name: fn_name.to_string(),
                    args: call_args,
                },
            }))],
            is_extern: false,
            extern_symbol: None,
            comment: format!("plain callback adapter for {fn_name}"),
        });
        self.fn_sigs.insert(adapter.clone(), (param_tys_c, ret_c));
        adapter
    }

    fn spawn_plain_adapter(&mut self, fn_name: &str) -> String {
        let adapter = format!("{fn_name}__spawn_plain");
        if self.fn_sigs.contains_key(&adapter) {
            return adapter;
        }
        let ret_c = self
            .fn_sigs
            .get(fn_name)
            .map(|(_, r)| r.clone())
            .unwrap_or_else(|| "int64_t".into());
        self.functions.push(MirFn {
            is_pub: false,
            module: self.current_module.clone(),
            c_name: adapter.clone(),
            params: vec![("a_env".into(), "void*".into())],
            ret: ret_c.clone(),
            body: vec![MirStmt::Return(Some(MirExpr {
                ty: ret_c.clone(),
                kind: MirExprKind::CallFn {
                    name: fn_name.to_string(),
                    args: vec![],
                },
            }))],
            is_extern: false,
            extern_symbol: None,
            comment: format!("spawn adapter for {fn_name}"),
        });
        self.fn_sigs
            .insert(adapter.clone(), (vec!["void*".into()], ret_c));
        adapter
    }

    fn atomic_order(&self, e: &Expr) -> String {
        let vname = match &e.kind {
            ExprKind::Member { name, .. } => self.name(*name),
            ExprKind::Ident(s) => self.name(*s),
            _ => String::new(),
        };
        match vname.as_str() {
            "Relaxed" => "__ATOMIC_RELAXED".into(),
            "Acquire" => "__ATOMIC_ACQUIRE".into(),
            "Release" => "__ATOMIC_RELEASE".into(),
            "AcqRel" => "__ATOMIC_ACQREL".into(),
            _ => "__ATOMIC_SEQ_CST".into(),
        }
    }

    fn checked_binop_expr(&mut self, op: BinOp, l: MirExpr, r: MirExpr, span: Span) -> MirExpr {
        if l.ty.ends_with('*') || r.ty.ends_with('*') {
            // Raw pointer arithmetic (checker-gated to unsafe blocks):
            // plain C pointer arithmetic; element scaling is C's job.
            let out_ty = if l.ty.ends_with('*') && r.ty.ends_with('*') {
                "int64_t".to_string()
            } else if l.ty.ends_with('*') {
                l.ty.clone()
            } else {
                r.ty.clone()
            };
            return MirExpr {
                ty: out_ty,
                kind: MirExprKind::RawBinOp {
                    op: binop_str(op).into(),
                    left: Box::new(l),
                    right: Box::new(r),
                },
            };
        }
        let op_s = binop_str(op);
        let ty = l.ty.clone();
        match ty.as_str() {
            "float" | "double" => MirExpr {
                ty: ty.clone(),
                kind: MirExprKind::RawBinOp {
                    op: op_s.into(),
                    left: Box::new(l),
                    right: Box::new(r),
                },
            },
            _ => {
                let suffix = int_suffix(&ty);
                let helper = format!("hapl_{}_{}", arith_name(op), suffix);
                let ty2 = ty.clone();
                let _ = span;
                MirExpr {
                    ty: ty2,
                    kind: MirExprKind::CheckedBinOp {
                        op: op_s.into(),
                        helper,
                        left: Box::new(l),
                        right: Box::new(r),
                    },
                }
            }
        }
    }

    fn convert_to_slice(&mut self, v: MirExpr, expected_c: &str) -> MirExpr {
        let is_slice = matches!(
            self.typedefs.get(expected_c),
            Some(MirTypeKind::Slice { .. })
        );
        let is_array = matches!(self.typedefs.get(&v.ty), Some(MirTypeKind::ArrayDef { .. }));
        let is_vec = v.ty == "hapl_VecStr"
            || matches!(self.typedefs.get(&v.ty), Some(MirTypeKind::VecOf { .. }));
        if is_slice && is_vec {
            return MirExpr {
                ty: expected_c.to_string(),
                kind: MirExprKind::StructInit {
                    c_name: expected_c.to_string(),
                    fields: vec![
                        (
                            "ptr".to_string(),
                            MirExpr {
                                ty: v.ty.clone(),
                                kind: MirExprKind::Member {
                                    base: Box::new(v.clone()),
                                    field: "ptr".into(),
                                },
                            },
                        ),
                        (
                            "len".to_string(),
                            MirExpr {
                                ty: "size_t".into(),
                                kind: MirExprKind::Member {
                                    base: Box::new(v),
                                    field: "len".into(),
                                },
                            },
                        ),
                    ],
                },
            };
        }
        if !is_slice || !is_array {
            return v;
        }
        let len_n = match self.typedefs.get(&v.ty) {
            Some(MirTypeKind::ArrayDef { len, .. }) => *len,
            _ => 0,
        };
        MirExpr {
            ty: expected_c.to_string(),
            kind: MirExprKind::StructInit {
                c_name: expected_c.to_string(),
                fields: vec![
                    (
                        "ptr".to_string(),
                        MirExpr {
                            ty: v.ty.clone(),
                            kind: MirExprKind::Member {
                                base: Box::new(v),
                                field: "elems".into(),
                            },
                        },
                    ),
                    (
                        "len".to_string(),
                        MirExpr {
                            ty: "size_t".into(),
                            kind: MirExprKind::IntLit(len_n.to_string()),
                        },
                    ),
                ],
            },
        }
    }

    fn convert_call_args(
        &mut self,
        margs: Vec<MirCallArg>,
        param_tys: &[String],
        span: Span,
    ) -> Vec<MirCallArg> {
        margs
            .into_iter()
            .zip(param_tys.iter())
            .map(|(mut a, pty)| {
                if !a.inout {
                    a.expr = self.convert_to_slice(a.expr, pty);
                } else if matches!(self.typedefs.get(pty), Some(MirTypeKind::Slice { .. }))
                    && matches!(
                        self.typedefs.get(&a.expr.ty),
                        Some(MirTypeKind::ArrayDef { .. })
                    )
                {
                    self.unsupported(
                        "inout array-to-slice conversion is not supported by the v1 backend",
                        span,
                    );
                }
                a
            })
            .collect()
    }

    fn lower_call(&mut self, e: &Expr, callee: &Expr, args: &[CallArg]) -> MirExpr {
        let ty_c = self.expr_ty_c(e);
        // Type.make(x)
        if let ExprKind::Member { base, name, .. } = &callee.kind {
            if self.name(*name) == "make" {
                if let ExprKind::Ident(tsym) = &base.kind {
                    if let Some(def_id) = self.defs.iter().position(|d| d.name == *tsym) {
                        let has_contracts = matches!(
                            self.defs.get(def_id).map(|d| &d.kind),
                            Some(NominalKind::Opaque {
                                has_contracts: true,
                                ..
                            })
                        );
                        if let Some(a0) = args.first() {
                            // invariant check wrapper when Unknown
                            let arg_mir = self.lower_value_expr(&a0.expr);
                            let opaque_ty_t =
                                match &self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error) {
                                    Type::Nominal(rid, a) if self.def_name_is(*rid, "Result") => {
                                        a.first().cloned().unwrap_or(Type::Error)
                                    }
                                    t => t.clone(),
                                };
                            let mut subst = self.subst_now();
                            let nom_c = self.mt(&opaque_ty_t, &mut subst);
                            let wrapped = MirExpr {
                                ty: nom_c.clone(),
                                kind: MirExprKind::OpaqueInit {
                                    c_name: nom_c,
                                    value: Box::new(arg_mir),
                                },
                            };
                            let wrapped = if has_contracts {
                                self.maybe_check_invariant(wrapped, &self.name(*tsym), e.span)
                            } else {
                                wrapped
                            };
                            // If result type is Result, wrap in Ok
                            let res_ty = self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error);
                            if let Type::Nominal(rid, _) = &res_ty {
                                if self.def_name_is(*rid, "Result") {
                                    let tag = self.variant_tag_of(&res_ty, "Ok");
                                    return MirExpr {
                                        ty: ty_c.clone(),
                                        kind: MirExprKind::EnumInit {
                                            c_name: ty_c,
                                            tag,
                                            payload: Some(Box::new(wrapped)),
                                        },
                                    };
                                }
                            }
                            return MirExpr {
                                ty: wrapped.ty.clone(),
                                kind: wrapped.kind,
                            };
                        }
                    }
                }
            }
            // Type.Variant(args)
            if let ExprKind::Ident(tsym) = &base.kind {
                if self.lookup_scope(*tsym).is_none() {
                    if let Some(def_id) = self.defs.iter().position(|d| d.name == *tsym) {
                        if self
                            .defs
                            .get(def_id)
                            .map(|d| d.enum_variants().is_some())
                            .unwrap_or(false)
                        {
                            return self.lower_variant_call(e, def_id, *name, args);
                        }
                    }
                }
            }
            // Method calls
            if let Some(m) = self.lower_method_call(e, base, *name, args) {
                let _ = callee;
                return m;
            }
        }
        // Bare variant constructor
        if let ExprKind::Ident(vsym) = &callee.kind {
            if self.lookup_scope(*vsym).is_none() {
                if let Some((def_id, _, _)) = self.find_variant(*vsym) {
                    return self.lower_variant_call(e, def_id, *vsym, args);
                }
            }
        }
        // Intrinsic / named functions by ident
        if let ExprKind::Ident(fsym) = &callee.kind {
            let fname = self.name(*fsym);
            match fname.as_str() {
                "to_i64" | "to_u64" | "to_i32" | "to_u32" | "to_f64" | "to_f32" | "to_u8"
                | "to_i8" | "to_u16" | "to_i16" | "to_usize" | "to_isize" => {
                    let target_c = match fname.as_str() {
                        "to_i64" => "int64_t",
                        "to_u64" => "uint64_t",
                        "to_i32" => "int32_t",
                        "to_u32" => "uint32_t",
                        "to_f64" => "double",
                        "to_u8" => "uint8_t",
                        "to_i8" => "int8_t",
                        "to_u16" => "uint16_t",
                        "to_i16" => "int16_t",
                        "to_usize" => "uint64_t",
                        "to_isize" => "int64_t",
                        _ => "float",
                    };
                    let inner = args
                        .first()
                        .map(|a| self.lower_value_expr(&a.expr))
                        .unwrap_or(MirExpr {
                            ty: "int64_t".into(),
                            kind: MirExprKind::IntLit("0".into()),
                        });
                    return MirExpr {
                        ty: target_c.to_string(),
                        kind: MirExprKind::Cast {
                            expr: Box::new(inner),
                            to: target_c.to_string(),
                        },
                    };
                }
                "addr_of" | "addr_of_mut" => {
                    let place =
                        args.first()
                            .map(|a| self.lower_place(&a.expr))
                            .unwrap_or(MirExpr {
                                ty: "void*".into(),
                                kind: MirExprKind::ZeroInit,
                            });
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::AddrOf(Box::new(place)),
                    };
                }
                "read_ptr" | "volatile_read" => {
                    let ptr = args
                        .first()
                        .map(|a| self.lower_value_expr(&a.expr))
                        .unwrap_or(MirExpr {
                            ty: "void*".into(),
                            kind: MirExprKind::ZeroInit,
                        });
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: if fname == "volatile_read" {
                            MirExprKind::VolatileDeref { ptr: Box::new(ptr) }
                        } else {
                            MirExprKind::Deref {
                                expr: Box::new(ptr),
                            }
                        },
                    };
                }
                "write_ptr" | "volatile_write" => {
                    let ptr = args.first().map(|a| self.lower_value_expr(&a.expr));
                    let val = args.get(1).map(|a| self.lower_value_expr(&a.expr));
                    if let (Some(ptr), Some(val)) = (ptr, val) {
                        return MirExpr {
                            ty: "void".into(),
                            kind: MirExprKind::WritePtr {
                                ptr: Box::new(ptr),
                                val: Box::new(val),
                                volatile: fname == "volatile_write",
                            },
                        };
                    }
                    return MirExpr {
                        ty: "void".into(),
                        kind: MirExprKind::ZeroInit,
                    };
                }
                "asm" => {
                    let template = match args.first().map(|a| &a.expr.kind) {
                        Some(ExprKind::StrLit(s)) => s.clone(),
                        _ => String::new(),
                    };
                    let ops: Vec<MirExpr> = args
                        .iter()
                        .skip(1)
                        .map(|a| self.lower_value_expr(&a.expr))
                        .collect();
                    return MirExpr {
                        ty: "void".into(),
                        kind: MirExprKind::Asm {
                            template,
                            args: ops,
                        },
                    };
                }
                "ptr_cast" => {
                    let v = args
                        .first()
                        .map(|a| self.lower_value_expr(&a.expr))
                        .unwrap_or(MirExpr {
                            ty: "void*".into(),
                            kind: MirExprKind::ZeroInit,
                        });
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::Cast {
                            expr: Box::new(v),
                            to: self.expr_ty_c(e),
                        },
                    };
                }
                "atomic_load" => {
                    let ptr = self.lower_value_expr(&args[0].expr);
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::Atomic {
                            kind: AtomicKind::Load,
                            ptr: Some(Box::new(ptr)),
                            val: None,
                            expected: None,
                            order: self.atomic_order(&args[1].expr),
                        },
                    };
                }
                "atomic_store" => {
                    let ptr = self.lower_value_expr(&args[0].expr);
                    let val = self.lower_value_expr(&args[1].expr);
                    return MirExpr {
                        ty: "void".into(),
                        kind: MirExprKind::Atomic {
                            kind: AtomicKind::Store,
                            ptr: Some(Box::new(ptr)),
                            val: Some(Box::new(val)),
                            expected: None,
                            order: self.atomic_order(&args[2].expr),
                        },
                    };
                }
                "atomic_add" => {
                    let ptr = self.lower_value_expr(&args[0].expr);
                    let val = self.lower_value_expr(&args[1].expr);
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::Atomic {
                            kind: AtomicKind::Add,
                            ptr: Some(Box::new(ptr)),
                            val: Some(Box::new(val)),
                            expected: None,
                            order: self.atomic_order(&args[2].expr),
                        },
                    };
                }
                "atomic_compare_exchange" => {
                    let ptr = self.lower_value_expr(&args[0].expr);
                    let expected = self.lower_place(&args[1].expr);
                    let val = self.lower_value_expr(&args[2].expr);
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::Atomic {
                            kind: AtomicKind::Cas,
                            ptr: Some(Box::new(ptr)),
                            val: Some(Box::new(val)),
                            expected: Some(Box::new(expected)),
                            order: self.atomic_order(&args[3].expr),
                        },
                    };
                }
                "atomic_thread_fence" => {
                    return MirExpr {
                        ty: "void".into(),
                        kind: MirExprKind::Atomic {
                            kind: AtomicKind::Fence,
                            ptr: None,
                            val: None,
                            expected: None,
                            order: self.atomic_order(&args[0].expr),
                        },
                    };
                }
                "sizeof" | "alignof" | "offsetof" => {
                    let base_ty = self
                        .expr_types
                        .get(&args[0].expr.id)
                        .cloned()
                        .unwrap_or(Type::Error);
                    if self.in_static_assert {
                        let mut subst = self.subst_now();
                        let ty_c = self.mt(&base_ty, &mut subst);
                        let kind = if fname == "sizeof" {
                            MirExprKind::SizeofType { ty: ty_c }
                        } else if fname == "alignof" {
                            MirExprKind::AlignofType { ty: ty_c }
                        } else {
                            let field = match &args[1].expr.kind {
                                ExprKind::Member { name, .. } => field_name(&self.name(*name)),
                                _ => String::new(),
                            };
                            MirExprKind::OffsetofType { ty: ty_c, field }
                        };
                        return MirExpr {
                            ty: self.expr_ty_c(e),
                            kind,
                        };
                    }
                    let v = if fname == "sizeof" {
                        crate::ty::layout_of(&base_ty, self.defs).0
                    } else if fname == "alignof" {
                        crate::ty::layout_of(&base_ty, self.defs).1
                    } else {
                        let field = match &args[1].expr.kind {
                            ExprKind::Member { name, .. } => self.name(*name),
                            _ => String::new(),
                        };
                        crate::ty::field_offset(&base_ty, &field, self.defs, self.interner)
                            .unwrap_or(0)
                    };
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::IntLit(format!("{v}")),
                    };
                }
                "compact_from_ptr" => {
                    let v = self.lower_value_expr(&args[0].expr);
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::OpaqueInit {
                            c_name: self.expr_ty_c(e),
                            value: Box::new(MirExpr {
                                ty: "uint32_t".into(),
                                kind: MirExprKind::CallFn {
                                    name: "hapl_compact_from_ptr".into(),
                                    args: vec![MirCallArg {
                                        inout: false,
                                        expr: v,
                                    }],
                                },
                            }),
                        },
                    };
                }
                "compact_to_ptr" | "compact_to_mut_ptr" => {
                    let v = self.lower_value_expr(&args[0].expr);
                    let inner = MirExpr {
                        ty: "uint32_t".into(),
                        kind: MirExprKind::Member {
                            base: Box::new(v),
                            field: "v".into(),
                        },
                    };
                    let call = MirExpr {
                        ty: "void*".into(),
                        kind: MirExprKind::CallFn {
                            name: "hapl_compact_to_ptr".into(),
                            args: vec![MirCallArg {
                                inout: false,
                                expr: inner,
                            }],
                        },
                    };
                    return MirExpr {
                        ty: self.expr_ty_c(e),
                        kind: MirExprKind::Cast {
                            expr: Box::new(call),
                            to: self.expr_ty_c(e),
                        },
                    };
                }
                "vec_new" => {
                    let vec_ty_c = ty_c.clone();
                    return MirExpr {
                        ty: vec_ty_c.clone(),
                        kind: MirExprKind::StructInit {
                            c_name: vec_ty_c,
                            fields: vec![
                                (
                                    "ptr".to_string(),
                                    MirExpr {
                                        ty: "void*".into(),
                                        kind: MirExprKind::Var("NULL".into()),
                                    },
                                ),
                                (
                                    "len".to_string(),
                                    MirExpr {
                                        ty: "size_t".into(),
                                        kind: MirExprKind::IntLit("0".into()),
                                    },
                                ),
                                (
                                    "cap".to_string(),
                                    MirExpr {
                                        ty: "size_t".into(),
                                        kind: MirExprKind::IntLit("0".into()),
                                    },
                                ),
                            ],
                        },
                    };
                }
                "println" | "print" => {
                    let a0_ty = args
                        .first()
                        .and_then(|a| self.expr_types.get(&a.expr.id).cloned())
                        .unwrap_or(Type::Str);
                    // print-family reads but does not retain the argument:
                    // not a transfer for drop-glue purposes.
                    let a0 = args
                        .first()
                        .map(|a| self.lower_value_expr(&a.expr))
                        .unwrap_or(MirExpr {
                            ty: "hapl_String".into(),
                            kind: MirExprKind::StrLit(String::new()),
                        });
                    let callee_name = if fname == "println" {
                        "hapl_println"
                    } else {
                        "hapl_print"
                    };
                    return MirExpr {
                        ty: "void".into(),
                        kind: MirExprKind::CallFn {
                            name: callee_name.into(),
                            args: vec![MirCallArg {
                                inout: false,
                                expr: self.stringify_expr(a0, &a0_ty),
                            }],
                        },
                    };
                }
                "args" => {
                    return MirExpr {
                        ty: "hapl_VecStr".into(),
                        kind: MirExprKind::CallFn {
                            name: "hapl_runtime_args".into(),
                            args: vec![
                                MirCallArg {
                                    inout: false,
                                    expr: MirExpr {
                                        ty: "int32_t".into(),
                                        kind: MirExprKind::Var("hapl_argc".into()),
                                    },
                                },
                                MirCallArg {
                                    inout: false,
                                    expr: MirExpr {
                                        ty: "char**".into(),
                                        kind: MirExprKind::Var("hapl_argv".into()),
                                    },
                                },
                            ],
                        },
                    };
                }
                _ => {}
            }
            // Extern signature adaptation: hapl_str_from_bytes(slice) -> (ptr, len)
            if let Some(decl) = self.decls_by_name.get(fsym).cloned() {
                if let DeclRhs::Extern { symbol, .. } = &decl.rhs {
                    if symbol == "hapl_str_from_bytes" && args.len() == 1 {
                        if let Some(a0) = args.first() {
                            let slice_m = self.lower_value_expr(&a0.expr);
                            let ptr_m = MirExpr {
                                ty: "uint8_t*".into(),
                                kind: MirExprKind::Member {
                                    base: Box::new(slice_m.clone()),
                                    field: "ptr".into(),
                                },
                            };
                            let len_m = MirExpr {
                                ty: "size_t".into(),
                                kind: MirExprKind::Member {
                                    base: Box::new(slice_m),
                                    field: "len".into(),
                                },
                            };
                            return MirExpr {
                                ty: "hapl_String".into(),
                                kind: MirExprKind::CallFn {
                                    name: "hapl_str_from_bytes".into(),
                                    args: vec![
                                        MirCallArg {
                                            inout: false,
                                            expr: ptr_m,
                                        },
                                        MirCallArg {
                                            inout: false,
                                            expr: len_m,
                                        },
                                    ],
                                },
                            };
                        }
                    }
                }
            }
            // Extern signature adaptations for threading intrinsics.
            if let Some(decl) = self.decls_by_name.get(fsym).cloned() {
                if let DeclRhs::Extern { symbol, .. } = &decl.rhs {
                    if symbol == "hapl_thread_spawn" {
                        if let Some(a0) = args.first() {
                            let closure_m = self.lower_value_expr(&a0.expr);
                            let env_m = MirExpr {
                                ty: "void*".into(),
                                kind: MirExprKind::Member {
                                    base: Box::new(closure_m.clone()),
                                    field: "env".into(),
                                },
                            };
                            let fn_var_name = match &closure_m.kind {
                                MirExprKind::ClosureInit { fn_name, .. } => Some(fn_name.clone()),
                                MirExprKind::StructInit { fields, .. } => fields
                                    .iter()
                                    .find(|(n, _)| n == "fn")
                                    .and_then(|(_, v)| match &v.kind {
                                        MirExprKind::Var(n) => Some(n.clone()),
                                        _ => None,
                                    }),
                                _ => None,
                            };
                            let plain_fn = fn_var_name
                                .as_ref()
                                .filter(|n| {
                                    matches!(self.fn_sigs.get(*n), Some((ps, _)) if ps.is_empty())
                                })
                                .cloned();
                            let fn_m = if let Some(fname) = plain_fn {
                                let adapter = self.spawn_plain_adapter(&fname);
                                MirExpr {
                                    ty: "int64_t (*)(void*)".into(),
                                    kind: MirExprKind::Var(adapter),
                                }
                            } else {
                                MirExpr {
                                    ty: "int64_t (*)(void*)".into(),
                                    kind: MirExprKind::Cast {
                                        expr: Box::new(MirExpr {
                                            ty: closure_m.ty.clone(),
                                            kind: MirExprKind::Member {
                                                base: Box::new(closure_m),
                                                field: "fn".into(),
                                            },
                                        }),
                                        to: "int64_t (*)(void*)".into(),
                                    },
                                }
                            };
                            return MirExpr {
                                ty: ty_c.clone(),
                                kind: MirExprKind::OpaqueInit {
                                    c_name: ty_c.clone(),
                                    value: Box::new(MirExpr {
                                        ty: "int64_t".into(),
                                        kind: MirExprKind::CallFn {
                                            name: "hapl_thread_spawn".into(),
                                            args: vec![
                                                MirCallArg {
                                                    inout: false,
                                                    expr: env_m,
                                                },
                                                MirCallArg {
                                                    inout: false,
                                                    expr: fn_m,
                                                },
                                            ],
                                        },
                                    }),
                                },
                            };
                        }
                    }
                    if symbol == "hapl_set_trap_handler" {
                        if let Some(a0) = args.first() {
                            let closure_m = self.lower_value_expr(&a0.expr);
                            let env_m = MirExpr {
                                ty: "void*".into(),
                                kind: MirExprKind::Member {
                                    base: Box::new(closure_m.clone()),
                                    field: "env".into(),
                                },
                            };
                            let fn_m = MirExpr {
                                ty: "void (*)(void*, hapl_String)".into(),
                                kind: MirExprKind::Cast {
                                    expr: Box::new(MirExpr {
                                        ty: closure_m.ty.clone(),
                                        kind: MirExprKind::Member {
                                            base: Box::new(closure_m),
                                            field: "fn".into(),
                                        },
                                    }),
                                    to: "void (*)(void*, hapl_String)".into(),
                                },
                            };
                            return MirExpr {
                                ty: ty_c.clone(),
                                kind: MirExprKind::CallFn {
                                    name: "hapl_set_trap_handler".into(),
                                    args: vec![
                                        MirCallArg {
                                            inout: false,
                                            expr: fn_m,
                                        },
                                        MirCallArg {
                                            inout: false,
                                            expr: env_m,
                                        },
                                    ],
                                },
                            };
                        }
                    }
                    // Generic plain-callback adaptation: capture-free function
                    // values passed to externs expecting function types go
                    // through a generated plain adapter with the exact HAPL
                    // signature (no env parameter), because closure .fn
                    // fields carry an env-first convention. Capturing
                    // closures are rejected here; use an env-first extern
                    // convention for those (see thread spawn / trap handler).
                    if symbol != "hapl_set_trap_handler" {
                        let mut margs: Vec<MirCallArg> = Vec::new();
                        let mut any_fn = false;
                        let mut capture_error: Option<Span> = None;
                        for a in args {
                            let is_fn_arg =
                                matches!(self.expr_types.get(&a.expr.id), Some(Type::Fn(..)));
                            if !is_fn_arg {
                                margs.push(self.lower_call_arg(a));
                                continue;
                            }
                            any_fn = true;
                            let closure_m = self.lower_value_expr(&a.expr);
                            let env_is_zero = match &closure_m.kind {
                                MirExprKind::StructInit { fields, .. } => fields
                                    .iter()
                                    .find(|(n, _)| n == "env")
                                    .map(|(_, v)| {
                                        matches!(v.kind, MirExprKind::ZeroInit)
                                            || matches!(&v.kind, MirExprKind::StructInit { fields: f2, .. } if f2.is_empty())
                                    })
                                    .unwrap_or(true),
                                _ => true,
                            };
                            let fn_name = match &closure_m.kind {
                                MirExprKind::ClosureInit { fn_name, .. } => Some(fn_name.clone()),
                                MirExprKind::StructInit { fields, .. } => fields
                                    .iter()
                                    .find(|(n, _)| n == "fn")
                                    .and_then(|(_, v)| match &v.kind {
                                        MirExprKind::Var(n) => Some(n.clone()),
                                        _ => None,
                                    }),
                                _ => None,
                            };
                            if !env_is_zero || fn_name.is_none() {
                                capture_error = Some(a.expr.span);
                                break;
                            }
                            let fn_name = fn_name.unwrap();
                            let is_lambda_literal = matches!(a.expr.kind, ExprKind::Lambda { .. });
                            let adapter =
                                self.plain_adapter_for(&fn_name, &a.expr, is_lambda_literal);
                            margs.push(MirCallArg {
                                inout: false,
                                expr: MirExpr {
                                    ty: "void*".into(),
                                    kind: MirExprKind::Var(adapter),
                                },
                            });
                        }
                        if let Some(span) = capture_error {
                            self.unsupported(
                                "capturing closure passed to extern callback: plain C callbacks cannot carry captures (use an env-first extern convention)".to_string(),
                                span,
                            );
                            return MirExpr {
                                ty: ty_c.clone(),
                                kind: MirExprKind::ZeroInit,
                            };
                        }
                        if any_fn {
                            return MirExpr {
                                ty: ty_c.clone(),
                                kind: MirExprKind::CallFn {
                                    name: symbol.clone(),
                                    args: margs,
                                },
                            };
                        }
                    }
                    if symbol == "hapl_thread_join" {
                        if let Some(a0) = args.first() {
                            let hm = self.lower_value_expr(&a0.expr);
                            let inner = match hm.kind.clone() {
                                MirExprKind::OpaqueInit { value, .. } => *value,
                                _ => MirExpr {
                                    ty: "int64_t".into(),
                                    kind: MirExprKind::Member {
                                        base: Box::new(hm.clone()),
                                        field: "v".into(),
                                    },
                                },
                            };
                            return MirExpr {
                                ty: ty_c.clone(),
                                kind: MirExprKind::CallFn {
                                    name: "hapl_thread_join".into(),
                                    args: vec![MirCallArg {
                                        inout: false,
                                        expr: inner,
                                    }],
                                },
                            };
                        }
                    }
                }
            }
            // local function variable?
            if let Some(sv) = self.lookup_scope(*fsym) {
                let callee_m = self.access_expr(sv);
                let margs: Vec<MirCallArg> = args.iter().map(|a| self.lower_call_arg(a)).collect();
                return MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::CallValue {
                        callee: Box::new(callee_m),
                        args: margs,
                    },
                };
            }
            // top-level function (maybe generic)
            if self.values.contains_key(fsym) {
                // Runtime `hapl_*` externs read their arguments during the
                // call and never retain them (thread_spawn retains its env
                // asynchronously, so it stays a transfer): suppress marking.
                let read_only_extern = matches!(
                    self.decls_by_name.get(fsym).map(|d| &d.rhs),
                    Some(DeclRhs::Extern { symbol, .. })
                        if symbol.starts_with("hapl_") && symbol != "hapl_thread_spawn"
                );
                let prev_suppress = self.suppress_transfer_mark;
                self.suppress_transfer_mark = prev_suppress || read_only_extern;
                let margs: Vec<MirCallArg> = args.iter().map(|a| self.lower_call_arg(a)).collect();
                self.suppress_transfer_mark = prev_suppress;
                if let Some((gps, fty)) = self.generic_fns.get(fsym).cloned() {
                    // infer subst from arg types
                    let arg_tys: Vec<Type> = args
                        .iter()
                        .map(|a| {
                            self.expr_types
                                .get(&a.expr.id)
                                .cloned()
                                .unwrap_or(Type::Error)
                        })
                        .collect();
                    let subst = infer_generic_subst(
                        &fty,
                        &arg_tys,
                        &gps.iter().map(|(p, _)| *p).collect::<Vec<_>>(),
                    );
                    let cname = self.instantiate_generic(*fsym, &subst, &fty);
                    let param_tys = self
                        .fn_sigs
                        .get(&cname)
                        .map(|(ps, _)| ps.clone())
                        .unwrap_or_default();
                    let margs = self.convert_call_args(margs, &param_tys, e.span);
                    return MirExpr {
                        ty: ty_c,
                        kind: MirExprKind::CallFn {
                            name: cname,
                            args: margs,
                        },
                    };
                }
                let cname = format!("hapl__{}", sanitize(&fname));
                // extern functions are registered under their symbol
                let cname = if self.fn_sigs.contains_key(&cname) {
                    cname
                } else if let Some(decl) = self.decls_by_name.get(fsym) {
                    match &decl.rhs {
                        DeclRhs::Extern { symbol, .. } => symbol.clone(),
                        _ => cname,
                    }
                } else {
                    cname
                };
                let param_tys = self
                    .fn_sigs
                    .get(&cname)
                    .map(|(ps, _)| ps.clone())
                    .unwrap_or_default();
                let margs = self.convert_call_args(margs, &param_tys, e.span);
                return MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::CallFn {
                        name: cname,
                        args: margs,
                    },
                };
            }
            // imported stub function name → unsupported (unless intrinsic above)
            self.unsupported(format!("calling imported/unknown function '{fname}' is not supported by the v1 backend (stdlib arrives in a later task)"), e.span);
            let margs: Vec<MirCallArg> = args.iter().map(|a| self.lower_call_arg(a)).collect();
            return MirExpr {
                ty: ty_c,
                kind: MirExprKind::CallFn {
                    name: format!("hapl__ext_{}", sanitize(&fname)),
                    args: margs,
                },
            };
        }
        // General callee value
        let callee_m = self.lower_value_expr(callee);
        let margs: Vec<MirCallArg> = args.iter().map(|a| self.lower_call_arg(a)).collect();
        MirExpr {
            ty: ty_c,
            kind: MirExprKind::CallValue {
                callee: Box::new(callee_m),
                args: margs,
            },
        }
    }

    fn lower_call_arg(&mut self, a: &CallArg) -> MirCallArg {
        if !a.inout && !self.suppress_transfer_mark {
            if let ExprKind::Ident(s) = &a.expr.kind {
                self.mark_transferred(*s);
            }
        }
        if a.inout {
            MirCallArg {
                inout: true,
                expr: self.lower_place(&a.expr),
            }
        } else {
            // Callee values in arg position that are lambdas: unsupported in value context
            MirCallArg {
                inout: false,
                expr: self.lower_value_expr(&a.expr),
            }
        }
    }

    fn alloc_copy_if_recursive(&mut self, v: MirExpr, payload_ty: &Type, def_id: usize) -> MirExpr {
        if contains_nominal(payload_ty, def_id) {
            MirExpr {
                ty: format!("{}*", v.ty),
                kind: MirExprKind::AllocCopy { expr: Box::new(v) },
            }
        } else {
            v
        }
    }

    fn lower_variant_call(
        &mut self,
        e: &Expr,
        def_id: usize,
        variant: Symbol,
        args: &[CallArg],
    ) -> MirExpr {
        for a in args {
            if let ExprKind::Ident(s) = &a.expr.kind {
                self.mark_transferred(*s);
            }
        }
        let ty_t = self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error);
        let mut subst = self.subst_now();
        let ty_c = self.mt(&ty_t, &mut subst);
        let vname = self.name(variant);
        let tag = self.variant_tag_of(&ty_t, &vname);
        let payload_tys = self.variant_payloads_raw(def_id, variant);
        let payload = if payload_tys.is_empty() {
            None
        } else if payload_tys.len() == 1 {
            args.first().map(|a| {
                let v = self.lower_value_expr(&a.expr);
                Box::new(self.alloc_copy_if_recursive(v, &payload_tys[0], def_id))
            })
        } else {
            // multi-payload: build payload struct init
            let fields: Vec<(String, MirExpr)> = args
                .iter()
                .enumerate()
                .map(|(i, a)| {
                    let v = self.lower_value_expr(&a.expr);
                    let v = match payload_tys.get(i) {
                        Some(pt) => self.alloc_copy_if_recursive(v, pt, def_id),
                        None => v,
                    };
                    (format!("f{i}"), v)
                })
                .collect();
            let pcname = format!("{}__{}", ty_c, sanitize(&vname));
            Some(Box::new(MirExpr {
                ty: pcname.clone(),
                kind: MirExprKind::StructInit {
                    c_name: pcname,
                    fields,
                },
            }))
        };
        // struct payloads: payload typedef fields are named fields; args positional
        if let Some((_, Payload::Struct(fs))) = self.find_variant_in(def_id, variant) {
            {
                let fields: Vec<(String, MirExpr)> = args
                    .iter()
                    .zip(fs.iter())
                    .map(|(a, (fname, ft))| {
                        let v = self.lower_value_expr(&a.expr);
                        let v = self.alloc_copy_if_recursive(v, ft, def_id);
                        (field_name(&self.name(*fname)), v)
                    })
                    .collect();
                let pcname = format!("{}__{}", ty_c, sanitize(&vname));
                return MirExpr {
                    ty: ty_c.clone(),
                    kind: MirExprKind::EnumInit {
                        c_name: ty_c,
                        tag,
                        payload: Some(Box::new(MirExpr {
                            ty: pcname.clone(),
                            kind: MirExprKind::StructInit {
                                c_name: pcname,
                                fields,
                            },
                        })),
                    },
                };
            }
        }
        MirExpr {
            ty: ty_c.clone(),
            kind: MirExprKind::EnumInit {
                c_name: ty_c,
                tag,
                payload,
            },
        }
    }

    fn find_variant_in(&self, def_id: usize, variant: Symbol) -> Option<(Symbol, Payload)> {
        let def = self.defs.get(def_id)?;
        let vars = def.enum_variants()?;
        vars.iter().find(|(n, _)| *n == variant).cloned()
    }

    fn variant_payloads_raw(&self, def_id: usize, variant: Symbol) -> Vec<Type> {
        let Some((_, p)) = self.find_variant_in(def_id, variant) else {
            return Vec::new();
        };
        match p {
            Payload::Unit => Vec::new(),
            Payload::Tuple(ts) => ts,
            Payload::Struct(fs) => fs.into_iter().map(|(_, t)| t).collect(),
        }
    }

    fn lower_method_call(
        &mut self,
        e: &Expr,
        base: &Expr,
        name: Symbol,
        args: &[CallArg],
    ) -> Option<MirExpr> {
        for a in args {
            if let ExprKind::Ident(s) = &a.expr.kind {
                self.mark_transferred(*s);
            }
        }
        let mname = self.name(name);
        let bt = self
            .expr_types
            .get(&base.id)
            .cloned()
            .unwrap_or(Type::Error);
        let ty_c = self.expr_ty_c(e);
        // Vec[T] push/pop via per-element helpers generated by cgen.
        if let Type::Nominal(vid, vargs) = &bt {
            if self.def_name_is(*vid, "Vec") && !vargs.is_empty() {
                let elem_ty = vargs[0].clone();
                let mut s1 = self.subst_now();
                let elem_c = self.mt(&elem_ty, &mut s1);
                match mname.as_str() {
                    "push" => {
                        let place = self.lower_place(base);
                        let arg = args
                            .first()
                            .map(|a| self.lower_value_expr(&a.expr))
                            .unwrap_or(MirExpr {
                                ty: elem_c.clone(),
                                kind: MirExprKind::ZeroInit,
                            });
                        return Some(MirExpr {
                            ty: "void".into(),
                            kind: MirExprKind::CallFn {
                                name: format!("hapl_vec_push_{}", sanitize(&elem_c)),
                                args: vec![
                                    MirCallArg {
                                        inout: true,
                                        expr: place,
                                    },
                                    MirCallArg {
                                        inout: false,
                                        expr: arg,
                                    },
                                ],
                            },
                        });
                    }
                    "pop" => {
                        let place = self.lower_place(base);
                        let ty_c2 = self.expr_ty_c(e);
                        return Some(MirExpr {
                            ty: ty_c2,
                            kind: MirExprKind::CallFn {
                                name: format!("hapl_vec_pop_{}", sanitize(&elem_c)),
                                args: vec![MirCallArg {
                                    inout: true,
                                    expr: place,
                                }],
                            },
                        });
                    }
                    _ => {}
                }
            }
        }
        // Concrete type parameters: substitute generic receiver type.
        let bt_sub = match &bt {
            Type::Param(p) => self
                .subst_now()
                .get(p)
                .cloned()
                .unwrap_or_else(|| bt.clone()),
            other => other.clone(),
        };
        // Builtin compare for primitive receivers.
        if mname == "compare" {
            let prim_ctype: Option<String> = match &bt_sub {
                Type::Int(k) => Some(int_c_name(*k).to_string()),
                Type::Float(FloatKind::F32) => Some("float".to_string()),
                Type::Float(FloatKind::F64) => Some("double".to_string()),
                Type::Bool => Some("bool".to_string()),
                Type::Char => Some("uint32_t".to_string()),
                Type::Str => Some("hapl_String".to_string()),
                _ => None,
            };
            if let Some(ctype) = prim_ctype {
                let cname = format!("hapl__builtin_compare_{}", sanitize(&ctype));
                let ord_id = self
                    .defs
                    .iter()
                    .position(|d| self.name(d.name) == "Ordering")
                    .unwrap_or(0);
                let mut s0: HashMap<Symbol, Type> = HashMap::new();
                let ret_c = self.mt(&Type::Nominal(ord_id, Vec::new()), &mut s0);
                if self.pending_inst.insert(cname.clone()) {
                    self.queue.push(WorkItem::BuiltinCompare {
                        c_name: cname.clone(),
                        ctype: ctype.clone(),
                        ret_c: ret_c.clone(),
                    });
                }
                let recv = self.lower_value_expr(base);
                let arg0 = args
                    .first()
                    .map(|a| self.lower_value_expr(&a.expr))
                    .unwrap_or(MirExpr {
                        ty: ctype.clone(),
                        kind: MirExprKind::ZeroInit,
                    });
                return Some(MirExpr {
                    ty: ret_c,
                    kind: MirExprKind::CallFn {
                        name: cname,
                        args: vec![
                            MirCallArg {
                                inout: false,
                                expr: recv,
                            },
                            MirCallArg {
                                inout: false,
                                expr: arg0,
                            },
                        ],
                    },
                });
            }
        }
        // Concrete nominal method implementations.
        if let Type::Nominal(def_id, def_args) = &bt_sub {
            if let Some(mi) = self
                .methods
                .iter()
                .find(|m| m.def_id == *def_id && m.name == name)
                .cloned()
            {
                let def = self.defs[*def_id].clone();
                let base_cname = format!(
                    "hapl__{}__{}",
                    sanitize(&self.name(def.name)),
                    sanitize(&mname)
                );
                let cname = if def.params.is_empty() {
                    base_cname
                } else {
                    let mut s0 = self.subst_now();
                    let arg_names: Vec<String> = def_args
                        .iter()
                        .map(|a| sanitize(&self.mt(a, &mut s0)))
                        .collect();
                    format!("{base_cname}__{}", arg_names.join("_"))
                };
                if !def.params.is_empty() && self.pending_inst.insert(cname.clone()) {
                    let subst = self.def_subst_map(*def_id, def_args);
                    self.queue.push(WorkItem::MethodImpl {
                        def_id: *def_id,
                        name,
                        subst,
                        c_name: cname.clone(),
                    });
                }
                let recv_is_inout = matches!(&mi.sig, Type::Fn(ps, _) if matches!(ps.first(), Some(Type::Inout(_))));
                let mut call_args = vec![if recv_is_inout {
                    MirCallArg {
                        inout: true,
                        expr: self.lower_place(base),
                    }
                } else {
                    MirCallArg {
                        inout: false,
                        expr: self.lower_value_expr(base),
                    }
                }];
                for a in args {
                    call_args.push(self.lower_call_arg(a));
                }
                return Some(MirExpr {
                    ty: self.expr_ty_c(e),
                    kind: MirExprKind::CallFn {
                        name: cname,
                        args: call_args,
                    },
                });
            }
        }
        // to_string / case / cstring on strings & scalars
        match mname.as_str() {
            "to_string" => {
                let b = self.lower_value_expr(base);
                return Some(self.stringify_expr(b, &bt));
            }
            "to_upper" | "to_lower" if matches!(bt, Type::Str) => {
                let b = self.lower_value_expr(base);
                let helper = if mname == "to_upper" {
                    "hapl_str_to_upper"
                } else {
                    "hapl_str_to_lower"
                };
                return Some(MirExpr {
                    ty: "hapl_String".into(),
                    kind: MirExprKind::CallFn {
                        name: helper.into(),
                        args: vec![MirCallArg {
                            inout: false,
                            expr: b,
                        }],
                    },
                });
            }
            "to_cstring" if matches!(bt, Type::Str) => {
                let is_place = matches!(
                    base.kind,
                    ExprKind::Ident(_) | ExprKind::Member { .. } | ExprKind::Index { .. }
                );
                let b = if is_place {
                    self.lower_place(base)
                } else {
                    self.lower_value_expr(base)
                };
                return Some(MirExpr {
                    ty: "const char*".into(),
                    kind: MirExprKind::ToCString { expr: Box::new(b) },
                });
            }
            "to_bytes" if matches!(bt, Type::Str) => {
                let b = self.lower_value_expr(base);
                let slice_ty = Type::Slice(Box::new(Type::Int(IntKind::U8)));
                let mut subst = self.subst_now();
                let slice_c = self.mt(&slice_ty, &mut subst);
                return Some(MirExpr {
                    ty: slice_c.clone(),
                    kind: MirExprKind::StructInit {
                        c_name: slice_c,
                        fields: vec![
                            (
                                "ptr".to_string(),
                                MirExpr {
                                    ty: "uint8_t*".into(),
                                    kind: MirExprKind::Cast {
                                        expr: Box::new(MirExpr {
                                            ty: "char*".into(),
                                            kind: MirExprKind::Member {
                                                base: Box::new(b.clone()),
                                                field: "ptr".into(),
                                            },
                                        }),
                                        to: "uint8_t*".into(),
                                    },
                                },
                            ),
                            (
                                "len".to_string(),
                                MirExpr {
                                    ty: "size_t".into(),
                                    kind: MirExprKind::Member {
                                        base: Box::new(b),
                                        field: "len".into(),
                                    },
                                },
                            ),
                        ],
                    },
                });
            }
            "get" => {
                self.unsupported(
                    "slice/vec `.get()` is not supported by the v1 backend (use checked indexing)",
                    e.span,
                );
                return Some(MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::ZeroInit,
                });
            }
            _ => {}
        }
        // generic-param bound methods
        if let Type::Param(p) = &bt {
            let _ = p;
            self.unsupported(format!("interface method '{mname}' on a generic receiver has no v1 conformance implementation"), e.span);
            for a in args {
                self.lower_value_expr(&a.expr);
            }
            return Some(MirExpr {
                ty: ty_c,
                kind: MirExprKind::ZeroInit,
            });
        }
        match &bt {
            Type::Int(_) | Type::Float(_) | Type::Bool | Type::Char | Type::Str => {
                // unknown scalar method (checker would have rejected known-bad ones;
                // to_string handled above)
                None
            }
            Type::Error => None,
            _ => {
                // struct/nominal method: no user impls in v1 language (no impl blocks)
                self.unsupported(
                    format!(
                        "method '{mname}' on {} is not supported by the v1 backend",
                        self.type_desc(&bt)
                    ),
                    e.span,
                );
                for a in args {
                    self.lower_value_expr(&a.expr);
                }
                Some(MirExpr {
                    ty: ty_c,
                    kind: MirExprKind::ZeroInit,
                })
            }
        }
    }

    fn type_desc(&self, ty: &Type) -> String {
        match ty {
            Type::Nominal(id, _) => self
                .defs
                .get(*id)
                .map(|d| self.name(d.name))
                .unwrap_or_else(|| "<type>".into()),
            Type::Slice(_) => "[T]".into(),
            other => format!("{other:?}"),
        }
    }

    fn def_name_is(&self, id: usize, expected: &str) -> bool {
        self.defs
            .get(id)
            .map(|d| self.name(d.name) == expected)
            .unwrap_or(false)
    }

    fn vec_def_id(&self) -> usize {
        self.defs
            .iter()
            .position(|d| self.name(d.name) == "Vec")
            .unwrap_or(0)
    }

    fn instantiate_generic(
        &mut self,
        sym: Symbol,
        subst: &HashMap<Symbol, Type>,
        fty: &Type,
    ) -> String {
        let fname = self.name(sym);
        let mut subst = subst.clone();
        {
            let gps_all: Vec<Symbol> = self
                .generic_fns
                .get(&sym)
                .map(|(gps, _)| gps.iter().map(|(p, _)| *p).collect())
                .unwrap_or_default();
            if let Some((gps, _)) = self.generic_fns.get(&sym).cloned() {
                for (p, bound) in &gps {
                    let Some((iface_sym, bound_args)) = bound else {
                        continue;
                    };
                    let Some(concrete) = subst.get(p).cloned() else {
                        continue;
                    };
                    let Type::Nominal(cid, cargs) = &concrete else {
                        continue;
                    };
                    let Some(iface_id) = self.defs.iter().position(|d| d.name == *iface_sym) else {
                        continue;
                    };
                    let Some(def) = self.defs.get(*cid).cloned() else {
                        continue;
                    };
                    let Some((_, conf_args)) =
                        def.conforms.iter().find(|(c, _)| *c == iface_id).cloned()
                    else {
                        continue;
                    };
                    let dsubst = self.def_subst_map(*cid, cargs);
                    for (pat, carg) in bound_args.iter().zip(conf_args.iter()) {
                        let conc = carg.substitute_params(&dsubst);
                        match_ty(pat, &conc, &gps_all, &mut subst);
                    }
                }
            }
        }
        let gps: BoundList = self
            .generic_fns
            .get(&sym)
            .map(|v| v.0.clone())
            .unwrap_or_default();
        let arg_names: Vec<String> = gps
            .iter()
            .map(|(p, _)| {
                let t = subst.get(p).cloned().unwrap_or(Type::Error);
                let mut s = HashMap::new();
                sanitize(&self.mt(&t, &mut s))
            })
            .collect();
        let cname = format!("hapl__{}__{}", sanitize(&fname), arg_names.join("_"));
        if fname == "vec_new" {
            if self.pending_inst.insert(cname.clone()) {
                let elem_ty = gps
                    .first()
                    .and_then(|(p, _)| subst.get(p).cloned())
                    .unwrap_or(Type::Error);
                let mut s2 = subst.clone();
                let ret_c = self.mt(&Type::Nominal(self.vec_def_id(), vec![elem_ty]), &mut s2);
                self.fn_sigs
                    .insert(cname.clone(), (Vec::new(), ret_c.clone()));
                self.functions.push(MirFn {
                    is_pub: false,
                    module: self.current_module.clone(),
                    c_name: cname.clone(),
                    params: Vec::new(),
                    ret: ret_c.clone(),
                    body: vec![MirStmt::Return(Some(MirExpr {
                        ty: ret_c.clone(),
                        kind: MirExprKind::StructInit {
                            c_name: ret_c,
                            fields: vec![
                                (
                                    "ptr".to_string(),
                                    MirExpr {
                                        ty: "void*".into(),
                                        kind: MirExprKind::Var("NULL".into()),
                                    },
                                ),
                                (
                                    "len".to_string(),
                                    MirExpr {
                                        ty: "size_t".into(),
                                        kind: MirExprKind::IntLit("0".into()),
                                    },
                                ),
                                (
                                    "cap".to_string(),
                                    MirExpr {
                                        ty: "size_t".into(),
                                        kind: MirExprKind::IntLit("0".into()),
                                    },
                                ),
                            ],
                        },
                    }))],
                    is_extern: false,
                    extern_symbol: None,
                    comment: "vec_new intrinsic".into(),
                });
            }
            return cname;
        }
        if self.pending_inst.insert(cname.clone()) {
            self.queue.push(WorkItem::FnDecl {
                name: sym,
                subst: subst.clone(),
                c_name: cname.clone(),
            });
            // register sig for emitter decls
            if let Type::Fn(ps, r) = fty {
                let mut s2 = subst.clone();
                let param_tys: Vec<String> = ps.iter().map(|p| self.mt(p, &mut s2)).collect();
                let ret_c = self.mt(r, &mut s2);
                self.fn_sigs.insert(cname.clone(), (param_tys, ret_c));
            }
        }
        cname
    }

    // ---------- closures ----------

    fn lower_closure_to_var(&mut self, e: &Expr, var_name: &str) -> Vec<MirStmt> {
        let v = self.lambda_closure_expr(e);
        vec![MirStmt::Let {
            name: var_name.to_string(),
            ty: v.ty.clone(),
            init: Some(v),
        }]
    }

    /// Lower a lambda expression to a closure value usable in any
    /// expression position. Captured environments are heap-allocated
    /// (arena) via AllocCopy so escaping closures remain valid.
    fn lambda_closure_expr(&mut self, e: &Expr) -> MirExpr {
        let ExprKind::Lambda { params, .. } = &e.kind else {
            return MirExpr {
                ty: "int64_t".into(),
                kind: MirExprKind::ZeroInit,
            };
        };
        let mut bound: HashSet<Symbol> = HashSet::new();
        for p in params {
            bound.insert(p.name);
        }
        let mut free: Vec<Symbol> = Vec::new();
        collect_free_names(e, &mut bound.clone(), &mut free, self.interner);
        let mut captures: Vec<(Symbol, Type, Place)> = Vec::new();
        for sym in &free {
            self.mark_transferred(*sym);
            if let Some(sv) = self.lookup_scope(*sym) {
                let ty = sv.ty.clone();
                let place = sv.place.clone();
                captures.push((*sym, ty, place));
            }
        }
        let lambda_ty = self.expr_types.get(&e.id).cloned().unwrap_or(Type::Error);
        let (param_tys, ret_ty) = match &lambda_ty {
            Type::Fn(ps, r) => (ps.clone(), (**r).clone()),
            _ => (Vec::new(), Type::Void),
        };
        let mut subst = self.subst_now();
        let mut ps_c: Vec<String> = vec!["void*".into()];
        for p in &param_tys {
            ps_c.push(self.mt(p, &mut subst));
        }
        let ret_c = self.mt(&ret_ty, &mut subst);
        let closure_ty = format!(
            "hapl__fn_{}",
            stable_hash(&format!("fn({})->{}", ps_c.join(","), ret_c))
        );
        if !self.typedefs.contains_key(&closure_ty) {
            self.typedefs.insert(
                closure_ty.clone(),
                MirTypeKind::Closure {
                    params: ps_c.clone(),
                    ret: ret_c.clone(),
                },
            );
        }
        let fn_name = format!("hapl__lambda_{}", self.counter);
        self.counter += 1;
        let bounds = self
            .fn_ctx
            .as_ref()
            .map(|c| c.bounds.clone())
            .unwrap_or_default();
        self.queue.push(WorkItem::Lambda {
            fn_name: fn_name.clone(),
            expr: Box::new(e.clone()),
            captures: captures.clone(),
            subst: subst.clone(),
            bounds,
        });
        let env_expr: Option<MirExpr> = if captures.is_empty() {
            None
        } else {
            let env_name = format!("hapl__env_{}", stable_hash(&format!("{:?}", e.id.0)));
            let mut fields: Vec<(String, String)> = Vec::new();
            let mut inits: Vec<(String, MirExpr)> = Vec::new();
            for (sym, ty, place) in &captures {
                let fname = format!("f_{}", sanitize(&self.name(*sym)));
                let mut s2 = subst.clone();
                fields.push((fname.clone(), self.mt(ty, &mut s2)));
                let cap_access = self.access_from_place(place.clone(), ty);
                inits.push((fname, cap_access));
            }
            if !self.typedefs.contains_key(&env_name) {
                self.typedefs
                    .insert(env_name.clone(), MirTypeKind::Struct { fields });
            }
            Some(MirExpr {
                ty: "void*".to_string(),
                kind: MirExprKind::Cast {
                    expr: Box::new(MirExpr {
                        ty: env_name.clone(),
                        kind: MirExprKind::AllocCopy {
                            expr: Box::new(MirExpr {
                                ty: env_name.clone(),
                                kind: MirExprKind::StructInit {
                                    c_name: env_name,
                                    fields: inits,
                                },
                            }),
                        },
                    }),
                    to: "void*".into(),
                },
            })
        };
        MirExpr {
            ty: closure_ty.clone(),
            kind: MirExprKind::ClosureInit {
                fn_name,
                closure_ty,
                env: env_expr.map(Box::new),
            },
        }
    }

    fn access_from_place(&mut self, place: Place, ty: &Type) -> MirExpr {
        self.access_expr(ScopeVar {
            fresh_owned: false,
            transferred: false,
            place,
            ty: ty.clone(),
        })
    }

    // ---------- contract clauses ----------

    fn lower_clause(&mut self, expr: &Expr) -> Option<MirExpr> {
        // Bind `result`/`old` pseudo-vars if the clause references them
        // (ensures lowering handles result_var explicitly before calling).
        Some(self.lower_value_expr(expr))
    }

    fn ensures_checks_for_result(&mut self, result_var: &str) -> Vec<MirStmt> {
        let fname = self
            .fn_ctx
            .as_ref()
            .map(|c| c.fn_name.clone())
            .unwrap_or_default();
        let sites: Vec<ClauseSite> = self.site_ensures.get(&fname).cloned().unwrap_or_default();
        let mut out = Vec::new();
        let mut seen: HashSet<u32> = HashSet::new();
        let prev_result = self.fn_ctx.as_ref().and_then(|c| c.result_var.clone());
        if let Some(ctx) = &mut self.fn_ctx {
            ctx.result_var = Some(result_var.to_string());
        }
        for site in &sites {
            if site.state == ContractState::Proven {
                continue;
            }
            if !seen.insert(site.clause_span.start) {
                continue;
            }
            if let Some(cond) = self.lower_clause(&site.expr) {
                out.push(MirStmt::Check {
                    cond,
                    label: format!("ensures {} (span {})", fname, site.clause_span.start),
                });
            }
        }
        if let Some(ctx) = &mut self.fn_ctx {
            ctx.result_var = prev_result;
        }
        out
    }

    fn maybe_check_invariant(
        &mut self,
        value: MirExpr,
        type_name: &str,
        call_span: Span,
    ) -> MirExpr {
        let sites = self
            .site_type_clauses
            .get(type_name)
            .cloned()
            .unwrap_or_default();
        let mut result = value;
        let mut seen: HashSet<u32> = HashSet::new();
        for site in &sites {
            if site.state == ContractState::Proven {
                continue;
            }
            if !seen.insert(site.clause_span.start) {
                continue;
            }
            // bind `self` to the (already wrapped) value via a template place
            let self_sym = self.interner.lookup("self");
            let prev = self_sym.and_then(|s| self.lookup_scope(s));
            if let Some(ss) = self_sym {
                self.scopes.push(HashMap::new());
                // result at this point is the opaque value; self refers to it.
                // Use the ORIGINAL argument expr instead for a raw check:
                // here `result` is OpaqueInit(arg); clause predicates are over
                // the raw value via `.raw`-style access in source (`self >= x`
                // is checked against the raw repr). Our value is wrapped, so
                // bind self to Member(result, "v") template.
                let raw_access = MirExpr {
                    ty: result.ty.clone(),
                    kind: MirExprKind::Member {
                        base: Box::new(result.clone()),
                        field: "v".into(),
                    },
                };
                self.bind_scope(
                    ss,
                    ScopeVar {
                        fresh_owned: false,
                        transferred: false,
                        place: Place::Template(Box::new(raw_access)),
                        ty: Type::Error,
                    },
                );
                if let Some(cond) = self.lower_clause(&site.expr) {
                    result = MirExpr {
                        ty: result.ty.clone(),
                        kind: MirExprKind::CheckExpr {
                            cond: Box::new(cond),
                            value: Box::new(result),
                            label: format!(
                                "invariant {} (span {})",
                                type_name, site.clause_span.start
                            ),
                        },
                    };
                }
                self.scopes.pop();
                let _ = prev;
            }
            let _ = call_span;
        }
        result
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum TailMode {
    Discard,
    AssignTo(String),
    Return,
}

fn place_for_param(cname: &str, pty: &Type, prefix_inout: bool) -> (Place, Type) {
    match pty {
        Type::Inout(inner) => (Place::InoutParam(cname.to_string()), (**inner).clone()),
        _ if prefix_inout => (Place::InoutParam(cname.to_string()), pty.clone()),
        _ => (Place::Local(cname.to_string()), pty.clone()),
    }
}

fn strip_ptr(t: &str) -> String {
    t.strip_suffix('*').unwrap_or(t).to_string()
}

fn collect_old_fields(e: &Expr, out: &mut Vec<Symbol>) {
    match &e.kind {
        ExprKind::Member { base, name, .. } => {
            if let ExprKind::Ident(b) = &base.kind {
                let _ = b;
                out.push(*name);
            }
            collect_old_fields(base, out);
        }
        ExprKind::BinOp { left, right, .. } => {
            collect_old_fields(left, out);
            collect_old_fields(right, out);
        }
        ExprKind::Unop { expr, .. } => collect_old_fields(expr, out),
        ExprKind::Call { callee, args } => {
            collect_old_fields(callee, out);
            for a in args {
                collect_old_fields(&a.expr, out);
            }
        }
        _ => {}
    }
}

fn collect_free_names(
    e: &Expr,
    bound: &mut HashSet<Symbol>,
    free: &mut Vec<Symbol>,
    interner: &Interner,
) {
    match &e.kind {
        ExprKind::Ident(s) => {
            if !bound.contains(s) && !free.contains(s) {
                free.push(*s);
            }
        }
        ExprKind::Lambda { params, body, .. } => {
            let mut inner = bound.clone();
            for p in params {
                inner.insert(p.name);
            }
            match body {
                LambdaBody::Expr(be) => collect_free_names(be, &mut inner, free, interner),
                LambdaBody::Block(b) => collect_free_in_block(b, &mut inner, free, interner),
            }
        }
        ExprKind::BinOp { left, right, .. } => {
            collect_free_names(left, bound, free, interner);
            collect_free_names(right, bound, free, interner);
        }
        ExprKind::Unop { expr, .. } => collect_free_names(expr, bound, free, interner),
        ExprKind::Call { callee, args } => {
            collect_free_names(callee, bound, free, interner);
            for a in args {
                collect_free_names(&a.expr, bound, free, interner);
            }
        }
        ExprKind::Member { base, .. } => collect_free_names(base, bound, free, interner),
        ExprKind::Index { base, index } => {
            collect_free_names(base, bound, free, interner);
            collect_free_names(index, bound, free, interner);
        }
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            collect_free_names(cond, bound, free, interner);
            collect_free_in_block(then_block, &mut bound.clone(), free, interner);
            if let Some(el) = else_expr {
                collect_free_names(el, &mut bound.clone(), free, interner);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            collect_free_names(scrutinee, bound, free, interner);
            for arm in arms {
                let mut inner = bound.clone();
                let mut bs = Vec::new();
                pattern_binders(&arm.pattern, &mut bs);
                for (s, _) in bs {
                    inner.insert(s);
                }
                if let Some(g) = &arm.guard {
                    collect_free_names(g, &mut inner, free, interner);
                }
                collect_free_names(&arm.expr, &mut inner, free, interner);
            }
        }
        ExprKind::Block(b) => collect_free_in_block(b, &mut bound.clone(), free, interner),
        ExprKind::Region(b) | ExprKind::Unsafe(b) => {
            collect_free_in_block(b, &mut bound.clone(), free, interner)
        }
        ExprKind::While { cond, body } => {
            collect_free_names(cond, bound, free, interner);
            collect_free_in_block(body, &mut bound.clone(), free, interner);
        }
        ExprKind::For {
            pattern,
            iter,
            body,
        } => {
            collect_free_names(iter, bound, free, interner);
            let mut inner = bound.clone();
            let mut bs = Vec::new();
            pattern_binders(pattern, &mut bs);
            for (s, _) in bs {
                inner.insert(s);
            }
            collect_free_in_block(body, &mut inner, free, interner);
        }
        ExprKind::Interp(parts) => {
            for p in parts {
                if let StrPartKind::Expr(inner) = &p.kind {
                    collect_free_names(inner, bound, free, interner);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) => {
            for x in es {
                collect_free_names(x, bound, free, interner);
            }
        }
        ExprKind::With { base, fields } => {
            collect_free_names(base, bound, free, interner);
            for f in fields {
                collect_free_names(&f.value, bound, free, interner);
            }
        }
        ExprKind::Construct { fields, .. } => {
            for f in fields {
                collect_free_names(&f.value, bound, free, interner);
            }
        }
        ExprKind::Try(inner) | ExprKind::Comptime(inner) => {
            collect_free_names(inner, bound, free, interner)
        }
        ExprKind::Assign { target, value, .. } => {
            collect_free_names(target, bound, free, interner);
            collect_free_names(value, bound, free, interner);
        }
        _ => {}
    }
}

fn collect_free_in_block(
    b: &Block,
    bound: &mut HashSet<Symbol>,
    free: &mut Vec<Symbol>,
    interner: &Interner,
) {
    let mut inner = bound.clone();
    for stmt in &b.stmts {
        match stmt {
            Stmt::Bind { pattern, value, .. } => {
                collect_free_names(value, &mut inner, free, interner);
                let mut bs = Vec::new();
                pattern_binders(pattern, &mut bs);
                for (s, _) in bs {
                    inner.insert(s);
                }
            }
            Stmt::Assign { target, value, .. } => {
                collect_free_names(target, &mut inner, free, interner);
                collect_free_names(value, &mut inner, free, interner);
            }
            Stmt::Return { value: Some(v), .. } => {
                collect_free_names(v, &mut inner, free, interner);
            }
            Stmt::Return { .. } => {}
            Stmt::Expr(e) => collect_free_names(e, &mut inner, free, interner),
            _ => {}
        }
    }
    if let Some(fe) = &b.final_expr {
        collect_free_names(fe, &mut inner, free, interner);
    }
}

fn rewrite_for_continues(stmts: Vec<MirStmt>, inc: MirStmt) -> Vec<MirStmt> {
    let mut out: Vec<MirStmt> = Vec::new();
    for st in stmts {
        match st {
            MirStmt::Continue => {
                out.push(inc.clone());
                out.push(MirStmt::Continue);
            }
            MirStmt::If {
                cond,
                then_body,
                else_body,
            } => out.push(MirStmt::If {
                cond,
                then_body: rewrite_for_continues(then_body, inc.clone()),
                else_body: rewrite_for_continues(else_body, inc.clone()),
            }),
            MirStmt::Block(body) => {
                out.push(MirStmt::Block(rewrite_for_continues(body, inc.clone())))
            }
            MirStmt::Match { scrut_name, arms } => out.push(MirStmt::Match {
                scrut_name,
                arms: arms
                    .into_iter()
                    .map(|a| MirArm {
                        conds: a.conds,
                        binds: rewrite_for_continues(a.binds, inc.clone()),
                        body: rewrite_for_continues(a.body, inc.clone()),
                    })
                    .collect(),
            }),
            other => out.push(other),
        }
    }
    out
}

fn flatten_conds(conds: Vec<MirExpr>) -> MirExpr {
    let mut acc = MirExpr {
        ty: "bool".into(),
        kind: MirExprKind::BoolLit(true),
    };
    for c in conds {
        acc = MirExpr {
            ty: "bool".into(),
            kind: MirExprKind::RawBinOp {
                op: "&&".into(),
                left: Box::new(acc),
                right: Box::new(c),
            },
        };
    }
    acc
}

fn eq_expr(l: MirExpr, r: MirExpr) -> MirExpr {
    MirExpr {
        ty: "bool".into(),
        kind: MirExprKind::RawBinOp {
            op: "==".into(),
            left: Box::new(l),
            right: Box::new(r),
        },
    }
}

fn pattern_lit_expr(pat: &Pattern, scrut: &MirExpr) -> MirExpr {
    match &pat.kind {
        PatternKind::IntLit(raw) => MirExpr {
            ty: scrut.ty.clone(),
            kind: MirExprKind::IntLit(raw.clone()),
        },
        PatternKind::FloatLit(raw) => MirExpr {
            ty: scrut.ty.clone(),
            kind: MirExprKind::FloatLit(raw.clone()),
        },
        PatternKind::CharLit(raw) => MirExpr {
            ty: scrut.ty.clone(),
            kind: MirExprKind::CharLit(char_raw_value(raw)),
        },
        _ => MirExpr {
            ty: scrut.ty.clone(),
            kind: MirExprKind::ZeroInit,
        },
    }
}

fn char_raw_value(raw: &str) -> u32 {
    if let Some(rest) = raw.strip_prefix("\\u{") {
        if let Some(hex) = rest.strip_suffix('}') {
            return u32::from_str_radix(hex, 16).unwrap_or(0);
        }
    }
    match raw {
        "\\n" => '\n' as u32,
        "\\r" => '\r' as u32,
        "\\t" => '\t' as u32,
        "\\0" => 0,
        "\\\\" => '\\' as u32,
        "\\'" => '\'' as u32,
        _ => raw.chars().next().map(|c| c as u32).unwrap_or(0),
    }
}

fn field_name(hapl_name: &str) -> String {
    // C field names: sanitize; reserved-ish names get suffix via prefix f_ handled by callers for tuple index fields.
    sanitize(hapl_name)
}

pub fn sanitize(s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        if c.is_alphanumeric() || c == '_' {
            out.push(c);
        } else {
            out.push('_');
        }
    }
    if out.is_empty() {
        out.push('_');
    }
    if out
        .chars()
        .next()
        .map(|c| c.is_ascii_digit())
        .unwrap_or(false)
    {
        out.insert(0, '_');
    }
    out
}

fn int_c_name(k: IntKind) -> &'static str {
    match k {
        IntKind::I8 => "int8_t",
        IntKind::I16 => "int16_t",
        IntKind::I32 => "int32_t",
        IntKind::I64 | IntKind::ISize => "int64_t",
        IntKind::U8 => "uint8_t",
        IntKind::U16 => "uint16_t",
        IntKind::U32 => "uint32_t",
        IntKind::U64 | IntKind::USize => "uint64_t",
    }
}

fn int_suffix(c_ty: &str) -> &'static str {
    match c_ty {
        "int8_t" => "i8",
        "int16_t" => "i16",
        "int32_t" => "i32",
        "uint8_t" => "u8",
        "uint16_t" => "u16",
        "uint32_t" => "u32",
        "uint64_t" => "u64",
        _ => "i64",
    }
}

fn arith_name(op: BinOp) -> &'static str {
    match op {
        BinOp::Add => "add",
        BinOp::Sub => "sub",
        BinOp::Mul => "mul",
        BinOp::Div => "div",
        BinOp::Mod => "mod",
        _ => "add",
    }
}

fn binop_str(op: BinOp) -> &'static str {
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

/// Deterministic (non-cryptographic) string hash for C identifier suffixes.
pub fn stable_hash(s: &str) -> String {
    let mut h: u64 = 0xcbf29ce484222325;
    for b in s.bytes() {
        h ^= b as u64;
        h = h.wrapping_mul(0x100000001b3);
    }
    format!("{:016x}", h)
}

fn infer_generic_subst(fty: &Type, arg_tys: &[Type], gps: &[Symbol]) -> HashMap<Symbol, Type> {
    let mut map: HashMap<Symbol, Type> = HashMap::new();
    if let Type::Fn(ps, _) = fty {
        for (p, a) in ps.iter().zip(arg_tys.iter()) {
            match_ty(p, a, gps, &mut map);
        }
    }
    map
}

fn match_ty(pat: &Type, actual: &Type, gps: &[Symbol], map: &mut HashMap<Symbol, Type>) {
    match (pat, actual) {
        (Type::Param(s), t) => {
            if gps.contains(s) {
                map.entry(*s).or_insert_with(|| t.clone());
            }
        }
        (Type::Fn(ps1, r1), Type::Fn(ps2, r2)) => {
            for (a, b) in ps1.iter().zip(ps2.iter()) {
                match_ty(a, b, gps, map);
            }
            match_ty(r1, r2, gps, map);
        }
        (Type::Nominal(_, a1), Type::Nominal(_, a2)) => {
            for (x, y) in a1.iter().zip(a2.iter()) {
                match_ty(x, y, gps, map);
            }
        }
        (Type::Tuple(a1), Type::Tuple(a2)) => {
            for (x, y) in a1.iter().zip(a2.iter()) {
                match_ty(x, y, gps, map);
            }
        }
        (Type::Slice(a), Type::Slice(b)) | (Type::Inout(a), Type::Inout(b)) => {
            match_ty(a, b, gps, map)
        }
        (Type::Inout(a), b) => match_ty(a, b, gps, map),
        (a, Type::Inout(b)) => match_ty(a, b, gps, map),
        (Type::Array(a, _), Type::Array(b, _)) => match_ty(a, b, gps, map),
        (Type::Slice(a), Type::Array(b, _)) | (Type::Array(b, _), Type::Slice(a)) => {
            match_ty(a, b, gps, map)
        }
        _ => {}
    }
}

fn contains_nominal(ty: &Type, def_id: usize) -> bool {
    match ty {
        Type::Nominal(id, args) => {
            *id == def_id || args.iter().any(|a| contains_nominal(a, def_id))
        }
        Type::Fn(ps, r) => {
            ps.iter().any(|x| contains_nominal(x, def_id)) || contains_nominal(r, def_id)
        }
        Type::Tuple(ts) => ts.iter().any(|x| contains_nominal(x, def_id)),
        Type::Slice(i) | Type::Inout(i) => contains_nominal(i, def_id),
        Type::Array(i, _) => contains_nominal(i, def_id),
        Type::Ptr { inner, .. } => contains_nominal(inner, def_id),
        _ => false,
    }
}

// ---------- parameter-escape analysis (drop glue support) ----------
//
// A top-level function parameter "escapes" when a value passed for it may
// be retained beyond the call: returned, stored into aggregates, captured
// by a closure, bound by alias, handed to a method/unknown/extern callee,
// or passed onward to an escaping parameter of another known function.
// Conservative fixpoint over the call graph of top-level functions.

#[derive(Clone, Copy, PartialEq)]
enum EscMode {
    Read,
    All,
}

fn esc_mark(
    escapes: &mut [bool],
    params: &[crate::interner::Symbol],
    bound: &std::collections::HashSet<crate::interner::Symbol>,
    sym: crate::interner::Symbol,
) {
    if bound.contains(&sym) {
        return;
    }
    for (i, p) in params.iter().enumerate() {
        if *p == sym {
            escapes[i] = true;
        }
    }
}

fn esc_walk_block(
    b: &crate::ast::Block,
    params: &[crate::interner::Symbol],
    fns: &std::collections::HashMap<crate::interner::Symbol, Vec<bool>>,
    bound: &std::collections::HashSet<crate::interner::Symbol>,
    escapes: &mut [bool],
    mode: EscMode,
    tail_return: bool,
) {
    let mut bound = bound.clone();
    for stmt in &b.stmts {
        esc_walk_stmt(stmt, params, fns, &mut bound, escapes, mode);
    }
    if let Some(fe) = &b.final_expr {
        let m = if tail_return { EscMode::All } else { mode };
        esc_walk_expr(fe, params, fns, &bound, escapes, m);
    }
}

fn esc_walk_stmt(
    stmt: &crate::ast::Stmt,
    params: &[crate::interner::Symbol],
    fns: &std::collections::HashMap<crate::interner::Symbol, Vec<bool>>,
    bound: &mut std::collections::HashSet<crate::interner::Symbol>,
    escapes: &mut [bool],
    _mode: EscMode,
) {
    use crate::ast::Stmt;
    match stmt {
        Stmt::Bind { pattern, value, .. } => {
            esc_walk_expr(value, params, fns, bound, escapes, EscMode::All);
            let mut binders = Vec::new();
            crate::ast::pattern_binders(pattern, &mut binders);
            for (s, _) in binders {
                bound.insert(s);
            }
        }
        Stmt::Assign { target, value, .. } => {
            esc_walk_expr(value, params, fns, bound, escapes, EscMode::All);
            esc_walk_expr(target, params, fns, bound, escapes, EscMode::Read);
        }
        Stmt::Return { value, .. } => {
            if let Some(v) = value {
                esc_walk_expr(v, params, fns, bound, escapes, EscMode::All);
            }
        }
        Stmt::Expr(e) => esc_walk_expr(e, params, fns, bound, escapes, EscMode::Read),
        Stmt::Break { .. } | Stmt::Continue { .. } => {}
    }
}

fn esc_walk_expr(
    e: &crate::ast::Expr,
    params: &[crate::interner::Symbol],
    fns: &std::collections::HashMap<crate::interner::Symbol, Vec<bool>>,
    bound: &std::collections::HashSet<crate::interner::Symbol>,
    escapes: &mut [bool],
    mode: EscMode,
) {
    use crate::ast::ExprKind;
    match &e.kind {
        ExprKind::IntLit(_)
        | ExprKind::FloatLit(_)
        | ExprKind::StrLit(_)
        | ExprKind::CharLit(_)
        | ExprKind::BoolLit(_) => {}
        ExprKind::Ident(s) => {
            if mode == EscMode::All {
                esc_mark(escapes, params, bound, *s);
            }
        }
        ExprKind::Interp(parts) => {
            for p in parts {
                if let crate::ast::StrPartKind::Expr(ex) = &p.kind {
                    esc_walk_expr(ex, params, fns, bound, escapes, EscMode::Read);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
            for x in es {
                esc_walk_expr(x, params, fns, bound, escapes, EscMode::All);
            }
        }
        ExprKind::Lambda {
            params: lp, body, ..
        } => {
            let mut b2 = bound.clone();
            for p in lp {
                b2.insert(p.name);
            }
            match body {
                crate::ast::LambdaBody::Expr(ex) => {
                    esc_walk_expr(ex, params, fns, &b2, escapes, EscMode::All)
                }
                crate::ast::LambdaBody::Block(b) => {
                    esc_walk_block(b, params, fns, &b2, escapes, EscMode::All, false)
                }
            }
        }
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            esc_walk_expr(cond, params, fns, bound, escapes, mode);
            esc_walk_block(then_block, params, fns, bound, escapes, mode, false);
            if let Some(el) = else_expr {
                esc_walk_expr(el, params, fns, bound, escapes, mode);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            esc_walk_expr(scrutinee, params, fns, bound, escapes, mode);
            for arm in arms {
                let mut b2 = bound.clone();
                let mut binders = Vec::new();
                crate::ast::pattern_binders(&arm.pattern, &mut binders);
                for (s, _) in binders {
                    b2.insert(s);
                }
                if let Some(g) = &arm.guard {
                    esc_walk_expr(g, params, fns, &b2, escapes, mode);
                }
                esc_walk_expr(&arm.expr, params, fns, &b2, escapes, mode);
            }
        }
        ExprKind::While { cond, body } => {
            esc_walk_expr(cond, params, fns, bound, escapes, mode);
            esc_walk_block(body, params, fns, bound, escapes, mode, false);
        }
        ExprKind::For {
            pattern,
            iter,
            body,
        } => {
            esc_walk_expr(iter, params, fns, bound, escapes, mode);
            let mut b2 = bound.clone();
            let mut binders = Vec::new();
            crate::ast::pattern_binders(pattern, &mut binders);
            for (s, _) in binders {
                b2.insert(s);
            }
            esc_walk_block(body, params, fns, &b2, escapes, mode, false);
        }
        ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
            esc_walk_block(b, params, fns, bound, escapes, mode, false);
        }
        ExprKind::Comptime(inner) | ExprKind::Try(inner) => {
            esc_walk_expr(inner, params, fns, bound, escapes, mode);
        }
        ExprKind::Call { callee, args } => match &callee.kind {
            ExprKind::Ident(f) if fns.contains_key(f) => {
                let esc = fns.get(f).cloned().unwrap_or_default();
                for (i, a) in args.iter().enumerate() {
                    let m = if esc.get(i).copied().unwrap_or(true) {
                        EscMode::All
                    } else {
                        EscMode::Read
                    };
                    esc_walk_expr(&a.expr, params, fns, bound, escapes, m);
                }
            }
            ExprKind::Ident(f) => {
                // Unknown/extern callee: conservative escape for arguments.
                if mode == EscMode::All {
                    esc_mark(escapes, params, bound, *f);
                }
                for a in args {
                    esc_walk_expr(&a.expr, params, fns, bound, escapes, EscMode::All);
                }
            }
            _ => {
                esc_walk_expr(callee, params, fns, bound, escapes, EscMode::All);
                for a in args {
                    esc_walk_expr(&a.expr, params, fns, bound, escapes, EscMode::All);
                }
            }
        },
        ExprKind::Index { base, index } => {
            esc_walk_expr(base, params, fns, bound, escapes, mode);
            esc_walk_expr(index, params, fns, bound, escapes, mode);
        }
        ExprKind::SliceRange { base, lo, hi } => {
            esc_walk_expr(base, params, fns, bound, escapes, mode);
            esc_walk_expr(lo, params, fns, bound, escapes, mode);
            esc_walk_expr(hi, params, fns, bound, escapes, mode);
        }
        ExprKind::Member { base, .. } => {
            esc_walk_expr(base, params, fns, bound, escapes, mode);
        }
        ExprKind::With { base, fields } => {
            // `with` copies the base's fields into the new value: aliasing.
            esc_walk_expr(base, params, fns, bound, escapes, EscMode::All);
            for f in fields {
                esc_walk_expr(&f.value, params, fns, bound, escapes, EscMode::All);
            }
        }
        ExprKind::Construct { fields, .. } => {
            for f in fields {
                esc_walk_expr(&f.value, params, fns, bound, escapes, EscMode::All);
            }
        }
        ExprKind::Unop { expr, .. } => {
            esc_walk_expr(expr, params, fns, bound, escapes, mode);
        }
        ExprKind::BinOp { left, right, .. } => {
            // Conservative: a custom operator implementation may retain operands.
            esc_walk_expr(left, params, fns, bound, escapes, EscMode::All);
            esc_walk_expr(right, params, fns, bound, escapes, EscMode::All);
        }
        ExprKind::Assign { target, value, .. } => {
            esc_walk_expr(value, params, fns, bound, escapes, EscMode::All);
            esc_walk_expr(target, params, fns, bound, escapes, EscMode::Read);
        }
    }
}

fn param_escape_map(
    program: &crate::ast::Program,
) -> std::collections::HashMap<crate::interner::Symbol, Vec<bool>> {
    use crate::ast::{DeclRhs, Item};
    let mut map: std::collections::HashMap<crate::interner::Symbol, Vec<bool>> =
        std::collections::HashMap::new();
    let mut fns: Vec<(
        crate::interner::Symbol,
        Vec<crate::interner::Symbol>,
        &crate::ast::Block,
    )> = Vec::new();
    for item in &program.items {
        if let Item::Decl(d) = item {
            match &d.rhs {
                DeclRhs::Function { sig, body, .. } => {
                    map.entry(d.name)
                        .or_insert_with(|| vec![false; sig.params.len()]);
                    fns.push((d.name, sig.params.iter().map(|p| p.name).collect(), body));
                }
                DeclRhs::Extern { sig, .. } => {
                    map.insert(d.name, vec![true; sig.params.len()]);
                }
                _ => {}
            }
        }
    }
    let n_fns = fns.len();
    for _ in 0..=n_fns {
        let mut changed = false;
        for (name, params, body) in &fns {
            let mut esc = vec![false; params.len()];
            esc_walk_block(
                body,
                params,
                &map,
                &std::collections::HashSet::new(),
                &mut esc,
                EscMode::Read,
                true,
            );
            let entry = map.entry(*name).or_default();
            entry.resize(params.len(), false);
            for i in 0..esc.len() {
                if esc[i] && !entry[i] {
                    entry[i] = true;
                    changed = true;
                }
            }
        }
        if !changed {
            break;
        }
    }
    map
}

// ---------- identifier occurrence counting (last-use drop support) ----------

fn count_idents_block(
    b: &crate::ast::Block,
    m: &mut std::collections::HashMap<crate::interner::Symbol, usize>,
) {
    for stmt in &b.stmts {
        count_idents_stmt(stmt, m);
    }
    if let Some(fe) = &b.final_expr {
        count_idents_expr(fe, m);
    }
}

fn count_idents_stmt(
    stmt: &crate::ast::Stmt,
    m: &mut std::collections::HashMap<crate::interner::Symbol, usize>,
) {
    use crate::ast::Stmt;
    match stmt {
        Stmt::Bind { value, .. } => count_idents_expr(value, m),
        Stmt::Assign { target, value, .. } => {
            count_idents_expr(target, m);
            count_idents_expr(value, m);
        }
        Stmt::Return { value, .. } => {
            if let Some(v) = value {
                count_idents_expr(v, m);
            }
        }
        Stmt::Expr(e) => count_idents_expr(e, m),
        Stmt::Break { .. } | Stmt::Continue { .. } => {}
    }
}

fn count_idents_expr(
    e: &crate::ast::Expr,
    m: &mut std::collections::HashMap<crate::interner::Symbol, usize>,
) {
    use crate::ast::{ExprKind, LambdaBody};
    match &e.kind {
        ExprKind::IntLit(_)
        | ExprKind::FloatLit(_)
        | ExprKind::StrLit(_)
        | ExprKind::CharLit(_)
        | ExprKind::BoolLit(_) => {}
        ExprKind::Ident(s) => {
            *m.entry(*s).or_insert(0) += 1;
        }
        ExprKind::Interp(parts) => {
            for p in parts {
                if let crate::ast::StrPartKind::Expr(ex) = &p.kind {
                    count_idents_expr(ex, m);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
            for x in es {
                count_idents_expr(x, m);
            }
        }
        ExprKind::Lambda { body, .. } => match body {
            LambdaBody::Expr(ex) => count_idents_expr(ex, m),
            LambdaBody::Block(b) => count_idents_block(b, m),
        },
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            count_idents_expr(cond, m);
            count_idents_block(then_block, m);
            if let Some(el) = else_expr {
                count_idents_expr(el, m);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            count_idents_expr(scrutinee, m);
            for arm in arms {
                if let Some(g) = &arm.guard {
                    count_idents_expr(g, m);
                }
                count_idents_expr(&arm.expr, m);
            }
        }
        ExprKind::While { cond, body } => {
            count_idents_expr(cond, m);
            count_idents_block(body, m);
        }
        ExprKind::For { iter, body, .. } => {
            count_idents_expr(iter, m);
            count_idents_block(body, m);
        }
        ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
            count_idents_block(b, m);
        }
        ExprKind::Comptime(inner) | ExprKind::Try(inner) => count_idents_expr(inner, m),
        ExprKind::Call { callee, args } => {
            count_idents_expr(callee, m);
            for a in args {
                count_idents_expr(&a.expr, m);
            }
        }
        ExprKind::Index { base, index } => {
            count_idents_expr(base, m);
            count_idents_expr(index, m);
        }
        ExprKind::SliceRange { base, lo, hi } => {
            count_idents_expr(base, m);
            count_idents_expr(lo, m);
            count_idents_expr(hi, m);
        }
        ExprKind::Member { base, .. } => count_idents_expr(base, m),
        ExprKind::With { base, fields } => {
            count_idents_expr(base, m);
            for f in fields {
                count_idents_expr(&f.value, m);
            }
        }
        ExprKind::Construct { fields, .. } => {
            for f in fields {
                count_idents_expr(&f.value, m);
            }
        }
        ExprKind::Unop { expr, .. } => count_idents_expr(expr, m),
        ExprKind::BinOp { left, right, .. } => {
            count_idents_expr(left, m);
            count_idents_expr(right, m);
        }
        ExprKind::Assign { target, value, .. } => {
            count_idents_expr(target, m);
            count_idents_expr(value, m);
        }
    }
}
