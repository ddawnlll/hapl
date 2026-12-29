(* lib/parser/parser.mly *)
(* Menhir grammar for HAPL *)

%{
  open Ast

  (* Counter for generating unique bind conversion function names *)
  let bind_convert_counter = ref 0
  let next_bind_convert_name () =
    let id = !bind_convert_counter in
    bind_convert_counter := id + 1;
    "_bind_convert_" ^ string_of_int id

  let mk_loc startpos endpos =
    { start_line = startpos.Lexing.pos_lnum;
      start_col = startpos.Lexing.pos_cnum - startpos.Lexing.pos_bol;
      end_line = endpos.Lexing.pos_lnum;
      end_col = endpos.Lexing.pos_cnum - endpos.Lexing.pos_bol;
      source_file = Some startpos.Lexing.pos_fname; }

  let loc startpos endpos value = 
    { loc = mk_loc startpos endpos; value }

  let mk_expr desc startpos endpos =
    Ast.mk_expr desc (mk_loc startpos endpos)

  let mk_type desc startpos endpos =
    loc startpos endpos desc

  let mk_type_with_loc desc loc =
    { loc; value = desc }

  let get_type_desc_from_ident name =
    match name with
      (* Standard Integers -> isize/usize *)
      | "Int" -> TyInt 
      | "UInt" -> TyUInt
      (* Fixed-width Signed *)
      | "Int8" -> TyInt8 | "Int16" -> TyInt16 | "Int32" -> TyInt32 | "Int64" -> TyInt64 | "Int128" -> TyInt128
      (* Fixed-width Unsigned *)
      | "UInt8" -> TyUInt8 | "UInt16" -> TyUInt16 | "UInt32" -> TyUInt32 | "UInt64" -> TyUInt64 | "UInt128" -> TyUInt128
      (* Special Types *)
      | "Bit" -> TyBit
      | "UnitInt" -> TyUnitInt
      | "ImpossibleInt" -> TyImpossibleInt
      | "ConstInt" | "MetaInt" | "LiteralInt" -> TyComptimeInt
      (* Floats *)
      | "Float" -> TyFloat
      (* Primitive Types *)
      | "String" -> TyString 
      | "Bool" -> TyBool
      | "Any" -> TyAny
      | "Unit" -> TyUnit
      | _ -> TyIdent name

  let mk_type_from_ident name startpos endpos =
    mk_type (get_type_desc_from_ident name) startpos endpos

  let rec expr_to_type (e : Ast.expr) : Ast.type_expr option =
    match e.expr_desc with
    | ETypeIdent name | EIdent name -> 
        Some (mk_type_with_loc (get_type_desc_from_ident name) e.expr_loc)
    | EMemberAccess (obj, field) ->
        (match expr_to_type obj with
         | Some { value = TyIdent name; _ } ->
             Some (mk_type_with_loc (TyIdent (name ^ "." ^ field)) e.expr_loc)
         | _ -> None)
    | ETuple es ->
        let rec map_types acc = function
          | [] -> Some (List.rev acc)
          | h :: t -> 
              (match expr_to_type h with
               | Some ty -> map_types (ty :: acc) t
               | None -> None)
        in
        (match map_types [] es with
         | Some ts -> Some (mk_type_with_loc (TyTuple ts) e.expr_loc)
         | None -> None)
    | EGrouped e_inner -> expr_to_type e_inner
    | ECall (target, args) ->
        (match expr_to_type target with
         | Some target_ty ->
             let rec map_types acc = function
               | [] -> Some (List.rev acc)
               | h :: t -> (match expr_to_type h with Some ty -> map_types (ty::acc) t | None -> None)
             in
             (match map_types [] args with
              | Some arg_tys -> Some (mk_type_with_loc (TyGeneric (target_ty, arg_tys)) e.expr_loc)
              | None -> None)
         | None -> None)
    | ESubscript (target, idx) ->
        (match expr_to_type target, expr_to_type idx with
         | Some target_ty, Some idx_ty ->
             Some (mk_type_with_loc (TyGeneric (target_ty, [idx_ty])) e.expr_loc)
         | _ -> None)
    | _ -> None

  let extract_set_info ty =
    match ty.value with
    | TySet (elem, modif) -> (elem, modif)
    | _ -> (ty, SetClosed)
  (* Helper to extract value from abstraction declaration *)
  let get_value_from_decl (decl : Ast.abstraction_decl) : (string * Ast.type_expr option * Ast.expr) option =
    let name = decl.value.abst_name in
    match decl.value.abst_rhs with
    | AbstType { ta_type = ty; ta_value = Some v; _ } -> Some (name, Some ty, v)
    | AbstType { ta_type = ty; ta_value = None; _ } -> 
        (* Default value Unit if distinct *)
        Some (name, Some ty, Ast.mk_expr (ELiteral LitUnit) decl.loc) 
    | AbstLambda { la_body = body; la_return_type = ret; _ } -> Some (name, ret, body)
    | AbstExpr e -> Some (name, None, e)
    | _ -> None

  let rec stmt_to_expr (s : Ast.stmt) : Ast.expr =
    match s.value with
    | SExpr e -> e
    | SReturn (Some e) -> e
    | SReturn None -> Ast.mk_expr (ELiteral LitUnit) s.loc
    | SIf (cond, then_block, else_block_opt) ->
        let then_expr = block_to_expr then_block s.loc in
        let else_expr = match else_block_opt with
          | Some else_block -> block_to_expr else_block s.loc
          | None -> Ast.mk_expr (ELiteral LitUnit) s.loc
        in
        Ast.mk_expr (EIf (cond, then_expr, else_expr)) s.loc
    | _ -> Ast.mk_expr (ELiteral LitUnit) s.loc (* Loop statements return Unit *)

  and block_to_expr (items : Ast.line_item list) (default_loc : Ast.loc) : Ast.expr =
    match items with
    | [] -> Ast.mk_expr (ELiteral LitUnit) default_loc
    | LineStmt { value = SReturn (Some e); _ } :: [] -> e
    | LineStmt { value = SExpr e; _ } :: [] -> e
    (* Last statement is an If statement - convert to If expression to preserve return value *)
    | LineStmt ({ value = SIf _; loc = _ } as s) :: [] -> stmt_to_expr s
    | LineAbstraction decl :: rest ->
         (match get_value_from_decl decl with
          | Some (name, ty, value) ->
              let body = block_to_expr rest default_loc in
              (* Use decl.loc covering the abstraction declaration *)
              Ast.mk_expr (ELocalAbst (name, ty, value, body)) decl.loc
          | None -> block_to_expr rest default_loc)
    | LineStmt ({ value = SBind (pat, ty, value); _ } as s) :: rest ->
         (* Handle 'bind x = ...' or 'let x = ...' *)
         let name = (match pat.value with
           | PatIdent n -> n
           | PatConstructor (n, [], _) -> n
           | _ -> "_") (* Complex patterns not supported in expr blocks yet *)
         in
         let body = block_to_expr rest default_loc in
         Ast.mk_expr (ELocalAbst (name, ty, value, body)) s.loc
    | LineStmt s :: rest ->
         let body = block_to_expr rest default_loc in
         let dummy_val = stmt_to_expr s in
         (* Use statement loc *)
         Ast.mk_expr (ELocalAbst ("_", None, dummy_val, body)) s.loc
%}

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Tokens                                                                      *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

