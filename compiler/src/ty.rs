//! Core type representation (spec §3).
//!
//! Design invariants (fixing audit §4.1/§4.2):
//! - Nominal types are **rigid**: `Nominal(id, args)` never unifies with its
//!   representation or any other nominal. There is no `underlying()` escape
//!   hatch anywhere in unification — stripping happens only inside
//!   compiler-generated `make`/operator implementations (task 6 codegen).
//! - Inference variables are explicit (`Var`) with numeric/float constraint
//!   flags held by the checker; unresolved numerics are defaulted at
//!   declaration boundaries, never silently `TUnknown`-unifies-with-anything.
//! - `Error` is the sole permissive type, used only for recovery after a
//!   diagnostic has already been emitted (cascade suppression).

use crate::interner::Symbol;
use crate::span::Span;
use std::collections::HashMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum IntKind {
    I8,
    I16,
    I32,
    I64,
    U8,
    U16,
    U32,
    U64,
    ISize,
    USize,
}

impl IntKind {
    pub fn from_name(name: &str) -> Option<Self> {
        Some(match name {
            "Int8" => IntKind::I8,
            "Int16" => IntKind::I16,
            "Int32" => IntKind::I32,
            "Int64" => IntKind::I64,
            "UInt8" => IntKind::U8,
            "UInt16" => IntKind::U16,
            "UInt32" => IntKind::U32,
            "UInt64" => IntKind::U64,
            "ISize" => IntKind::ISize,
            "UIntSize" => IntKind::USize,
            _ => return None,
        })
    }

    pub fn name(&self) -> &'static str {
        match self {
            IntKind::I8 => "Int8",
            IntKind::I16 => "Int16",
            IntKind::I32 => "Int32",
            IntKind::I64 => "Int64",
            IntKind::U8 => "UInt8",
            IntKind::U16 => "UInt16",
            IntKind::U32 => "UInt32",
            IntKind::U64 => "UInt64",
            IntKind::ISize => "ISize",
            IntKind::USize => "UIntSize",
        }
    }

    pub fn is_signed(&self) -> bool {
        matches!(
            self,
            IntKind::I8 | IntKind::I16 | IntKind::I32 | IntKind::I64 | IntKind::ISize
        )
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum FloatKind {
    F32,
    F64,
}

impl FloatKind {
    pub fn name(&self) -> &'static str {
        match self {
            FloatKind::F32 => "Float32",
            FloatKind::F64 => "Float64",
        }
    }
}

/// Generic parameter list: (parameter, optional (bound interface, bound type arguments)).
pub type BoundList = Vec<(Symbol, Option<(Symbol, Vec<Type>)>)>;

#[derive(Debug, Clone, PartialEq)]
pub enum Type {
    Void,
    Nothing,
    Bool,
    Char,
    Str,
    Int(IntKind),
    Float(FloatKind),
    Fn(Vec<Type>, Box<Type>),
    Tuple(Vec<Type>),
    Slice(Box<Type>),
    Array(Box<Type>, Option<u64>),
    /// Rigid nominal type: definition index + type arguments.
    Nominal(usize, Vec<Type>),
    /// A rigid generic type parameter (by interned name), e.g. `T` in a generic body.
    Param(Symbol),
    /// Inference variable (checker-owned substitution).
    Var(u32),
    Inout(Box<Type>),
    Ptr {
        mutable: bool,
        inner: Box<Type>,
    },
    Error,
}

impl Type {
    pub fn is_numeric(&self) -> bool {
        matches!(self, Type::Int(_) | Type::Float(_))
    }

    pub fn is_int(&self) -> bool {
        matches!(self, Type::Int(_))
    }

    pub fn is_float(&self) -> bool {
        matches!(self, Type::Float(_))
    }

    pub fn int64() -> Type {
        Type::Int(IntKind::I64)
    }

    pub fn float64() -> Type {
        Type::Float(FloatKind::F64)
    }

    pub fn usize_ty() -> Type {
        Type::Int(IntKind::USize)
    }

