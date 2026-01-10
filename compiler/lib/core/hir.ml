(* lib/core/hir.ml *)
(** ═══════════════════════════════════════════════════════════════════════════
    HAPL INTERMEDIATE REPRESENTATION (HIR)
    
    This IR layer sits between HAPL Core AST and backend code generation.
    It resolves all HAPL semantic features into a simpler, backend-agnostic form.
    
    Key responsibilities:
    - Scope tracking (global vs function vs block)
    - Variable declaration vs assignment distinction
    - Type resolution and semantic type lowering
    - Contract desugaring to explicit checks
    - Pipe operator desugaring to function calls
    - Bidirectional transform lowering
    ═══════════════════════════════════════════════════════════════════════════ *)

(* --------------------------------------------------------------------------- *)
(* HIR Types - Resolved, no semantic types                                     *)
(* --------------------------------------------------------------------------- *)

type hir_type =
  (* Signed integers *)
  | HirI8 | HirI16 | HirI32 | HirI64 | HirI128 | HirIsize
  (* Unsigned integers *)
  | HirU0 | HirU1 | HirU8 | HirU16 | HirU32 | HirU64 | HirU128 | HirUsize
  (* Floating point *)
  | HirF16 | HirF32 | HirF64 | HirF128
  (* Other primitives *)
  | HirBool
  | HirVoid
  | HirType  (* The "type" type itself *)
  (* Compound types *)
  | HirPtr of hir_type * bool * bool (* type, is_const, is_volatile *)
  | HirSlice of hir_type
  | HirArray of hir_type * int
  | HirTuple of hir_type list        (* Tuple type: struct { T1, T2 } *)
  | HirOptional of hir_type
  | HirErrorUnion of hir_type
  | HirFn of hir_type list * hir_type
  | HirStruct of string
  | HirEnum of string
  | HirTaggedUnion of string * (string * hir_type) list  (* Tagged union: name, [(variant, payload_type)] *)
  (* For unresolved/inference *)
  | HirAnytype
  | HirComptime of hir_type

(* --------------------------------------------------------------------------- *)
(* HIR Literals                                                                *)
(* --------------------------------------------------------------------------- *)

type hir_literal =
  | HirLitInt of int
  | HirLitFloat of float
  | HirLitBool of bool
  | HirLitString of string
  | HirLitChar of char
  | HirLitNull
  | HirLitUndefined

(* --------------------------------------------------------------------------- *)
(* HIR Binary and Unary Operators                                              *)
(* --------------------------------------------------------------------------- *)

type hir_binop =
  | HirAdd | HirSub | HirMul | HirDiv | HirMod
  | HirEq | HirNe | HirLt | HirLe | HirGt | HirGe
  | HirAnd | HirOr
  | HirBitAnd | HirBitOr | HirBitXor
  | HirShl | HirShr

type hir_unop =
  | HirNeg
  | HirNot
  | HirBitNot
  | HirDeref
  | HirAddrOf

(* --------------------------------------------------------------------------- *)
(* HIR Expressions - Lowered, with explicit casts                              *)
(* --------------------------------------------------------------------------- *)

type hir_expr =
  | HirLit of hir_literal
  | HirVar of string
  | HirBinop of hir_expr * hir_binop * hir_expr
  | HirUnop of hir_unop * hir_expr
  | HirCall of hir_expr * hir_expr list
  | HirCast of hir_type * hir_expr          (* Explicit type cast: @as(T, x) *)
  | HirIntCast of hir_type * hir_expr       (* Integer cast: @intCast(x) *)
  | HirFieldAccess of hir_expr * string
  | HirIndex of hir_expr * hir_expr
  | HirIf of hir_expr * hir_expr * hir_expr option
  | HirBlock of hir_stmt list * hir_expr option
  | HirArrayInit of hir_expr list
  | HirStructInit of string * (string * hir_expr) list
  | HirBuiltin of string * hir_expr list    (* @builtin("name", args) *)
  | HirTypeExpr of hir_type                 (* Type as an expression value *)

(* --------------------------------------------------------------------------- *)
(* HIR Statements                                                              *)
(* --------------------------------------------------------------------------- *)