(* Keywords *)
%token ABSTRACTION ABSTRACTS OF WHICH WITH BIND LAMBDA FUNCTION TYPE EXTERNAL
%token MATCH WHEN IF THEN ELSE FORALL
%token LOOP WHILE FOR IN BREAK CONTINUE RETURN RUNTIME END
%token ENSURES REQUIRES STATIC CONST VOLATILE
%token MODULE FROM USE PUB ZIG
%token SET SELF ABSORBS CLOSED OPEN CONSTRUCTOR VALUE

(* Literals *)
%token <int> INT
%token <float> FLOAT
%token <string> STRING
%token TRUE FALSE NULL

(* Identifiers *)
%token <string> IDENT
%token <string> TYPE_IDENT

(* Arithmetic operators *)
%token PLUS MINUS STAR SLASH PERCENT STARSTAR

(* Comparison operators *)
%token EQEQ NE LT LE GT GE

(* Logical operators *)
%token AND OR NOT

(* Bitwise operators *)
%token AMPERSAND CARET TILDE LSHIFT RSHIFT

(* Pipe operators *)
%token PIPE_RIGHT PIPE_LEFT
%token PIPE_PRESERVE PIPE_PRESERVE_LEFT
%token PIPE_ENHANCE PIPE_ENHANCE_LEFT
%token PIPE_CONVERT PIPE_CONVERT_LEFT
%token PIPE_MUTATE PIPE_MUTATE_LEFT
%token BIDIRECTIONAL
%token PIPE_STMT

(* ... *)

%type <unit> any_pipe


(* Assignment operators *)
%token EQ
%token PLUS_EQ MINUS_EQ STAR_EQ SLASH_EQ PERCENT_EQ
%token EQ_PLUS EQ_MINUS EQ_STAR EQ_SLASH EQ_PERCENT
%token AMPERSAND_EQ CARET_EQ TILDE_EQ LSHIFT_EQ RSHIFT_EQ PIPE_EQ

(* Delimiters *)
%token LPAREN RPAREN LBRACKET RBRACKET LBRACE RBRACE
%token COMMA SEMICOLON COLON PIPE DOT AT

(* Arrows *)
%token ARROW ARROW_LEFT FAT_ARROW

(* Special *)
%token UNDERSCORE NEWLINE EOF DOT_STAR

(* Documentation comments *)
%token <string> DOC_COMMENT