    /// Substitute generic `Param`s by name (used at generic instantiation and
    /// when applying a nominal def's operator table to concrete arguments).
    pub fn substitute_params(&self, map: &HashMap<Symbol, Type>) -> Type {
        match self {
            Type::Fn(ps, r) => Type::Fn(
                ps.iter().map(|p| p.substitute_params(map)).collect(),
                Box::new(r.substitute_params(map)),
            ),
            Type::Tuple(ts) => Type::Tuple(ts.iter().map(|t| t.substitute_params(map)).collect()),
            Type::Slice(i) => Type::Slice(Box::new(i.substitute_params(map))),
            Type::Array(i, n) => Type::Array(Box::new(i.substitute_params(map)), *n),
            Type::Nominal(id, args) => {
                Type::Nominal(*id, args.iter().map(|a| a.substitute_params(map)).collect())
            }
            Type::Param(sym) => map.get(sym).cloned().unwrap_or_else(|| self.clone()),
            Type::Inout(i) => Type::Inout(Box::new(i.substitute_params(map))),
            Type::Ptr { mutable, inner } => Type::Ptr {
                mutable: *mutable,
                inner: Box::new(inner.substitute_params(map)),
            },
            other => other.clone(),
        }
    }
}

/// Payload shape of an enum variant (types already resolved, may contain `Param`s).
#[derive(Debug, Clone, PartialEq)]
pub enum Payload {
    Unit,
    Tuple(Vec<Type>),
    Struct(Vec<(Symbol, Type)>),
}

/// One operator-table entry, resolved.
#[derive(Debug, Clone)]
pub struct OpSig {
    pub op: &'static str,
    pub params: Vec<Type>,
    pub ret: Type,
    pub has_custom_impl: bool,
    pub span: Span,
}

#[derive(Debug, Clone)]
pub enum NominalKind {
    Opaque {
        repr: Type,
        operators: Vec<OpSig>,
        has_contracts: bool,
    },
    Struct {
        fields: Vec<(Symbol, Type)>,
    },
    Enum {
        variants: Vec<(Symbol, Payload)>,
    },
    Interface {
        methods: Vec<(Symbol, Type)>,
    },
    /// Seeded builtin generic (Result/Optional/Ordering).
    BuiltinEnum {
        variants: Vec<(Symbol, Payload)>,
    },
    /// Imported or placeholder definition (representation unknown to this file).
    Imported,
}

/// A nominal type definition registered from a declaration (or builtin/imported).
#[derive(Debug, Clone)]
pub struct NominalDef {
    pub name: Symbol,
    pub params: Vec<Symbol>,
    pub kind: NominalKind,
    pub span: Span,
    /// True if defined by a declaration in the program being checked
    /// (same module ⇒ `.raw` access permitted; imported ⇒ private).
    pub defined_here: bool,
    /// Interface definition ids this type declares conformance to.
    pub conforms: Vec<(usize, Vec<Type>)>,
    /// Defining source file (module), if declared in this compilation.
    pub module_file: Option<crate::span::FileId>,
}

/// A method implementation registered from a type declaration.
#[derive(Debug, Clone)]
pub struct MethodInfo {
    pub def_id: usize,
    pub name: Symbol,
    pub sig: Type,
    pub span: Span,
}

impl NominalDef {
    pub fn enum_variants(&self) -> Option<&Vec<(Symbol, Payload)>> {
        match &self.kind {
            NominalKind::Enum { variants } | NominalKind::BuiltinEnum { variants } => {
                Some(variants)
            }
            _ => None,
        }
    }

    pub fn is_opaque(&self) -> bool {
        matches!(self.kind, NominalKind::Opaque { .. })
    }

    pub fn opaque_repr(&self) -> Option<&Type> {
        match &self.kind {
            NominalKind::Opaque { repr, .. } => Some(repr),
            _ => None,
        }
    }
}

// ---------- target layout model (LP64 C17 ABI, documented in spec 8.2) ----------

fn align_up(v: u64, a: u64) -> u64 {
    if a <= 1 {
        v
    } else {
        v.div_ceil(a) * a
    }
}

fn struct_layout(fields: &[(u64, u64)]) -> (u64, u64) {
    let mut offset: u64 = 0;
    let mut max_align: u64 = 1;
    for (size, align) in fields {
        max_align = max_align.max(*align);
        offset = align_up(offset, *align) + *size;
    }
    (align_up(offset, max_align), max_align)
}

fn payload_layout(
    p: &Payload,
    defs: &[NominalDef],
    subst: &std::collections::HashMap<Symbol, Type>,
) -> (u64, u64) {
    match p {
        Payload::Unit => (1, 1),
        Payload::Tuple(ts) => {
            let fields: Vec<(u64, u64)> = ts
                .iter()
                .map(|t| layout_of(&t.substitute_params(subst), defs))
                .collect();
            if fields.len() == 1 {
                fields[0]
            } else {
                struct_layout(&fields)
            }
        }
        Payload::Struct(fields) => {
            let layouts: Vec<(u64, u64)> = fields
                .iter()
                .map(|(_, t)| layout_of(&t.substitute_params(subst), defs))
                .collect();
            struct_layout(&layouts)
        }
    }
}

