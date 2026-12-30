//! Abstract syntax tree for HAPL (spec/02).
//!
//! Every expression carries a unique [`ExprId`] (for later resolution tables)
//! and a byte [`Span`]. Names are interned [`Symbol`]s.

use crate::interner::Symbol;
use crate::span::Span;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct ExprId(pub u32);

#[derive(Debug, Clone)]
pub struct Program {
    pub items: Vec<Item>,
}

#[derive(Debug, Clone)]
pub enum Item {
    Import(ImportDecl),
    Decl(Decl),
    StaticAssert {
        span: Span,
        expr: Box<Expr>,
        message: String,
    },
}

#[derive(Debug, Clone)]
pub struct ImportDecl {
    pub span: Span,
    pub path: String,
    /// (bound name, original name, original name span)
    pub names: Vec<(Symbol, Symbol, Span)>,
    /// File id of the resolved target module (filled by the loader).
    pub resolved_file: Option<crate::span::FileId>,
}

#[derive(Debug, Clone)]
pub struct Decl {
    pub span: Span,
    pub is_pub: bool,
    pub thread_local: bool,
    pub name: Symbol,
    pub name_span: Span,
    pub type_params: Vec<TypeParam>,
    pub rhs: DeclRhs,
    /// Interface conformance declarations: `conforms Comparable[Foo]`.
    pub conforms: Vec<TypeExpr>,
    /// Method implementations declared with the type: `methods { name: lambda... }`.
    pub methods: Vec<MethodImpl>,
}

#[derive(Debug, Clone)]
pub struct MethodImpl {
    pub name: Symbol,
    pub name_span: Span,
    pub params: Vec<Param>,
    pub ret: Option<Box<TypeExpr>>,
    pub body: LambdaBody,
}

#[derive(Debug, Clone)]
pub struct TypeParam {
    pub name: Symbol,
    pub span: Span,
    pub bound: Option<Box<TypeExpr>>,
}

#[derive(Debug, Clone)]
pub struct Contract {
    pub kind: ContractKind,
    pub expr: Box<Expr>,
    pub message: Option<String>,
    pub span: Span,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ContractKind {
    Requires,
    Ensures,
    Invariant,
    AllocationFree,
    AllocBudget,
    StackBudget,
    HandleBudget,
}

impl ContractKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            ContractKind::Requires => "requires",
            ContractKind::Ensures => "ensures",
            ContractKind::Invariant => "invariant",
            ContractKind::AllocationFree => "allocation_free",
            ContractKind::AllocBudget => "alloc_budget",
            ContractKind::StackBudget => "stack_budget",
            ContractKind::HandleBudget => "handle_budget",
        }
    }
}

#[derive(Debug, Clone)]
pub struct OperatorEntry {
    pub op: &'static str,
    pub span: Span,
    pub ty: Box<TypeExpr>,
    /// `Some` = custom implementation lambda; `None` = generated checked op.
    pub implementation: Option<Box<Expr>>,
}

#[derive(Debug, Clone)]
pub struct FieldDecl {
    pub name: Symbol,
    pub name_span: Span,
    pub ty: Box<TypeExpr>,
}

#[derive(Debug, Clone)]
pub struct VariantDecl {
    pub name: Symbol,
    pub name_span: Span,
    pub payload: VariantPayload,
}

#[derive(Debug, Clone)]
pub enum VariantPayload {
    Unit,
    Tuple(Vec<TypeExpr>),
    Struct(Vec<FieldDecl>),
}

#[derive(Debug, Clone)]
pub struct MethodDecl {
    pub name: Symbol,
    pub name_span: Span,
    pub ty: Box<TypeExpr>,
}