(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Precedence (lowest to highest)                                              *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

%nonassoc LOWEST
%nonassoc BLOCK_PIPE
%nonassoc BLOCK_BASE
%left PIPE PIPE_STMT  (* Give precedence to PIPE and PIPE_STMT *)
%right EQ PLUS_EQ MINUS_EQ STAR_EQ SLASH_EQ PERCENT_EQ EQ_PLUS EQ_MINUS EQ_STAR EQ_SLASH EQ_PERCENT
%nonassoc BIDIRECTIONAL
%left PIPE_RIGHT PIPE_LEFT PIPE_PRESERVE PIPE_PRESERVE_LEFT PIPE_ENHANCE PIPE_ENHANCE_LEFT PIPE_CONVERT PIPE_CONVERT_LEFT PIPE_MUTATE PIPE_MUTATE_LEFT
%left EQEQ NE
%left LT LE GT GE
%left LSHIFT RSHIFT
%left PLUS MINUS
%left STAR SLASH PERCENT
%right STARSTAR
%nonassoc UMINUS UPLUS NOT
%left AMPERSAND CARET TILDE AT
%nonassoc MATCH_PIPE

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Entry point                                                                 *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

%start <Ast.program> program
%start <Ast.expr> expr_only

%%

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Program structure                                                           *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

program:
  | items = list(top_level_item) EOF { items }
  ;

top_level_item:
  | DOC_COMMENT a = abstraction_decl
    { TopAbstraction (Some (unloc a).abst_name, a) }  (* Note: simplified - just passing name not doc *)
  | a = abstraction_decl
    { TopAbstraction (None, a) }
  | PUB a = abstraction_decl
    { TopAbstraction (None, a) }
  | DOC_COMMENT t = type_decl
    { TopType (Some (unloc t).td_name, t) }  (* Note: simplified *)
  | t = type_decl
    { TopType (None, t) }
  | BIND ABSTRACTION ty1 = type_expr BIDIRECTIONAL ty2 = type_expr WHICH body = bidir_transform
    { let ad = mk_abstraction (next_bind_convert_name ()) (AbstBidirectional (ty1, ty2, body)) in
      TopAbstraction (None, loc $startpos $endpos ad) }
  | BIND ABSTRACTION _ty1 = type_union ARROW ty2 = type_term WHICH body = expr
    { (* Handle unidirectional conversion binding as a special abstraction *)
      let params, ret, real_body_expr = match body.expr_desc with
        | ELambda (p, r, b) -> (p, r, b)
        | _ -> ([], Some ty2, body)
      in
      let ret_ty = match ret with Some r -> Some r | None -> Some ty2 in
      let la = { la_params = params; la_return_type = ret_ty; la_body = real_body_expr; 
                 la_contracts = []; la_hints = [] } in
      let ad = mk_abstraction (next_bind_convert_name ()) (AbstLambda la) in
      TopAbstraction (None, loc $startpos $endpos ad) }
  | BIND ABSTRACTION _ty1 = type_union ARROW ty2 = type_term OF body = expr
    { (* Handle unidirectional conversion binding with OF keyword *)
      let la = { la_params = []; la_return_type = Some ty2; la_body = body; 
                 la_contracts = []; la_hints = [] } in
      let ad = mk_abstraction (next_bind_convert_name ()) (AbstLambda la) in
      TopAbstraction (None, loc $startpos $endpos ad) }
  | BIND p = pattern ty = option(preceded(COLON, type_expr)) EQ e = expr
    { TopBind (p, ty, e) }
  | s = stmt
    { TopStmt s }
  | FROM path = STRING USE fn = IDENT
    { TopImport { imp_kind = ImpFrom (path, fn); imp_items = None } }
  ;

any_pipe:
  | PIPE { () }
  | PIPE_STMT { () }
  ;

extended_pipe:
  | any_pipe { () }
  | PIPE_RIGHT { () } | PIPE_LEFT { () }
  | PIPE_ENHANCE { () } | PIPE_ENHANCE_LEFT { () }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Abstraction declarations                                                    *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

modifier:
  | STATIC { Static }
  | CONST { Const }
  ;

(* Helper: accept both lowercase and uppercase identifiers *)
any_ident:
  | name = IDENT { name }
  | name = TYPE_IDENT { name }

  | CONSTRUCTOR { "constructor" }
  ;

(* Optional path for external declarations: external "std.mem" abstraction ... *)
external_path:
  | s = STRING { Some s }
  | (* empty *) { None }
  ;

abstraction_decl:
  (* Regular abstraction *)
  | ABSTRACTION name = any_ident OF mods = list(modifier) rhs = abstraction_rhs
    { loc $startpos $endpos { abst_name = name; abst_rhs = rhs; abst_visibility = Public; 
      abst_modifiers = mods; abst_implements = []; abst_doc = None; abst_attributes = [];
      abst_is_external = false; abst_external_path = None } }
  (* External abstraction with optional path - uses external_abstraction_rhs *)
  | EXTERNAL path = external_path ABSTRACTION name = any_ident OF mods = list(modifier) rhs = external_abstraction_rhs
    { loc $startpos $endpos { abst_name = name; abst_rhs = rhs; abst_visibility = Public;
      abst_modifiers = mods; abst_implements = []; abst_doc = None; abst_attributes = [];
      abst_is_external = true; abst_external_path = path } }
  ;

(* Regular abstraction RHS - requires implementation/body *)
abstraction_rhs:
  | ty1 = type_expr_no_pipe BIDIRECTIONAL ty2 = type_expr WHICH body = bidir_transform
    { AbstBidirectional (ty1, ty2, body) }
  (* Expression-based abstraction: Math.add(10, 5) or Mod.func(...) *)
  | obj = TYPE_IDENT DOT member = any_ident LPAREN args = separated_list(COMMA, expr) RPAREN
    { let obj_expr = mk_expr (ETypeIdent obj) $startpos(obj) $endpos(obj) in
      let access_expr = mk_expr (EMemberAccess (obj_expr, member)) $startpos(obj) $endpos(member) in
      let call_expr = mk_expr (ECall (access_expr, args)) $startpos $endpos in
      AbstExpr call_expr }
  (* Expression-based abstraction: Math.value (just member access, no call) *)
  | obj = TYPE_IDENT DOT member = any_ident
    { let obj_expr = mk_expr (ETypeIdent obj) $startpos(obj) $endpos(obj) in
      let access_expr = mk_expr (EMemberAccess (obj_expr, member)) $startpos $endpos in
      AbstExpr access_expr }
  (* Unified Set/Type Abstraction *)
  | ty = type_expr_no_pipe suffix = type_or_set_suffix 
    { suffix ty }
  (* Explicit Lambda/Function as abstraction body (bypassing strict type check) *)
  | l = lambda_abstraction
    { let e = mk_expr (ELambda (l.la_params, l.la_return_type, l.la_body)) $startpos $endpos in
      AbstExpr e }
  | f = function_abstraction
    { let e_body = block_to_expr f.fa_body (mk_loc $endpos $endpos) in
      let e = mk_expr (ELambda (f.fa_params, f.fa_return_type, e_body)) $startpos $endpos in
      AbstExpr e }
  (* Module import: abstraction X of Module from "path" *)
  | MODULE FROM path = STRING
    { AbstModule path }
  (* Zig module import: abstraction X of Module Zig from "path" *)
  | MODULE ZIG FROM path = STRING
    { AbstZigModule path }
  ;

type_or_set_suffix:
  (* Set Syntax: WHICH ABSORBS ... *)
  | WHICH ABSORBS rule = absorption_rule 
    elements = set_elements_head
    { fun ty -> let (elem, modif) = extract_set_info ty in 
      AbstSet { sa_element_type = elem; sa_modifier = modif; sa_absorption = rule; sa_elements = elements } }
  
  (* Set Syntax: ABSORBS ... *)
  | ABSORBS rule = absorption_rule 
    elements = set_elements_head
    { fun ty -> let (elem, modif) = extract_set_info ty in 
      AbstSet { sa_element_type = elem; sa_modifier = modif; sa_absorption = rule; sa_elements = elements } }
      
  (* Set Syntax: PIPE elements ... (implies set) *)
  (* Consumes before PIPE to handle multi-line *)
  | elements = set_elements_head
    { fun ty -> let (elem, modif) = extract_set_info ty in 
      AbstSet { sa_element_type = elem; sa_modifier = modif; sa_absorption = AbsorbNone; sa_elements = elements } }

  (* Type Syntax: init/value/contracts/eq *)
  | init = init_or_value 
    contracts = list(contract) 
    eq_val = option(preceded(EQ, expr))
    { fun ty -> 
       let (init_v, val1) = init in
       let value = match val1, eq_val with
         | Some v, _ -> Some v
         | None, Some v -> Some v
         | None, None -> None
       in
       AbstType { ta_type = ty; ta_init = init_v; ta_contracts = contracts; ta_value = value } 
    }

(* External abstraction RHS - signature only, no body *)

(* set_modifier and set_rules removed in favor of inlined logic in type_or_set_suffix *)

absorption_rule:
  | CONSTRUCTOR { AbsorbConstructor }
  | name = IDENT { if name = "value" then AbsorbValue else failwith "Expected 'value'" }

set_elements_head:
  | any_pipe body = set_element_body tail = set_elements_tail { body :: tail }
  ;

set_elements_tail:
  | any_pipe body = set_element_body tail = set_elements_tail { body :: tail }
  | (* empty *) { [] }
  ;

set_element_body:
  | name = any_ident ty_opt = option(preceded(OF, type_expr_no_pipe)) val_opt = option(preceded(WHICH, expr))
    { 
      { se_name = name; se_type = ty_opt; se_value = val_opt } 
    }
  (* Backward compatibility for | name which expr *)
  | name = any_ident WHICH e = expr
    {
      match expr_to_type e with
      | Some t -> { se_name = name; se_type = Some t; se_value = None }
      | None -> { se_name = name; se_type = None; se_value = Some e }
    }
  ;

set_element: (* Kept for reference or other uses if any *)
  | PIPE body = set_element_body { body }
  ;
external_abstraction_rhs:
  | FUNCTION params = function_params ret = option(preceded(ARROW, type_expr))
    { AbstExternalFn { ext_params = params; ext_return_type = ret } }
  | TYPE WHICH _impls = option(implements_clause) body = struct_body
    { AbstTypeDef body }  (* External type definition *)
  | STATIC CONST ty = type_expr
    { AbstType { ta_type = ty; ta_init = None; ta_contracts = []; ta_value = None } }
  | ty = type_expr
    { AbstType { ta_type = ty; ta_init = None; ta_contracts = []; ta_value = None } }
  ;


bidir_transform:
  | any_pipe ARROW COLON e1 = expr any_pipe ARROW_LEFT COLON e2 = expr
    { { bt_forward = e1; bt_backward = e2 } }
  | any_pipe ARROW EQ e1 = expr any_pipe ARROW_LEFT EQ e2 = expr
    { { bt_forward = e1; bt_backward = e2 } }
  ;

implements_clause:
  | ABSTRACTS ifaces = separated_nonempty_list(COMMA, TYPE_IDENT) { ifaces }
  ;

(* type_abstraction removed (integrated into type_or_set_suffix) *)


init_or_value:
  | (* Empty *) { (None, None) }
  | WHICH fields = struct_init { (Some fields, None) }
  | WHICH e = expr { (None, Some e) }




struct_init:
  | any_pipe f = field_init fs = rest_fields { f :: fs }
  | any_pipe f = field_init fs = rest_fields { f :: fs }
  ;

rest_fields:
  | any_pipe f = field_init fs = rest_fields { f :: fs }
  | any_pipe f = field_init fs = rest_fields { f :: fs }
  | { [] }
  ;

field_init:
  | name = any_ident COLON value = expr { { fi_name = name; fi_value = value } }
  | name = any_ident OF value = expr { { fi_name = name; fi_value = value } }
  ;

lambda_abstraction:
  (* lambda params -> ret: body *)
  | LAMBDA params = lambda_params ret = option(preceded(ARROW, type_expr)) 
    contracts = list(contract) COLON body = expr_or_block
    { { la_params = params; la_return_type = ret; la_body = body; la_contracts = contracts; la_hints = [] } }
  ;

function_abstraction:
  | FUNCTION params = function_params ret = option(preceded(ARROW, type_expr))
    contracts = list(contract) COLON body = block
    { { fa_params = params; fa_return_type = ret; fa_contracts = contracts; fa_hints = []; fa_body = body } }
  | FUNCTION params = function_params ret = option(preceded(ARROW, type_expr))
    contracts = list(contract) body = block
    { { fa_params = params; fa_return_type = ret; fa_contracts = contracts; fa_hints = []; fa_body = body } }
  ;

function_params:
  | params = separated_list(COMMA, param) { params }
  | LPAREN params = separated_list(COMMA, param) RPAREN { params }
  ;

param_list:
  | LPAREN params = separated_list(COMMA, param) RPAREN { params }
  ;

param:
  | name = IDENT COLON ty = type_expr { { param_name = name; param_type = Some ty; param_default = None } }
  | name = IDENT OF ty = type_union { { param_name = name; param_type = Some ty; param_default = None } }
  | name = IDENT OF LPAREN ty = type_expr RPAREN { { param_name = name; param_type = Some ty; param_default = None } }
  | name = IDENT { { param_name = name; param_type = None; param_default = None } }
  ;

contract:
  | REQUIRES e = expr { mk_requires ~is_runtime:false e }
  | RUNTIME REQUIRES e = expr { mk_requires ~is_runtime:true e }
  | ENSURES e = expr { mk_ensures ~is_runtime:false e }
  | RUNTIME ENSURES e = expr { mk_ensures ~is_runtime:true e }
  ;

struct_body:
  | fields = list(preceded(any_pipe, field_decl)) { fields }
  ;

field_decl:
  | name = IDENT COLON ty = type_expr { { fd_name = name; fd_type = ty; fd_doc = None } }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Type declarations                                                           *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

type_decl:
  | TYPE name = TYPE_IDENT params = option(type_params) EQ body = type_body
    { loc $startpos $endpos 
        { td_name = name; 
          td_params = Option.value params ~default:[]; 
          td_body = body;
          td_visibility = Public;
          td_doc = None;
          td_attributes = [] } }
  ;

type_params:
  | LBRACKET vars = separated_nonempty_list(COMMA, TYPE_IDENT) RBRACKET 
    { List.map (fun name -> { tp_name = name; tp_constraints = [] }) vars }
  ;

type_body:
  | variants = separated_nonempty_list(extended_pipe, variant) { TBodySum variants }
  | WHICH body = struct_body { TBodyProduct body }
  | ty = type_expr { TBodyAlias ty }
  ;

variant:
  | name = TYPE_IDENT { { var_name = name; var_types = []; var_doc = None } }
  | name = TYPE_IDENT LPAREN types = separated_list(COMMA, type_expr) RPAREN
    { { var_name = name; var_types = types; var_doc = None } }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Type expressions                                                            *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

type_expr:
  | t = type_pipe { t }
  ;

type_pipe:
  | t = type_arrow PIPE_RIGHT fn = expr { loc $startpos $endpos (TyPipe (t, fn)) }
  | t = type_arrow { t }
  ;

type_expr_no_pipe:
  | t = type_arrow_no_pipe { t }
  ;

type_arrow_no_pipe:
  | t1 = type_term ARROW t2 = type_arrow_no_pipe 
    { loc $startpos $endpos (TyArrow (t1, t2)) }
  | t = type_term { t }
  ;

type_arrow:
  | t1 = type_union ARROW t2 = type_arrow 
    { loc $startpos $endpos (TyArrow (t1, t2)) }
  | t = type_union { t }
  ;

type_union:
  | ts = separated_nonempty_list(any_pipe, type_term) 
    { match ts with
      | [t] -> t
      | ts -> loc $startpos $endpos (TyUnion ts) }
  ;

type_term:
  | t = type_primary { t }
  | t = type_primary LBRACKET args = separated_nonempty_list(COMMA, type_expr) RBRACKET
    { loc $startpos $endpos (TyGeneric (t, args)) }
  ;

type_primary:
  (* Pointer types: *T or *volatile T *)
  | STAR VOLATILE t = type_primary
    { loc $startpos $endpos (TyPointer (t, true)) }
  | STAR t = type_primary
    { loc $startpos $endpos (TyPointer (t, false)) }
  (* Primitive types as identifiers *)
  | t = type_primary_ident { t }
  | FORALL vars = separated_nonempty_list(COMMA, TYPE_IDENT) DOT t = type_expr
    { loc $startpos $endpos (TyForall (List.map (fun name -> { tp_name = name; tp_constraints = [] }) vars, t)) }
  | LBRACKET t = type_expr RBRACKET
    { loc $startpos $endpos (TyList t) }
  | LBRACKET t = type_expr COLON size = expr RBRACKET
    { loc $startpos $endpos (TyArray (t, size)) }
  | AT name = TYPE_IDENT
    { loc $startpos $endpos (TySemanticType name) }
  | LPAREN t = type_expr RPAREN { t }
  | LPAREN t1 = type_expr COMMA t2 = type_expr ts = list(preceded(COMMA, type_expr)) RPAREN
    { loc $startpos $endpos (TyTuple (t1 :: t2 :: ts)) }
  | CONST t = type_primary { t } (* Allow const prefix, ignore for now/bind to type *)
  (* Set types: Set[T], closed Set[T], open Set[T] *)
  | SET LBRACKET t = type_expr RBRACKET
    { loc $startpos $endpos (TySet (t, SetClosed)) }
  | SET
    { loc $startpos $endpos (TySet (mk_type TyAny $startpos $endpos, SetClosed)) }
  | CLOSED SET LBRACKET t = type_expr RBRACKET
    { loc $startpos $endpos (TySet (t, SetClosed)) }
  | MATCH e = expr COLON arms = list(preceded(any_pipe, set_element_body))
    { loc $startpos $endpos (TyMatch (e, arms)) }
  | OPEN SET LBRACKET t = type_expr RBRACKET
    { loc $startpos $endpos (TySet (t, SetOpen)) }
  (* Self type reference *)
  | SELF DOT name = any_ident
    { loc $startpos $endpos (TySelfMember name) }
  | SELF
    { loc $startpos $endpos TySelf }
  ;

(* Helper for looking up type identifiers *)
(* We do this in the semantic action to avoid exploding the token list *)
type_primary_ident:
  | name = any_ident { mk_type_from_ident name $startpos $endpos }
  | i = INT { mk_type_from_ident (string_of_int i) $startpos $endpos }
  | s = STRING { mk_type_from_ident ("\"" ^ s ^ "\"") $startpos $endpos }
  | name = any_ident DOT sub = type_primary_ident 
    { let full_name = name ^ "." ^ (match sub.value with TyIdent n -> n | _ -> "") in
      mk_type (TyIdent full_name) $startpos $endpos }
;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Statements                                                                  *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

stmt:
  | BIND p = pattern ty = option(preceded(COLON, type_expr)) EQ e = expr
    { loc $startpos $endpos (SBind (p, ty, e)) }
  | RETURN e = option(expr) 
    { loc $startpos $endpos (SReturn e) }
  | BREAK { loc $startpos $endpos SBreak }
  | CONTINUE { loc $startpos $endpos SContinue }
  | END { loc $startpos $endpos SEnd }
  | LOOP cond = expr FUNCTION LPAREN RPAREN COLON body = block
    { loc $startpos $endpos (SLoop { loop_condition = cond; loop_body = body }) }
  | LOOP cond = expr FUNCTION option(COLON) body = block
    { loc $startpos $endpos (SLoop { loop_condition = cond; loop_body = body }) }
  | WHILE cond = expr option(COLON) body = block
    { loc $startpos $endpos (SWhile (cond, body)) }
  | FOR p = pattern IN e = expr option(COLON) body = block
    { loc $startpos $endpos (SFor (p, e, body)) }
  | IF cond = expr option(COLON) then_block = block
    else_block = option(preceded(ELSE, block))
    { loc $startpos $endpos (SIf (cond, then_block, else_block)) }
  | e = expr option(SEMICOLON)
    { loc $startpos $endpos (SExpr e) }
  ;

block:
  | items = nonempty_list(block_item) { items }
  | LBRACE items = nonempty_list(brace_block_item) RBRACE { items }
  ;

block_item:
  | any_pipe a = abstraction_decl { LineAbstraction a }
  | any_pipe s = stmt { LineStmt s }
  ;

brace_block_item:
  | a = abstraction_decl { LineAbstraction a }
  | s = stmt { LineStmt s }
  ;

function_block_item:
  | PIPE_STMT a = abstraction_decl { LineAbstraction a }
  | PIPE_STMT s = stmt { LineStmt s }
  ;

function_block:
  | items = nonempty_list(function_block_item) { items }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Expressions                                                                 *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

expr:
  | e = assignment_expr { e }
  ;

(* Helper for match arms to avoid consuming the next pipe *)
expr_no_pipe:
  | e = assignment_expr_no_pipe { e }
  ;

expr_only:
  | e = expr EOF { e }
  ;

assignment_expr:
  | e1 = bidirectional_expr op = assign_op e2 = assignment_expr
    { mk_expr (EAssign (e1, op, e2)) $startpos $endpos }
  | e = bidirectional_expr { e }
  ;

assignment_expr_no_pipe:
  | e1 = bidirectional_expr_no_pipe op = assign_op e2 = assignment_expr_no_pipe
    { mk_expr (EAssign (e1, op, e2)) $startpos $endpos }
  | e = bidirectional_expr_no_pipe { e }
  ;

%inline assign_op:
  | EQ { AssignSimple }
  | PLUS_EQ { AssignAdd } | MINUS_EQ { AssignSub }
  | STAR_EQ { AssignMul } | SLASH_EQ { AssignDiv }
  | PERCENT_EQ { AssignMod }
  | EQ_PLUS { AssignAddR } | EQ_MINUS { AssignSubR }
  | EQ_STAR { AssignMulR } | EQ_SLASH { AssignDivR }
  | EQ_PERCENT { AssignModR }
  ;

bidirectional_expr:
  | e = pipe_expr { e }
  ;

bidirectional_expr_no_pipe:
  | e = pipe_expr_no_pipe { e }
  ;

pipe_expr:
  | e1 = pipe_expr op = pipe_op e2 = logical_or_expr
    { mk_expr (EBinop (e1, op, e2)) $startpos $endpos }
  | e = logical_or_expr { e }
  ;

pipe_expr_no_pipe:
  | e1 = pipe_expr_no_pipe op = pipe_op e2 = logical_or_expr_no_pipe
    { mk_expr (EBinop (e1, op, e2)) $startpos $endpos }
  | e = logical_or_expr_no_pipe { e }
  ;

%inline pipe_op:
  | PIPE_RIGHT { OpPipeRight } | PIPE_LEFT { OpPipeLeft }
  | PIPE_PRESERVE { OpPipePreserve } | PIPE_PRESERVE_LEFT { OpPipePreserveLeft }
  | PIPE_ENHANCE { OpPipeEnhance } | PIPE_ENHANCE_LEFT { OpPipeEnhanceLeft }
  | PIPE_CONVERT { OpPipeConvert } | PIPE_CONVERT_LEFT { OpPipeConvertLeft }
  | PIPE_MUTATE { OpPipeMutate } | PIPE_MUTATE_LEFT { OpPipeMutateLeft }
  ;

logical_or_expr:
  | e1 = logical_or_expr OR e2 = logical_and_expr
    { mk_expr (EBinop (e1, OpOr, e2)) $startpos $endpos }
  | e = logical_and_expr { e }
  ;

logical_or_expr_no_pipe:
  | e1 = logical_or_expr_no_pipe OR e2 = logical_and_expr_no_pipe
    { mk_expr (EBinop (e1, OpOr, e2)) $startpos $endpos }
  | e = logical_and_expr_no_pipe { e }
  ;

logical_and_expr:
  | e1 = logical_and_expr AND e2 = bitwise_expr
    { mk_expr (EBinop (e1, OpAnd, e2)) $startpos $endpos }
  | e = bitwise_expr { e }
  ;

logical_and_expr_no_pipe:
  | e1 = logical_and_expr_no_pipe AND e2 = bitwise_expr_no_pipe
    { mk_expr (EBinop (e1, OpAnd, e2)) $startpos $endpos }
  | e = bitwise_expr_no_pipe { e }
  ;

bitwise_expr:
  | e1 = bitwise_expr AMPERSAND e2 = equality_expr
    { mk_expr (EBinop (e1, OpBitAnd, e2)) $startpos $endpos }
  | e1 = bitwise_expr CARET e2 = equality_expr
    { mk_expr (EBinop (e1, OpBitXor, e2)) $startpos $endpos }
  | e1 = bitwise_expr PIPE e2 = equality_expr
    { mk_expr (EBinop (e1, OpBitOr, e2)) $startpos $endpos }
  | e = equality_expr { e }
  ;

bitwise_expr_no_pipe:
  | e1 = bitwise_expr_no_pipe AMPERSAND e2 = equality_expr
    { mk_expr (EBinop (e1, OpBitAnd, e2)) $startpos $endpos }
  | e1 = bitwise_expr_no_pipe CARET e2 = equality_expr
    { mk_expr (EBinop (e1, OpBitXor, e2)) $startpos $endpos }
  | e = equality_expr { e }
  ;

equality_expr:
  | e1 = equality_expr EQEQ e2 = comparison_expr
    { mk_expr (EBinop (e1, OpEq, e2)) $startpos $endpos }
  | e1 = equality_expr NE e2 = comparison_expr
    { mk_expr (EBinop (e1, OpNe, e2)) $startpos $endpos }
  | e = comparison_expr { e }
  ;

comparison_expr:
  | e1 = comparison_expr LT e2 = shift_expr
    { mk_expr (EBinop (e1, OpLt, e2)) $startpos $endpos }
  | e1 = comparison_expr LE e2 = shift_expr
    { mk_expr (EBinop (e1, OpLe, e2)) $startpos $endpos }
  | e1 = comparison_expr GT e2 = shift_expr
    { mk_expr (EBinop (e1, OpGt, e2)) $startpos $endpos }
  | e1 = comparison_expr GE e2 = shift_expr
    { mk_expr (EBinop (e1, OpGe, e2)) $startpos $endpos }
  | e = shift_expr { e }
  ;

shift_expr:
  | e1 = shift_expr LSHIFT e2 = additive_expr
    { mk_expr (EBinop (e1, OpLShift, e2)) $startpos $endpos }
  | e1 = shift_expr RSHIFT e2 = additive_expr
    { mk_expr (EBinop (e1, OpRShift, e2)) $startpos $endpos }
  | e = additive_expr { e }
  ;

additive_expr:
  | e1 = additive_expr PLUS e2 = multiplicative_expr
    { mk_expr (EBinop (e1, OpAdd, e2)) $startpos $endpos }
  | e1 = additive_expr MINUS e2 = multiplicative_expr
    { mk_expr (EBinop (e1, OpSub, e2)) $startpos $endpos }
  | e = multiplicative_expr { e }
  ;

multiplicative_expr:
  | e1 = multiplicative_expr STAR e2 = exponent_expr
    { mk_expr (EBinop (e1, OpMul, e2)) $startpos $endpos }
  | e1 = multiplicative_expr SLASH e2 = exponent_expr
    { mk_expr (EBinop (e1, OpDiv, e2)) $startpos $endpos }
  | e1 = multiplicative_expr PERCENT e2 = exponent_expr
    { mk_expr (EBinop (e1, OpMod, e2)) $startpos $endpos }
  | e = exponent_expr { e }
  ;

exponent_expr:
  | e1 = unary_expr STARSTAR e2 = exponent_expr
    { mk_expr (EBinop (e1, OpPow, e2)) $startpos $endpos }
  | e = unary_expr { e }
  ;

unary_expr:
  | NOT e = unary_expr { mk_expr (EUnop (OpNot, e)) $startpos $endpos }
  | MINUS e = unary_expr %prec UMINUS { mk_expr (EUnop (OpNeg, e)) $startpos $endpos }
  | PLUS e = unary_expr %prec UPLUS { mk_expr (EUnop (OpPos, e)) $startpos $endpos }
  (* Array access @idx arr - must come before generic unary Index to resolve ambiguity via lookahead *)
  | AT idx = primary_expr arr = unary_expr { mk_expr (ESubscript (arr, idx)) $startpos $endpos }
  | AT e = unary_expr { mk_expr (EUnop (OpIndex, e)) $startpos $endpos }
  | e = postfix_expr { e }
  ;

postfix_expr:
  | e = postfix_expr LPAREN args = separated_list(COMMA, expr) RPAREN
    { mk_expr (ECall (e, args)) $startpos $endpos }
  | e = postfix_expr ARROW name = any_ident
    { mk_expr (EMemberAccess (e, name)) $startpos $endpos }
  | e = postfix_expr DOT name = any_ident
    { mk_expr (EMemberAccess (e, name)) $startpos $endpos }
  | e = postfix_expr DOT idx = INT
    { mk_expr (EMemberAccess (e, string_of_int idx)) $startpos $endpos }
  | e = postfix_expr LBRACKET idx = expr RBRACKET
    { mk_expr (ESubscript (e, idx)) $startpos $endpos }
  | e = postfix_expr PIPE_ENHANCE name = TYPE_IDENT
    { mk_expr (EUnitLiteral (e, name)) $startpos $endpos }
  | e = postfix_expr PIPE_ENHANCE ty = type_primary
    { mk_expr (ECast (e, ty)) $startpos $endpos }
  | e = postfix_expr WHICH fields = struct_init
    { mk_expr (EStructInit (e, fields)) $startpos $endpos }
  | e = postfix_expr DOT_STAR
    { mk_expr (EUnop (OpDeref, e)) $startpos $endpos }
  | e = primary_expr { e }
  ;

primary_expr:
  (* Array index access: (@0 arr) -> arr[0] - Moved to unary_expr to resolve LPAREN conflict *)
  | n = INT { mk_expr (ELiteral (LitInt n)) $startpos $endpos }
  | f = FLOAT { mk_expr (ELiteral (LitFloat f)) $startpos $endpos }
  | s = STRING { mk_expr (ELiteral (LitString s)) $startpos $endpos }
  | TRUE { mk_expr (ELiteral (LitBool true)) $startpos $endpos }
  | FALSE { mk_expr (ELiteral (LitBool false)) $startpos $endpos }
  | NULL { mk_expr (ELiteral LitNull) $startpos $endpos }
  | name = IDENT { mk_expr (EIdent name) $startpos $endpos }
  | name = TYPE_IDENT { mk_expr (ETypeIdent name) $startpos $endpos }
  | LPAREN RPAREN { mk_expr (ELiteral LitUnit) $startpos $endpos }
  | LPAREN COMMA RPAREN { mk_expr (ETuple []) $startpos $endpos }
  | LPAREN e = expr COMMA RPAREN { mk_expr (ETuple [e]) $startpos $endpos }
  | LPAREN es = separated_nonempty_list(COMMA, expr) RPAREN 
    { 
      match es with
      | [e] -> mk_expr (EGrouped e) $startpos $endpos
      | es -> mk_expr (ETuple es) $startpos $endpos
    }
  | LBRACKET es = separated_list(COMMA, expr) RBRACKET
    { mk_expr (EArray es) $startpos $endpos }
  | LAMBDA params = lambda_params ret = option(preceded(ARROW, type_expr)) COLON body = expr_or_block
    { mk_expr (ELambda (params, ret, body)) $startpos $endpos }
  | IF cond = expr THEN then_e = expr ELSE else_e = expr
    { mk_expr (EIf (cond, then_e, else_e)) $startpos $endpos }
  | MATCH e = expr option(COLON) arms = list(match_arm)
    { mk_expr (EMatch (e, arms)) $startpos $endpos }
  | MATCH e = expr WITH arms = list(match_arm)
    { mk_expr (EMatch (e, arms)) $startpos $endpos }
  (* Point-free match for piped input: x |> match with | ... *)
  | MATCH WITH arms = list(match_arm)
    { mk_expr (ELambda ([{ param_name = "_"; param_type = None; param_default = None }], None,
        mk_expr (EMatch (mk_expr (EIdent "_") $startpos $endpos, arms)) $startpos $endpos)) $startpos $endpos }
  (* Local abstraction handled via block_to_expr desugaring, not direct expression *)
  
  (* Function block expression *)
  | FUNCTION body = function_block
    { block_to_expr body (mk_loc $startpos $endpos) }
  | FUNCTION LPAREN body = function_block RPAREN
    { block_to_expr body (mk_loc $startpos $endpos) }
  | FUNCTION COLON body = function_block
    { block_to_expr body (mk_loc $startpos $endpos) }
  | FUNCTION params = function_params COLON body = function_block
    { 
      let body_expr = block_to_expr body (mk_loc $startpos $endpos) in
      mk_expr (ELambda (params, None, body_expr)) $startpos $endpos
    }
  | UNDERSCORE { mk_expr (EIdent "_") $startpos $endpos }
  ;

lambda_params:
  | LPAREN params = separated_list(COMMA, lambda_param) RPAREN { params }
  | params = separated_nonempty_list(COMMA, lambda_param) { params }
  ;

(* Lambda-specific param: uses OF syntax only, never COLON (which starts body) *)
lambda_param:
  | name = IDENT OF ty = type_union
    { { param_name = name; param_type = Some ty; param_default = None } }
  | name = IDENT OF LPAREN ty = type_expr RPAREN
    { { param_name = name; param_type = Some ty; param_default = None } }
  | name = IDENT
    { { param_name = name; param_type = None; param_default = None } }
  (* Parenthesized param form: (x of T) *)
  | LPAREN name = IDENT OF ty = type_union RPAREN
    { { param_name = name; param_type = Some ty; param_default = None } }
  | LPAREN name = IDENT RPAREN
    { { param_name = name; param_type = None; param_default = None } }
  ;

match_arm:
  | PIPE p = pattern guard = option(match_guard) ARROW e = expr_no_pipe
    { { arm_pattern = p; arm_guard = guard; arm_expr = e } }
  ;
  
expr_or_block:
  | e = expr { e }
  | b = block { block_to_expr b (mk_loc $startpos $endpos) }
  ;

match_guard:
  | WHEN e = expr { e }
  | IF e = expr { e }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Patterns                                                                    *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

pattern:
  | ps = separated_nonempty_list(PIPE, pattern_term)
    { match ps with
      | [p] -> p
      | ps -> loc $startpos $endpos (PatOr ps) }
  ;

pattern_term:
  | UNDERSCORE { loc $startpos $endpos PatWildcard }
  | name = IDENT { loc $startpos $endpos (PatIdent name) }
  | n = INT { loc $startpos $endpos (PatLiteral (LitInt n)) }
  | f = FLOAT { loc $startpos $endpos (PatLiteral (LitFloat f)) }
  | s = STRING { loc $startpos $endpos (PatLiteral (LitString s)) }
  | TRUE { loc $startpos $endpos (PatLiteral (LitBool true)) }
  | FALSE { loc $startpos $endpos (PatLiteral (LitBool false)) }
  | NULL { loc $startpos $endpos (PatLiteral LitNull) }
  | name = TYPE_IDENT { loc $startpos $endpos (PatConstructor (name, [], false)) }
  | name = TYPE_IDENT LPAREN ps = separated_list(COMMA, pattern) RPAREN
    { loc $startpos $endpos (PatConstructor (name, ps, false)) }
  (* Qualified constructors: Module.Constructor *)
  | mod_ = TYPE_IDENT DOT name = TYPE_IDENT 
    { loc $startpos $endpos (PatConstructor (mod_ ^ "." ^ name, [], false)) }
  | mod_ = TYPE_IDENT DOT name = TYPE_IDENT LPAREN ps = separated_list(COMMA, pattern) RPAREN
    { loc $startpos $endpos (PatConstructor (mod_ ^ "." ^ name, ps, false)) }
  (* Built-in variant constructors with @ prefix *)
  | AT name = TYPE_IDENT { loc $startpos $endpos (PatConstructor (name, [], true)) }
  | AT name = TYPE_IDENT LPAREN ps = separated_list(COMMA, pattern) RPAREN
    { loc $startpos $endpos (PatConstructor (name, ps, true)) }
  | LBRACKET ps = separated_list(COMMA, pattern) RBRACKET
    { loc $startpos $endpos (PatArray ps) }
  | LPAREN p1 = pattern COMMA p2 = pattern ps = list(preceded(COMMA, pattern)) RPAREN
    { loc $startpos $endpos (PatTuple (p1 :: p2 :: ps)) }
  ;