/// (size, align) of a type under the documented LP64 model: 8-byte
/// pointers, String/Vec fat structs (24), slices (16), closures (16),
/// enums as {uint32 tag; union payloads} mirroring codegen.
pub fn layout_of(ty: &Type, defs: &[NominalDef]) -> (u64, u64) {
    match ty {
        Type::Bool => (1, 1),
        Type::Char => (4, 4),
        Type::Int(k) => match k {
            IntKind::I8 | IntKind::U8 => (1, 1),
            IntKind::I16 | IntKind::U16 => (2, 2),
            IntKind::I32 | IntKind::U32 => (4, 4),
            _ => (8, 8),
        },
        Type::Float(k) => match k {
            FloatKind::F32 => (4, 4),
            _ => (8, 8),
        },
        Type::Str => (24, 8),
        Type::Slice(_) => (16, 8),
        Type::Ptr { .. } => (8, 8),
        Type::Fn(..) => (16, 8),
        Type::Void => (1, 1),
        Type::Inout(_) => (8, 8),
        Type::Array(elem, len) => {
            let (es, ea) = layout_of(elem, defs);
            (es * len.unwrap_or(0), ea)
        }
        Type::Tuple(elems) => {
            let fields: Vec<(u64, u64)> = elems.iter().map(|t| layout_of(t, defs)).collect();
            struct_layout(&fields)
        }
        Type::Nominal(id, args) => {
            let Some(def) = defs.get(*id) else {
                return (8, 8);
            };
            let subst: std::collections::HashMap<Symbol, Type> = def
                .params
                .iter()
                .cloned()
                .zip(args.iter().cloned())
                .collect();
            match &def.kind {
                NominalKind::Opaque { repr, .. } => {
                    layout_of(&repr.substitute_params(&subst), defs)
                }
                NominalKind::Struct { fields } => {
                    let layouts: Vec<(u64, u64)> = fields
                        .iter()
                        .map(|(_, t)| layout_of(&t.substitute_params(&subst), defs))
                        .collect();
                    struct_layout(&layouts)
                }
                NominalKind::Enum { variants } | NominalKind::BuiltinEnum { variants } => {
                    let mut max_size: u64 = 1;
                    let mut max_align: u64 = 1;
                    for (_, payload) in variants {
                        let (s, a) = payload_layout(payload, defs, &subst);
                        max_size = max_size.max(s);
                        max_align = max_align.max(a);
                    }
                    let union_align = max_align.max(1);
                    let union_size = max_size.max(1);
                    let struct_align = union_align.max(4);
                    let union_off = align_up(4, union_align);
                    (align_up(union_off + union_size, struct_align), struct_align)
                }
                NominalKind::Interface { .. } => (16, 8),
                NominalKind::Imported => (8, 8),
            }
        }
        Type::Nothing => (1, 1),
        Type::Var(_) | Type::Param(_) | Type::Error => (8, 8),
    }
}

/// Byte offset of `field` in a struct/tuple nominal type, if any.
pub fn field_offset(
    ty: &Type,
    field: &str,
    defs: &[NominalDef],
    interner: &crate::interner::Interner,
) -> Option<u64> {
    match ty {
        Type::Nominal(id, args) => {
            let def = defs.get(*id)?;
            let subst: std::collections::HashMap<Symbol, Type> = def
                .params
                .iter()
                .cloned()
                .zip(args.iter().cloned())
                .collect();
            match &def.kind {
                NominalKind::Struct { fields } => {
                    let mut offset: u64 = 0;
                    for (fname, fty) in fields {
                        let (size, align) = layout_of(&fty.substitute_params(&subst), defs);
                        offset = align_up(offset, align);
                        if interner.resolve(*fname) == Some(field) {
                            return Some(offset);
                        }
                        offset += size;
                    }
                    None
                }
                NominalKind::Opaque { repr, .. } => {
                    field_offset(&repr.substitute_params(&subst), field, defs, interner)
                }
                _ => None,
            }
        }
        Type::Tuple(elems) => {
            let idx: usize = field.parse().ok()?;
            let mut offset: u64 = 0;
            for (i, elem) in elems.iter().enumerate() {
                let (size, align) = layout_of(elem, defs);
                offset = align_up(offset, align);
                if i == idx {
                    return Some(offset);
                }
                offset += size;
            }
            None
        }
        _ => None,
    }
}
