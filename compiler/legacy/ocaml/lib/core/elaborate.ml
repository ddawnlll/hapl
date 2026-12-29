(* lib/core/elaborate.ml *)
(** Elaboration pass: Parsed AST → Core IR *)

module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literal Conversion                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Convert Parsed literal to Core literal. 
    Note: LitUnit from Parsed AST is not atomic in Core; will fail here. *)
let elaborate_literal (lit : Parsed.literal) : Core.literal =
  match lit with
  | Parsed.LitInt n -> Core.LitInt n
  | Parsed.LitFloat f -> Core.LitFloat f
  | Parsed.LitString s -> Core.LitString s
  | Parsed.LitBool b -> Core.LitBool b
  | Parsed.LitNull -> Core.LitNull
  | Parsed.LitUnit -> failwith "LitUnit is not atomic in Core"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Expression Conversion                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec elaborate_type_expr (ty : Parsed.type_expr) : Core.type_expr =
  let desc = match ty.value with
    | Parsed.TyInt -> Core.TyInt
    | Parsed.TyUInt -> Core.TyUInt
    (* Fixed-width signed integers *)
    | Parsed.TyInt8 -> Core.TyInt8 | Parsed.TyInt16 -> Core.TyInt16
    | Parsed.TyInt32 -> Core.TyInt32 | Parsed.TyInt64 -> Core.TyInt64
    | Parsed.TyInt128 -> Core.TyInt128
    (* Fixed-width unsigned integers *)
    | Parsed.TyUInt8 -> Core.TyUInt8 | Parsed.TyUInt16 -> Core.TyUInt16
    | Parsed.TyUInt32 -> Core.TyUInt32 | Parsed.TyUInt64 -> Core.TyUInt64
    | Parsed.TyUInt128 -> Core.TyUInt128
    (* Special integer types *)
    | Parsed.TyBit -> Core.TyBit
    | Parsed.TyUnitInt -> Core.TyUnitInt
    | Parsed.TyImpossibleInt -> Core.TyImpossibleInt
    | Parsed.TyComptimeInt -> Core.TyComptimeInt
    | Parsed.TyFloat -> Core.TyFloat
    | Parsed.TyString -> Core.TyString
    | Parsed.TyBool -> Core.TyBool
    | Parsed.TyUnit -> Core.TyUnit
    | Parsed.TyAny -> Core.TyAny
    | Parsed.TyIdent s -> Core.TyIdent s
    | Parsed.TyVar s -> Core.TyVar' s
    | Parsed.TyPointer (t, is_vol) -> 
        Core.TyPointer (elaborate_type_expr t, is_vol)
    | Parsed.TyArrow (t1, t2) -> 
        Core.TyArrow (elaborate_type_expr t1, elaborate_type_expr t2)
    | Parsed.TyArray (t, e) -> 
        Core.TyArray (elaborate_type_expr t, elaborate_expr e)
    | Parsed.TyList t -> Core.TyList (elaborate_type_expr t)
    | Parsed.TyVector (t, n) -> Core.TyVector (elaborate_type_expr t, n)
    | Parsed.TyForall (params, t) ->
        Core.TyForall (List.map elaborate_type_param params, elaborate_type_expr t)
    | Parsed.TyUnion ts -> Core.TyUnion (List.map elaborate_type_expr ts)
    | Parsed.TyGeneric (t, args) ->
        Core.TyGeneric (elaborate_type_expr t, List.map elaborate_type_expr args)
    | Parsed.TyTuple ts -> Core.TyTuple (List.map elaborate_type_expr ts)
    | Parsed.TySemanticType s -> Core.TySemanticType s
    | Parsed.TyMatch (e, elems) ->
        Core.TyMatch (elaborate_expr e, List.map elaborate_set_element elems)
    | Parsed.TySet (t, modifier) ->
        let core_mod = match modifier with
          | Parsed.SetClosed -> Core.CSetClosed
          | Parsed.SetOpen -> Core.CSetOpen
        in
        Core.TySet (elaborate_type_expr t, core_mod)
    | Parsed.TySelf -> Core.TySelf
    | Parsed.TySelfMember name -> Core.TySelfMember name
    | Parsed.TyPipe (ty, fn) -> Core.TyPipe (elaborate_type_expr ty, elaborate_expr fn)
  in
  { loc = ty.loc; value = desc }

and elaborate_type_param (tp : Parsed.type_param) : Core.type_param =
  { Core.tp_name = tp.tp_name;
    Core.tp_constraints = List.map elaborate_type_expr tp.tp_constraints }

