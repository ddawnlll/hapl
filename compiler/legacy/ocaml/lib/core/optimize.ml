(* lib/core/optimize.ml *)
(** AST Optimizer - Semantic-Aware Optimization Passes *)

module Ty = Sem_ty
module Ctx = Sem_ty.Context
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Optimization Statistics                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type opt_stats = {
  mutable constants_folded : int;
  mutable casts_evaluated : int;
  mutable contracts_eliminated : int;
  mutable dead_code_removed : int;
  mutable abstractions_unwrapped : int;
}

let empty_stats () = {
  constants_folded = 0;
  casts_evaluated = 0;
  contracts_eliminated = 0;
  dead_code_removed = 0;
  abstractions_unwrapped = 0;
}

let pp_stats stats =
  Printf.sprintf "Optimizations: %d constants folded, %d casts evaluated, %d contracts eliminated, %d dead code removed, %d abstractions unwrapped"
    stats.constants_folded stats.casts_evaluated stats.contracts_eliminated 
    stats.dead_code_removed stats.abstractions_unwrapped

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Constant Environment for Propagation                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

module ConstEnv = struct
  type t = (string * Core.expr) list
  
  let empty : t = []
  
  let add name expr env : t = (name, expr) :: env
  
  let find name env : Core.expr option =
    List.assoc_opt name env
    
  let remove name env : t =
    List.filter (fun (n, _) -> n <> name) env
    
  let remove_all names env : t =
    List.filter (fun (n, _) -> not (List.mem n names)) env
end

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Constant Evaluation                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Try to extract a constant value from an expression *)
type const_value =
  | VInt of int
  | VFloat of float
  | VString of string
  | VBool of bool
  | VNull

let literal_to_const = function
  | Core.LitInt n -> Some (VInt n)
  | Core.LitFloat f -> Some (VFloat f)
  | Core.LitString s -> Some (VString s)
  | Core.LitBool b -> Some (VBool b)
  | Core.LitNull -> Some VNull

let const_to_literal = function
  | VInt n -> Core.LitInt n
  | VFloat f -> Core.LitFloat f
  | VString s -> Core.LitString s
  | VBool b -> Core.LitBool b
  | VNull -> Core.LitNull

let rec expr_to_const (expr : Core.expr) : const_value option =
  match expr with
  | Core.Literal { value; _ } -> literal_to_const value
  | Core.AbsValue { value = { repr = Core.RGrouped inner; _ }; _ } -> expr_to_const inner
  | _ -> None

let const_to_expr loc value =
  Core.Literal { loc; value = const_to_literal value }

