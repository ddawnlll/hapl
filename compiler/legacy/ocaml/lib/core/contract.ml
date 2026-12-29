(* lib/core/contract.ml *)
(** Contract Analysis for HAPL *)

module Ty = Sem_ty
module Ctx = Sem_ty.Context
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Contract Status                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Status of a contract after analysis *)
type contract_status =
  | Provable                     (** Can be verified statically *)
  | NeedsRuntimeCheck           (** Requires runtime verification *)
  | Invalid of string           (** Contract is invalid/ill-formed *)
  | Trivial                     (** Contract is trivially true/false *)

let pp_status = function
  | Provable -> "provable"
  | NeedsRuntimeCheck -> "needs-runtime-check"
  | Invalid msg -> Printf.sprintf "invalid: %s" msg
  | Trivial -> "trivial"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Analyzed Contract                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** A contract with analysis results *)
type analyzed_contract = {
  original : Core.contract;
  status : contract_status;
  inferred_type : Ty.t;
  dependencies : string list;  (** Variables the contract depends on *)
}

(** Analysis result for a function/abstraction *)
type contract_analysis = {
  requires : analyzed_contract list;
  ensures : analyzed_contract list;
  invariants : analyzed_contract list;
}

let empty_analysis = {
  requires = [];
  ensures = [];
  invariants = [];
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Analysis                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Collect free variables in an expression *)
let rec collect_free_vars (bound : string list) (expr : Core.expr) : string list =
  match expr with
  | Core.Literal _ -> []
  | Core.AbsValue { value = { repr; _ }; _ } ->
      collect_free_vars_repr bound repr

and collect_free_vars_repr bound repr =
  match repr with
  | Core.RIdent name ->
      if List.mem name bound then [] else [name]
  | Core.RTypeIdent _ -> []
  | Core.RGrouped inner -> collect_free_vars bound inner
  | Core.RArray elems -> List.concat_map (collect_free_vars bound) elems
  | Core.RTuple elems -> List.concat_map (collect_free_vars bound) elems
  | Core.RRange (s, e, _) -> collect_free_vars bound s @ collect_free_vars bound e
  | Core.RLambda (params, _, body) ->
      let param_names = List.map (fun (p : Core.param) -> p.param_name) params in
      collect_free_vars (param_names @ bound) body
  | Core.RIf (c, t, e) ->
      collect_free_vars bound c @ collect_free_vars bound t @ collect_free_vars bound e
  | Core.RMatch (scrutinee, arms) ->
      let scrut_vars = collect_free_vars bound scrutinee in
      let arm_vars = List.concat_map (fun arm ->
        let pat_vars = collect_pattern_vars arm.Core.arm_pattern in
        let bound' = pat_vars @ bound in
        let guard_vars = match arm.Core.arm_guard with
          | Some g -> collect_free_vars bound' g
          | None -> []
        in
        guard_vars @ collect_free_vars bound' arm.Core.arm_expr
      ) arms in
      scrut_vars @ arm_vars
  | Core.RUnop (_, e) -> collect_free_vars bound e
  | Core.RBinop (l, _, r) -> collect_free_vars bound l @ collect_free_vars bound r
  | Core.RAssign (l, _, r) -> collect_free_vars bound l @ collect_free_vars bound r
  | Core.RCall (fn, args) ->
      collect_free_vars bound fn @ List.concat_map (collect_free_vars bound) args
  | Core.RMemberAccess (obj, _) -> collect_free_vars bound obj
  | Core.RSubscript (arr, idx) -> collect_free_vars bound arr @ collect_free_vars bound idx
  | Core.RUnitLiteral (value, _) -> collect_free_vars bound value
  | Core.RStringInterpolation parts ->
      List.concat_map (function
        | Core.SPLiteral _ -> []
        | Core.SPExpr e -> collect_free_vars bound e
      ) parts
  | Core.RCast (inner, _) -> collect_free_vars bound inner
  | Core.RStructInit (base, fields) ->
      collect_free_vars bound base @ 
      List.concat_map (fun (fi : Core.field_init) -> collect_free_vars bound fi.fi_value) fields
  | Core.RLocalAbst (name, _, value, body) ->
      collect_free_vars bound value @ collect_free_vars (name :: bound) body

and collect_pattern_vars pat =
  match pat.Haplc_parser.Ast.value with
  | Core.PatWildcard -> []
  | Core.PatIdent name -> [name]
  | Core.PatLiteral _ -> []
  | Core.PatConstructor (_, pats, _) -> List.concat_map collect_pattern_vars pats
  | Core.PatArray pats -> List.concat_map collect_pattern_vars pats
  | Core.PatTuple pats -> List.concat_map collect_pattern_vars pats
  | Core.PatOr pats -> List.concat_map collect_pattern_vars pats
  | Core.PatRange (p1, p2) -> collect_pattern_vars p1 @ collect_pattern_vars p2

