(* lib/codegen/zig_lower.ml *)
(** Lower Zig AST to HAPL HIR
    
    This module enables the polyglot compiler by allowing Zig source
    to be lowered to the same HIR as HAPL source.
*)

module Z = Zig_ast
module H = Haplc_core.Hir

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Lowering                                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec lower_type (zty : Z.zig_type) : H.hir_type =
  match zty with
  (* Primitive types *)
  | Z.ZigVoid -> H.HirVoid
  | Z.ZigBool -> H.HirBool
  
  (* Signed integers *)
  | Z.ZigI8 -> H.HirI8
  | Z.ZigI16 -> H.HirI16
  | Z.ZigI32 -> H.HirI32
  | Z.ZigI64 -> H.HirI64
  | Z.ZigI128 -> H.HirI128
  | Z.ZigIsize -> H.HirIsize
  
  (* Unsigned integers *)
  | Z.ZigU0 -> H.HirU0
  | Z.ZigU1 -> H.HirU1
  | Z.ZigU8 -> H.HirU8
  | Z.ZigU16 -> H.HirU16
  | Z.ZigU32 -> H.HirU32
  | Z.ZigU64 -> H.HirU64
  | Z.ZigU128 -> H.HirU128
  | Z.ZigUsize -> H.HirUsize
  
  (* Floating point *)
  | Z.ZigF16 -> H.HirF16
  | Z.ZigF32 -> H.HirF32
  | Z.ZigF64 -> H.HirF64
  | Z.ZigF80 -> H.HirF64 (* No F80 in HIR, use F64 *)
  | Z.ZigF128 -> H.HirF128
  
  (* Comptime types -> concrete types *)
  | Z.ZigComptime inner -> lower_type inner
  
  (* Pointer types *)
  | Z.ZigPointer (inner, _kind, is_const, is_vol) -> H.HirPtr (lower_type inner, is_const, is_vol)
  | Z.ZigSlice inner -> H.HirSlice (lower_type inner)
  | Z.ZigTuple types -> H.HirTuple (List.map lower_type types)
  
  (* Collection types *)
  | Z.ZigArray (inner, Some size) -> H.HirArray (lower_type inner, size)
  | Z.ZigArray (inner, None) -> H.HirSlice (lower_type inner)
  
  (* Optional and error types *)
  | Z.ZigOptional inner -> H.HirOptional (lower_type inner)
  | Z.ZigError inner -> H.HirErrorUnion (lower_type inner)
  
  (* Named types *)
  | Z.ZigStruct name -> H.HirStruct name
  | Z.ZigEnum name -> H.HirEnum name
  | Z.ZigUnion name -> H.HirStruct name (* Unions as structs in HIR *)
  
  (* Function types *)
  | Z.ZigFn (params, ret) ->
      H.HirFn (List.map lower_type params, lower_type ret)
  
  (* Special types *)
  | Z.ZigAnytype -> H.HirAnytype
  | Z.ZigType -> H.HirType

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Lowering                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let lower_binop = function
  | Z.ZigAdd -> H.HirAdd | Z.ZigSub -> H.HirSub
  | Z.ZigMul -> H.HirMul | Z.ZigDiv -> H.HirDiv | Z.ZigMod -> H.HirMod
  | Z.ZigEq -> H.HirEq | Z.ZigNe -> H.HirNe
  | Z.ZigLt -> H.HirLt | Z.ZigLe -> H.HirLe
  | Z.ZigGt -> H.HirGt | Z.ZigGe -> H.HirGe
  | Z.ZigAnd -> H.HirAnd | Z.ZigOr -> H.HirOr
  | Z.ZigBitAnd -> H.HirBitAnd | Z.ZigBitOr -> H.HirBitOr
  | Z.ZigBitXor -> H.HirBitXor
  | Z.ZigShl -> H.HirShl | Z.ZigShr -> H.HirShr

let lower_unop = function
  | Z.ZigNeg -> H.HirNeg
  | Z.ZigNot -> H.HirNot
  | Z.ZigBitNot -> H.HirBitNot