and elaborate_set_element (e : Parsed.set_element) : Core.set_element =
  (* ... *)
  let rec try_expr_as_type (expr : Parsed.expr) : Core.type_expr option =
    match expr.expr_desc with
    | Parsed.ETypeIdent s -> Some (Core.located expr.expr_loc (Core.TyIdent s))
    | Parsed.ETuple es -> 
        let ts = List.map try_expr_as_type es in
        if List.for_all Option.is_some ts then
          let args = List.map Option.get ts in
          let tuple_ty = Core.located expr.expr_loc (Core.TyIdent "Tuple") in
          Some (Core.located expr.expr_loc (Core.TyGeneric (tuple_ty, args)))
        else None
    | Parsed.EGrouped e' -> try_expr_as_type e'
    | _ -> None
  in

  let (ty, value) = match (e.se_type, e.se_value) with
    | (Some t, v) -> (Some (elaborate_type_expr t), Option.map elaborate_expr v)
    | (None, Some v) -> 
        (match try_expr_as_type v with
         | Some t -> (Some t, None) (* Successfully interpreted as type *)
         | None -> (None, Some (elaborate_expr v))) (* It is likely a value *)
    | (None, None) -> (None, None)
  in
  { Core.cse_name = e.se_name;
    Core.cse_type = ty;
    Core.cse_value = value }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Pattern Conversion                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and elaborate_pattern (p : Parsed.pattern) : Core.pattern =
  let desc = match p.value with
    | Parsed.PatWildcard -> Core.PatWildcard
    | Parsed.PatIdent s -> Core.PatIdent s
    | Parsed.PatLiteral lit -> Core.PatLiteral (elaborate_literal lit)
    | Parsed.PatConstructor (name, pats, has_at) ->
        Core.PatConstructor (name, List.map elaborate_pattern pats, has_at)
    | Parsed.PatArray pats -> Core.PatArray (List.map elaborate_pattern pats)
    | Parsed.PatTuple pats -> Core.PatTuple (List.map elaborate_pattern pats)
    | Parsed.PatOr pats -> Core.PatOr (List.map elaborate_pattern pats)
    | Parsed.PatRange (p1, p2) ->
        Core.PatRange (elaborate_pattern p1, elaborate_pattern p2)
  in
  { loc = p.loc; value = desc }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Parameter Conversion                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and elaborate_param (p : Parsed.param) : Core.param =
  { Core.param_name = p.param_name;
    Core.param_type = Option.map elaborate_type_expr p.param_type;
    Core.param_default = Option.map elaborate_expr p.param_default }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Match Arm Conversion                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and elaborate_match_arm (arm : Parsed.match_arm) : Core.match_arm =
  { Core.arm_pattern = elaborate_pattern arm.arm_pattern;
    Core.arm_guard = Option.map elaborate_expr arm.arm_guard;
    Core.arm_expr = elaborate_expr arm.arm_expr }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* String Part Conversion                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and elaborate_string_part (sp : Parsed.string_part) : Core.string_part =
  match sp with
  | Parsed.SPLiteral s -> Core.SPLiteral s
  | Parsed.SPExpr e -> Core.SPExpr (elaborate_expr e)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Elaboration - THE KEY FUNCTION                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Elaborate a Parsed expression to a Core expression.
    - Atomic literals stay as Core.Literal
    - Everything else becomes Core.AbsValue with appropriate repr *)