(** Evaluate binary operation on constants *)
let eval_binop op v1 v2 =
  match (op, v1, v2) with
  (* Integer arithmetic *)
  | (Parsed.OpAdd, VInt a, VInt b) -> Some (VInt (a + b))
  | (Parsed.OpSub, VInt a, VInt b) -> Some (VInt (a - b))
  | (Parsed.OpMul, VInt a, VInt b) -> Some (VInt (a * b))
  | (Parsed.OpDiv, VInt a, VInt b) when b <> 0 -> Some (VInt (a / b))
  | (Parsed.OpMod, VInt a, VInt b) when b <> 0 -> Some (VInt (a mod b))
  | (Parsed.OpPow, VInt a, VInt b) -> Some (VInt (int_of_float (Float.pow (float_of_int a) (float_of_int b))))
  
  (* Float arithmetic *)
  | (Parsed.OpAdd, VFloat a, VFloat b) -> Some (VFloat (a +. b))
  | (Parsed.OpSub, VFloat a, VFloat b) -> Some (VFloat (a -. b))
  | (Parsed.OpMul, VFloat a, VFloat b) -> Some (VFloat (a *. b))
  | (Parsed.OpDiv, VFloat a, VFloat b) when b <> 0.0 -> Some (VFloat (a /. b))
  | (Parsed.OpPow, VFloat a, VFloat b) -> Some (VFloat (Float.pow a b))
  
  (* Mixed int/float -> float *)
  | (Parsed.OpAdd, VInt a, VFloat b) -> Some (VFloat (float_of_int a +. b))
  | (Parsed.OpAdd, VFloat a, VInt b) -> Some (VFloat (a +. float_of_int b))
  | (Parsed.OpSub, VInt a, VFloat b) -> Some (VFloat (float_of_int a -. b))
  | (Parsed.OpSub, VFloat a, VInt b) -> Some (VFloat (a -. float_of_int b))
  | (Parsed.OpMul, VInt a, VFloat b) -> Some (VFloat (float_of_int a *. b))
  | (Parsed.OpMul, VFloat a, VInt b) -> Some (VFloat (a *. float_of_int b))
  | (Parsed.OpDiv, VInt a, VFloat b) when b <> 0.0 -> Some (VFloat (float_of_int a /. b))
  | (Parsed.OpDiv, VFloat a, VInt b) when b <> 0 -> Some (VFloat (a /. float_of_int b))
  
  (* Integer comparison *)
  | (Parsed.OpEq, VInt a, VInt b) -> Some (VBool (a = b))
  | (Parsed.OpNe, VInt a, VInt b) -> Some (VBool (a <> b))
  | (Parsed.OpLt, VInt a, VInt b) -> Some (VBool (a < b))
  | (Parsed.OpLe, VInt a, VInt b) -> Some (VBool (a <= b))
  | (Parsed.OpGt, VInt a, VInt b) -> Some (VBool (a > b))
  | (Parsed.OpGe, VInt a, VInt b) -> Some (VBool (a >= b))
  
  (* Float comparison *)
  | (Parsed.OpEq, VFloat a, VFloat b) -> Some (VBool (a = b))
  | (Parsed.OpNe, VFloat a, VFloat b) -> Some (VBool (a <> b))
  | (Parsed.OpLt, VFloat a, VFloat b) -> Some (VBool (a < b))
  | (Parsed.OpLe, VFloat a, VFloat b) -> Some (VBool (a <= b))
  | (Parsed.OpGt, VFloat a, VFloat b) -> Some (VBool (a > b))
  | (Parsed.OpGe, VFloat a, VFloat b) -> Some (VBool (a >= b))
  
  (* Bool comparison *)
  | (Parsed.OpEq, VBool a, VBool b) -> Some (VBool (a = b))
  | (Parsed.OpNe, VBool a, VBool b) -> Some (VBool (a <> b))
  
  (* Logical operators *)
  | (Parsed.OpAnd, VBool a, VBool b) -> Some (VBool (a && b))
  | (Parsed.OpOr, VBool a, VBool b) -> Some (VBool (a || b))
  
  (* String comparison *)
  | (Parsed.OpEq, VString a, VString b) -> Some (VBool (a = b))
  | (Parsed.OpNe, VString a, VString b) -> Some (VBool (a <> b))
  
  (* Bitwise operators (int only) *)
  | (Parsed.OpBitAnd, VInt a, VInt b) -> Some (VInt (a land b))
  | (Parsed.OpBitOr, VInt a, VInt b) -> Some (VInt (a lor b))
  | (Parsed.OpBitXor, VInt a, VInt b) -> Some (VInt (a lxor b))
  | (Parsed.OpLShift, VInt a, VInt b) -> Some (VInt (a lsl b))
  | (Parsed.OpRShift, VInt a, VInt b) -> Some (VInt (a lsr b))
  
  | _ -> None