#[derive(Debug, Clone)]
pub enum DeclRhs {
    Opaque {
        repr: Box<TypeExpr>,
        operators: Vec<OperatorEntry>,
        contracts: Vec<Contract>,
    },
    Struct {
        fields: Vec<FieldDecl>,
        contracts: Vec<Contract>,
        /// `struct repr(C)` — C layout guaranteed (spec §6.4).
        repr_c: bool,
    },
    Enum {
        variants: Vec<VariantDecl>,
        contracts: Vec<Contract>,
    },
    Interface {
        methods: Vec<MethodDecl>,
    },
    Function {
        sig: FnSig,
        contracts: Vec<Contract>,
        body: Block,
    },
    Extern {
        symbol: String,
        sig: FnSig,
    },
    Value {
        ty: Box<TypeExpr>,
        value: Box<Expr>,
    },
}

#[derive(Debug, Clone)]
pub struct FnSig {
    pub span: Span,
    pub params: Vec<Param>,
    pub ret: Box<TypeExpr>,
}

#[derive(Debug, Clone)]
pub struct Param {
    pub name: Symbol,
    pub name_span: Span,
    pub inout: bool,
    pub ty: Option<Box<TypeExpr>>,
}

#[derive(Debug, Clone)]
pub struct TypeExpr {
    pub span: Span,
    pub kind: TypeKind,
}

#[derive(Debug, Clone)]
pub enum TypeKind {
    /// Named nominal/primitive/generic type head + arguments.
    Named {
        name: Symbol,
        name_span: Span,
        args: Vec<TypeExpr>,
    },
    Fn {
        params: Vec<FnParamType>,
        ret: Box<TypeExpr>,
    },
    Tuple(Vec<TypeExpr>),
    Slice(Box<TypeExpr>),
    Array {
        elem: Box<TypeExpr>,
        len: Box<Expr>,
    },
    Pointer {
        mutable: bool,
        inner: Box<TypeExpr>,
    },
    Inout(Box<TypeExpr>),
}

#[derive(Debug, Clone)]
pub struct FnParamType {
    pub name: Option<Symbol>,
    pub ty: Box<TypeExpr>,
}

#[derive(Debug, Clone)]
pub struct Block {
    pub span: Span,
    pub stmts: Vec<Stmt>,
    pub final_expr: Option<Box<Expr>>,
}