and elaborate_expr (e : Parsed.expr) : Core.expr =
  let loc = e.expr_loc in
  match e.expr_desc with
  (* Atomic literals remain Literal *)
  | Parsed.ELiteral lit ->
      begin match lit with
      | Parsed.LitUnit ->
          (* LitUnit is NOT atomic - treat as an abstraction *)
          Core.AbsValue { loc; value = { 
            of_type = Sem_ty.TUnknown; 
            repr = RIdent "()" (* placeholder representation *)
          }}
      | _ ->
          Core.Literal { loc; value = elaborate_literal lit }
      end

  (* All non-literal expressions become AbsValue *)
  | Parsed.EIdent name ->
      Core.AbsValue { loc; value = { of_type = Sem_ty.TUnknown; repr = RIdent name }}
  
  | Parsed.ETypeIdent name ->
      Core.AbsValue { loc; value = { of_type = Sem_ty.TUnknown; repr = RTypeIdent name }}
  
  | Parsed.EGrouped inner ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RGrouped (elaborate_expr inner) 
      }}
  
  | Parsed.EArray elems ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RArray (List.map elaborate_expr elems) 
      }}
  
  | Parsed.ETuple elems ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RTuple (List.map elaborate_expr elems) 
      }}
  
  | Parsed.ERange (e1, e2, inclusive) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RRange (elaborate_expr e1, elaborate_expr e2, inclusive) 
      }}
  
  | Parsed.ELambda (params, ret_ty, body) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RLambda (
          List.map elaborate_param params,
          Option.map elaborate_type_expr ret_ty,
          elaborate_expr body
        )
      }}
  
  | Parsed.EIf (cond, then_e, else_e) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RIf (elaborate_expr cond, elaborate_expr then_e, elaborate_expr else_e) 
      }}
  
  | Parsed.EMatch (scrutinee, arms) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RMatch (elaborate_expr scrutinee, List.map elaborate_match_arm arms) 
      }}
  
  | Parsed.EUnop (op, operand) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RUnop (op, elaborate_expr operand) 
      }}
  
  | Parsed.EBinop (lhs, op, rhs) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RBinop (elaborate_expr lhs, op, elaborate_expr rhs) 
      }}
  
  | Parsed.EAssign (lhs, op, rhs) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RAssign (elaborate_expr lhs, op, elaborate_expr rhs) 
      }}
  
  | Parsed.ECall (fn, args) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RCall (elaborate_expr fn, List.map elaborate_expr args) 
      }}
  
  | Parsed.EMemberAccess (obj, field) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RMemberAccess (elaborate_expr obj, field) 
      }}
  
  | Parsed.ESubscript (arr, idx) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RSubscript (elaborate_expr arr, elaborate_expr idx) 
      }}
  
  | Parsed.EUnitLiteral (value_expr, unit_name) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RUnitLiteral (elaborate_expr value_expr, unit_name) 
      }}
  
  | Parsed.EStringInterpolation parts ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RStringInterpolation (List.map elaborate_string_part parts) 
      }}
  
  | Parsed.ECast (inner, ty) ->
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RCast (elaborate_expr inner, elaborate_type_expr ty) 
      }}
  
  | Parsed.EStructInit (base, fields) ->
      let elaborate_fi (fi : Parsed.field_init) : Core.field_init =
        { Core.fi_name = fi.fi_name; Core.fi_value = elaborate_expr fi.fi_value }
      in
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RStructInit (elaborate_expr base, List.map elaborate_fi fields) 
      }}

  | Parsed.ELocalAbst (name, ty_opt, value, body) ->
      let ty' = Option.map elaborate_type_expr ty_opt in
      Core.AbsValue { loc; value = { 
        of_type = Sem_ty.TUnknown; 
        repr = RLocalAbst (name, ty', elaborate_expr value, elaborate_expr body) 
      }}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Contract Conversion                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_contract (c : Parsed.contract) : Core.contract =
  match c with
  | Parsed.Requires (is_rt, e, msg) -> Core.Requires (is_rt, elaborate_expr e, msg)
  | Parsed.Ensures (is_rt, e, msg) -> Core.Ensures (is_rt, elaborate_expr e, msg)
  | Parsed.Invariant (is_rt, e, msg) -> Core.Invariant (is_rt, elaborate_expr e, msg)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Attribute Conversion                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_attribute (attr : Parsed.attribute) : Core.attribute =
  { Core.attr_name = attr.attr_name;
    Core.attr_args = List.map elaborate_expr attr.attr_args }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Field Conversion                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_field_init (fi : Parsed.field_init) : Core.field_init =
  { Core.fi_name = fi.fi_name;
    Core.fi_value = elaborate_expr fi.fi_value }

let elaborate_field_decl (fd : Parsed.field_decl) : Core.field_decl =
  { Core.fd_name = fd.fd_name;
    Core.fd_type = elaborate_type_expr fd.fd_type;
    Core.fd_doc = fd.fd_doc }

let elaborate_struct_init = List.map elaborate_field_init
let elaborate_struct_body = List.map elaborate_field_decl

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Bidirectional Transform                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_bidir (bt : Parsed.bidirectional_transform) : Core.bidir_transform =
  { Core.bt_forward = elaborate_expr bt.bt_forward;
    Core.bt_backward = elaborate_expr bt.bt_backward }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Variant Conversion                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_variant (v : Parsed.variant) : Core.variant =
  { Core.var_name = v.var_name;
    Core.var_types = List.map elaborate_type_expr v.var_types;
    Core.var_doc = v.var_doc }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Body Conversion                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_type_body (tb : Parsed.type_body) : Core.type_body =
  match tb with
  | Parsed.TBodySum variants -> Core.TBodySum (List.map elaborate_variant variants)
  | Parsed.TBodyProduct body -> Core.TBodyProduct (elaborate_struct_body body)
  | Parsed.TBodyAlias ty -> Core.TBodyAlias (elaborate_type_expr ty)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statement Elaboration                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec elaborate_stmt (s : Parsed.stmt) : Core.stmt =
  let desc = match s.value with
    | Parsed.SBind (pat, ty_opt, rhs) ->
        Core.SBind {
          bind_pattern = elaborate_pattern pat;
          bind_declared_type = Option.map elaborate_type_expr ty_opt;
          bind_rhs = elaborate_expr rhs;
          bind_modifiers = [];
          bind_visibility = Public;
          bind_contracts = [];
          bind_doc = None;
          bind_attributes = [];
          bind_loc = s.loc;
        }
    | Parsed.SReturn e_opt ->
        Core.SReturn (Option.map elaborate_expr e_opt)
    | Parsed.SBreak -> Core.SBreak
    | Parsed.SEnd -> Core.SEnd
    | Parsed.SContinue -> Core.SContinue
    | Parsed.SExpr e -> Core.SExpr (elaborate_expr e)
    | Parsed.SLoop { loop_condition; loop_body } ->
        Core.SLoop { 
          condition = elaborate_expr loop_condition; 
          body = elaborate_block loop_body 
        }
    | Parsed.SWhile (cond, body) ->
        Core.SWhile (elaborate_expr cond, elaborate_block body)
    | Parsed.SFor (pat, iter, body) ->
        Core.SFor (elaborate_pattern pat, elaborate_expr iter, elaborate_block body)
    | Parsed.SIf (cond, then_block, else_block_opt) ->
        Core.SIf (
          elaborate_expr cond,
          elaborate_block then_block,
          Option.map elaborate_block else_block_opt
        )
  in
  { loc = s.loc; value = desc }

and elaborate_block (b : Parsed.block) : Core.block =
  List.map elaborate_line_item b

and elaborate_line_item (li : Parsed.line_item) : Core.line_item =
  match li with
  | Parsed.LineAbstraction a -> Core.LineAbstraction (elaborate_abstraction_decl a)
  | Parsed.LineStmt s -> Core.LineStmt (elaborate_stmt s)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Abstraction RHS Elaboration                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and elaborate_abstraction_rhs (rhs : Parsed.abstraction_rhs) : Core.abstraction_rhs =
  match rhs with
  | Parsed.AbstType ta ->
      Core.CAbstType {
        ty = elaborate_type_expr ta.ta_type;
        init = Option.map elaborate_struct_init ta.ta_init;
        contracts = List.map elaborate_contract ta.ta_contracts;
        value = Option.map elaborate_expr ta.ta_value;
      }
  | Parsed.AbstLambda la ->
      Core.CAbstLambda {
        params = List.map elaborate_param la.la_params;
        ret_ty = Option.map elaborate_type_expr la.la_return_type;
        body = elaborate_expr la.la_body;
        contracts = List.map elaborate_contract la.la_contracts;
        hints = la.la_hints;
      }
  | Parsed.AbstFunction fa ->
      Core.CAbstFunction {
        params = List.map elaborate_param fa.fa_params;
        ret_ty = Option.map elaborate_type_expr fa.fa_return_type;
        contracts = List.map elaborate_contract fa.fa_contracts;
        hints = fa.fa_hints;
        body = elaborate_block fa.fa_body;
      }
  | Parsed.AbstTypeDef body ->
      Core.CAbstTypeDef (elaborate_struct_body body)
  | Parsed.AbstBidirectional (ty1, ty2, bt) ->
      Core.CAbstBidirectional (
        elaborate_type_expr ty1,
        elaborate_type_expr ty2,
        elaborate_bidir bt
      )
  | Parsed.AbstExternalFn ext ->
      Core.CAbstExternalFn {
        params = List.map elaborate_param ext.ext_params;
        ret_ty = Option.map elaborate_type_expr ext.ext_return_type;
      }
  | Parsed.AbstModule path ->
      Core.CAbstModule path
  | Parsed.AbstZigModule path ->
      Core.CAbstZigModule path
  | Parsed.AbstExpr e ->
      Core.CAbstExpr (elaborate_expr e)
  | Parsed.AbstSet sa ->
      (* Elaborate Set abstraction *)
      let core_mod = match sa.sa_modifier with
        | Parsed.SetClosed -> Core.CSetClosed
        | Parsed.SetOpen -> Core.CSetOpen
      in
      let core_absorb = match sa.sa_absorption with
        | Parsed.AbsorbConstructor -> Core.CAbsorbConstructor
        | Parsed.AbsorbValue -> Core.CAbsorbValue
        | Parsed.AbsorbNone -> Core.CAbsorbNone
      in
      let core_elems = List.map elaborate_set_element sa.sa_elements in
      Core.CAbstSet {
        csa_element_type = elaborate_type_expr sa.sa_element_type;
        csa_modifier = core_mod;
        csa_absorption = core_absorb;
        csa_elements = core_elems;
      }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Abstraction Declaration Elaboration                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Elaborate abstraction declaration - name stays in binder, not in RHS *)
