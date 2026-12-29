(* lib/core/validate.ml *)
(** Abstraction Validation for HAPL *)

module Ty = Sem_ty
module Ctx = Sem_ty.Context
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Validation Errors                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type validation_error =
  | IncompatibleAbstractions of {
      loc : Core.loc;
      left_abst : string;
      right_abst : string;
      operation : string;
    }
  | InvalidEnhancement of {
      loc : Core.loc;
      value_type : Ty.t;
      target_abst : string;
      expected_underlying : Ty.t option;
    }
  | NoTransformDefined of {
      loc : Core.loc;
      from_abst : string;
      to_abst : string;
    }
  | TypeMismatch of {
      loc : Core.loc;
      expected : Ty.t;
      found : Ty.t;
      context : string;
    }
  | UndefinedAbstraction of {
      loc : Core.loc;
      name : string;
    }

let pp_error = function
  | IncompatibleAbstractions { left_abst; right_abst; operation; _ } ->
      Printf.sprintf "Cannot apply '%s' to incompatible abstractions: %s and %s"
        operation left_abst right_abst
  | InvalidEnhancement { value_type; target_abst; expected_underlying; _ } ->
      let expected_str = match expected_underlying with
        | Some ty -> Printf.sprintf " (expected %s)" (Ty.pp ty)
        | None -> ""
      in
      Printf.sprintf "Cannot enhance %s to %s%s" (Ty.pp value_type) target_abst expected_str
  | NoTransformDefined { from_abst; to_abst; _ } ->
      Printf.sprintf "No bidirectional transform defined from %s to %s" from_abst to_abst
  | TypeMismatch { expected; found; context; _ } ->
      Printf.sprintf "Type mismatch in %s: expected %s, found %s" context (Ty.pp expected) (Ty.pp found)
  | UndefinedAbstraction { name; _ } ->
      Printf.sprintf "Undefined abstraction: %s" name

type validation_warning =
  | GenericWarning of { loc : Core.loc option; code : string; message : string }
  | MixingAbstractionWithPrimitive of { loc : Core.loc; abst : string; op : string }
  | UnregisteredAbstraction of { loc : Core.loc; target_name : string }

let pp_warning = function
  | GenericWarning { loc; code; message } ->
      let loc_str = match loc with
        | Some l -> Printf.sprintf " at %d:%d" l.start_line l.start_col
        | None -> ""
      in
      (code, message ^ loc_str)
  | MixingAbstractionWithPrimitive { loc; abst; op } ->
      ("W0001", Printf.sprintf "Mixing abstraction %s with primitive in %s at %d:%d" 
        abst op loc.start_line loc.start_col)
  | UnregisteredAbstraction { loc; target_name } ->
      ("W0002", Printf.sprintf "Enhancing to unregistered abstraction: %s at %d:%d" 
        target_name loc.start_line loc.start_col)

(** Extract location from a validation warning *)
let warning_loc = function
  | GenericWarning { loc; _ } -> loc
  | MixingAbstractionWithPrimitive { loc; _ } -> Some loc
  | UnregisteredAbstraction { loc; _ } -> Some loc

type validation_result = {
  errors : validation_error list;
  warnings : validation_warning list;
}

let empty_result = { errors = []; warnings = [] }