(** Evaluate unary operation on constant *)
let eval_unop op v =
  match (op, v) with
  | (Parsed.OpNot, VBool b) -> Some (VBool (not b))
  | (Parsed.OpNeg, VInt n) -> Some (VInt (-n))
  | (Parsed.OpNeg, VFloat f) -> Some (VFloat (-.f))
  | (Parsed.OpPos, VInt n) -> Some (VInt n)
  | (Parsed.OpPos, VFloat f) -> Some (VFloat f)
  | _ -> None

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Constant Folding Pass                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Fold constants in an expression, using env for constant propagation *)
let rec fold_expr stats env (expr : Core.expr) : Core.expr =
  match expr with
  | Core.Literal _ -> expr
  
  | Core.AbsValue { value = { of_type; repr }; loc } ->
      let repr' = fold_repr stats env loc repr in
      (* Try to constant fold the result *)
      let folded_expr = Core.AbsValue { value = { of_type; repr = repr' }; loc } in
      begin match repr' with
      | Core.RBinop (lhs, op, rhs) ->
          begin match (expr_to_const lhs, expr_to_const rhs) with
          | (Some v1, Some v2) ->
              begin match eval_binop op v1 v2 with
              | Some result ->
                  stats.constants_folded <- stats.constants_folded + 1;
                  const_to_expr loc result
              | None -> folded_expr
              end
          | _ -> folded_expr
          end
      | Core.RUnop (op, operand) ->
          begin match expr_to_const operand with
          | Some v ->
              begin match eval_unop op v with
              | Some result ->
                  stats.constants_folded <- stats.constants_folded + 1;
                  const_to_expr loc result
              | None -> folded_expr
              end
          | None -> folded_expr
          end
      | Core.RIf (cond, then_e, else_e) ->
          (* If condition is constant, eliminate branch *)
          begin match expr_to_const cond with
          | Some (VBool true) ->
              stats.dead_code_removed <- stats.dead_code_removed + 1;
              then_e
          | Some (VBool false) ->
              stats.dead_code_removed <- stats.dead_code_removed + 1;
              else_e
          | _ -> folded_expr
          end
      | _ -> folded_expr
      end

and fold_repr stats env _loc repr =
  match repr with
  | Core.RIdent name ->
      (* CONSTANT PROPAGATION: substitute known constant values *)
      begin match ConstEnv.find name env with
      | Some const_expr -> 
          stats.constants_folded <- stats.constants_folded + 1;
          (* Return the repr of the constant expression *)
          begin match const_expr with
          | Core.Literal { value; loc } -> 
              (* Wrap literal back into ident position - we need to return repr *)
              Core.RGrouped (Core.Literal { value; loc })
          | _ -> repr
          end
      | None -> repr
      end
  | Core.RTypeIdent _ -> repr
  | Core.RGrouped inner -> Core.RGrouped (fold_expr stats env inner)
  | Core.RArray elems -> Core.RArray (List.map (fold_expr stats env) elems)
  | Core.RTuple elems -> Core.RTuple (List.map (fold_expr stats env) elems)
  | Core.RRange (s, e, inc) -> Core.RRange (fold_expr stats env s, fold_expr stats env e, inc)
  | Core.RLambda (params, ret, body) ->
      (* IMPORTANT: Shadow lambda parameters from the env to avoid wrong substitution *)
      let param_names = List.map (fun p -> p.Core.param_name) params in
      let inner_env = ConstEnv.remove_all param_names env in
      Core.RLambda (params, ret, fold_expr stats inner_env body)
  | Core.RIf (cond, then_e, else_e) -> 
      Core.RIf (fold_expr stats env cond, fold_expr stats env then_e, fold_expr stats env else_e)
  | Core.RMatch (scrutinee, arms) ->
      Core.RMatch (fold_expr stats env scrutinee, List.map (fold_arm stats env) arms)
  | Core.RUnop (op, operand) -> Core.RUnop (op, fold_expr stats env operand)
  | Core.RBinop (lhs, op, rhs) -> Core.RBinop (fold_expr stats env lhs, op, fold_expr stats env rhs)
  | Core.RAssign (lhs, op, rhs) -> Core.RAssign (fold_expr stats env lhs, op, fold_expr stats env rhs)
  | Core.RCall (fn, args) -> Core.RCall (fold_expr stats env fn, List.map (fold_expr stats env) args)
  | Core.RMemberAccess (obj, field) -> Core.RMemberAccess (fold_expr stats env obj, field)
  | Core.RSubscript (arr, idx) -> Core.RSubscript (fold_expr stats env arr, fold_expr stats env idx)
  | Core.RUnitLiteral (value, name) -> Core.RUnitLiteral (fold_expr stats env value, name)
  | Core.RStringInterpolation parts ->
      Core.RStringInterpolation (List.map (fold_string_part stats env) parts)
  | Core.RCast (inner, ty) -> Core.RCast (fold_expr stats env inner, ty)
  | Core.RStructInit (base, fields) ->
      Core.RStructInit (fold_expr stats env base, 
        List.map (fun (fi : Core.field_init) -> 
          { fi with fi_value = fold_expr stats env fi.fi_value }
        ) fields)
  | Core.RLocalAbst (name, ty, value, body) ->
      Core.RLocalAbst (name, ty, fold_expr stats env value, fold_expr stats env body)

and fold_arm stats env arm =
  { arm with
    Core.arm_guard = Option.map (fold_expr stats env) arm.Core.arm_guard;
    Core.arm_expr = fold_expr stats env arm.Core.arm_expr;
  }

and fold_string_part stats env = function
  | Core.SPLiteral s -> Core.SPLiteral s
  | Core.SPExpr e -> Core.SPExpr (fold_expr stats env e)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Contract Elimination Pass                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if a contract expression is provably true *)
let is_provably_true (expr : Core.expr) : bool =
  match expr_to_const expr with
  | Some (VBool true) -> true
  | _ -> false

(** Filter out provable contracts *)
let eliminate_contracts stats (contracts : Core.contract list) : Core.contract list =
  List.filter (fun contract ->
    let expr = match contract with
      | Core.Requires (_, e, _) -> e
      | Core.Ensures (_, e, _) -> e
      | Core.Invariant (_, e, _) -> e
    in
    if is_provably_true expr then begin
      stats.contracts_eliminated <- stats.contracts_eliminated + 1;
      false  (* Remove this contract *)
    end else
      true  (* Keep this contract *)
  ) contracts

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statement/Block Optimization                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let fold_binding stats env (binding : Core.binding) : Core.binding =
  { binding with
    bind_rhs = fold_expr stats env binding.bind_rhs;
    bind_contracts = eliminate_contracts stats binding.bind_contracts;
  }

let rec fold_stmt stats env (stmt : Core.stmt) : Core.stmt =
  let loc = stmt.Haplc_parser.Ast.loc in
  let value = match stmt.Haplc_parser.Ast.value with
    | Core.SBind binding -> Core.SBind (fold_binding stats env binding)
    | Core.SReturn (Some e) -> Core.SReturn (Some (fold_expr stats env e))
    | Core.SReturn None -> Core.SReturn None
    | Core.SBreak -> Core.SBreak
    | Core.SContinue -> Core.SContinue
    | Core.SEnd -> Core.SEnd
    | Core.SExpr e -> Core.SExpr (fold_expr stats env e)
    | Core.SLoop { condition; body } ->
        Core.SLoop { condition = fold_expr stats env condition; body = fold_block stats env body }
    | Core.SWhile (cond, body) ->
        Core.SWhile (fold_expr stats env cond, fold_block stats env body)
    | Core.SFor (pat, iter, body) ->
        Core.SFor (pat, fold_expr stats env iter, fold_block stats env body)
    | Core.SIf (cond, then_block, else_block_opt) ->
        (* If condition is constant, eliminate branch *)
        match fold_expr stats env cond with
        (* TODO: statement-level dead code elimination for blocks requires returning block or stmt list *)
        (* For now, just fold recursively *)
        | cond' -> 
            Core.SIf (cond', fold_block stats env then_block, Option.map (fold_block stats env) else_block_opt)
  in
  { loc; value }

and fold_block stats env block =
  List.filter_map (fun item ->
    match item with
    | Core.LineAbstraction ad -> Some (Core.LineAbstraction (fold_abstraction stats env ad))
    | Core.LineStmt stmt -> Some (Core.LineStmt (fold_stmt stats env stmt))
  ) block

and fold_abstraction stats env (ad : Core.abstraction_decl) : Core.abstraction_decl =
  let rhs = match ad.abst_rhs with
    | Core.CAbstType ta ->
        Core.CAbstType { ta with
          value = Option.map (fold_expr stats env) ta.value;
          contracts = eliminate_contracts stats ta.contracts;
        }
    | Core.CAbstLambda la ->
        (* Shadow lambda parameters to avoid wrong substitution *)
        let param_names = List.map (fun p -> p.Core.param_name) la.params in
        let inner_env = ConstEnv.remove_all param_names env in
        Core.CAbstLambda { la with
          body = fold_expr stats inner_env la.body;
          contracts = eliminate_contracts stats la.contracts;
        }
    | Core.CAbstFunction fa ->
        (* Shadow function parameters to avoid wrong substitution *)
        let param_names = List.map (fun p -> p.Core.param_name) fa.params in
        let inner_env = ConstEnv.remove_all param_names env in
        Core.CAbstFunction { fa with
          body = fold_block stats inner_env fa.body;
          contracts = eliminate_contracts stats fa.contracts;
        }
    | Core.CAbstTypeDef fields -> Core.CAbstTypeDef fields
    | Core.CAbstBidirectional (t1, t2, bt) ->
        Core.CAbstBidirectional (t1, t2, {
          bt_forward = fold_expr stats env bt.bt_forward;
          bt_backward = fold_expr stats env bt.bt_backward;
        })
    | Core.CAbstExternalFn _ as ext -> ext  (* External functions have no body to optimize *)
    | Core.CAbstModule _ as mod_ -> mod_    (* Module imports have no body to optimize *)
    | Core.CAbstZigModule _ as mod_ -> mod_ (* Zig module imports have no body to optimize *)
    | Core.CAbstExpr e -> Core.CAbstExpr (fold_expr stats env e)  (* Optimize expression *)
    | Core.CAbstSet sa ->
        (* Optimize Set abstraction element values *)
        Core.CAbstSet { sa with
          csa_elements = List.map (fun (elem : Core.set_element) ->
            { elem with cse_value = Option.map (fold_expr stats env) elem.cse_value }
          ) sa.csa_elements
        }
  in
  { ad with abst_rhs = rhs }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Dead Code Elimination                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Collect names that are referenced in an expression *)
let rec collect_refs (expr : Core.expr) : string list =
  match expr with
  | Core.Literal _ -> []
  | Core.AbsValue { value = { repr; _ }; _ } -> collect_refs_repr repr

and collect_refs_repr = function
  | Core.RIdent name -> [name]
  | Core.RTypeIdent name -> [name]
  | Core.RGrouped e -> collect_refs e
  | Core.RArray es -> List.concat_map collect_refs es
  | Core.RTuple es -> List.concat_map collect_refs es
  | Core.RRange (s, e, _) -> collect_refs s @ collect_refs e
  | Core.RLambda (_, _, body) -> collect_refs body
  | Core.RIf (c, t, e) -> collect_refs c @ collect_refs t @ collect_refs e
  | Core.RMatch (s, arms) ->
      collect_refs s @ List.concat_map (fun a -> collect_refs a.Core.arm_expr) arms
  | Core.RUnop (_, e) -> collect_refs e
  | Core.RBinop (l, _, r) -> collect_refs l @ collect_refs r
  | Core.RAssign (l, _, r) -> collect_refs l @ collect_refs r
  | Core.RCall (fn, args) -> collect_refs fn @ List.concat_map collect_refs args
  | Core.RMemberAccess (obj, _) -> collect_refs obj
  | Core.RSubscript (arr, idx) -> collect_refs arr @ collect_refs idx
  | Core.RUnitLiteral (e, _) -> collect_refs e
  | Core.RStringInterpolation parts ->
      List.concat_map (function Core.SPLiteral _ -> [] | Core.SPExpr e -> collect_refs e) parts
  | Core.RCast (e, _) -> collect_refs e
  | Core.RStructInit (base, fields) ->
      collect_refs base @ List.concat_map (fun (fi : Core.field_init) -> collect_refs fi.fi_value) fields
  | Core.RLocalAbst (name, _, value, body) ->
      collect_refs value @ (List.filter (fun n -> n <> name) (collect_refs body))

(** Check if a binding name pattern is referenced *)
let pattern_name pat =
  match pat.Haplc_parser.Ast.value with
  | Core.PatIdent name -> Some name
  | _ -> None

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Top-Level Optimization                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Get the binding name from a pattern *)
let get_binding_name (pat : Core.pattern) : string option =
  match pat.Haplc_parser.Ast.value with
  | Core.PatIdent name -> Some name
  | _ -> None