and elaborate_abstraction_decl (a : Parsed.abstraction_decl) : Core.abstraction_decl =
  let ad = a.value in
  { Core.abst_name = ad.abst_name;
    Core.abst_visibility = ad.abst_visibility;
    Core.abst_modifiers = ad.abst_modifiers;
    Core.abst_implements = List.map elaborate_type_expr ad.abst_implements;
    Core.abst_doc = ad.abst_doc;
    Core.abst_attributes = List.map elaborate_attribute ad.abst_attributes;
    Core.abst_rhs = elaborate_abstraction_rhs ad.abst_rhs;
    Core.abst_is_external = ad.abst_is_external;
    Core.abst_external_path = ad.abst_external_path;
    Core.abst_loc = a.loc }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Declaration Elaboration                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_type_decl (td : Parsed.type_decl) : Core.type_decl =
  let d = td.value in
  { Core.td_name = d.td_name;
    Core.td_visibility = d.td_visibility;
    Core.td_params = List.map elaborate_type_param d.td_params;
    Core.td_doc = d.td_doc;
    Core.td_attributes = List.map elaborate_attribute d.td_attributes;
    Core.td_body = elaborate_type_body d.td_body;
    Core.td_loc = td.loc }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Import Declaration Elaboration                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_import_item (ii : Parsed.import_item) : Core.import_item =
  match ii with
  | Parsed.ImportName n -> Core.ImportName n
  | Parsed.ImportAlias (a, b) -> Core.ImportAlias (a, b)

