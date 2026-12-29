(* lib/parser/zig/zig_ast.ml *)
(** Zig Abstract Syntax Tree for menhir parser *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Location Info                                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type zig_loc = {
  zl_start_line: int;
  zl_start_col: int;
  zl_end_line: int;
  zl_end_col: int;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Types                                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type pointer_kind =
  | PtrSingle    (* *T *)
  | PtrMany      (* [*]T *)
  | PtrSlice     (* []T *)
  | PtrCPointer  (* [*c]T *)

type zig_type =
  (* Primitives *)
  | ZigVoid | ZigBool
  | ZigI8 | ZigI16 | ZigI32 | ZigI64 | ZigI128 | ZigIsize
  | ZigU0 | ZigU1 | ZigU8 | ZigU16 | ZigU32 | ZigU64 | ZigU128 | ZigUsize
  | ZigF16 | ZigF32 | ZigF64 | ZigF80 | ZigF128
  (* Compound *)
  | ZigPointer of zig_type * pointer_kind * bool * bool (* type, kind, is_const, is_volatile *)
  | ZigArray of zig_type * int option
  | ZigSlice of zig_type
  | ZigTuple of zig_type list
  | ZigOptional of zig_type
  | ZigError of zig_type
  (* Named *)
  | ZigStruct of string
  | ZigEnum of string
  | ZigUnion of string
  | ZigFn of zig_type list * zig_type
  (* Special *)
  | ZigAnytype
  | ZigType
  | ZigComptime of zig_type

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literals                                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type zig_literal =
  | ZigIntLit of int
  | ZigFloatLit of float
  | ZigStringLit of string
  | ZigCharLit of char
  | ZigBoolLit of bool
  | ZigNullLit
  | ZigUndefinedLit

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Operators                                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type zig_binop =
  | ZigAdd | ZigSub | ZigMul | ZigDiv | ZigMod
  | ZigEq | ZigNe | ZigLt | ZigLe | ZigGt | ZigGe
  | ZigAnd | ZigOr
  | ZigBitAnd | ZigBitOr | ZigBitXor
  | ZigShl | ZigShr

type zig_unop =
  | ZigNeg | ZigNot | ZigBitNot

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expressions                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type switch_case = {
  case_pattern: zig_expr list;
  case_body: zig_expr;
}

and zig_expr =
  | ZigLiteral of zig_literal
  | ZigIdent of string
  | ZigFieldAccess of zig_expr * string
  | ZigArrayAccess of zig_expr * zig_expr
  | ZigCall of zig_expr * zig_expr list
  | ZigBinOp of zig_expr * zig_binop * zig_expr
  | ZigUnOp of zig_unop * zig_expr
  | ZigCast of zig_type * zig_expr
  | ZigStructInit of zig_type * (string * zig_expr) list
  | ZigArrayInit of zig_expr list
  | ZigBlock of string option * zig_stmt list
  | ZigIf of zig_expr * zig_expr * zig_expr option
  | ZigSwitch of zig_expr * switch_case list
  | ZigComptime of zig_expr
  | ZigTry of zig_expr
  | ZigCatch of zig_expr * zig_expr
  | ZigOrelse of zig_expr * zig_expr
  | ZigDeref of zig_expr
  | ZigAddressOf of zig_expr
  | ZigBuiltin of string * zig_expr list

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statements                                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and var_decl = {
  var_name: string;
  var_type: zig_type option;
  var_is_const: bool;
  var_is_comptime: bool;
  var_init: zig_expr option;
}

and zig_stmt =
  | ZigVarDecl of var_decl
  | ZigAssign of zig_expr * zig_expr
  | ZigReturn of zig_expr option
  | ZigBreak of string option * zig_expr option
  | ZigContinue of string option
  | ZigExpr of zig_expr
  | ZigDefer of zig_expr
  | ZigErrdefer of zig_expr
  | ZigWhile of zig_expr * zig_stmt list
  | ZigFor of string * zig_expr * zig_expr * zig_stmt list

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Declarations                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type zig_visibility = ZigPub | ZigExport | ZigPrivate

type fn_param = {
  param_name: string;
  param_type: zig_type;
  param_is_comptime: bool;
}

type fn_decl = {
  fn_name: string;
  fn_visibility: zig_visibility;
  fn_params: fn_param list;
  fn_return: zig_type;
  fn_is_inline: bool;
  fn_is_extern: bool;
  fn_body: zig_stmt list;
}

type const_decl = {
  const_name: string;
  const_visibility: zig_visibility;
  const_type: zig_type option;
  const_is_comptime: bool;
  const_value: zig_expr;
}

type struct_field = {
  field_name: string;
  field_type: zig_type;
  field_default: zig_expr option;
}

type struct_decl = {
  struct_name: string;
  struct_visibility: zig_visibility;
  struct_fields: struct_field list;
  struct_methods: fn_decl list;
}

type enum_decl = {
  enum_name: string;
  enum_visibility: zig_visibility;
  enum_variants: (string * int option) list;
}

type union_field = {
  union_field_name: string;
  union_field_type: zig_type;
}

type union_decl = {
  union_name: string;
  union_visibility: zig_visibility;
  union_tag_type: zig_type option;  (* enum tag type, if any *)
  union_fields: union_field list;   (* variant -> payload type *)
}

type extern_import = {
  ext_name: string;
  ext_visibility: zig_visibility;
  ext_zig_path: string;
  ext_params: fn_param list;
  ext_return_type: zig_type;
}

type zig_decl =
  | ZigFnDecl of fn_decl
  | ZigConstDecl of const_decl
  | ZigStructDecl of struct_decl
  | ZigEnumDecl of enum_decl
  | ZigUnionDecl of union_decl
  | ZigComment of string
  | ZigExternImport of extern_import

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Module                                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type zig_module = {
  module_imports: string list;
  module_decls: zig_decl list;
}