(** Check if expression is a simple constant *)
let rec is_constant (expr : Core.expr) : bool =
  match expr with
  | Core.Literal _ -> true
  | Core.AbsValue { value = { repr; _ }; _ } -> is_constant_repr repr

and is_constant_repr = function
  | Core.RIdent _ -> false  (* Variables are not constant *)
  | Core.RTypeIdent _ -> true
  | Core.RGrouped inner -> is_constant inner
  | Core.RArray elems -> List.for_all is_constant elems
  | Core.RTuple elems -> List.for_all is_constant elems
  | Core.RRange (s, e, _) -> is_constant s && is_constant e
  | Core.RLambda _ -> true  (* Lambda itself is constant *)
  | Core.RIf (c, t, e) -> is_constant c && is_constant t && is_constant e
  | Core.RUnop (_, e) -> is_constant e
  | Core.RBinop (l, _, r) -> is_constant l && is_constant r
  | Core.RUnitLiteral (v, _) -> is_constant v
  | _ -> false

(** Check if expression is a trivial true/false *)
let is_trivial_bool (expr : Core.expr) : bool option =
  match expr with
  | Core.Literal { value = Core.LitBool b; _ } -> Some b
  | _ -> None

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Contract Analysis Logic                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Analyze a single contract expression *)
let analyze_contract_expr (ctx : Ctx.t) (expr : Core.expr) : contract_status =
  (* First check for trivial cases *)
  match is_trivial_bool expr with
  | Some true -> Trivial
  | Some false -> Invalid "Contract is always false"
  | None ->
      (* Check if expression is constant (no free variables from params) *)
      let free_vars = collect_free_vars [] expr in
      if free_vars = [] && is_constant expr then
        (* TODO: Could try to evaluate constant expressions *)
        Provable
      else
        (* For now, most contracts need runtime checks *)
        (* Future: Could implement more sophisticated analysis *)
        match expr with
        | Core.AbsValue { value = { repr = Core.RBinop (_, op, _); _ }; _ } ->
            begin match op with
            (* Simple comparisons that could be checked *)
            | Parsed.OpEq | Parsed.OpNe | Parsed.OpLt | Parsed.OpLe | Parsed.OpGt | Parsed.OpGe ->
                (* Check if it's a bounds check or simple comparison *)
                if is_constant expr then Provable
                else NeedsRuntimeCheck
            | Parsed.OpAnd ->
                (* Conjunction - could decompose *)
                NeedsRuntimeCheck
            | Parsed.OpOr ->
                (* Disjunction - could short-circuit *)
                NeedsRuntimeCheck
            | _ ->
                NeedsRuntimeCheck
            end
        | Core.AbsValue { value = { repr = Core.RCall (_, _); _ }; _ } ->
            (* Function calls always need runtime check *)
            NeedsRuntimeCheck
        | Core.AbsValue { value = { repr = Core.RIdent name; _ }; _ } ->
            (* Simple identifier - check type *)
            begin match Ctx.lookup name ctx with
            | Some Ty.TBool -> NeedsRuntimeCheck
            | _ -> Invalid (Printf.sprintf "%s is not a boolean" name)
            end
        | _ ->
            NeedsRuntimeCheck

(** Infer type of contract expression *)
let infer_contract_type (ctx : Ctx.t) (expr : Core.expr) : Ty.t =
  match Infer.infer_expr ctx expr with
  | Infer.Ok (ty, _) -> ty
  | Infer.Error _ -> Ty.TError "type inference failed"

(** Analyze a contract clause *)
let analyze_contract (ctx : Ctx.t) (contract : Core.contract) : analyzed_contract =
  let expr, _msg = match contract with
    | Core.Requires (_, e, m) -> (e, m)
    | Core.Ensures (_, e, m) -> (e, m)
    | Core.Invariant (_, e, m) -> (e, m)
  in
  let status = analyze_contract_expr ctx expr in
  let inferred_type = infer_contract_type ctx expr in
  let dependencies = collect_free_vars [] expr |> List.sort_uniq String.compare in
  { original = contract; status; inferred_type; dependencies }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Full Contract Analysis                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Analyze all contracts in a list *)
let analyze_contracts (ctx : Ctx.t) (contracts : Core.contract list) : contract_analysis =
  let analyzed = List.map (analyze_contract ctx) contracts in
  let requires = List.filter (fun ac ->
    match ac.original with Core.Requires _ -> true | _ -> false
  ) analyzed in
  let ensures = List.filter (fun ac ->
    match ac.original with Core.Ensures _ -> true | _ -> false
  ) analyzed in
  let invariants = List.filter (fun ac ->
    match ac.original with Core.Invariant _ -> true | _ -> false
  ) analyzed in
  { requires; ensures; invariants }

(** Analyze contracts in a binding *)
let analyze_binding_contracts (ctx : Ctx.t) (binding : Core.binding) : contract_analysis =
  analyze_contracts ctx binding.bind_contracts

