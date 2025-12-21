(* lib/codegen/translate.ml *)
(** Core IR → Zig AST translation *)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast
module Z = Zig_ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Translation                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec translate_type_expr (te : Core.type_expr) : Z.zig_type =
  match te.Parsed.value with
  | Core.TyInt -> Z.ZigI64
  | Core.TyUInt -> Z.ZigU64
  | Core.TyFloat -> Z.ZigF64
  | Core.TyString -> Z.ZigSlice Z.ZigU8
  | Core.TyBool -> Z.ZigBool
  | Core.TyUnit -> Z.ZigVoid
  | Core.TyIdent name -> translate_builtin_type name
  | Core.TyVar' name -> Z.ZigStruct name  (* Type variable *)
  | Core.TyArrow (param_ty, ret_ty) ->
      Z.ZigFn ([translate_type_expr param_ty], translate_type_expr ret_ty)
  | Core.TyArray (elem, _size) ->
      Z.ZigSlice (translate_type_expr elem)
  | Core.TyList elem ->
      Z.ZigSlice (translate_type_expr elem)
  | Core.TyVector (elem, Some n) ->
      Z.ZigArray (translate_type_expr elem, Some n)
  | Core.TyVector (elem, None) ->
      Z.ZigSlice (translate_type_expr elem)
  | Core.TyForall (_params, inner) ->
      translate_type_expr inner  (* Ignore type parameters for now *)
  | Core.TyUnion types ->
      (* Union of types - use first for now *)
      begin match types with
      | t :: _ -> translate_type_expr t
      | [] -> Z.ZigVoid
      end
  | Core.TyGeneric (base, _args) ->
      translate_type_expr base  (* Use base type for now *)

and translate_builtin_type name =
  match String.lowercase_ascii name with
  | "int" | "i64" -> Z.ZigI64
  | "uint" | "u64" -> Z.ZigU64
  | "i8" -> Z.ZigI8 | "i16" -> Z.ZigI16 | "i32" -> Z.ZigI32 | "i128" -> Z.ZigI128
  | "u8" -> Z.ZigU8 | "u16" -> Z.ZigU16 | "u32" -> Z.ZigU32 | "u128" -> Z.ZigU128
  | "float" | "f64" -> Z.ZigF64
  | "f16" -> Z.ZigF16 | "f32" -> Z.ZigF32 | "f128" -> Z.ZigF128
  | "bool" -> Z.ZigBool
  | "string" -> Z.ZigSlice Z.ZigU8
  | "void" | "unit" -> Z.ZigVoid
  | "any" -> Z.ZigAnytype
  | other -> Z.ZigStruct other  (* User-defined abstraction type *)

let translate_type_opt = function
  | Some te -> translate_type_expr te
  | None -> Z.ZigAnytype

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literal Translation                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let translate_literal = function
  | Core.LitInt n -> Z.ZigLiteral (Z.ZigIntLit n)
  | Core.LitFloat f -> Z.ZigLiteral (Z.ZigFloatLit f)
  | Core.LitString s -> Z.ZigLiteral (Z.ZigStringLit s)
  | Core.LitBool b -> Z.ZigLiteral (Z.ZigBoolLit b)
  | Core.LitNull -> Z.ZigLiteral Z.ZigNullLit

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Operator Translation                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let translate_binop = function
  | Parsed.OpAdd -> Z.ZigAdd | Parsed.OpSub -> Z.ZigSub
  | Parsed.OpMul -> Z.ZigMul | Parsed.OpDiv -> Z.ZigDiv | Parsed.OpMod -> Z.ZigMod
  | Parsed.OpEq -> Z.ZigEq | Parsed.OpNe -> Z.ZigNe
  | Parsed.OpLt -> Z.ZigLt | Parsed.OpLe -> Z.ZigLe
  | Parsed.OpGt -> Z.ZigGt | Parsed.OpGe -> Z.ZigGe
  | Parsed.OpAnd -> Z.ZigAnd | Parsed.OpOr -> Z.ZigOr
  | Parsed.OpBitAnd -> Z.ZigBitAnd | Parsed.OpBitOr -> Z.ZigBitOr | Parsed.OpBitXor -> Z.ZigBitXor
  | Parsed.OpLShift -> Z.ZigShl | Parsed.OpRShift -> Z.ZigShr
  | _ -> Z.ZigAdd  (* Fallback for pipe operators etc *)

let translate_unop = function
  | Parsed.OpNot -> Z.ZigNot
  | Parsed.OpNeg -> Z.ZigNeg
  | Parsed.OpPos -> Z.ZigNeg (* No direct Zig equivalent, identity *)
  | _ -> Z.ZigNeg

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Translation                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec translate_expr (expr : Core.expr) : Z.zig_expr =
  match expr with
  | Core.Literal lit -> translate_literal lit.value
  | Core.AbsValue { value = { repr; _ }; _ } -> translate_repr repr

