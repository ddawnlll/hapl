(* lib/core/infer.ml *)
(** Type Inference Engine for HAPL *)

module Ty = Sem_ty
module Ctx = Sem_ty.Context

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Inference Result                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Result of type inference *)
type 'a result = 
  | Ok of 'a
  | Error of error

and error = {
  loc : Core.loc;
  message : string;
}

let ok x = Ok x
let error loc msg = Error { loc; message = msg }

let ( let* ) r f = match r with
  | Ok x -> f x
  | Error e -> Error e

let map_result f = function
  | Ok x -> Ok (f x)
  | Error e -> Error e

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Conversion Helper                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec ty_of_core_type (ct : Core.type_expr) : Ty.t =
  match ct.value with
  | Core.TyIdent "Int" | Core.TyInt -> Ty.TInt
  | Core.TyIdent "Float" | Core.TyFloat -> Ty.TFloat
  | Core.TyIdent "String" | Core.TyString -> Ty.TString
  | Core.TyIdent "Bool" | Core.TyBool -> Ty.TBool
  | Core.TyIdent n -> Ty.TNamed n
  | Core.TyTuple ts -> Ty.TTuple (List.map ty_of_core_type ts)
  | Core.TyGeneric ({ value = Core.TyIdent "Tuple"; _ }, args) ->
      Ty.TTuple (List.map ty_of_core_type args)
  | Core.TyMatch _ -> Ty.TUnknown
  | Core.TySelf -> Ty.TUnknown
  | Core.TySelfMember _ -> Ty.TUnknown
  | Core.TyPipe _ -> Ty.TUnknown
  | _ -> Ty.TUnknown

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Inference State                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type infer_state = {
  ctx : Ctx.t;
  subst : Ty.subst;
  errors : error list;
}

let empty_state = {
  ctx = Ctx.empty;
  subst = Ty.empty_subst;
  errors = [];
}

