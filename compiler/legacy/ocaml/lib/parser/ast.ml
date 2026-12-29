(* lib/parser/ast.ml *)
(** Abstract Syntax Tree types for HAPL *)

(** Source location for error messages *)
type loc = {
  start_line : int;
  start_col : int;
  end_line : int;
  end_col : int;
  source_file : string option;
}

let dummy_loc = { start_line = 0; start_col = 0; end_line = 0; end_col = 0; source_file = None }

(** Wrap a value with location info *)
type 'a located = { loc : loc; value : 'a }

let located loc value = { loc; value }
let unloc { value; _ } = value

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Identifiers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type ident = string located
type type_ident = string located

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Modifiers and Visibility                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type modifier = 
  | Static 
  | Const 
  | Mutable

type visibility = 
  | Public 
  | Private 
  | Internal

type optimization_hint = 
  | Inline 
  | TailCall 
  | Pure 
  | NoOptimize

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Operators                                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type binop =
  (* Arithmetic *)
  | OpAdd | OpSub | OpMul | OpDiv | OpMod | OpPow
  (* Comparison *)
  | OpEq | OpNe | OpLt | OpLe | OpGt | OpGe
  (* Logical *)
  | OpAnd | OpOr
  (* Bitwise *)
  | OpBitAnd | OpBitOr | OpBitXor | OpLShift | OpRShift
  (* Pipe operators *)
  | OpPipeRight | OpPipeLeft                    (** value |> f or f <| value *)
  | OpPipePreserve | OpPipePreserveLeft         (** temp |-> normalize or normalize <-| temp *)
  | OpPipeEnhance | OpPipeEnhanceLeft           (** 25.0 |>> Celsius or Celsius <<| 25.0 *)
  | OpPipeConvert | OpPipeConvertLeft           (** joule |=> print or print <=| joule *)
  | OpPipeMutate | OpPipeMutateLeft             (** arr |>= sort or sort =<| arr *)
  | OpBidirectional                             (** Celsius <-> Fahrenheit *)
  (* Range *)
  | OpRange | OpRangeInclusive                  (** 0..10 or 0..=10 *)

type unop =
  | OpNot      (** !condition *)
  | OpNeg      (** -42 *)
  | OpPos      (** +42 *)
  | OpIndex    (** @element *)
  | OpDeref    (** ptr.* *)

type assign_op =
  | AssignSimple             (** x = 5 *)
  | AssignAdd | AssignSub    (** x += 1, x -= 1 *)
  | AssignMul | AssignDiv    (** x *= 2, x /= 2 *)
  | AssignMod                (** x %= 3 *)
  | AssignAddR | AssignSubR  (** x =+ 1, x =- 1 *)
  | AssignMulR | AssignDivR  (** x =* 2, x =/ 2 *)
  | AssignModR               (** x =% 3 *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Mutually Recursive Type Definitions                                         *)