and translate_repr = function
  | Core.RIdent name -> Z.ZigIdent name
  | Core.RTypeIdent name -> Z.ZigIdent name
  | Core.RGrouped inner -> translate_expr inner
  | Core.RArray elems -> Z.ZigArrayInit (List.map translate_expr elems)
  | Core.RTuple elems -> 
      (* Emit as struct init *)
      let fields = List.mapi (fun i e -> (Printf.sprintf "_%d" i, translate_expr e)) elems in
      Z.ZigStructInit (Z.ZigStruct "Tuple", fields)
  | Core.RRange (start, stop, _inclusive) ->
      (* Zig range: start..stop *)
      Z.ZigCall (Z.ZigIdent "range", [translate_expr start; translate_expr stop])
  | Core.RLambda (_params, _ret, body) ->
      (* For now, just emit the body as a comptime expression *)
      Z.ZigComptime (translate_expr body)
  | Core.RIf (cond, then_e, else_e) ->
      Z.ZigIf (translate_expr cond, translate_expr then_e, Some (translate_expr else_e))
  | Core.RMatch (scrutinee, arms) ->
      let cases = List.map translate_arm arms in
      Z.ZigSwitch (translate_expr scrutinee, cases)
  | Core.RUnop (op, operand) ->
      Z.ZigUnOp (translate_unop op, translate_expr operand)
  | Core.RBinop (lhs, op, rhs) ->
      Z.ZigBinOp (translate_expr lhs, translate_binop op, translate_expr rhs)
  | Core.RAssign (lhs, _op, rhs) ->
      (* Emit as block with assignment *)
      Z.ZigBlock (None, [Z.ZigAssign (translate_expr lhs, translate_expr rhs)])
  | Core.RCall (fn, args) ->
      Z.ZigCall (translate_expr fn, List.map translate_expr args)
  | Core.RMemberAccess (obj, field) ->
      Z.ZigFieldAccess (translate_expr obj, field)
  | Core.RSubscript (arr, idx) ->
      Z.ZigArrayAccess (translate_expr arr, translate_expr idx)
  | Core.RUnitLiteral (value, _unit_name) ->
      (* Just emit the value *)
      translate_expr value
  | Core.RStringInterpolation parts ->
      (* Emit as format string call *)
      let args = List.filter_map (function
        | Core.SPLiteral _ -> None
        | Core.SPExpr e -> Some (translate_expr e)
      ) parts in
      Z.ZigCall (Z.ZigIdent "std.fmt.bufPrint", args)
  | Core.RCast (inner, ty) ->
      Z.ZigCast (translate_type_expr ty, translate_expr inner)

and translate_arm arm =
  let pattern_exprs = [translate_pattern arm.Core.arm_pattern] in
  let body_expr = translate_expr arm.Core.arm_expr in
  { Z.case_pattern = pattern_exprs; Z.case_body = body_expr }

