(* lib/core/typecheck.ml *)
(** Type Compatibility Checker for HAPL
    
    Performs semantic type checking to catch type mismatches
    before Zig compilation. Generates helpful diagnostics with
    fix suggestions.
*)

module Ty = Sem_ty
module Ctx = Sem_ty.Context
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Categories                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Type category for compatibility checking *)
type type_category =
  | CatInteger          (** Any integer type *)
  | CatFloat            (** Float type *)
  | CatBool
  | CatString
  | CatVoid
  | CatPointer of Ty.t * bool  (** Pointer to type, is_volatile *)
  | CatArray of Ty.t
  | CatFunction of Ty.t * Ty.t
  | CatStruct of string
  | CatUnknown

(** Classify a semantic type into a category *)
let categorize_type (ty : Ty.t) : type_category =
  match Ty.underlying ty with
  | Ty.TInt -> CatInteger
  | Ty.TFloat -> CatFloat
  | Ty.TBool -> CatBool
  | Ty.TString -> CatString
  | Ty.TUnit -> CatVoid
  | Ty.TPointer (inner, is_vol) -> CatPointer (inner, is_vol)
  | Ty.TArray (inner, _) -> CatArray inner
  | Ty.TArrow (arg, ret) -> CatFunction (arg, ret)
  | Ty.TAbstraction (name, _) -> CatStruct name
  | Ty.TNamed name -> CatStruct name
  | _ -> CatUnknown

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Errors                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type fix_suggestion =
  | SuggestChangeType of string * Ty.t  (** "change X to type T" *)
  | SuggestAddCast of Ty.t              (** "add cast to T" *)
  | SuggestUseIntCast                   (** "use >> for integer cast" *)
  | SuggestCheckPointer                 (** "ensure pointer types match" *)

type type_error = {
  loc: Core.loc;
  error_code: string;
  message: string;
  expected: Ty.t option;
  found: Ty.t option;
  context: string;
  suggestions: fix_suggestion list;
}

type check_result = {
  errors: type_error list;
  warnings: type_error list;
}

let empty_result = { errors = []; warnings = [] }

let merge_results r1 r2 = {
  errors = r1.errors @ r2.errors;
  warnings = r1.warnings @ r2.warnings;
}

let add_error result err = { result with errors = err :: result.errors }
let add_warning result warn = { result with warnings = warn :: result.warnings }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Compatibility Checks                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if types are directly compatible *)
let types_compatible (expected : Ty.t) (found : Ty.t) : bool =
  match (categorize_type expected, categorize_type found) with
  (* Same category = compatible *)
  | CatInteger, CatInteger -> true
  | CatFloat, CatFloat -> true
  | CatBool, CatBool -> true
  | CatString, CatString -> true
  | CatVoid, CatVoid -> true
  (* Unknown is compatible with anything *)
  | CatUnknown, _ | _, CatUnknown -> true
  (* Otherwise incompatible *)
  | _ -> false

(** Check if conversion is possible with a cast *)
let can_cast (from_ty : Ty.t) (to_ty : Ty.t) : fix_suggestion option =
  match (categorize_type from_ty, categorize_type to_ty) with
  (* Integer to pointer needs special handling *)
  | CatInteger, CatPointer _ -> Some SuggestUseIntCast
  (* Pointer to integer *)
  | CatPointer _, CatInteger -> Some SuggestUseIntCast
  (* Integer conversions may need cast *)
  | CatInteger, CatInteger -> Some (SuggestAddCast to_ty)
  | _ -> None

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Type Checking                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Get the inferred type of an expression *)
let type_of_expr (ctx : Ctx.t) (expr : Core.expr) : Ty.t =
  Infer.annotate_expr ctx expr

(** Check a function call for argument type compatibility *)
let check_call (_ctx : Ctx.t) (loc : Core.loc) (fn_ty : Ty.t) (arg_tys : Ty.t list) : check_result =
  (* First check if this is actually a function type *)
  let is_function_type ty =
    match Ty.underlying ty with
    | Ty.TArrow _ -> true
    | _ -> false
  in
  (* If not a function type, skip arity checking - type inference may have failed *)
  if not (is_function_type fn_ty) && arg_tys <> [] then
    empty_result  (* Skip check for unknown/non-function types *)
  else begin
    (* Flatten arrow type to get all parameters *)
    let rec get_params ty acc =
      match Ty.underlying ty with
      | Ty.TArrow (param, ret) -> get_params ret (param :: acc)
      | _ -> List.rev acc
    in
    let param_tys = get_params fn_ty [] in
    let rec check_args idx params args result =
      match (params, args) with
      | [], [] -> result
      | [], _ :: _ -> 
          add_warning result {
            loc; error_code = "T0002";
            message = "Too many arguments provided";
            expected = None; found = None;
            context = "function call";
            suggestions = [];
          }
    | _ :: _, [] ->
        add_error result {
          loc; error_code = "T0003";
          message = "Missing arguments";
          expected = None; found = None;
          context = "function call";
          suggestions = [];
        }
    | param :: rest_params, arg :: rest_args ->
        if types_compatible param arg then
          check_args (idx + 1) rest_params rest_args result
        else
          let suggestions = match can_cast arg param with
            | Some s -> [s; SuggestChangeType (Printf.sprintf "argument %d" (idx + 1), param)]
            | None -> [SuggestChangeType (Printf.sprintf "argument %d" (idx + 1), param)]
          in
          let err = {
            loc; error_code = "T0001";
            message = Printf.sprintf "Type mismatch in argument %d" (idx + 1);
            expected = Some param;
            found = Some arg;
            context = "function call";
            suggestions;
          } in
          check_args (idx + 1) rest_params rest_args (add_error result err)
  in
  check_args 1 param_tys arg_tys empty_result
  end