(* All types that reference each other must be defined together with 'and'     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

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
  | TyImpossibleInt    (* i0 *)
  | TyComptimeInt      (* comptime_int *)
  | TyFloat
  | TyString
  | TyBool
  | TyUnit
  | TyAny                                       (** Any type: maps to Zig anytype *)
  | TyIdent of string                           (** User-defined type *)
  | TyVar of string                             (** Type variable: 'a *)
  | TyPointer of type_expr * bool               (** Pointer: *T or *volatile T, bool=is_volatile *)
  | TyArrow of type_expr * type_expr            (** Function type: Int -> String *)
  | TyArray of type_expr * expr                 (** Array: [Int : 10] *)
  | TyList of type_expr                         (** List: [String] *)
  | TyVector of type_expr * int option          (** Vector[Float] or Vector[Float : 3] *)
  | TyForall of type_param list * type_expr     (** forall a, b . a -> b *)
  | TyUnion of type_expr list                   (** Union type: Int | String | Bool *)
  | TyGeneric of type_expr * type_expr list     (** Generic: Option[Int] *)
  | TyTuple of type_expr list                   (** Tuple type: (T1, T2) *)
  | TySemanticType of string                    (** Semantic type: @Optional *)
  | TySet of type_expr * set_modifier           (** Set[T]: closed/open set of abstractions *)
  | TyMatch of expr * set_element list          (** Type matching: match x: | A of T1 | B of T2 *)
  | TySelf                                      (** Self: refers to enclosing type *)
  | TySelfMember of string                      (** Self.field: access member of enclosing type *)
  | TyPipe of type_expr * expr                  (** Type-level pipe: T |> f, applies f to type T *)

(** Set openness: closed requires exhaustive match, open allows extension *)
and set_modifier = SetClosed | SetOpen

(** Absorption rule: how elements relate to underlying type *)
and absorption_rule = AbsorbConstructor | AbsorbValue | AbsorbNone

(** Set element (variant) declaration *)
and set_element = {
  se_name: string;                              (** Element name: Red, Green, Blue *)
  se_type: type_expr option;                    (** Optional explicit type *)
  se_value: expr option;                        (** Optional value: (255, 0, 0) *)
}

and type_param = {
  tp_name : string;
  tp_constraints : type_expr list;              (** where T: Comparable *)
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literals                                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and literal =
  | LitInt of int
  | LitFloat of float
  | LitString of string
  | LitBool of bool
  | LitNull
  | LitUnit

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Patterns (for match expressions)                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and pattern = pattern_desc located
and pattern_desc =
  | PatWildcard                                 (** _ *)
  | PatIdent of string                          (** x *)
  | PatLiteral of literal                       (** 42, "hello", true *)
  | PatConstructor of string * pattern list * bool  (** Some(x), @Ok(value) - bool = has @ *)
  | PatArray of pattern list                    (** [a, b, c] *)
  | PatTuple of pattern list                    (** (x, y, z) *)
  | PatOr of pattern list                       (** Some(x) | None *)
  | PatRange of pattern * pattern               (** 1..10 *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expressions                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and expr = {
  expr_desc : expr_desc;
  expr_loc : loc;
  expr_type : type_expr option;  (** For type inference results *)
  expr_attributes : attribute list;
}

and expr_desc =
  (* Literals and identifiers *)
  | ELiteral of literal
  | EIdent of string
  | ETypeIdent of string                        (** Celsius, Person, Option *)
  | EUnitLiteral of expr * string               (** 25.0 |>> Celsius *)
  
  (* Operators *)
  | EBinop of expr * binop * expr               (** a + b, x |> f, temp |-> normalize *)
  | EUnop of unop * expr                        (** !flag, -x *)
  | EAssign of expr * assign_op * expr          (** x = 5, count += 1 *)
  
  (* Function application *)
  | ECall of expr * expr list                   (** f(a, b, c) *)
  | EMemberAccess of expr * string              (** person->name *)
  | ESubscript of expr * expr                   (** arr[i] *)
  
  (* Compound expressions *)
  | EArray of expr list                         (** [1, 2, 3] *)
  | ETuple of expr list                         (** (x, y, z) *)
  | EGrouped of expr                            (** (x + y) *)
  | ERange of expr * expr * bool                (** 0..10 or 0..=10, bool = inclusive *)
  
  (* Lambda expressions *)
  | ELambda of param list * type_expr option * expr  (** lambda x, y: x + y *)
  
  (* Conditionals *)
  | EIf of expr * expr * expr                   (** if x > 0 then x else -x *)
  
  (* Pattern matching *)
  | EMatch of expr * match_arm list             (** match option: | Some(x) -> x | None -> 0 *)
  
  (* String interpolation *)
  | EStringInterpolation of string_part list    (** "Hello {name}!" *)
  
  (* Casting *)
  | ECast of expr * type_expr                   (** value as TargetType *)
  
  (* Struct initialization *)
  | EStructInit of expr * struct_init           (** expr which { field = value, ... } *)
  
  (* Local abstraction/let binding *)
  | ELocalAbst of string * type_expr option * expr * expr  (** abstraction name of Type which value body *)

and string_part =
  | SPLiteral of string
  | SPExpr of expr

and param = {
  param_name : string;
  param_type : type_expr option;
  param_default : expr option;                  (** Default parameter value *)
}

and match_arm = {
  arm_pattern : pattern;
  arm_guard : expr option;                      (** when guard or if guard *)
  arm_expr : expr;
}

and attribute = {
  attr_name : string;
  attr_args : expr list;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statements                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and stmt = stmt_desc located
and stmt_desc =
  | SBind of pattern * type_expr option * expr  (** bind pattern: Type = expr *)
  | SReturn of expr option                      (** return result *)
  | SBreak
  | SEnd  (* Block termination marker *)
  | SContinue
  | SExpr of expr                               (** expression statement *)
  | SLoop of loop_stmt
  | SWhile of expr * block                      (** while condition: | ... *)
  | SFor of pattern * expr * block              (** for x in list: | ... *)
  | SIf of expr * block * block option          (** if cond: | ... else | ... *)

and loop_stmt = {
  loop_condition : expr;
  loop_body : block;
}

and block = line_item list

and line_item =
  | LineAbstraction of abstraction_decl
  | LineStmt of stmt

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Declarations                                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and abstraction_decl = abstraction_decl_desc located
and abstraction_decl_desc = {
  abst_name : string;
  abst_visibility : visibility;
  abst_modifiers : modifier list;
  abst_implements : type_expr list;             (** abstracts Interface1, Interface2 *)
  abst_doc : string option;                     (** #d# documentation #d# *)
  abst_attributes : attribute list;             (** @pure, @inline, etc. *)
  abst_rhs : abstraction_rhs;
  abst_is_external : bool;                      (** external abstraction *)
  abst_external_path : string option;           (** "std.mem" path override *)
}

and abstraction_rhs =
  | AbstType of type_abstraction
  | AbstLambda of lambda_abstraction  
  | AbstFunction of function_abstraction
  | AbstTypeDef of struct_body
  | AbstBidirectional of type_expr * type_expr * bidirectional_transform
  | AbstExternalFn of external_fn_signature     (** External function signature *)
  | AbstModule of string                        (** Module import: abstraction X of Module from "path" *)
  | AbstZigModule of string                     (** Zig module import: abstraction X of Zigmodule from "std/time" *)
  | AbstExpr of expr                            (** Expression abstraction: abstraction x of Math.add(1, 2) *)
  | AbstSet of set_abstraction                  (** Set abstraction: abstraction Colors of Set[Color] *)

and set_abstraction = {
  sa_element_type: type_expr;                   (** Set[T]: the element type T *)
  sa_modifier: set_modifier;                    (** closed or open *)
  sa_absorption: absorption_rule;               (** absorbs constructor/value/none *)
  sa_elements: set_element list;                (** | R | G | B elements *)
}


and external_fn_signature = {
  ext_params : param list;
  ext_return_type : type_expr option;
}

and type_abstraction = {
  ta_type : type_expr;
  ta_init : struct_init option;
  ta_contracts : contract list;
  ta_value : expr option;
}

and lambda_abstraction = {
  la_params : param list;
  la_return_type : type_expr option;
  la_body : expr;
  la_contracts : contract list;
  la_hints : optimization_hint list;
}

and function_abstraction = {
  fa_params : param list;
  fa_return_type : type_expr option;
  fa_contracts : contract list;
  fa_hints : optimization_hint list;
  fa_body : block;
}

and struct_init = field_init list

and field_init = {
  fi_name : string;
  fi_value : expr;
}

and struct_body = field_decl list

and field_decl = {
  fd_name : string;
  fd_type : type_expr;
  fd_doc : string option;
}

and contract =
  | Requires of bool * expr * string option     (** requires lambda x: x > 0, optional error message, bool=is_runtime *)
  | Ensures of bool * expr * string option      (** ensures lambda result: result >= 0 *)
  | Invariant of bool * expr * string option    (** invariant lambda: condition *)

and bidirectional_transform = {
  bt_forward : expr;                            (** -> = lambda ... *)
  bt_backward : expr;                           (** <- = lambda ... *)
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Declarations                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and type_decl = type_decl_desc located
and type_decl_desc = {
  td_name : string;
  td_visibility : visibility;
  td_params : type_param list;
  td_doc : string option;
  td_attributes : attribute list;
  td_body : type_body;
}

and type_body =
  | TBodySum of variant list                    (** Option[T] = | Some(T) | None *)
  | TBodyProduct of struct_body                 (** Person = | name: String | age: Int *)
  | TBodyAlias of type_expr                     (** Temperature = Float *)

and variant = {
  var_name : string;
  var_types : type_expr list;
  var_doc : string option;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Module System                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Import kind discriminates between the two import syntaxes:
    - ImpModule: `Module MathUtil of module from "lib/math_util"`
    - ImpFrom:   `from "lib/math_util" use add` *)
type import_kind =
  | ImpModule of string * string          (** local_name, path *)
  | ImpFrom of string * string            (** path, function_name *)

type import_decl = {
  imp_kind : import_kind;
  imp_items : import_item list option;    (** For future: `use {a, b, c}` *)
}

and import_item = 
  | ImportName of string
  | ImportAlias of string * string        (** original * alias *)

type export_decl = string list

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Program                                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type top_level_item =
  | TopImport of import_decl
  | TopExport of export_decl
  | TopAbstraction of string option * abstraction_decl
  | TopType of string option * type_decl
  | TopStmt of stmt
  | TopBind of pattern * type_expr option * expr  (** Top-level bind *)

type program = top_level_item list

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Helper Functions                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Create an expression with location and optional type *)
let mk_expr ?(attributes = []) expr_desc expr_loc = {
  expr_desc;
  expr_loc;
  expr_type = None;
  expr_attributes = attributes;
}

(** Update expression with inferred type *)
let with_type expr ty = { expr with expr_type = Some ty }

(** Extract expression description *)
let expr_desc e = e.expr_desc

(** Extract expression location *)
let expr_loc e = e.expr_loc

(** Extract expression type if available *)
let expr_type e = e.expr_type

(** Extract expression attributes *)
let expr_attributes e = e.expr_attributes

(** Create a simple parameter *)
let mk_param ?(ptype = None) ?(default = None) name = {
  param_name = name;
  param_type = ptype;
  param_default = default;
}

(** Create a type parameter with constraints *)
let mk_type_param ?(constraints = []) name = {
  tp_name = name;
  tp_constraints = constraints;
}

(** Create a contract *)
let mk_requires ?(is_runtime = false) ?(msg = None) expr = Requires (is_runtime, expr, msg)
let mk_ensures ?(is_runtime = false) ?(msg = None) expr = Ensures (is_runtime, expr, msg)
let mk_invariant ?(is_runtime = false) ?(msg = None) expr = Invariant (is_runtime, expr, msg)

(** Create an attribute *)
let mk_attribute name args = { attr_name = name; attr_args = args }

(** Create an abstraction declaration *)
let mk_abstraction 
    ?(visibility = Public) 
    ?(modifiers = []) 
    ?(implements = [])
    ?(doc = None)
    ?(attributes = [])
    ?(is_external = false)
    ?(external_path = None)
    name rhs =
  {
    abst_name = name;
    abst_visibility = visibility;
    abst_modifiers = modifiers;
    abst_implements = implements;
    abst_doc = doc;
    abst_attributes = attributes;
    abst_rhs = rhs;
    abst_is_external = is_external;
    abst_external_path = external_path;
  }

(** Create a type declaration *)
let mk_type_decl
    ?(visibility = Public)
    ?(params = [])
    ?(doc = None)
    ?(attributes = [])
    name body =
  {
    td_name = name;
    td_visibility = visibility;
    td_params = params;
    td_doc = doc;
    td_attributes = attributes;
    td_body = body;
  }