(** Fold a top-level item and update the const env if we learn a new constant *)
let fold_top_level_with_env stats env (item : Core.top_level_item) : Core.top_level_item * ConstEnv.t =
  match item with
  | Core.TopImport _ -> (item, env)
  | Core.TopExport _ -> (item, env)
  | Core.TopAbstraction (doc, ad) -> (Core.TopAbstraction (doc, fold_abstraction stats env ad), env)
  | Core.TopType _ -> (item, env)
  | Core.TopStmt stmt ->
      let folded = fold_stmt stats env stmt in
      (* If this is a bind, record the constant value if it's a literal *)
      begin match folded.Haplc_parser.Ast.value with
      | Core.SBind binding ->
          let new_env = match get_binding_name binding.bind_pattern with
            | Some name ->
                begin match binding.bind_rhs with
                | Core.Literal _ -> ConstEnv.add name binding.bind_rhs env
                | _ -> env
                end
            | None -> env
          in
          (Core.TopStmt folded, new_env)
      | _ -> (Core.TopStmt folded, env)
      end
  | Core.TopBind binding ->
      let folded = fold_binding stats env binding in
      (* Record the constant if it's a literal *)
      let new_env = match get_binding_name folded.bind_pattern with
        | Some name ->
            begin match folded.bind_rhs with
            | Core.Literal _ -> ConstEnv.add name folded.bind_rhs env
            | _ -> env
            end
        | None -> env
      in
      (Core.TopBind folded, new_env)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Main Entry Point                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type optimize_result = {
  program : Core.program;
  stats : opt_stats;
}

(** Run all optimization passes on a program *)
let optimize (prog : Core.program) : optimize_result =
  let stats = empty_stats () in
  
  (* Pass 1: Constant folding with propagation *)
  let (prog, _env) = List.fold_left (fun (acc, env) item ->
    let (folded, new_env) = fold_top_level_with_env stats env item in
    (acc @ [folded], new_env)
  ) ([], ConstEnv.empty) prog in
  
  (* Pass 2: Run again to catch cascading optimizations *)
  let (prog, _env) = List.fold_left (fun (acc, env) item ->
    let (folded, new_env) = fold_top_level_with_env stats env item in
    (acc @ [folded], new_env)
  ) ([], ConstEnv.empty) prog in
  
  { program = prog; stats }

(** Print optimization summary *)
let print_stats stats =
  Printf.eprintf "[OPT] %s\n" (pp_stats stats)