(** Check cast compatibility *)
let check_cast (loc : Core.loc) (from_ty : Ty.t) (to_ty : Ty.t) : check_result =
  let from_cat = categorize_type from_ty in
  let to_cat = categorize_type to_ty in
  match (from_cat, to_cat) with
  (* Integer to pointer - note about potential issues *)
  | CatInteger, CatPointer _ ->
      add_warning empty_result {
        loc; error_code = "T0010";
        message = "Integer to pointer cast - ensure value is valid address";
        expected = Some to_ty; found = Some from_ty;
        context = "type cast";
        suggestions = [SuggestUseIntCast];
      }
  | _ -> empty_result

(* ─────────────────────────────────────────────────────────────────────────── *)
(* AST Traversal                                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check an expression *)
let rec check_expr (ctx : Ctx.t) (expr : Core.expr) : check_result =
  match expr with
  | Core.Literal _ -> empty_result
  | Core.AbsValue { value = av; loc } -> check_repr ctx loc av.repr

and check_repr (ctx : Ctx.t) (loc : Core.loc) (repr : Core.abs_repr) : check_result =
  match repr with
  | Core.RIdent _ -> empty_result
  | Core.RTypeIdent _ -> empty_result
  
  | Core.RCall (fn, args) ->
      let fn_ty = type_of_expr ctx fn in
      let arg_tys = List.map (type_of_expr ctx) args in
      let call_result = check_call ctx loc fn_ty arg_tys in
      let fn_result = check_expr ctx fn in
      let args_result = List.fold_left (fun acc arg -> 
        merge_results acc (check_expr ctx arg)
      ) empty_result args in
      merge_results call_result (merge_results fn_result args_result)
  
  | Core.RBinop (lhs, Parsed.OpRShift, rhs) ->
      (* Check for cast operation *)
      let lhs_ty = type_of_expr ctx lhs in
      begin match rhs with
      | Core.AbsValue { value = { repr = Core.RTypeIdent ty_name; _ }; _ } ->
          let target_ty = match String.lowercase_ascii ty_name with
            | "pointer" -> Ty.TPointer (Ty.TUnit, false)
            | _ -> Ty.TInt  (* Assume integer target for now *)
          in
          check_cast loc lhs_ty target_ty
      | _ -> 
          merge_results (check_expr ctx lhs) (check_expr ctx rhs)
      end
  
  | Core.RBinop (lhs, _, rhs) ->
      merge_results (check_expr ctx lhs) (check_expr ctx rhs)
  
  | Core.RUnop (_, e) -> check_expr ctx e
  
  | Core.RIf (cond, then_e, else_e) ->
      let r1 = check_expr ctx cond in
      let r2 = check_expr ctx then_e in
      let r3 = check_expr ctx else_e in
      merge_results r1 (merge_results r2 r3)
  
  | Core.RLambda (_, _, body) -> check_expr ctx body
  
  | _ -> empty_result

and check_line (ctx : Ctx.t) (line : Core.line_item) : check_result =
  match line with
  | Core.LineStmt stmt -> check_stmt ctx stmt
  | Core.LineAbstraction ad -> check_abstraction ctx ad

and check_stmt (ctx : Ctx.t) (stmt : Core.stmt) : check_result =
  match stmt.Parsed.value with
  | Core.SBind binding -> check_expr ctx binding.bind_rhs
  | Core.SExpr e -> check_expr ctx e
  | Core.SReturn (Some e) -> check_expr ctx e
  | Core.SIf (cond, then_block, else_opt) ->
      let r1 = check_expr ctx cond in
      let r2 = check_block ctx then_block in
      let r3 = match else_opt with
        | Some b -> check_block ctx b
        | None -> empty_result
      in
      merge_results r1 (merge_results r2 r3)
  | Core.SLoop { condition; body } ->
      merge_results (check_expr ctx condition) (check_block ctx body)
  | Core.SWhile (cond, body) ->
      merge_results (check_expr ctx cond) (check_block ctx body)
  | Core.SFor (_, iter, body) ->
      merge_results (check_expr ctx iter) (check_block ctx body)
  | _ -> empty_result

and check_block (ctx : Ctx.t) (block : Core.block) : check_result =
  List.fold_left (fun acc line ->
    merge_results acc (check_line ctx line)
  ) empty_result block

and check_abstraction (ctx : Ctx.t) (ad : Core.abstraction_decl) : check_result =
  match ad.abst_rhs with
  | Core.CAbstType { value = Some e; _ } -> check_expr ctx e
  | Core.CAbstFunction { body; _ } -> check_block ctx body
  | Core.CAbstLambda { body; _ } -> check_expr ctx body
  | _ -> empty_result

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Program Checking                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check entire program *)
let check_program (ctx : Ctx.t) (prog : Core.program) : check_result =
  List.fold_left (fun acc item ->
    match item with
    | Core.TopAbstraction (_, ad) -> 
        merge_results acc (check_abstraction ctx ad)
    | Core.TopBind binding ->
        merge_results acc (check_expr ctx binding.bind_rhs)
    | Core.TopStmt stmt ->
        merge_results acc (check_stmt ctx stmt)
    | _ -> acc
  ) empty_result prog