let add_error err result = { result with errors = err :: result.errors }
let add_warning msg result = { result with warnings = msg :: result.warnings }
let merge_results r1 r2 = { 
  errors = r1.errors @ r2.errors; 
  warnings = r1.warnings @ r2.warnings 
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binary Operation Validation                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let binop_to_string = function
  | Parsed.OpAdd -> "+"
  | Parsed.OpSub -> "-"
  | Parsed.OpMul -> "*"
  | Parsed.OpDiv -> "/"
  | Parsed.OpMod -> "%"
  | Parsed.OpPow -> "**"
  | Parsed.OpEq -> "=="
  | Parsed.OpNe -> "!="
  | Parsed.OpLt -> "<"
  | Parsed.OpLe -> "<="
  | Parsed.OpGt -> ">"
  | Parsed.OpGe -> ">="
  | Parsed.OpAnd -> "and"
  | Parsed.OpOr -> "or"
  | Parsed.OpPipeRight -> "|>"
  | Parsed.OpPipeLeft -> "<|"
  | Parsed.OpPipeEnhance -> "|>>"
  | Parsed.OpPipeEnhanceLeft -> "<<|"
  | Parsed.OpPipePreserve -> "|->"
  | Parsed.OpPipePreserveLeft -> "<-|"
  | Parsed.OpPipeConvert -> "|=>"
  | Parsed.OpPipeConvertLeft -> "<=|"
  | Parsed.OpPipeMutate -> "|>="
  | Parsed.OpPipeMutateLeft -> "=<|"
  | Parsed.OpBidirectional -> "<->"
  | Parsed.OpRange -> ".."
  | Parsed.OpRangeInclusive -> "..="
  | Parsed.OpBitAnd -> "&"
  | Parsed.OpBitOr -> "|"
  | Parsed.OpBitXor -> "^"
  | Parsed.OpLShift -> "<<"
  | Parsed.OpRShift -> ">>"

(** Check if binary operation is valid between two abstraction types *)
let check_binary_op (loc : Core.loc) (op : Parsed.binop) (t1 : Ty.t) (t2 : Ty.t) (ctx : Ctx.t) : validation_result =
  match (Ty.abstraction_name t1, Ty.abstraction_name t2) with
  | Some n1, Some n2 when n1 = n2 ->
      (* Same abstraction - allowed for arithmetic *)
      empty_result
  
  | Some n1, Some n2 ->
      (* Different abstractions - check for transforms *)
      begin match op with
      | Parsed.OpPipeConvert | Parsed.OpPipeConvertLeft ->
          (* Convert pipe - need transform *)
          if Ctx.has_transform n1 n2 ctx || Ctx.has_transform n2 n1 ctx then
            empty_result
          else
            add_error (NoTransformDefined { loc; from_abst = n1; to_abst = n2 }) empty_result
      
      | Parsed.OpPipeRight | Parsed.OpPipeLeft ->
          (* Regular pipe - allow for function application between abstractions *)
          (* The RHS is a function, so this is valid: value |> function *)
          empty_result
      
      | Parsed.OpEq | Parsed.OpNe ->
          (* Comparison - allowed between different abstractions *)
          empty_result
      
      | _ ->
          (* Other operators - not allowed between different abstractions *)
          add_error (IncompatibleAbstractions { 
            loc; 
            left_abst = n1; 
            right_abst = n2; 
            operation = binop_to_string op 
          }) empty_result
      end
  
  | Some abst, None | None, Some abst ->
      (* Mixing abstraction with primitive *)
      begin match op with
      | Parsed.OpPipeEnhance | Parsed.OpPipeEnhanceLeft ->
          (* Enhancement - this is allowed *)
          empty_result
      | Parsed.OpPipeConvert | Parsed.OpPipeConvertLeft ->
          (* Convert - need the target to be an abstraction *)
          let _ = abst in
          empty_result
      | Parsed.OpEq | Parsed.OpNe ->
          (* Allow comparison *)
          empty_result
      | Parsed.OpMul | Parsed.OpDiv ->
          (* Allow scalar multiplication/division *)
          empty_result
      | _ ->
          (* Other ops - produce warning but allow *)
          add_warning (MixingAbstractionWithPrimitive { loc; abst; op = binop_to_string op }) empty_result
      end
  
  | None, None ->
      (* Both primitives - no abstraction validation needed *)
      empty_result

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Enhancement Validation                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if enhancement (value |>> Abstraction) is valid *)
let check_enhance (loc : Core.loc) (value_type : Ty.t) (target_name : string) (ctx : Ctx.t) : validation_result =
  match Ctx.lookup_abstraction target_name ctx with
  | Some entry ->
      let expected_underlying = entry.Ty.AbstRegistry.underlying in
      (* Check if value type is compatible with underlying type *)
      if Ty.compatible value_type expected_underlying then
        empty_result
      else
        begin match expected_underlying with
        | Ty.TSet (_, element_names) ->
            begin match Ty.abstraction_name value_type with
            | Some name ->
                let short_name = match String.split_on_char '.' name with
                  | [_; s] -> s
                  | _ -> name
                in
                if List.mem short_name element_names then empty_result
                else
                  add_error (InvalidEnhancement {
                    loc; value_type; target_abst = target_name;
                    expected_underlying = Some expected_underlying;
                  }) empty_result
            | None ->
                add_error (InvalidEnhancement {
                  loc; value_type; target_abst = target_name;
                  expected_underlying = Some expected_underlying;
                }) empty_result
            end
        | _ ->
            add_error (InvalidEnhancement {
              loc; value_type; target_abst = target_name;
              expected_underlying = Some expected_underlying;
            }) empty_result
        end
  
  | None ->
      (* Abstraction not registered - could be defined later or external *)
      add_warning (UnregisteredAbstraction { loc; target_name }) empty_result

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Transform Validation                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if a bidirectional transform is valid *)
let check_transform (loc : Core.loc) (from_type : Ty.t) (to_type : Ty.t) (ctx : Ctx.t) : validation_result =
  match (Ty.abstraction_name from_type, Ty.abstraction_name to_type) with
  | Some from_abst, Some to_abst ->
      if Ctx.has_transform from_abst to_abst ctx then
        empty_result
      else
        add_error (NoTransformDefined { loc; from_abst; to_abst }) empty_result
  | Some abst, None ->
      add_error (TypeMismatch { 
        loc; 
        expected = Ty.TAbstraction (abst, Ty.TUnknown); 
        found = to_type;
        context = "bidirectional transform target"
      }) empty_result
  | None, Some abst ->
      add_error (TypeMismatch { 
        loc; 
        expected = Ty.TAbstraction (abst, Ty.TUnknown); 
        found = from_type;
        context = "bidirectional transform source"
      }) empty_result
  | None, None ->
      add_error (TypeMismatch { 
        loc; 
        expected = Ty.TUnknown; 
        found = from_type;
        context = "bidirectional transform requires abstractions"
      }) empty_result

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Validation                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Validate an expression for abstraction-related errors *)
let rec validate_expr (ctx : Ctx.t) (types : (Core.expr -> Ty.t)) (expr : Core.expr) : validation_result =
  match expr with
  | Core.Literal _ -> empty_result
  
  | Core.AbsValue { value = { repr; _ }; loc } ->
      validate_repr ctx types loc repr