let with_ctx ctx state = { state with ctx }
let with_subst subst state = { state with subst }
let add_error err state = { state with errors = err :: state.errors }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literal Type Inference                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let infer_literal = function
  | Core.LitInt _ -> Ty.TInt
  | Core.LitFloat _ -> Ty.TFloat
  | Core.LitString _ -> Ty.TString
  | Core.LitBool _ -> Ty.TBool
  | Core.LitNull -> Ty.TUnknown  (* null can be any type *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binary Operation Type Rules                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

module Parsed = Haplc_parser.Ast

(** Infer type of binary operation *)
let infer_binop op t1 t2 =
  match op with
  (* Arithmetic: require same numeric type *)
  | Parsed.OpAdd | Parsed.OpSub | Parsed.OpMul | Parsed.OpDiv | Parsed.OpMod ->
      begin match (Ty.underlying t1, Ty.underlying t2) with
      | Ty.TInt, Ty.TInt -> Ok Ty.TInt
      | Ty.TFloat, Ty.TFloat -> Ok Ty.TFloat
      | Ty.TInt, Ty.TFloat | Ty.TFloat, Ty.TInt -> Ok Ty.TFloat
      | _ -> 
          (* For abstractions, check compatibility *)
          begin match (Ty.abstraction_name t1, Ty.abstraction_name t2) with
          | Some n1, Some n2 when n1 = n2 -> Ok t1  (* Same abstraction *)
          | Some n1, Some n2 -> Error { loc = Parsed.dummy_loc; message = Printf.sprintf "Cannot combine %s with %s" n1 n2 }
          | Some _, None | None, Some _ -> Error { loc = Parsed.dummy_loc; message = "Cannot mix abstraction with primitive" }
          | None, None -> Error { loc = Parsed.dummy_loc; message = Printf.sprintf "Cannot apply operator to %s and %s" (Ty.pp t1) (Ty.pp t2) }
          end
      end
  
  | Parsed.OpPow ->
      begin match (Ty.underlying t1, Ty.underlying t2) with
      | Ty.TFloat, Ty.TFloat -> Ok Ty.TFloat
      | Ty.TInt, Ty.TInt -> Ok Ty.TInt
      | Ty.TFloat, Ty.TInt -> Ok Ty.TFloat
      | _ -> Error { loc = Parsed.dummy_loc; message = "Power requires numeric types" }
      end
  
  (* Comparison: return Bool *)
  | Parsed.OpEq | Parsed.OpNe | Parsed.OpLt | Parsed.OpLe | Parsed.OpGt | Parsed.OpGe ->
      Ok Ty.TBool
  
  (* Logical: require Bool, return Bool *)
  | Parsed.OpAnd | Parsed.OpOr ->
      begin match (Ty.underlying t1, Ty.underlying t2) with
      | Ty.TBool, Ty.TBool -> Ok Ty.TBool
      | _ -> Error { loc = Parsed.dummy_loc; message = "Logical operators require Bool" }
      end
  
  (* Bitwise *)
  | Parsed.OpBitAnd | Parsed.OpBitOr | Parsed.OpBitXor | Parsed.OpLShift | Parsed.OpRShift ->
      begin match (Ty.underlying t1, Ty.underlying t2) with
      | Ty.TInt, Ty.TInt -> Ok Ty.TInt
      | _ -> Error { loc = Parsed.dummy_loc; message = "Bitwise operators require Int" }
      end
  
  (* Pipe operators - preserve RHS type *)
  | Parsed.OpPipeRight -> Ok t2
  | Parsed.OpPipeLeft -> Ok t1
  
  (* Enhancement pipe - creates abstraction *)
  | Parsed.OpPipeEnhance | Parsed.OpPipeEnhanceLeft ->
      (* RHS should be an abstraction name, result is that abstraction type *)
      Ok t2
  
  (* Preserve pipe - keeps abstraction *)
  | Parsed.OpPipePreserve | Parsed.OpPipePreserveLeft -> Ok t1
  
  (* Convert pipe - transforms between abstractions *)
  | Parsed.OpPipeConvert | Parsed.OpPipeConvertLeft -> Ok t2
  
  (* Mutate pipe *)
  | Parsed.OpPipeMutate | Parsed.OpPipeMutateLeft -> Ok Ty.TUnit
  
  (* Bidirectional - creates transform *)
  | Parsed.OpBidirectional -> Ok Ty.TUnit

  (* Range operators *)
  | Parsed.OpRange | Parsed.OpRangeInclusive ->
      Ok (Ty.TList t1)  (* Range creates a list *)

(** Infer type of unary operation *)
let infer_unop op t =
  match op with
  | Parsed.OpNot ->
      begin match Ty.underlying t with
      | Ty.TBool -> Ok Ty.TBool
      | _ -> Error { loc = Parsed.dummy_loc; message = "Not operator requires Bool" }
      end
  | Parsed.OpNeg | Parsed.OpPos ->
      begin match Ty.underlying t with
      | Ty.TInt -> Ok Ty.TInt
      | Ty.TFloat -> Ok Ty.TFloat
      | _ -> Error { loc = Parsed.dummy_loc; message = "Numeric operator requires numeric type" }
      end
  | Parsed.OpIndex -> Ok (Ty.fresh_tvar ())  (* @ returns element type *)
  | Parsed.OpDeref ->
      begin match Ty.underlying t with
      | Ty.TPointer (inner, _) -> Ok inner
      | _ -> Error { loc = Parsed.dummy_loc; message = "Dereference requires a pointer type" }
      end

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Pattern Type Inference                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Infer pattern type and extend context with bindings *)
let rec infer_pattern (ctx : Ctx.t) (pat : Core.pattern) : (Ty.t * Ctx.t) result =
  match pat.value with
  | Core.PatWildcard ->
      Ok (Ty.fresh_tvar (), ctx)
  
  | Core.PatIdent name ->
      let tv = Ty.fresh_tvar () in
      Ok (tv, Ctx.bind name tv ctx)
  
  | Core.PatLiteral lit ->
      let ty = infer_literal lit in
      Ok (ty, ctx)
  
  | Core.PatConstructor (name, pats, _) ->
      (* Look up constructor type *)
      let result_ty = match Ctx.lookup_abstraction name ctx with
        | Some entry -> Ty.TAbstraction (name, entry.Ty.AbstRegistry.underlying)
        | None -> Ty.TNamed name
      in
      let* ctx' = infer_patterns ctx pats in
      Ok (result_ty, ctx')
  
  | Core.PatArray pats ->
      let* (tys, ctx') = infer_pattern_list ctx pats in
      let elem_ty = match tys with
        | [] -> Ty.fresh_tvar ()
        | t :: _ -> t  (* All should unify *)
      in
      Ok (Ty.TArray (elem_ty, Some (List.length pats)), ctx')
  
  | Core.PatTuple pats ->
      let* (tys, ctx') = infer_pattern_list ctx pats in
      Ok (Ty.TTuple tys, ctx')
  
  | Core.PatOr pats ->
      begin match pats with
      | [] -> Error { loc = pat.loc; message = "Empty or pattern" }
      | p :: _ ->
          (* All alternatives must have same type and bindings *)
          infer_pattern ctx p
      end
  
  | Core.PatRange (p1, p2) ->
      let* (t1, ctx1) = infer_pattern ctx p1 in
      let* (t2, ctx2) = infer_pattern ctx1 p2 in
      (* Range requires same type *)
      begin try
        let _ = Ty.unify t1 t2 in
        Ok (t1, ctx2)
      with Ty.UnificationError (_, _, msg) ->
        Error { loc = pat.loc; message = Printf.sprintf "Range pattern type mismatch: %s" msg }
      end

and infer_patterns ctx pats =
  List.fold_left (fun acc pat ->
    let* ctx' = acc in
    let* (_, ctx'') = infer_pattern ctx' pat in
    Ok ctx''
  ) (Ok ctx) pats

and infer_pattern_list ctx pats =
  let rec go ctx acc = function
    | [] -> Ok (List.rev acc, ctx)
    | p :: ps ->
        let* (ty, ctx') = infer_pattern ctx p in
        go ctx' (ty :: acc) ps
  in
  go ctx [] pats

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Type Inference                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Infer type of an expression
    @param ctx The typing context containing variable and type bindings
    @param expr The Core AST expression to infer
    @return Result containing the inferred type and the generated substitution subst *)
let rec infer_expr (ctx : Ctx.t) (expr : Core.expr) : (Ty.t * Ty.subst) result =
  match expr with
  | Core.Literal { value = lit; _ } ->
      Ok (infer_literal lit, Ty.empty_subst)
  
  | Core.AbsValue { value = { repr; _ }; loc } ->
      infer_repr ctx loc repr

and infer_repr ctx loc repr =
  match repr with
  | Core.RIdent name ->
      begin match Ctx.lookup name ctx with
      | Some ty -> Ok (Ty.instantiate ty, Ty.empty_subst)
      | None -> Error { loc; message = Printf.sprintf "Unbound identifier: %s" name }
      end
  
  | Core.RTypeIdent name ->
      (* Type identifier - look up as abstraction or type *)
      begin match Ctx.lookup_abstraction name ctx with
      | Some entry -> Ok (Ty.TAbstraction (name, entry.Ty.AbstRegistry.underlying), Ty.empty_subst)
      | None -> 
          begin match Ctx.expand_type name ctx with
          | Some ty -> Ok (ty, Ty.empty_subst)
          | None -> Ok (Ty.TNamed name, Ty.empty_subst)
          end
      end
  
  | Core.RGrouped inner ->
      infer_expr ctx inner
  
  | Core.RArray elems ->
      begin match elems with
      | [] -> Ok (Ty.TArray (Ty.fresh_tvar (), Some 0), Ty.empty_subst)
      | e :: es ->
          let* (t1, s1) = infer_expr ctx e in
          let* (_, sn) = infer_exprs ctx s1 es t1 in
          Ok (Ty.TArray (Ty.apply_subst sn t1, Some (List.length elems)), sn)
      end
  
  | Core.RTuple elems ->
      let* (tys, subst) = infer_expr_list ctx elems in
      Ok (Ty.TTuple tys, subst)
  
  | Core.RRange (start_e, end_e, _inclusive) ->
      let* (t1, s1) = infer_expr ctx start_e in
      let* (t2, s2) = infer_expr ctx end_e in
      let s = Ty.compose_subst s2 s1 in
      (* Both should be same type *)
      begin try
        let s' = Ty.unify (Ty.apply_subst s t1) (Ty.apply_subst s t2) in
        Ok (Ty.TList (Ty.apply_subst s' t1), Ty.compose_subst s' s)
      with Ty.UnificationError (_, _, msg) ->
        Error { loc = Core.dummy_loc; message = Printf.sprintf "Range type mismatch: %s" msg }
      end
  
  | Core.RLambda (params, ret_ty_opt, body) ->
      (* Create fresh type vars for parameters *)
      let param_tys = List.map (fun (p : Core.param) ->
        match p.param_type with
        | Some ty -> ty_of_core_type ty
        | None -> Ty.fresh_tvar ()
      ) params in
      (* Extend context with parameter bindings *)
      let ctx' = List.fold_left2 (fun c (p : Core.param) ty ->
        Ctx.bind p.param_name ty c
      ) ctx params param_tys in
      (* Infer body type *)
      let* (body_ty, s) = infer_expr ctx' body in

      let* s_ret = match ret_ty_opt with
        | Some ty ->
            let declared_ret = ty_of_core_type ty in
            (* If declared return is Unit/Void, we allow the body to return anything (implicitly discarded) *)
            let is_void = match declared_ret with
              | Ty.TUnit -> true
              | Ty.TNamed "Void" | Ty.TNamed "Unit" -> true
              | _ -> false
            in
            if is_void then Ok s
            else
              let s_unify = Ty.unify (Ty.apply_subst s declared_ret) body_ty in
              Ok (Ty.compose_subst s_unify s)
        | None -> Ok s
      in
      
      (* Build function type - use body type *)
      let ret_ty = Ty.apply_subst s_ret body_ty in
      let arrow_ty = List.fold_right (fun p r -> Ty.TArrow (Ty.apply_subst s_ret p, r)) param_tys ret_ty in
      Ok (arrow_ty, s_ret)
  
  | Core.RIf (cond, then_e, else_e) ->
      let* (cond_ty, s1) = infer_expr ctx cond in
      (* Condition should be Bool *)
      begin try
        let s1' = Ty.unify (Ty.apply_subst s1 cond_ty) Ty.TBool in
        let s = Ty.compose_subst s1' s1 in
        let* (then_ty, s2) = infer_expr ctx then_e in
        let* (else_ty, s3) = infer_expr ctx else_e in
        let s' = Ty.compose_subst s3 (Ty.compose_subst s2 s) in
        (* Then and else branches should have same type *)
        let then_ty' = Ty.apply_subst s' then_ty in
        let else_ty' = Ty.apply_subst s' else_ty in
        begin try
          let s'' = Ty.unify then_ty' else_ty' in
          Ok (Ty.apply_subst s'' then_ty', Ty.compose_subst s'' s')
        with Ty.UnificationError (_, _, msg) ->
          Error { loc = Core.dummy_loc; message = Printf.sprintf "If branches have different types: %s" msg }
        end
      with Ty.UnificationError (_, _, _) ->
        Error { loc = Core.dummy_loc; message = "If condition must be Bool" }
      end
  
  | Core.RMatch (scrutinee, arms) ->
      let* (scrutinee_ty, s1) = infer_expr ctx scrutinee in
      (* Infer each arm *)
      let* (arm_tys, s2) = infer_arms ctx s1 scrutinee_ty arms in
      (* All arms should have same type *)
      begin match arm_tys with
      | [] -> Error { loc = Core.dummy_loc; message = "Match with no arms" }
      | t :: ts ->
          let* final_s = List.fold_left (fun acc ty ->
            let* s = acc in
            try Ok (Ty.compose_subst (Ty.unify (Ty.apply_subst s t) (Ty.apply_subst s ty)) s)
            with Ty.UnificationError (_, _, msg) ->
              Error { loc = Core.dummy_loc; message = Printf.sprintf "Match arms have different types: %s" msg }
          ) (Ok s2) ts in
          Ok (Ty.apply_subst final_s t, final_s)
      end
  
  | Core.RUnop (op, operand) ->
      let* (t, s) = infer_expr ctx operand in
      begin match infer_unop op (Ty.apply_subst s t) with
      | Ok result_ty -> Ok (result_ty, s)
      | Error e -> Error e
      end
  
  | Core.RBinop (lhs, op, rhs) ->
      let* (t1, s1) = infer_expr ctx lhs in
      let* (t2, s2) = infer_expr ctx rhs in
      let s = Ty.compose_subst s2 s1 in
      begin match infer_binop op (Ty.apply_subst s t1) (Ty.apply_subst s t2) with
      | Ok result_ty -> Ok (result_ty, s)
      | Error e -> Error e
      end
  
  | Core.RAssign (_lhs, _op, rhs) ->
      (* Assignment returns the assigned value's type *)
      infer_expr ctx rhs
  
  | Core.RCall (fn, args) ->
      let* (fn_ty, s1) = infer_expr ctx fn in
      let* (arg_tys, s2) = infer_expr_list ctx args in
      let s = Ty.compose_subst s2 s1 in
      (* fn_ty should be an arrow type *)
      let ret_ty = Ty.fresh_tvar () in
      let expected_fn_ty = List.fold_right (fun arg ret -> Ty.TArrow (arg, ret)) arg_tys ret_ty in
      begin try
        let s' = Ty.unify (Ty.apply_subst s fn_ty) expected_fn_ty in
        Ok (Ty.apply_subst s' ret_ty, Ty.compose_subst s' s)
      with Ty.UnificationError (_, _, msg) ->
        Error { loc = Core.dummy_loc; message = Printf.sprintf "Function call type error: %s" msg }
      end
  
  | Core.RMemberAccess (obj, field) ->
      (* For type identifiers like Color.RGBColor, look up directly *)
      begin match obj with
      | Core.AbsValue { value = { repr = Core.RTypeIdent name; _ }; _ } ->
          let full_name = Printf.sprintf "%s.%s" name field in
          begin match Ctx.lookup_abstraction full_name ctx with
          | Some entry -> Ok (Ty.TAbstraction (full_name, entry.Ty.AbstRegistry.underlying), Ty.empty_subst)
          | None -> Ok (Ty.fresh_tvar (), Ty.empty_subst)
          end
      | _ -> 
          let* (obj_ty, s) = infer_expr ctx obj in
          begin match Ty.apply_subst s obj_ty with
          | Ty.TNamed name | Ty.TAbstraction (name, _) ->
              let full_name = Printf.sprintf "%s.%s" name field in
              begin match Ctx.lookup_abstraction full_name ctx with
              | Some entry -> Ok (Ty.TAbstraction (full_name, entry.Ty.AbstRegistry.underlying), s)
              | None -> Ok (Ty.fresh_tvar (), s)
              end
          | _ -> Ok (Ty.fresh_tvar (), s)
          end
      end
  
  | Core.RSubscript (arr, _idx) ->
      let* (arr_ty, s) = infer_expr ctx arr in
      begin match Ty.apply_subst s arr_ty with
      | Ty.TArray (elem, _) -> Ok (elem, s)
      | Ty.TList elem -> Ok (elem, s)
      | _ ->
          let elem = Ty.fresh_tvar () in
          Ok (elem, s)
      end
  
  | Core.RUnitLiteral (value, unit_name) ->
      (* |>> operator creates an abstraction *)
      let* (underlying, s) = infer_expr ctx value in
      Ok (Ty.TAbstraction (unit_name, Ty.apply_subst s underlying), s)
  
  | Core.RStringInterpolation _parts ->
      Ok (Ty.TString, Ty.empty_subst)
  
  | Core.RCast (_inner, _ty) ->
      (* For now, return a fresh type variable for the target type *)
      Ok (Ty.fresh_tvar (), Ty.empty_subst)
  
  | Core.RStructInit (base, fields) ->
      (* Struct initialization - infer type from base and field values *)
      let* (base_ty, s1) = infer_expr ctx base in
      let* (_, s2) = infer_expr_list ctx (List.map (fun (fi : Core.field_init) -> fi.fi_value) fields) in
      Ok (base_ty, Ty.compose_subst s2 s1)

  | Core.RLocalAbst (name, _ty_opt, value, body) ->
      (* Local abstraction: infer value type, bind to name, then infer body *)
      let* (value_ty, s1) = infer_expr ctx value in
      let ctx' = Ctx.bind name (Ty.apply_subst s1 value_ty) ctx in
      let* (body_ty, s2) = infer_expr ctx' body in
      Ok (body_ty, Ty.compose_subst s2 s1)

and infer_exprs ctx subst exprs expected_ty =
  List.fold_left (fun acc e ->
    let* (_, s) = acc in
    let* (ty, s') = infer_expr ctx e in
    try
      let s'' = Ty.unify (Ty.apply_subst s' ty) (Ty.apply_subst s' expected_ty) in
      Ok (ty, Ty.compose_subst s'' (Ty.compose_subst s' s))
    with Ty.UnificationError (_, _, msg) ->
      Error { loc = Core.expr_loc e; message = Printf.sprintf "Type mismatch in array: %s" msg }
  ) (Ok (expected_ty, subst)) exprs

and infer_expr_list ctx exprs =
  let rec go subst acc = function
    | [] -> Ok (List.rev acc, subst)
    | e :: es ->
        let* (ty, s') = infer_expr ctx e in
        go (Ty.compose_subst s' subst) (ty :: acc) es
  in
  go Ty.empty_subst [] exprs

and infer_arms ctx subst scrutinee_ty arms =
  let rec go s acc = function
    | [] -> Ok (List.rev acc, s)
    | arm :: rest ->
        (* Bind pattern variables *)
        let* (pat_ty, ctx') = infer_pattern ctx arm.Core.arm_pattern in
        (* Pattern should match scrutinee type *)
        let s' = try Ty.compose_subst (Ty.unify pat_ty (Ty.apply_subst s scrutinee_ty)) s
                 with Ty.UnificationError _ -> s in
        (* Check guard if present *)
        let* s'' = match arm.Core.arm_guard with
          | Some guard ->
              let* (guard_ty, sg) = infer_expr ctx' guard in
              begin try
                Ok (Ty.compose_subst (Ty.unify guard_ty Ty.TBool) (Ty.compose_subst sg s'))
              with Ty.UnificationError _ ->
                Error { loc = Core.dummy_loc; message = "Match guard must be Bool" }
              end
          | None -> Ok s'
        in
        (* Infer arm expression *)
        let* (arm_ty, sa) = infer_expr ctx' arm.Core.arm_expr in
        go (Ty.compose_subst sa s'') (arm_ty :: acc) rest
  in
  go subst [] arms

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statement Type Inference                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Infer types in a statement, returning updated context
    @param ctx The current typing context
    @param stmt The statement to check
    @return Result containing the updated context (for variable bindings) and substitution *)
let rec infer_stmt (ctx : Ctx.t) (stmt : Core.stmt) : (Ctx.t * Ty.subst) result =
  match stmt.value with
  | Core.SBind binding ->
      let* (rhs_ty, s) = infer_expr ctx binding.bind_rhs in
      let* (pat_ty, ctx') = infer_pattern ctx binding.bind_pattern in
      (* Unify pattern type with RHS type *)
      begin try
        let s' = Ty.unify pat_ty (Ty.apply_subst s rhs_ty) in
        Ok (ctx', Ty.compose_subst s' s)
      with Ty.UnificationError (_, _, msg) ->
        Error { loc = stmt.loc; message = Printf.sprintf "Binding type mismatch: %s" msg }
      end
  
  | Core.SReturn (Some e) ->
      let* (_, s) = infer_expr ctx e in
      Ok (ctx, s)
  
  | Core.SReturn None ->
      Ok (ctx, Ty.empty_subst)
  
  | Core.SBreak | Core.SContinue | Core.SEnd ->
      Ok (ctx, Ty.empty_subst)
  
  | Core.SExpr e ->
      let* (_, s) = infer_expr ctx e in
      Ok (ctx, s)
  
  | Core.SLoop { condition; body } ->
      let* (cond_ty, s1) = infer_expr ctx condition in
      begin try
        let s1' = Ty.unify cond_ty Ty.TBool in
        let* (_, s2) = infer_block ctx body in
        Ok (ctx, Ty.compose_subst s2 (Ty.compose_subst s1' s1))
      with Ty.UnificationError _ ->
        Error { loc = stmt.loc; message = "Loop condition must be Bool" }
      end
  
  | Core.SWhile (cond, body) ->
      let* (cond_ty, s1) = infer_expr ctx cond in
      begin try
        let s1' = Ty.unify cond_ty Ty.TBool in
        let* (_, s2) = infer_block ctx body in
        Ok (ctx, Ty.compose_subst s2 (Ty.compose_subst s1' s1))
      with Ty.UnificationError _ ->
        Error { loc = stmt.loc; message = "While condition must be Bool" }
      end
  
  | Core.SFor (pat, iter, body) ->
      let* (iter_ty, s1) = infer_expr ctx iter in
      (* iter should be iterable, bind pattern to element type *)
      let elem_ty = match Ty.apply_subst s1 iter_ty with
        | Ty.TArray (e, _) -> e
        | Ty.TList e -> e
        | _ -> Ty.fresh_tvar ()
      in
      let* (pat_ty, ctx') = infer_pattern ctx pat in
      begin try
        let s2 = Ty.unify pat_ty elem_ty in
        let* (_, s3) = infer_block ctx' body in
        Ok (ctx, Ty.compose_subst s3 (Ty.compose_subst s2 s1))
      with Ty.UnificationError (_, _, msg) ->
        Error { loc = stmt.loc; message = Printf.sprintf "For loop type mismatch: %s" msg }
      end

  | Core.SIf (cond, then_block, else_block_opt) ->
      let* (cond_ty, s1) = infer_expr ctx cond in
      begin try
        let s1' = Ty.unify cond_ty Ty.TBool in
        let s = Ty.compose_subst s1' s1 in
        let* (_, s2) = infer_block ctx then_block in
        let* (_, s3) = match else_block_opt with
          | Some else_block -> infer_block ctx else_block
          | None -> Ok (ctx, Ty.empty_subst)
        in
        Ok (ctx, Ty.compose_subst s3 (Ty.compose_subst s2 s))
      with Ty.UnificationError _ ->
        Error { loc = stmt.loc; message = "If condition must be Bool" }
      end

and infer_block ctx block =
  List.fold_left (fun acc item ->
    let* (ctx', s) = acc in
    infer_line_item ctx' s item
  ) (Ok (ctx, Ty.empty_subst)) block

and infer_line_item ctx subst item =
  match item with
  | Core.LineAbstraction ad ->
      let ctx' = infer_abstraction_decl ctx ad in
      Ok (ctx', subst)
  | Core.LineStmt stmt ->
      let* (ctx', s) = infer_stmt ctx stmt in
      Ok (ctx', Ty.compose_subst s subst)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Top-Level Type Inference                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and infer_abstraction_decl (ctx : Ctx.t) (ad : Core.abstraction_decl) : Ctx.t =
  match ad.abst_rhs with
  | Core.CAbstType { ty = _; value; _ } ->
      (* Register abstraction with underlying type *)
      let underlying = match value with
        | Some e -> 
            begin match infer_expr ctx e with
            | Ok (ty, _) -> ty
            | Error _ -> Ty.TUnknown
            end
        | None -> Ty.TUnknown
      in
      let ctx' = Ctx.register_abstraction ad.abst_name underlying ctx in
      Ctx.bind ad.abst_name (Ty.TAbstraction (ad.abst_name, underlying)) ctx'
  
  | Core.CAbstLambda { params; ret_ty; body = _body; _ } ->
      let param_tys = List.map (fun _ -> Ty.fresh_tvar ()) params in
      (* Use declared return type if available, else fresh var *)
      let ret_ty = match ret_ty with
        | Some t -> ty_of_core_type t
        | None -> Ty.fresh_tvar ()
      in
      let fn_ty = List.fold_right (fun p r -> Ty.TArrow (p, r)) param_tys ret_ty in
      (* We'll check body type in a separate pass or here if we had full inference for decls *)
      (* For now just bind the function type *)
      Ctx.bind ad.abst_name fn_ty ctx
  
  | Core.CAbstFunction { params; _ } ->
      let param_tys = List.map (fun _ -> Ty.fresh_tvar ()) params in
      let ret_ty = Ty.fresh_tvar () in
      let fn_ty = List.fold_right (fun p r -> Ty.TArrow (p, r)) param_tys ret_ty in
      Ctx.bind ad.abst_name fn_ty ctx
  
  | Core.CAbstTypeDef fields ->
      let field_tys = List.map (fun (fd : Core.field_decl) ->
        (fd.fd_name, Ty.fresh_tvar ())  (* TODO: convert type_expr *)
      ) fields in
      let underlying = Ty.TRecord field_tys in
      let ctx' = Ctx.define_type ad.abst_name [] underlying ctx in
      let ctx'' = Ctx.register_abstraction ad.abst_name underlying ctx' in
      Ctx.bind ad.abst_name (Ty.TNamed ad.abst_name) ctx''
  
  | Core.CAbstBidirectional (_, _, bt) ->
      (* Register bidirectional transform *)
      let _ = bt in  (* TODO: analyze transform functions *)
      ctx
  
  | Core.CAbstExternalFn { params; ret_ty = _; _ } ->
      (* External function - infer type from signature *)
      let param_tys = List.map (fun _ -> Ty.fresh_tvar ()) params in
      let ret_ty = Ty.fresh_tvar () in  (* TODO: convert ret_ty type_expr *)
      let fn_ty = List.fold_right (fun p r -> Ty.TArrow (p, r)) param_tys ret_ty in
      Ctx.bind ad.abst_name fn_ty ctx
  
  | Core.CAbstModule path ->
      (* Module import - bind the name to a module type *)
      Ctx.bind ad.abst_name (Ty.TNamed ("Module:" ^ path)) ctx
  | Core.CAbstZigModule path ->
      (* Zig module import - bind the name to a module type *)
      Ctx.bind ad.abst_name (Ty.TNamed ("ZigModule:" ^ path)) ctx
  | Core.CAbstExpr e ->
      (* Expression abstraction - infer type from expression *)
      (match infer_expr ctx e with
      | Ok (ty, _) -> Ctx.bind ad.abst_name ty ctx
      | Error _ -> Ctx.bind ad.abst_name Ty.TUnknown ctx)
  | Core.CAbstSet sa ->
      (* Set abstraction - register as TSet with element names *)
      let elem_names = List.map (fun e -> e.Core.cse_name) sa.csa_elements in
      let inner_ty = match sa.csa_element_type.value with
        | Core.TyIdent "Set" -> Ty.TSet (Ty.TUnknown, [])
        | Core.TyIdent n -> Ty.TNamed n
        | _ -> Ty.TUnknown
      in
      let set_ty = Ty.TSet (inner_ty, elem_names) in
      let ctx' = Ctx.register_abstraction ad.abst_name set_ty ctx in
      
      (* Register each element as a sub-abstraction *)
      let ctx'' = List.fold_left (fun acc_ctx (e : Core.set_element) ->
        let full_name = Printf.sprintf "%s.%s" ad.abst_name e.cse_name in

         let e_ty = match e.cse_type with
           | Some t -> ty_of_core_type t
           | None -> Ty.TUnknown
         in
        (* Element enhances its underlying type to itself, and conceptually to the parent Set *)
        Ctx.register_abstraction full_name e_ty acc_ctx
      ) ctx' sa.csa_elements in
      
      Ctx.bind ad.abst_name set_ty ctx''

(** Infer types for a top-level item *)
let infer_top_level (ctx : Ctx.t) (item : Core.top_level_item) : Ctx.t =
  match item with
  | Core.TopImport _ -> ctx
  | Core.TopExport _ -> ctx
  
  | Core.TopAbstraction (_, ad) ->
      infer_abstraction_decl ctx ad
  
  | Core.TopType (_, td) ->
      (* Register type definition *)
      let body = match td.td_body with
        | Core.TBodySum _variants -> Ty.TSum []  (* TODO: convert variants *)
        | Core.TBodyProduct fields ->
            let field_tys = List.map (fun (fd : Core.field_decl) ->
              (fd.fd_name, Ty.fresh_tvar ())
            ) fields in
            Ty.TRecord field_tys
        | Core.TBodyAlias _ -> Ty.fresh_tvar ()  (* TODO: convert type_expr *)
      in
      Ctx.define_type td.td_name [] body ctx
  
  | Core.TopStmt stmt ->
      begin match infer_stmt ctx stmt with
      | Ok (ctx', _) -> ctx'
      | Error _ -> ctx
      end
  
  | Core.TopBind binding ->
      begin match infer_expr ctx binding.bind_rhs with
      | Ok (ty, _) ->
          begin match infer_pattern ctx binding.bind_pattern with
          | Ok (_, ctx') ->
              (* Update with inferred type *)
              begin match binding.bind_pattern.value with
              | Core.PatIdent name -> Ctx.bind name ty ctx'
              | _ -> ctx'
              end
          | Error _ -> ctx
          end
      | Error _ -> ctx
      end

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Program Type Inference - Main Entry Point                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Infer types for an entire program *)
let infer_program (prog : Core.program) : Ctx.t =
  Ty.reset_tvar_counter ();
  List.fold_left infer_top_level Ctx.empty prog

(** Annotate an expression with its inferred type *)
let annotate_expr (ctx : Ctx.t) (expr : Core.expr) : Ty.t =
  match infer_expr ctx expr with
  | Ok (ty, _) -> ty
  | Error _ -> Ty.TError "inference failed"