and hir_stmt =
  | HirVarDecl of {
      name: string;
      typ: hir_type option;
      init: hir_expr option;
      is_const: bool;
      is_comptime: bool;
    }
  | HirAssign of hir_expr * hir_expr        (* lhs = rhs *)
  | HirReturn of hir_expr option
  | HirBreak of hir_expr option
  | HirContinue
  | HirExprStmt of hir_expr
  | HirIfStmt of hir_expr * hir_stmt list * hir_stmt list option
  | HirWhile of hir_expr * hir_stmt list
  | HirFor of string * hir_expr * hir_stmt list
  | HirDefer of hir_expr
  (* Contract check - emitted as if (builtin.mode == .Debug) { if (!cond) @panic(msg) } *)
  | HirContractCheck of { kind: contract_kind; condition: hir_expr; message: string }
  | HirNop  (* No-op statement, used for block terminators *)

and contract_kind = Precondition | Postcondition | Invariant

(* --------------------------------------------------------------------------- *)
(* HIR Declarations - Top-level only                                           *)
(* --------------------------------------------------------------------------- *)

type hir_visibility = HirPub | HirExport | HirPrivate

type hir_fn_param = {
  param_name: string;
  param_type: hir_type;
  is_comptime: bool;
}

type hir_decl =
  | HirFnDecl of {
      name: string;
      visibility: hir_visibility;
      params: hir_fn_param list;
      return_type: hir_type;
      body: hir_stmt list;
      is_inline: bool;
      is_extern: bool;
    }
  | HirTypeAlias of {
      name: string;
      visibility: hir_visibility;
      aliased_type: hir_type;
    }
  | HirStructDecl of {
      name: string;
      visibility: hir_visibility;
      fields: (string * hir_type * hir_expr option) list;
      methods: hir_decl list;
    }
  | HirEnumDecl of {
      name: string;
      visibility: hir_visibility;
      variants: (string * int option) list;
    }
  | HirUnionDecl of {
      name: string;
      visibility: hir_visibility;
      variants: (string * hir_type) list;   (* variant name -> payload type *)
      tag_type: hir_type option;            (* optional explicit tag type *)
    }
  | HirConstDecl of {
      name: string;
      visibility: hir_visibility;
      typ: hir_type option;
      value: hir_expr option;        (* None for external constants that get value from extern_path *)
      is_comptime: bool;
      extern_path: string option;       (* Some "std.time.ns_per_s" for external constants *)
    }
  | HirGlobalVar of {
      name: string;
      visibility: hir_visibility;
      typ: hir_type;
      init: hir_expr option;
    }
  | HirImport of { name: string; path: string }  (** Module import: name = @import(path) *)
  | HirZigImport of { name: string; zig_path: string }  (** Zig stdlib import: const Name = @import("std").path *)
  | HirComment of string
  | HirExternFnDecl of {
      name: string;
      visibility: hir_visibility;
      params: hir_fn_param list;
      return_type: hir_type;
      zig_path: string;  (** e.g., "std.mem.copy" *)
    }


(* --------------------------------------------------------------------------- *)
(* HIR Module                                                                  *)
(* --------------------------------------------------------------------------- *)

type hir_module = {
  module_name: string;
  imports: string list;
  decls: hir_decl list;
  (* Executable statements that go into main() *)
  main_body: hir_stmt list;
  (* Whether to generate a main function *)
  has_main: bool;
}

(* --------------------------------------------------------------------------- *)
(* Helper constructors                                                         *)
(* --------------------------------------------------------------------------- *)

let int_lit n = HirLit (HirLitInt n)
let float_lit f = HirLit (HirLitFloat f)
let bool_lit b = HirLit (HirLitBool b)
let string_lit s = HirLit (HirLitString s)
let var name = HirVar name
let call fn args = HirCall (fn, args)
let call_named name args = HirCall (HirVar name, args)
let cast ty expr = HirCast (ty, expr)
let int_cast ty expr = HirIntCast (ty, expr)
let binop l op r = HirBinop (l, op, r)
let unop op e = HirUnop (op, e)

let var_decl ?(is_const=false) ?(is_comptime=false) ?typ ?init name =
  HirVarDecl { name; typ; init; is_const; is_comptime }

let const_decl ?typ init name =
  HirVarDecl { name; typ; init = Some init; is_const = true; is_comptime = false }