and validate_repr ctx types loc repr =
  match repr with
  | Core.RIdent _ | Core.RTypeIdent _ -> empty_result
  
  | Core.RGrouped inner -> validate_expr ctx types inner
  
  | Core.RArray elems ->
      List.fold_left (fun acc e -> merge_results acc (validate_expr ctx types e)) empty_result elems
  
  | Core.RTuple elems ->
      List.fold_left (fun acc e -> merge_results acc (validate_expr ctx types e)) empty_result elems
  
  | Core.RRange (start_e, end_e, _) ->
      merge_results (validate_expr ctx types start_e) (validate_expr ctx types end_e)
  
  | Core.RLambda (_, _, body) ->
      validate_expr ctx types body
  
  | Core.RIf (cond, then_e, else_e) ->
      let r1 = validate_expr ctx types cond in
      let r2 = validate_expr ctx types then_e in
      let r3 = validate_expr ctx types else_e in
      merge_results r1 (merge_results r2 r3)
  
  | Core.RMatch (scrutinee, arms) ->
      let r1 = validate_expr ctx types scrutinee in
      List.fold_left (fun acc arm ->
        let arm_result = validate_expr ctx types arm.Core.arm_expr in
        let guard_result = match arm.Core.arm_guard with
          | Some g -> validate_expr ctx types g
          | None -> empty_result
        in
        merge_results acc (merge_results arm_result guard_result)
      ) r1 arms
  
  | Core.RUnop (_, operand) ->
      validate_expr ctx types operand
  
  | Core.RBinop (lhs, op, rhs) ->
      let r1 = validate_expr ctx types lhs in
      let r2 = validate_expr ctx types rhs in
      let t1 = types lhs in
      let t2 = types rhs in
      let r3 = check_binary_op loc op t1 t2 ctx in
      merge_results r1 (merge_results r2 r3)
  
  | Core.RAssign (lhs, _, rhs) ->
      merge_results (validate_expr ctx types lhs) (validate_expr ctx types rhs)
  
  | Core.RCall (fn, args) ->
      let r1 = validate_expr ctx types fn in
      List.fold_left (fun acc a -> merge_results acc (validate_expr ctx types a)) r1 args
  
  | Core.RMemberAccess (obj, _) ->
      validate_expr ctx types obj
  
  | Core.RSubscript (arr, idx) ->
      merge_results (validate_expr ctx types arr) (validate_expr ctx types idx)
  
  | Core.RUnitLiteral (value, unit_name) ->
      let r1 = validate_expr ctx types value in
      let value_ty = types value in
      let r2 = check_enhance loc value_ty unit_name ctx in
      merge_results r1 r2
  
  | Core.RStringInterpolation parts ->
      List.fold_left (fun acc part ->
        match part with
        | Core.SPLiteral _ -> acc
        | Core.SPExpr e -> merge_results acc (validate_expr ctx types e)
      ) empty_result parts
  
  | Core.RCast (inner, _) ->
      validate_expr ctx types inner
  
  | Core.RStructInit (base, fields) ->
      let r1 = validate_expr ctx types base in
      List.fold_left (fun acc (fi : Core.field_init) ->
        merge_results acc (validate_expr ctx types fi.fi_value)
      ) r1 fields

  | Core.RLocalAbst (_name, _ty, value, body) ->
      merge_results (validate_expr ctx types value) (validate_expr ctx types body)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statement and Block Validation                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Validate a statement *)