and translate_pattern pat =
  match pat.Parsed.value with
  | Core.PatWildcard -> Z.ZigIdent "_"
  | Core.PatIdent name -> Z.ZigIdent name
  | Core.PatLiteral lit -> translate_literal lit
  | Core.PatConstructor (name, _args, _is_exclusive) ->
      Z.ZigIdent ("." ^ name)
  | Core.PatArray pats ->
      Z.ZigArrayInit (List.map translate_pattern pats)
  | Core.PatTuple pats -> 
      Z.ZigArrayInit (List.map translate_pattern pats)
  | Core.PatOr patterns ->
      (* Zig doesn't support or patterns directly - use first *)
      begin match patterns with
      | p :: _ -> translate_pattern p
      | [] -> Z.ZigIdent "_"
      end
  | Core.PatRange (lo, _hi) ->
      translate_pattern lo  (* Zig ranges in switch are different *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statement Translation                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec translate_stmt (stmt : Core.stmt) : Z.zig_stmt =
  match stmt.Parsed.value with
  | Core.SBind binding ->
      let name = match binding.bind_pattern.Parsed.value with
        | Core.PatIdent n -> n
        | _ -> "_"
      in
      let ty = Option.map translate_type_expr binding.bind_declared_type in
      let init = translate_expr binding.bind_rhs in
      Z.ZigVarDecl {
        var_name = name;
        var_type = ty;
        var_is_const = true;  (* HAPL bindings are immutable *)
        var_is_comptime = false;
        var_init = Some init;
      }
  | Core.SReturn (Some e) -> Z.ZigReturn (Some (translate_expr e))
  | Core.SReturn None -> Z.ZigReturn None
  | Core.SBreak -> Z.ZigBreak (None, None)
  | Core.SContinue -> Z.ZigContinue None
  | Core.SExpr e -> Z.ZigExpr (translate_expr e)
  | Core.SLoop { condition; body = _ } ->
      (* while loop *)
      Z.ZigExpr (Z.ZigBlock (None, 
        [Z.ZigExpr (Z.ZigCall (Z.ZigIdent "while", [translate_expr condition]))]))
  | Core.SWhile (cond, body) ->
      let body_stmts = translate_block body in
      Z.ZigExpr (Z.ZigBlock (None, 
        [Z.ZigExpr (Z.ZigIf (translate_expr cond, 
          Z.ZigBlock (None, body_stmts), None))]))
  | Core.SFor (_pat, iter, _body) ->
      Z.ZigExpr (Z.ZigBlock (None, 
        [Z.ZigExpr (Z.ZigCall (Z.ZigIdent "for", [translate_expr iter]))]))

and translate_block (block : Core.block) : Z.zig_stmt list =
  List.filter_map (function
    | Core.LineStmt stmt -> Some (translate_stmt stmt)
    | Core.LineAbstraction _ad -> None  (* Handle nested abstractions separately *)
  ) block

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Abstraction Translation                                                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let translate_param (p : Core.param) : Z.fn_param =
  {
    Z.param_name = p.param_name;
    Z.param_type = translate_type_opt p.param_type;
    Z.param_is_comptime = false;
  }

let translate_abstraction (ad : Core.abstraction_decl) : Z.zig_decl =
  let name = ad.abst_name in
  match ad.abst_rhs with
  | Core.CAbstType ta ->
      (* Type abstraction → const alias or struct *)
      begin match ta.value with
      | Some value ->
          (* Valued type: abstraction X of Y which value *)
          Z.ZigConstDecl {
            const_name = name;
            const_visibility = Z.ZigPub;
            const_type = Some (translate_type_expr ta.ty);
            const_is_comptime = false;
            const_value = translate_expr value;
          }
      | None ->
          (* Type alias: abstraction X of Y *)
          Z.ZigConstDecl {
            const_name = name;
            const_visibility = Z.ZigPub;
            const_type = Some Z.ZigType;
            const_is_comptime = false;
            const_value = Z.ZigIdent (match ta.ty.Parsed.value with
              | Core.TyIdent n -> n
              | _ -> "anytype");
          }
      end
  | Core.CAbstLambda la ->
      (* Lambda abstraction → inline function *)
      let params = List.map translate_param la.params in
      let ret = translate_type_opt la.ret_ty in
      let body_expr = translate_expr la.body in
      Z.ZigFnDecl {
        fn_name = name;
        fn_visibility = Z.ZigPub;
        fn_params = params;
        fn_return = ret;
        fn_is_inline = true;
        fn_is_extern = false;
        fn_body = [Z.ZigReturn (Some body_expr)];
      }
  | Core.CAbstFunction fa ->
      (* Function abstraction → regular function *)
      let params = List.map translate_param fa.params in
      let ret = translate_type_opt fa.ret_ty in
      let body = translate_block fa.body in
      Z.ZigFnDecl {
        fn_name = name;
        fn_visibility = Z.ZigPub;
        fn_params = params;
        fn_return = ret;
        fn_is_inline = false;
        fn_is_extern = false;
        fn_body = body;
      }
  | Core.CAbstTypeDef struct_body ->
      (* Type definition → struct *)
      let zig_fields = List.map (fun (f : Core.field_decl) ->
        {
          Z.field_name = f.fd_name;
          Z.field_type = translate_type_expr f.fd_type;
          Z.field_default = None;  (* field_decl has no default field *)
        }
      ) struct_body in
      Z.ZigStructDecl {
        struct_name = name;
        struct_visibility = Z.ZigPub;
        struct_fields = zig_fields;
        struct_methods = [];
      }
  | Core.CAbstBidirectional (_t1, _t2, _bt) ->
      (* Bidirectional transform → two functions *)
      Z.ZigComment (Printf.sprintf "TODO: bidirectional %s" name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Top-Level Translation                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let translate_top_level (item : Core.top_level_item) : Z.zig_decl option =
  match item with
  | Core.TopImport _path -> None  (* Handle imports separately *)
  | Core.TopExport _export -> None
  | Core.TopAbstraction (_doc, ad) -> Some (translate_abstraction ad)
  | Core.TopType (_doc, _td) -> None  (* Handled as abstraction *)
  | Core.TopStmt stmt ->
      begin match stmt.Parsed.value with
      | Core.SBind binding ->
          let name = match binding.bind_pattern.Parsed.value with
            | Core.PatIdent n -> n
            | _ -> "_binding"
          in
          let ty = Option.map translate_type_expr binding.bind_declared_type in
          let value = translate_expr binding.bind_rhs in
          Some (Z.ZigConstDecl {
            const_name = name;
            const_visibility = Z.ZigPub;
            const_type = ty;
            const_is_comptime = false;
            const_value = value;
          })
      | _ -> None
      end
  | Core.TopBind binding ->
      let name = match binding.bind_pattern.Parsed.value with
        | Core.PatIdent n -> n
        | _ -> "_binding"
      in
      let ty = Option.map translate_type_expr binding.bind_declared_type in
      let value = translate_expr binding.bind_rhs in
      Some (Z.ZigConstDecl {
        const_name = name;
        const_visibility = Z.ZigPub;
        const_type = ty;
        const_is_comptime = false;
        const_value = value;
      })

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Program Translation                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let translate_program (prog : Core.program) : Z.zig_module =
  let decls = List.filter_map translate_top_level prog in
  {
    Z.module_imports = ["std"];
    Z.module_decls = decls;
  }