let rec lower_expr (zexpr : Z.zig_expr) : H.hir_expr =
  match zexpr with
  | Z.ZigLiteral lit -> lower_literal lit
  | Z.ZigIdent name -> H.HirVar name
  | Z.ZigFieldAccess (obj, field) ->
      H.HirFieldAccess (lower_expr obj, field)
  | Z.ZigArrayAccess (arr, idx) ->
      H.HirIndex (lower_expr arr, lower_expr idx)
  | Z.ZigCall (func, args) ->
      H.HirCall (lower_expr func, List.map lower_expr args)
  | Z.ZigBinOp (lhs, op, rhs) ->
      H.HirBinop (lower_expr lhs, lower_binop op, lower_expr rhs)
  | Z.ZigUnOp (op, expr) ->
      H.HirUnop (lower_unop op, lower_expr expr)
  | Z.ZigCast (ty, expr) ->
      H.HirCast (lower_type ty, lower_expr expr)
  | Z.ZigStructInit (_ty, fields) ->
      let hir_fields = List.map (fun (name, expr) ->
        (name, lower_expr expr)
      ) fields in
      H.HirStructInit ("anonymous", hir_fields)
  | Z.ZigArrayInit elems ->
      H.HirArrayInit (List.map lower_expr elems)
  | Z.ZigBlock (_label, stmts) ->
      let hir_stmts = List.map lower_stmt stmts in
      H.HirBlock (hir_stmts, None)
  | Z.ZigIf (cond, then_br, else_br) ->
      H.HirIf (lower_expr cond, lower_expr then_br, 
               Option.map lower_expr else_br)
  | Z.ZigSwitch (scrutinee, cases) ->
      lower_switch scrutinee cases
  | Z.ZigComptime expr ->
      lower_expr expr (* Comptime is compile-time only *)
  | Z.ZigTry expr ->
      H.HirBuiltin ("try", [lower_expr expr])
  | Z.ZigCatch (expr, default) ->
      H.HirBuiltin ("catch", [lower_expr expr; lower_expr default])
  | Z.ZigOrelse (expr, default) ->
      H.HirBuiltin ("orelse", [lower_expr expr; lower_expr default])
  | Z.ZigDeref expr ->
      H.HirUnop (H.HirDeref, lower_expr expr)
  | Z.ZigAddressOf expr ->
      H.HirUnop (H.HirAddrOf, lower_expr expr)
  | Z.ZigBuiltin (name, args) ->
      H.HirBuiltin (name, List.map lower_expr args)

and lower_literal = function
  | Z.ZigIntLit n -> H.HirLit (H.HirLitInt n)
  | Z.ZigFloatLit f -> H.HirLit (H.HirLitFloat f)
  | Z.ZigStringLit s -> H.HirLit (H.HirLitString s)
  | Z.ZigCharLit c -> H.HirLit (H.HirLitChar c)
  | Z.ZigBoolLit b -> H.HirLit (H.HirLitBool b)
  | Z.ZigNullLit -> H.HirLit H.HirLitNull
  | Z.ZigUndefinedLit -> H.HirLit H.HirLitUndefined

and lower_switch scrutinee cases =
  (* Lower switch to chained if-else *)
  let scrut = lower_expr scrutinee in
  let rec build_chain = function
    | [] -> H.HirLit H.HirLitUndefined
    | case :: rest ->
        let cond = match case.Z.case_pattern with
          | [pat] -> H.HirBinop (scrut, H.HirEq, lower_expr pat)
          | pats ->
              List.fold_left (fun acc pat ->
                H.HirBinop (acc, H.HirOr, 
                  H.HirBinop (scrut, H.HirEq, lower_expr pat))
              ) (H.HirLit (H.HirLitBool false)) pats
        in
        H.HirIf (cond, lower_expr case.case_body, Some (build_chain rest))
  in
  build_chain cases

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statement Lowering                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and lower_stmt (zstmt : Z.zig_stmt) : H.hir_stmt =
  match zstmt with
  | Z.ZigVarDecl v ->
      H.HirVarDecl {
        name = v.var_name;
        typ = Option.map lower_type v.var_type;
        init = Option.map lower_expr v.var_init;
        is_const = v.var_is_const;
        is_comptime = v.var_is_comptime;
      }
  | Z.ZigAssign (lhs, rhs) ->
      H.HirAssign (lower_expr lhs, lower_expr rhs)
  | Z.ZigReturn expr ->
      H.HirReturn (Option.map lower_expr expr)
  | Z.ZigBreak (_label, value) ->
      H.HirBreak (Option.map lower_expr value)
  | Z.ZigContinue _label ->
      H.HirContinue
  | Z.ZigExpr expr ->
      H.HirExprStmt (lower_expr expr)
  | Z.ZigDefer expr ->
      H.HirDefer (lower_expr expr)
  | Z.ZigErrdefer expr ->
      H.HirDefer (lower_expr expr) (* Treat errdefer as defer for now *)
  | Z.ZigWhile (cond, body) ->
      H.HirWhile (lower_expr cond, List.map lower_stmt body)
  | Z.ZigFor (_var, _start, _end, body) ->
      (* Simplified: just lower body *)
      H.HirFor ("_", H.HirLit (H.HirLitInt 0), List.map lower_stmt body)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Declaration Lowering                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let lower_visibility = function
  | Z.ZigPub -> H.HirPub
  | Z.ZigExport -> H.HirExport
  | Z.ZigPrivate -> H.HirPrivate