let rec validate_stmt ctx types stmt =
  match stmt.Haplc_parser.Ast.value with
  | Core.SBind binding -> validate_expr ctx types binding.bind_rhs
  | Core.SReturn (Some e) -> validate_expr ctx types e
  | Core.SReturn None -> empty_result
  | Core.SBreak | Core.SContinue | Core.SEnd -> empty_result
  | Core.SExpr e -> validate_expr ctx types e
  | Core.SLoop { condition; body } ->
      merge_results (validate_expr ctx types condition) (validate_block ctx types body)
  | Core.SWhile (cond, body) ->
      merge_results (validate_expr ctx types cond) (validate_block ctx types body)
  | Core.SFor (_, iter, body) ->
      merge_results (validate_expr ctx types iter) (validate_block ctx types body)
  | Core.SIf (cond, then_block, else_block_opt) ->
      let r1 = validate_expr ctx types cond in
      let r2 = validate_block ctx types then_block in
      let r3 = match else_block_opt with
        | Some b -> validate_block ctx types b
        | None -> empty_result
      in
      merge_results r1 (merge_results r2 r3)

and validate_block ctx types block =
  List.fold_left (fun acc item ->
    match item with
    | Core.LineAbstraction ad -> merge_results acc (validate_abstraction ctx types ad)
    | Core.LineStmt stmt -> merge_results acc (validate_stmt ctx types stmt)
  ) empty_result block

and validate_abstraction ctx types ad =
  match ad.Core.abst_rhs with
  | Core.CAbstType { value = Some e; _ } -> validate_expr ctx types e
  | Core.CAbstType { value = None; _ } -> empty_result
  | Core.CAbstLambda { body; _ } -> validate_expr ctx types body
  | Core.CAbstFunction { body; _ } -> validate_block ctx types body
  | Core.CAbstTypeDef _ -> empty_result
  | Core.CAbstBidirectional (_, _, bt) ->
      merge_results (validate_expr ctx types bt.bt_forward) (validate_expr ctx types bt.bt_backward)
  | Core.CAbstExternalFn _ -> empty_result  (* External functions have no body to validate *)
  | Core.CAbstModule _ -> empty_result      (* Module imports have no body to validate *)
  | Core.CAbstZigModule _ -> empty_result   (* Zig module imports have no body to validate *)
  | Core.CAbstExpr e -> validate_expr ctx types e  (* Validate expression *)
  | Core.CAbstSet sa ->
      (* Validate Set abstraction element values *)
      List.fold_left (fun acc elem ->
        match elem.Core.cse_value with
        | Some e -> merge_results acc (validate_expr ctx types e)
        | None -> acc
      ) empty_result sa.csa_elements

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Top-Level Validation                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Validate a top-level item *)
let validate_top_level ctx types item =
  match item with
  | Core.TopImport _ | Core.TopExport _ -> empty_result
  | Core.TopAbstraction (_, ad) -> validate_abstraction ctx types ad
  | Core.TopType _ -> empty_result
  | Core.TopStmt stmt -> validate_stmt ctx types stmt
  | Core.TopBind binding -> validate_expr ctx types binding.bind_rhs

(** Validate an entire program *)
let validate_program (ctx : Ctx.t) (types : Core.expr -> Ty.t) (prog : Core.program) : validation_result =
  List.fold_left (fun acc item ->
    merge_results acc (validate_top_level ctx types item)
  ) empty_result prog

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Convenience Functions                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if validation result has errors *)
let has_errors result = result.errors <> []

(** Get all error messages *)
let error_messages result = List.map pp_error result.errors

(** Get all warning messages with codes *)
let warning_messages result =
  List.map (fun w ->
    let (code, msg) = pp_warning w in
    (code, msg)
  ) result.warnings

(** Print all errors to stderr *)
let report_errors result =
  List.iter (fun err -> Printf.eprintf "Error: %s\n" (pp_error err)) result.errors;
  List.iter (fun warn ->
    let (code, msg) = pp_warning warn in
    Printf.eprintf "Warning [%s]: %s\n" code msg
  ) result.warnings