let assign lhs rhs = HirAssign (lhs, rhs)
let return_expr e = HirReturn (Some e)
let return_void = HirReturn None

let fn_decl ?(visibility=HirPub) ?(is_inline=false) ?(is_extern=false) 
    name params return_type body =
  HirFnDecl { name; visibility; params; return_type; body; is_inline; is_extern }

let type_alias ?(visibility=HirPub) name aliased_type =
  HirTypeAlias { name; visibility; aliased_type }

let struct_decl ?(visibility=HirPub) ?(methods=[]) name fields =
  HirStructDecl { name; visibility; fields; methods }

let const_global ?(visibility=HirPub) ?(is_comptime=false) ?typ ?extern_path name value =
  HirConstDecl { name; visibility; typ; value = Some value; is_comptime; extern_path }

let global_var ?(visibility=HirPrivate) ?init name typ =
  HirGlobalVar { name; visibility; typ; init }

let empty_module name = {
  module_name = name;
  imports = [];
  decls = [];
  main_body = [];
  has_main = true;
}

let add_import module_ imp = 
  { module_ with imports = imp :: module_.imports }

let add_decl module_ decl =
  { module_ with decls = decl :: module_.decls }

let add_main_stmt module_ stmt =
  { module_ with main_body = stmt :: module_.main_body }

(* --------------------------------------------------------------------------- *)
(* Type utilities                                                              *)
(* --------------------------------------------------------------------------- *)

let rec type_to_string = function
  | HirI8 -> "i8" | HirI16 -> "i16" | HirI32 -> "i32" | HirI64 -> "i64"
  | HirI128 -> "i128" | HirIsize -> "isize"
  | HirU0 -> "u0" | HirU1 -> "u1"
  | HirU8 -> "u8" | HirU16 -> "u16" | HirU32 -> "u32" | HirU64 -> "u64"
  | HirU128 -> "u128" | HirUsize -> "usize"
  | HirF16 -> "f16" | HirF32 -> "f32" | HirF64 -> "f64" | HirF128 -> "f128"
  | HirBool -> "bool"
  | HirVoid -> "void"
  | HirType -> "type"
  | HirPtr (t, is_const, is_vol) -> 
      (if is_const then "const " else "") ^
      (if is_vol then "volatile " else "") ^
      "*" ^ type_to_string t
  | HirSlice t -> "[]" ^ type_to_string t
  | HirArray (t, n) -> Printf.sprintf "[%d]%s" n (type_to_string t)
  | HirTuple ts ->
      (* Zig tuple: struct { T1, T2 } *)
      let types_str = String.concat ", " (List.map type_to_string ts) in
      Printf.sprintf "struct { %s }" types_str
  | HirOptional t -> "?" ^ type_to_string t
  | HirErrorUnion t -> "!" ^ type_to_string t
  | HirFn (params, ret) ->
      let params_str = String.concat ", " (List.map type_to_string params) in
      Printf.sprintf "fn(%s) %s" params_str (type_to_string ret)
  | HirStruct name -> name
  | HirEnum name -> name
  | HirTaggedUnion (name, _) -> name
  | HirAnytype -> "anytype"
  | HirComptime t -> "comptime " ^ type_to_string t

let is_integer_type = function
  | HirI8 | HirI16 | HirI32 | HirI64 | HirI128 | HirIsize
  | HirU8 | HirU16 | HirU32 | HirU64 | HirU128 | HirUsize -> true
  | _ -> false

let is_signed_integer = function
  | HirI8 | HirI16 | HirI32 | HirI64 | HirI128 | HirIsize -> true
  | _ -> false

let is_unsigned_integer = function
  | HirU8 | HirU16 | HirU32 | HirU64 | HirU128 | HirUsize -> true
  | _ -> false

let is_float_type = function
  | HirF16 | HirF32 | HirF64 | HirF128 -> true
  | _ -> false

let integer_bits = function
  | HirI8 | HirU8 -> 8
  | HirI16 | HirU16 -> 16
  | HirI32 | HirU32 -> 32
  | HirI64 | HirU64 -> 64
  | HirI128 | HirU128 -> 128
  | HirIsize | HirUsize -> 64  (* Assume 64-bit target *)
  | _ -> 0