let lower_param (p : Z.fn_param) : H.hir_fn_param = {
  param_name = p.param_name;
  param_type = lower_type p.param_type;
  is_comptime = p.param_is_comptime;
}

let lower_decl (zdecl : Z.zig_decl) : H.hir_decl option =
  match zdecl with
  | Z.ZigFnDecl fn ->
      Some (H.HirFnDecl {
        name = fn.fn_name;
        visibility = lower_visibility fn.fn_visibility;
        params = List.map lower_param fn.fn_params;
        return_type = lower_type fn.fn_return;
        body = List.map lower_stmt fn.fn_body;
        is_inline = fn.fn_is_inline;
        is_extern = fn.fn_is_extern;
      })
  | Z.ZigConstDecl c ->
      Some (H.HirConstDecl {
        name = c.const_name;
        visibility = lower_visibility c.const_visibility;
        typ = Option.map lower_type c.const_type;
        value = Some (lower_expr c.const_value);
        is_comptime = c.const_is_comptime;
        extern_path = None;
      })
  | Z.ZigStructDecl s ->
      Some (H.HirTypeAlias {
        name = s.struct_name;
        visibility = lower_visibility s.struct_visibility;
        aliased_type = H.HirStruct s.struct_name;
      })
  | Z.ZigEnumDecl e ->
      Some (H.HirTypeAlias {
        name = e.enum_name;
        visibility = lower_visibility e.enum_visibility;
        aliased_type = H.HirEnum e.enum_name;
      })
  | Z.ZigUnionDecl u ->
      Some (H.HirUnionDecl {
        name = u.union_name;
        visibility = lower_visibility u.union_visibility;
        variants = List.map (fun f -> (f.Z.union_field_name, lower_type f.union_field_type)) u.union_fields;
        tag_type = Option.map lower_type u.union_tag_type;
      })
  | Z.ZigComment _ -> None
  | Z.ZigExternImport ext ->
      Some (H.HirExternFnDecl {
        name = ext.ext_name;
        visibility = lower_visibility ext.ext_visibility;
        params = List.map lower_param ext.ext_params;
        return_type = lower_type ext.ext_return_type;
        zig_path = ext.ext_zig_path;
      })

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Module Lowering                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let lower_module (zmod : Z.zig_module) : H.hir_module =
  let decls = List.filter_map lower_decl zmod.module_decls in
  {
    H.module_name = "zig_module";
    imports = zmod.module_imports;
    decls = decls;
    main_body = [];
    has_main = false;
  }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Public API                                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Lower a Zig AST module to HIR *)
let lower = lower_module

(* TODO: Add parsing once menhir parser is fully integrated
(** Lower a Zig source file to HIR *)
let lower_source source =
  let lexbuf = Lexing.from_string source in
  let zmod = Parser.zig_module Lexer.token lexbuf in
  lower_module zmod

(** Lower a Zig file to HIR *)
let lower_file filename =
  let ic = open_in filename in
  let lexbuf = Lexing.from_channel ic in
  let zmod = Parser.zig_module Lexer.token lexbuf in
  close_in ic;
  lower_module zmod
*)
