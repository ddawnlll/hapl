(* lib/core/core.ml *)
(** Core IR types for HAPL - elaborated from Parsed AST *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Re-export types from Parsed AST                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Source location - reused from Parsed AST *)
type loc = Haplc_parser.Ast.loc

(** Wrap a value with location info *)
type 'a located = 'a Haplc_parser.Ast.located

let located = Haplc_parser.Ast.located
let unloc = Haplc_parser.Ast.unloc
let dummy_loc = Haplc_parser.Ast.dummy_loc

(* Re-export shared types that don't change *)
type binop = Haplc_parser.Ast.binop
type unop = Haplc_parser.Ast.unop
type assign_op = Haplc_parser.Ast.assign_op
type modifier = Haplc_parser.Ast.modifier
type visibility = Haplc_parser.Ast.visibility
type optimization_hint = Haplc_parser.Ast.optimization_hint

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Core Literals (Atomic)                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Atomic literals that remain as literals in Core *)
type literal =
  | LitInt of int
  | LitFloat of float
  | LitString of string
  | LitBool of bool
  | LitNull

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Semantic Type - uses full implementation from Sem_ty                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Semantic type for type inference - full implementation in Sem_ty module *)
type sem_ty = Sem_ty.t

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Forward Declarations via Mutually Recursive Types                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(* Type expressions - Core version may mirror or diverge from parsed *)
type type_expr = type_expr_desc located
and type_expr_desc =
  | TyInt
  | TyUInt
  (* Fixed-width signed integers *)
  | TyInt8 | TyInt16 | TyInt32 | TyInt64 | TyInt128
  (* Fixed-width unsigned integers *)
  | TyUInt8 | TyUInt16 | TyUInt32 | TyUInt64 | TyUInt128
  (* Special integer types *)
  | TyBit              (* u1 *)
  | TyUnitInt          (* u0 *)
  | TyImpossibleInt    (* i0 - technically doesn't exist in Zig but good for completeness *)
  | TyComptimeInt      (* comptime_int *)
  | TyFloat
  | TyString
  | TyBool
  | TyUnit
  | TyAny
  | TyIdent of string
  | TyVar' of string                             (* TyVar conflicts with sem_ty *)
  | TyPointer of type_expr * bool                (** Pointer: *T or *volatile T, bool=is_volatile *)
  | TyArrow of type_expr * type_expr
  | TyArray of type_expr * expr
  | TyList of type_expr
  | TyVector of type_expr * int option
  | TyForall of type_param list * type_expr
  | TyUnion of type_expr list
  | TyGeneric of type_expr * type_expr list
  | TyTuple of type_expr list                   (** Tuple type: (T1, T2) *)
  | TySemanticType of string
  | TySet of type_expr * set_modifier           (** Set[T]: closed/open set of abstractions *)
  | TyMatch of expr * set_element list          (** Dependent type matching *)
  | TySelf                                      (** Self: refers to enclosing type *)
  | TySelfMember of string                      (** Self.field: access member of enclosing type *)
  | TyPipe of type_expr * expr                  (** Type-level pipe: T |> f *)

(** Set openness modifier *)
and set_modifier = CSetClosed | CSetOpen

(** Absorption rule for Set elements *)
and absorption_rule = CAbsorbConstructor | CAbsorbValue | CAbsorbNone

(** Set element declaration *)
and set_element = {
  cse_name: string;
  cse_type: type_expr option;
  cse_value: expr option;
}

and type_param = {
  tp_name : string;
  tp_constraints : type_expr list;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Parameters                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and param = {
  param_name : string;
  param_type : type_expr option;
  param_default : expr option;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Patterns                                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and pattern = pattern_desc located
and pattern_desc =
  | PatWildcard
  | PatIdent of string
  | PatLiteral of literal
  | PatConstructor of string * pattern list * bool
  | PatArray of pattern list
  | PatTuple of pattern list
  | PatOr of pattern list
  | PatRange of pattern * pattern

(* ─────────────────────────────────────────────────────────────────────────── *)
(* String Interpolation Parts                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and string_part =
  | SPLiteral of string
  | SPExpr of expr

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Match Arms                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and match_arm = {
  arm_pattern : pattern;
  arm_guard : expr option;
  arm_expr : expr;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Abstraction Representation (non-literal expressions)                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** All non-literal expression constructs become AbsValue with a repr *)
and abs_repr =
  | RIdent of string
  | RTypeIdent of string
  | RGrouped of expr
  | RArray of expr list
  | RTuple of expr list
  | RRange of expr * expr * bool                 (* bool = inclusive *)
  | RLambda of param list * type_expr option * expr
  | RIf of expr * expr * expr
  | RMatch of expr * match_arm list
  | RUnop of unop * expr
  | RBinop of expr * binop * expr
  | RAssign of expr * assign_op * expr
  | RCall of expr * expr list
  | RMemberAccess of expr * string
  | RSubscript of expr * expr
  | RUnitLiteral of expr * string                (* enhance to abstraction *)
  | RStringInterpolation of string_part list
  | RCast of expr * type_expr
  | RStructInit of expr * struct_init            (* struct initialization: expr which {...} *)
  | RLocalAbst of string * type_expr option * expr * expr  (* local abstraction: name, type, value, body *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Abstraction Value                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Abstraction value with type placeholder and representation *)
and abs_value = {
  of_type : sem_ty;
  repr : abs_repr;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Core Expression                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Core expression: atomic Literal OR abstraction AbsValue *)
and expr =
  | Literal of literal located
  | AbsValue of abs_value located

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Attributes                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and attribute = {
  attr_name : string;
  attr_args : expr list;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Contracts                                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and contract =
  | Requires of bool * expr * string option
  | Ensures of bool * expr * string option
  | Invariant of bool * expr * string option

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Struct Definitions                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and field_init = {
  fi_name : string;
  fi_value : expr;
}

and struct_init = field_init list

and field_decl = {
  fd_name : string;
  fd_type : type_expr;
  fd_doc : string option;
}

and struct_body = field_decl list

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Bidirectional Transform                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and bidir_transform = {
  bt_forward : expr;
  bt_backward : expr;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statements                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and stmt = stmt_desc located
and stmt_desc =
  | SBind of binding
  | SReturn of expr option
  | SBreak
  | SEnd
  | SContinue
  | SExpr of expr
  | SLoop of { condition: expr; body: block }
  | SWhile of expr * block
  | SFor of pattern * expr * block
  | SIf of expr * block * block option          (** if cond: | ... else | ... *)

and block = line_item list

and line_item =
  | LineAbstraction of abstraction_decl
  | LineStmt of stmt

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Bindings (binder nodes - names live here, not in expressions)               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Binding node - the binder holds the name, not the expression *)
and binding = {
  bind_pattern : pattern;
  bind_declared_type : type_expr option;
  bind_rhs : expr;                               (* RHS is a Core expr *)
  bind_modifiers : modifier list;
  bind_visibility : visibility;
  bind_contracts : contract list;
  bind_doc : string option;
  bind_attributes : attribute list;
  bind_loc : loc;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Abstraction RHS                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and abstraction_rhs =
  | CAbstType of {
      ty : type_expr;
      init : struct_init option;
      contracts : contract list;
      value : expr option;
    }
  | CAbstLambda of {
      params : param list;
      ret_ty : type_expr option;
      body : expr;
      contracts : contract list;
      hints : optimization_hint list;
    }
  | CAbstFunction of {
      params : param list;
      ret_ty : type_expr option;
      contracts : contract list;
      hints : optimization_hint list;
      body : block;
    }
  | CAbstTypeDef of struct_body
  | CAbstBidirectional of type_expr * type_expr * bidir_transform
  | CAbstExternalFn of {
      params : param list;
      ret_ty : type_expr option;
    }
  | CAbstModule of string                       (** Module import path *)
  | CAbstZigModule of string                    (** Zig stdlib import path *)
  | CAbstExpr of expr                           (** Expression abstraction *)
  | CAbstSet of c_set_abstraction               (** Set abstraction *)

(** Core Set abstraction *)
and c_set_abstraction = {
  csa_element_type: type_expr;                  (** Set[T]: the element type T *)
  csa_modifier: set_modifier;                   (** closed or open *)
  csa_absorption: absorption_rule;              (** absorbs constructor/value/none *)
  csa_elements: set_element list;               (** | R | G | B elements *)
}


(* ─────────────────────────────────────────────────────────────────────────── *)
(* Abstraction Declaration (binder for top-level abstractions)                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Abstraction declaration - name is in the binder, not in the RHS *)
and abstraction_decl = {
  abst_name : string;
  abst_visibility : visibility;
  abst_modifiers : modifier list;
  abst_implements : type_expr list;
  abst_doc : string option;
  abst_attributes : attribute list;
  abst_rhs : abstraction_rhs;
  abst_is_external : bool;                      (** external abstraction *)
  abst_external_path : string option;           (** "std.mem" path override *)
  abst_loc : loc;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Declarations                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and variant = {
  var_name : string;
  var_types : type_expr list;
  var_doc : string option;
}

and type_body =
  | TBodySum of variant list
  | TBodyProduct of struct_body
  | TBodyAlias of type_expr

and type_decl = {
  td_name : string;
  td_visibility : visibility;
  td_params : type_param list;
  td_doc : string option;
  td_attributes : attribute list;
  td_body : type_body;
  td_loc : loc;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* ─────────────────────────────────────────────────────────────────────────── *)
(* Module System                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Import kind - matches AST.import_kind *)
type import_kind =
  | ImpModule of string * string          (** local_name, path *)
  | ImpFrom of string * string            (** path, function_name *)

type import_item =
  | ImportName of string
  | ImportAlias of string * string

type import_decl = {
  imp_kind : import_kind;
  imp_items : import_item list option;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Top-Level Items                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type top_level_item =
  | TopImport of import_decl
  | TopExport of string list
  | TopAbstraction of string option * abstraction_decl
  | TopType of string option * type_decl
  | TopStmt of stmt
  | TopBind of binding

type program = top_level_item list

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Helper Functions                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Get location from a Core expression *)
let expr_loc = function
  | Literal { loc; _ } -> loc
  | AbsValue { loc; _ } -> loc

(** Check if an expression is an atomic literal *)
let is_literal = function
  | Literal _ -> true
  | AbsValue _ -> false

(** Check if an expression is an abstraction value *)
let is_abs_value = function
  | Literal _ -> false
  | AbsValue _ -> true