let elaborate_import_kind (ik : Parsed.import_kind) : Core.import_kind =
  match ik with
  | Parsed.ImpModule (name, path) -> Core.ImpModule (name, path)
  | Parsed.ImpFrom (path, fn) -> Core.ImpFrom (path, fn)

let elaborate_import_decl (id : Parsed.import_decl) : Core.import_decl =
  { Core.imp_kind = elaborate_import_kind id.imp_kind;
    Core.imp_items = Option.map (List.map elaborate_import_item) id.imp_items }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Top-Level Item Elaboration                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let elaborate_top_level (item : Parsed.top_level_item) : Core.top_level_item =
  match item with
  | Parsed.TopImport id -> 
      Core.TopImport (elaborate_import_decl id)
  | Parsed.TopExport names -> 
      Core.TopExport names
  | Parsed.TopAbstraction (doc_opt, ad) -> 
      Core.TopAbstraction (doc_opt, elaborate_abstraction_decl ad)
  | Parsed.TopType (doc_opt, td) -> 
      Core.TopType (doc_opt, elaborate_type_decl td)
  | Parsed.TopStmt s -> 
      Core.TopStmt (elaborate_stmt s)
  | Parsed.TopBind (pat, ty_opt, rhs) ->
      Core.TopBind {
        bind_pattern = elaborate_pattern pat;
        bind_declared_type = Option.map elaborate_type_expr ty_opt;
        bind_rhs = elaborate_expr rhs;
        bind_modifiers = [];
        bind_visibility = Public;
        bind_contracts = [];
        bind_doc = None;
        bind_attributes = [];
        bind_loc = Parsed.dummy_loc;  (* TopBind doesn't have its own loc in Parsed *)
      }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Program Elaboration - Main Entry Point                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Elaborate a parsed program to Core IR *)
let elaborate_program (prog : Parsed.program) : Core.program =
  List.map elaborate_top_level prog