#[derive(Debug, Clone)]
pub enum Stmt {
    Bind {
        span: Span,
        mutable: bool,
        pattern: Pattern,
        ty: Option<Box<TypeExpr>>,
        value: Box<Expr>,
    },
    Assign {
        span: Span,
        target: Box<Expr>,
        op: AssignOp,
        value: Box<Expr>,
    },
    Return {
        span: Span,
        value: Option<Box<Expr>>,
    },
    Break {
        span: Span,
    },
    Continue {
        span: Span,
    },
    Expr(Box<Expr>),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AssignOp {
    Eq,
    AddEq,
    SubEq,
    MulEq,
    DivEq,
    ModEq,
}

#[derive(Debug, Clone)]
pub struct Expr {
    pub id: ExprId,
    pub span: Span,
    pub kind: ExprKind,
}

#[derive(Debug, Clone)]
pub enum ExprKind {
    IntLit(String),
    FloatLit(String),
    StrLit(String),
    CharLit(String),
    BoolLit(bool),
    Ident(Symbol),
    /// String with interpolations (parts alternate text/expr; may be all text).
    Interp(Vec<StrPart>),
    Tuple(Vec<Expr>),
    Array(Vec<Expr>),
    VecLit(Vec<Expr>),
    Lambda {
        params: Vec<Param>,
        ret: Option<Box<TypeExpr>>,
        body: LambdaBody,
    },
    If {
        cond: Box<Expr>,
        then_block: Block,
        else_expr: Option<Box<Expr>>,
    },
    Match {
        scrutinee: Box<Expr>,
        arms: Vec<MatchArm>,
    },
    While {
        cond: Box<Expr>,
        body: Block,
    },
    For {
        pattern: Pattern,
        iter: Box<Expr>,
        body: Block,
    },
    Region(Block),
    Unsafe(Block),
    Comptime(Box<Expr>),
    Block(Block),
    Call {
        callee: Box<Expr>,
        args: Vec<CallArg>,
    },
    Index {
        base: Box<Expr>,
        index: Box<Expr>,
    },
    /// `base[lo..hi]` slice range (spec §5.6 as amended for stdlib).
    SliceRange {
        base: Box<Expr>,
        lo: Box<Expr>,
        hi: Box<Expr>,
    },
    Member {
        base: Box<Expr>,
        name: Symbol,
        name_span: Span,
    },
    Try(Box<Expr>),
    /// `base with { f: v, … }`
    With {
        base: Box<Expr>,
        fields: Vec<FieldInit>,
    },
    /// `Type which { f: v, … }`
    Construct {
        type_name: Symbol,
        type_span: Span,
        fields: Vec<FieldInit>,
    },
    Unop {
        op: UnOp,
        expr: Box<Expr>,
    },
    BinOp {
        op: BinOp,
        left: Box<Expr>,
        right: Box<Expr>,
    },
    Assign {
        target: Box<Expr>,
        op: AssignOp,
        value: Box<Expr>,
    },
}

#[derive(Debug, Clone)]
pub enum LambdaBody {
    Expr(Box<Expr>),
    Block(Block),
}

#[derive(Debug, Clone)]
pub struct StrPart {
    pub span: Span,
    pub kind: StrPartKind,
}

#[derive(Debug, Clone)]
pub enum StrPartKind {
    Text(String),
    Expr(Box<Expr>),
}

#[derive(Debug, Clone)]
pub struct CallArg {
    pub inout: bool,
    pub expr: Box<Expr>,
}

#[derive(Debug, Clone)]
pub struct FieldInit {
    pub name: Symbol,
    pub name_span: Span,
    pub value: Box<Expr>,
}

#[derive(Debug, Clone)]
pub struct MatchArm {
    pub span: Span,
    pub pattern: Pattern,
    pub guard: Option<Box<Expr>>,
    pub expr: Box<Expr>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum BinOp {
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Eq,
    NotEq,
    Lt,
    LtEq,
    Gt,
    GtEq,
    And,
    Or,
    Pipe,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum UnOp {
    Neg,
    Not,
}

#[derive(Debug, Clone)]
pub struct Pattern {
    pub span: Span,
    pub kind: PatternKind,
}

#[derive(Debug, Clone)]
pub enum PatternKind {
    Wildcard,
    Binder(Symbol),
    IntLit(String),
    FloatLit(String),
    StrLit(String),
    CharLit(String),
    BoolLit(bool),
    /// `Variant(pats)` or bare variant name.
    Variant {
        name: Symbol,
        name_span: Span,
        args: Vec<Pattern>,
    },
    /// `Variant struct { f: pat, .. }`
    StructVariant {
        name: Symbol,
        name_span: Span,
        fields: Vec<(Symbol, Span, Pattern)>,
        rest: bool,
    },
    Tuple(Vec<Pattern>),
    Array(Vec<Pattern>),
    Or(Vec<Pattern>),
    Range {
        lo: Box<Pattern>,
        hi: Box<Pattern>,
        inclusive: bool,
    },
}

/// Collect binder symbols introduced by a pattern (order: textual).
pub fn pattern_binders(pat: &Pattern, out: &mut Vec<(Symbol, Span)>) {
    match &pat.kind {
        PatternKind::Binder(s) => out.push((*s, pat.span)),
        PatternKind::Variant { args, .. } => {
            for a in args {
                pattern_binders(a, out);
            }
        }
        PatternKind::StructVariant { fields, .. } => {
            for (_, _, p) in fields {
                pattern_binders(p, out);
            }
        }
        PatternKind::Tuple(ps) | PatternKind::Array(ps) | PatternKind::Or(ps) => {
            for p in ps {
                pattern_binders(p, out);
            }
        }
        PatternKind::Range { lo, hi, .. } => {
            pattern_binders(lo, out);
            pattern_binders(hi, out);
        }
        _ => {}
    }
}