(** Analyze contracts in an abstraction *)
let analyze_abstraction_contracts (ctx : Ctx.t) (ad : Core.abstraction_decl) : contract_analysis =
  match ad.abst_rhs with
  | Core.CAbstType { contracts; _ } -> analyze_contracts ctx contracts
  | Core.CAbstLambda { contracts; _ } -> analyze_contracts ctx contracts
  | Core.CAbstFunction { contracts; _ } -> analyze_contracts ctx contracts
  | Core.CAbstTypeDef _ -> empty_analysis
  | Core.CAbstBidirectional _ -> empty_analysis
  | Core.CAbstExternalFn _ -> empty_analysis  (* External functions have no inline contracts *)
  | Core.CAbstModule _ -> empty_analysis      (* Module imports have no contracts *)
  | Core.CAbstZigModule _ -> empty_analysis   (* Zig module imports have no contracts *)
  | Core.CAbstExpr _ -> empty_analysis        (* Expression abstractions have no contracts *)
  | Core.CAbstSet _ -> empty_analysis          (* Set abstractions have no contracts *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Summary and Reporting                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Summary of contract analysis for a program *)
type analysis_summary = {
  total_contracts : int;
  provable : int;
  needs_runtime : int;
  invalid : int;
  trivial : int;
}

let empty_summary = {
  total_contracts = 0;
  provable = 0;
  needs_runtime = 0;
  invalid = 0;
  trivial = 0;
}

let add_summary s1 s2 = {
  total_contracts = s1.total_contracts + s2.total_contracts;
  provable = s1.provable + s2.provable;
  needs_runtime = s1.needs_runtime + s2.needs_runtime;
  invalid = s1.invalid + s2.invalid;
  trivial = s1.trivial + s2.trivial;
}

let summarize_status = function
  | Provable -> { empty_summary with total_contracts = 1; provable = 1 }
  | NeedsRuntimeCheck -> { empty_summary with total_contracts = 1; needs_runtime = 1 }
  | Invalid _ -> { empty_summary with total_contracts = 1; invalid = 1 }
  | Trivial -> { empty_summary with total_contracts = 1; trivial = 1 }

let summarize_analysis analysis =
  let all = analysis.requires @ analysis.ensures @ analysis.invariants in
  List.fold_left (fun acc ac -> add_summary acc (summarize_status ac.status)) empty_summary all

let pp_summary summary =
  Printf.sprintf "Contracts: %d total, %d provable, %d runtime-check, %d invalid, %d trivial"
    summary.total_contracts summary.provable summary.needs_runtime summary.invalid summary.trivial

(** Print detailed contract analysis *)
let pp_analysis analysis =
  let pp_one prefix ac =
    let expr_str = match ac.original with
      | Core.Requires (_, _, msg) | Core.Ensures (_, _, msg) | Core.Invariant (_, _, msg) ->
          Option.value ~default:"<expr>" msg
    in
    Printf.sprintf "  %s %s [%s] deps: [%s]"
      prefix expr_str (pp_status ac.status) (String.concat ", " ac.dependencies)
  in
  let requires_strs = List.map (pp_one "requires") analysis.requires in
  let ensures_strs = List.map (pp_one "ensures") analysis.ensures in
  let invariant_strs = List.map (pp_one "invariant") analysis.invariants in
  String.concat "\n" (requires_strs @ ensures_strs @ invariant_strs)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Program-Level Analysis                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Result of analyzing all contracts in a program *)
type program_contracts = {
  by_item : (string * contract_analysis) list;  (** Analysis per named item *)
  summary : analysis_summary;
}

(** Analyze all contracts in a program *)
let analyze_program_contracts (ctx : Ctx.t) (prog : Core.program) : program_contracts =
  let analyses = List.filter_map (fun item ->
    match item with
    | Core.TopAbstraction (_, ad) ->
        let analysis = analyze_abstraction_contracts ctx ad in
        if analysis.requires = [] && analysis.ensures = [] && analysis.invariants = [] then
          None
        else
          Some (ad.abst_name, analysis)
    | Core.TopBind binding ->
        let analysis = analyze_binding_contracts ctx binding in
        let name = match binding.bind_pattern.value with
          | Core.PatIdent n -> n
          | _ -> "<pattern>"
        in
        if analysis.requires = [] && analysis.ensures = [] && analysis.invariants = [] then
          None
        else
          Some (name, analysis)
    | _ -> None
  ) prog in
  let summary = List.fold_left (fun acc (_, analysis) ->
    add_summary acc (summarize_analysis analysis)
  ) empty_summary analyses in
  { by_item = analyses; summary }

(** Print program contract analysis *)
let pp_program_contracts pc =
  let items_str = List.map (fun (name, analysis) ->
    Printf.sprintf "%s:\n%s" name (pp_analysis analysis)
  ) pc.by_item in
  String.concat "\n\n" items_str ^ "\n\n" ^ pp_summary pc.summary
