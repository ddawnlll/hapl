(* lib/codegen/translate.ml *)
(** HIR → Zig AST translation
    
    Translates the lowered HIR to Zig AST.
    Since HIR is already in a simpler form (scopes resolved, casts inserted,
    pipes desugared), this is mostly a 1:1 mapping.
*)

module H = Haplc_core.Hir
module Z = Zig_ast

(* Unique block label generation to avoid shadowing in nested blocks *)
let blk_counter = ref 0
let next_blk_label () =
  let id = !blk_counter in
  blk_counter := id + 1;
  "blk" ^ string_of_int id

(* --------------------------------------------------------------------------- *)
(* Type Translation                                                            *)
(* --------------------------------------------------------------------------- *)

let rec translate_type = function
  | H.HirI8 -> Z.ZigI8 | H.HirI16 -> Z.ZigI16 | H.HirI32 -> Z.ZigI32 | H.HirI64 -> Z.ZigI64
  | H.HirI128 -> Z.ZigI128 | H.HirIsize -> Z.ZigIsize
  | H.HirU0 -> Z.ZigU0 | H.HirU1 -> Z.ZigU1
  | H.HirU8 -> Z.ZigU8 | H.HirU16 -> Z.ZigU16 | H.HirU32 -> Z.ZigU32 | H.HirU64 -> Z.ZigU64
  | H.HirU128 -> Z.ZigU128 | H.HirUsize -> Z.ZigUsize
  | H.HirF16 -> Z.ZigF16 | H.HirF32 -> Z.ZigF32 | H.HirF64 -> Z.ZigF64 | H.HirF128 -> Z.ZigF128
  | H.HirBool -> Z.ZigBool
  | H.HirVoid -> Z.ZigVoid
  | H.HirType -> Z.ZigType
  | H.HirPtr (t, is_const, is_vol) -> Z.ZigPointer (translate_type t, Z.PtrSingle, is_const, is_vol)
  | H.HirSlice t -> Z.ZigSlice (translate_type t)
  | H.HirArray (t, n) -> Z.ZigArray (translate_type t, Some n)
  | H.HirTuple ts -> Z.ZigTuple (List.map translate_type ts)
  | H.HirOptional t -> Z.ZigOptional (translate_type t)
  | H.HirErrorUnion t -> Z.ZigError (translate_type t)
  | H.HirFn (params, ret) -> Z.ZigFn (List.map translate_type params, translate_type ret)
  | H.HirStruct name -> Z.ZigStruct name
  | H.HirEnum name -> Z.ZigEnum name
  | H.HirTaggedUnion (name, _variants) -> Z.ZigUnion name  (* Translate as named union type *)
  | H.HirAnytype -> Z.ZigAnytype
  | H.HirComptime t -> Z.ZigComptime (translate_type t)

let translate_type_opt = function
  | Some t -> Some (translate_type t)
  | None -> None

(* --------------------------------------------------------------------------- *)
(* Literal Translation                                                         *)
(* --------------------------------------------------------------------------- *)

let translate_literal = function
  | H.HirLitInt n -> Z.ZigLiteral (Z.ZigIntLit n)
  | H.HirLitFloat f -> Z.ZigLiteral (Z.ZigFloatLit f)
  | H.HirLitBool b -> Z.ZigLiteral (Z.ZigBoolLit b)
  | H.HirLitString s -> Z.ZigLiteral (Z.ZigStringLit s)
  | H.HirLitChar c -> Z.ZigLiteral (Z.ZigCharLit c)
  | H.HirLitNull -> Z.ZigLiteral Z.ZigNullLit
  | H.HirLitUndefined -> Z.ZigLiteral Z.ZigUndefinedLit

(* --------------------------------------------------------------------------- *)
(* Operator Translation                                                        *)
(* --------------------------------------------------------------------------- *)

let translate_binop = function
  | H.HirAdd -> Z.ZigAdd | H.HirSub -> Z.ZigSub
  | H.HirMul -> Z.ZigMul | H.HirDiv -> Z.ZigDiv | H.HirMod -> Z.ZigMod
  | H.HirEq -> Z.ZigEq | H.HirNe -> Z.ZigNe
  | H.HirLt -> Z.ZigLt | H.HirLe -> Z.ZigLe
  | H.HirGt -> Z.ZigGt | H.HirGe -> Z.ZigGe
  | H.HirAnd -> Z.ZigAnd | H.HirOr -> Z.ZigOr
  | H.HirBitAnd -> Z.ZigBitAnd | H.HirBitOr -> Z.ZigBitOr | H.HirBitXor -> Z.ZigBitXor
  | H.HirShl -> Z.ZigShl | H.HirShr -> Z.ZigShr

let translate_unop = function
  | H.HirNeg -> Z.ZigNeg
  | H.HirNot -> Z.ZigNot
  | H.HirBitNot -> Z.ZigBitNot
  | H.HirDeref -> Z.ZigNeg  (* Will use .* in emit *)
  | H.HirAddrOf -> Z.ZigNeg (* Will use & in emit *)

(* --------------------------------------------------------------------------- *)
(* Expression Translation                                                      *)
(* --------------------------------------------------------------------------- *)

let rec translate_expr = function
  | H.HirLit lit -> translate_literal lit
  | H.HirVar name -> Z.ZigIdent name
  | H.HirBinop (l, op, r) ->
      Z.ZigBinOp (translate_expr l, translate_binop op, translate_expr r)
  | H.HirUnop (H.HirAddrOf, e) ->
      Z.ZigAddressOf (translate_expr e)
  | H.HirUnop (H.HirDeref, e) ->
      Z.ZigDeref (translate_expr e)
  | H.HirUnop (op, e) ->
      Z.ZigUnOp (translate_unop op, translate_expr e)
  | H.HirCall (fn, args) ->
      Z.ZigCall (translate_expr fn, List.map translate_expr args)
  | H.HirCast (ty, e) ->
      Z.ZigCast (translate_type ty, translate_expr e)
  | H.HirIntCast (ty, e) ->
      (* Zig 0.11+: @as(T, @intCast(e)) - @intCast needs result type via @as *)
      Z.ZigCast (translate_type ty, Z.ZigBuiltin ("intCast", [translate_expr e]))
  | H.HirFieldAccess (e, field) ->
      Z.ZigFieldAccess (translate_expr e, field)
  | H.HirIndex (arr, idx) ->
      Z.ZigArrayAccess (translate_expr arr, translate_expr idx)
  | H.HirIf (cond, then_e, else_e) ->
      Z.ZigIf (translate_expr cond, translate_expr then_e, 
               Option.map translate_expr else_e)
  | H.HirBlock (stmts, result) ->
      let zig_stmts = translate_stmts stmts in
      begin match result with
      | Some r ->
          (* For expression blocks, use a unique labeled block to return the result *)
          let label = next_blk_label () in
          let translated_result = translate_expr r in
          let break_stmt = Z.ZigBreak (Some label, Some translated_result) in
          Z.ZigBlock (Some label, zig_stmts @ [break_stmt])
      | None ->
          Z.ZigBlock (None, zig_stmts)
      end
  | H.HirArrayInit elems ->
      Z.ZigArrayInit (List.map translate_expr elems)
  | H.HirStructInit (name, fields) ->
      let zig_fields = List.map (fun (n, e) -> (n, translate_expr e)) fields in
      Z.ZigStructInit (Z.ZigStruct name, zig_fields)
  | H.HirBuiltin (name, args) ->
      Z.ZigBuiltin (name, List.map translate_expr args)
  | H.HirTypeExpr ty ->
      Z.ZigIdent (H.type_to_string ty)

(* --------------------------------------------------------------------------- *)
(* Statement Translation                                                       *)
(* --------------------------------------------------------------------------- *)

(* Filter out HirNop statements from translation *)
and translate_stmts stmts =
  List.concat_map translate_stmt_flatten stmts

and translate_stmt_flatten = function
  | H.HirNop -> []
  | H.HirExprStmt (H.HirBlock (stmts, result)) ->
      let s = translate_stmts stmts in
      let r = match result with
        | Some e -> translate_stmt_flatten (H.HirExprStmt e)
        | None -> []
      in
      s @ r
  | stmt -> [translate_stmt stmt]

and translate_stmt = function
  | H.HirVarDecl { name; typ; init; is_const; is_comptime } ->
      Z.ZigVarDecl {
        Z.var_name = name;
        Z.var_type = translate_type_opt typ;
        Z.var_init = Option.map translate_expr init;
        Z.var_is_const = is_const;
        Z.var_is_comptime = is_comptime;
      }
  | H.HirAssign (lhs, rhs) ->
      Z.ZigAssign (translate_expr lhs, translate_expr rhs)
  | H.HirReturn expr ->
      Z.ZigReturn (Option.map translate_expr expr)
  | H.HirBreak expr ->
      Z.ZigBreak (None, Option.map translate_expr expr)
  | H.HirContinue ->
      Z.ZigContinue None
  | H.HirNop ->
      (* No-op - emit empty expression statement that will be optimized away *)
      Z.ZigExpr (Z.ZigLiteral Z.ZigUndefinedLit)
  | H.HirExprStmt e ->
      (* Explicitly discard result to satisfy Zig's unused result error *)
      Z.ZigAssign (Z.ZigIdent "_", translate_expr e)
  | H.HirIfStmt (cond, then_stmts, else_stmts) ->
      let then_block = Z.ZigBlock (None, translate_stmts then_stmts) in
      let else_block = Option.map (fun stmts -> 
        Z.ZigBlock (None, translate_stmts stmts)
      ) else_stmts in
      Z.ZigExpr (Z.ZigIf (translate_expr cond, then_block, else_block))
  | H.HirWhile (cond, body) ->
      let body_stmts = translate_stmts body in
      Z.ZigWhile (translate_expr cond, body_stmts)
  | H.HirFor (var, iter, body) ->
      let body_stmts = translate_stmts body in
      (* For ranges like 0..10, emit as ZigFor with start/end *)
      (* For now, simplified: assume iter is HirBuiltin("range", [start; end]) or similar *)
      begin match iter with
      | H.HirBuiltin ("range", [start; stop]) ->
          Z.ZigFor (var, translate_expr start, translate_expr stop, body_stmts)
      | _ ->
          (* Fallback: emit as while with manual iteration *)
          Z.ZigFor (var, Z.ZigLiteral (Z.ZigIntLit 0), translate_expr iter, body_stmts)
      end
  | H.HirDefer e ->
      Z.ZigDefer (translate_expr e)
  | H.HirContractCheck { kind; condition; message } ->
      (* Generate: if (builtin.mode == .Debug) { if (!cond) @panic(msg); } *)
      let kind_str = match kind with
        | H.Precondition -> "Precondition"
        | H.Postcondition -> "Postcondition"
        | H.Invariant -> "Invariant"
      in
      let full_msg = Printf.sprintf "%s failed: %s" kind_str message in
      let panic = Z.ZigBuiltin ("panic", [Z.ZigLiteral (Z.ZigStringLit full_msg)]) in
      let check = Z.ZigIf (
        Z.ZigUnOp (Z.ZigNot, translate_expr condition),
        Z.ZigBlock (None, [Z.ZigExpr panic]),
        None
      ) in
      let debug_check = Z.ZigIf (
        Z.ZigBinOp (
          Z.ZigFieldAccess (Z.ZigIdent "builtin", "mode"),
          Z.ZigEq,
          Z.ZigIdent ".Debug"
        ),
        Z.ZigBlock (None, [Z.ZigExpr check]),
        None
      ) in
      Z.ZigExpr debug_check

(* --------------------------------------------------------------------------- *)
(* Usage Analysis - Collect all variable names that are referenced            *)
(* --------------------------------------------------------------------------- *)

module StringSet = Set.Make(String)

(** Collect all variable names used in an HIR expression *)
let rec collect_used_vars_expr (expr : H.hir_expr) : StringSet.t =
  match expr with
  | H.HirLit _ -> StringSet.empty
  | H.HirVar name -> StringSet.singleton name
  | H.HirBinop (l, _, r) -> StringSet.union (collect_used_vars_expr l) (collect_used_vars_expr r)
  | H.HirUnop (_, e) -> collect_used_vars_expr e
  | H.HirCall (fn, args) ->
      let fn_vars = collect_used_vars_expr fn in
      let arg_vars = List.fold_left (fun acc a -> StringSet.union acc (collect_used_vars_expr a)) StringSet.empty args in
      StringSet.union fn_vars arg_vars
  | H.HirCast (_, e) | H.HirIntCast (_, e) -> collect_used_vars_expr e
  | H.HirFieldAccess (e, _) -> collect_used_vars_expr e
  | H.HirIndex (arr, idx) -> StringSet.union (collect_used_vars_expr arr) (collect_used_vars_expr idx)
  | H.HirIf (c, t, e) ->
      let cond_vars = collect_used_vars_expr c in
      let then_vars = collect_used_vars_expr t in
      let else_vars = match e with Some e' -> collect_used_vars_expr e' | None -> StringSet.empty in
      StringSet.union cond_vars (StringSet.union then_vars else_vars)
  | H.HirBlock (stmts, result) ->
      let stmt_vars = collect_used_vars_stmts stmts in
      let result_vars = match result with Some e -> collect_used_vars_expr e | None -> StringSet.empty in
      StringSet.union stmt_vars result_vars
  | H.HirArrayInit elems -> List.fold_left (fun acc e -> StringSet.union acc (collect_used_vars_expr e)) StringSet.empty elems
  | H.HirStructInit (_, fields) -> List.fold_left (fun acc (_, e) -> StringSet.union acc (collect_used_vars_expr e)) StringSet.empty fields
  | H.HirBuiltin (_, args) -> List.fold_left (fun acc e -> StringSet.union acc (collect_used_vars_expr e)) StringSet.empty args
  | H.HirTypeExpr _ -> StringSet.empty

(** Collect all variable names used in HIR statements *)
and collect_used_vars_stmt (stmt : H.hir_stmt) : StringSet.t =
  match stmt with
  | H.HirVarDecl { init; _ } -> (match init with Some e -> collect_used_vars_expr e | None -> StringSet.empty)
  | H.HirAssign (lhs, rhs) -> StringSet.union (collect_used_vars_expr lhs) (collect_used_vars_expr rhs)
  | H.HirReturn (Some e) -> collect_used_vars_expr e
  | H.HirReturn None | H.HirBreak None | H.HirContinue | H.HirNop -> StringSet.empty
  | H.HirBreak (Some e) -> collect_used_vars_expr e
  | H.HirExprStmt e -> collect_used_vars_expr e
  | H.HirIfStmt (c, then_stmts, else_stmts) ->
      let cond_vars = collect_used_vars_expr c in
      let then_vars = collect_used_vars_stmts then_stmts in
      let else_vars = match else_stmts with Some s -> collect_used_vars_stmts s | None -> StringSet.empty in
      StringSet.union cond_vars (StringSet.union then_vars else_vars)
  | H.HirWhile (cond, body) -> StringSet.union (collect_used_vars_expr cond) (collect_used_vars_stmts body)
  | H.HirFor (_, iter, body) -> StringSet.union (collect_used_vars_expr iter) (collect_used_vars_stmts body)
  | H.HirDefer e -> collect_used_vars_expr e
  | H.HirContractCheck { condition; _ } -> collect_used_vars_expr condition

and collect_used_vars_stmts stmts =
  List.fold_left (fun acc s -> StringSet.union acc (collect_used_vars_stmt s)) StringSet.empty stmts

(** Get all declared variable names from statements *)
let collect_declared_vars stmts =
  List.filter_map (function
    | H.HirVarDecl { name; _ } -> Some name
    | _ -> None
  ) stmts

(** Translate statements and add discards only for truly unused variables *)
let translate_stmts_with_discards stmts =
  (* First, collect all used variables across all statements *)
  let used_vars = collect_used_vars_stmts stmts in
  (* Get all declared variable names *)
  let declared_vars = collect_declared_vars stmts in
  (* Find unused variables: declared but never used *)
  let unused_vars = List.filter (fun name -> not (StringSet.mem name used_vars)) declared_vars in
  let unused_set = StringSet.of_list unused_vars in
  (* Translate statements, adding discards only for unused variables *)
  List.concat_map (fun stmt ->
    match stmt with
    | H.HirVarDecl { name; _ } when StringSet.mem name unused_set ->
        let decl = translate_stmt stmt in
        let discard = Z.ZigAssign (Z.ZigIdent "_", Z.ZigIdent name) in
        [decl; discard]
    | _ -> [translate_stmt stmt]
  ) stmts

(* --------------------------------------------------------------------------- *)
(* Visibility Translation                                                      *)
(* --------------------------------------------------------------------------- *)

let translate_visibility = function
  | H.HirPub -> Z.ZigPub
  | H.HirExport -> Z.ZigExport
  | H.HirPrivate -> Z.ZigPrivate

(* --------------------------------------------------------------------------- *)
(* Declaration Translation                                                     *)
(* --------------------------------------------------------------------------- *)

let translate_param (p : H.hir_fn_param) : Z.fn_param = {
  Z.param_name = p.param_name;
  Z.param_type = translate_type p.param_type;
  Z.param_is_comptime = p.is_comptime;
}

let translate_decl = function
  | H.HirFnDecl { name; visibility; params; return_type; body; is_inline; is_extern } ->
      Z.ZigFnDecl {
        Z.fn_name = name;
        Z.fn_visibility = translate_visibility visibility;
        Z.fn_params = List.map translate_param params;
        Z.fn_return = translate_type return_type;
        Z.fn_body = translate_stmts body;
        Z.fn_is_inline = is_inline;
        Z.fn_is_extern = is_extern;
      }
  | H.HirTypeAlias { name; visibility; aliased_type } ->
      Z.ZigConstDecl {
        Z.const_name = name;
        Z.const_visibility = translate_visibility visibility;
        Z.const_type = None;
        Z.const_value = Z.ZigIdent (H.type_to_string aliased_type);
        Z.const_is_comptime = false;
      }
  | H.HirStructDecl { name; visibility; fields; methods = _ } ->
      let zig_fields = List.map (fun (fname, ftype, fdefault) -> {
        Z.field_name = fname;
        Z.field_type = translate_type ftype;
        Z.field_default = Option.map translate_expr fdefault;
      }) fields in
      Z.ZigStructDecl {
        Z.struct_name = name;
        Z.struct_visibility = translate_visibility visibility;
        Z.struct_fields = zig_fields;
        Z.struct_methods = [];  (* TODO: translate methods *)
      }
  | H.HirEnumDecl { name; visibility; variants } ->
      Z.ZigEnumDecl {
        Z.enum_name = name;
        Z.enum_visibility = translate_visibility visibility;
        Z.enum_variants = variants;
      }
  | H.HirUnionDecl { name; visibility; variants; tag_type } ->
      let zig_fields = List.map (fun (vname, vtype) -> {
        Z.union_field_name = vname;
        Z.union_field_type = translate_type vtype;
      }) variants in
      Z.ZigUnionDecl {
        Z.union_name = name;
        Z.union_visibility = translate_visibility visibility;
        Z.union_tag_type = translate_type_opt tag_type;
        Z.union_fields = zig_fields;
      }
  | H.HirConstDecl { name; visibility; typ; value; is_comptime = _; extern_path } ->
      (* Check if this is an external constant (has extern_path) or regular constant (has value) *)
      let const_value = match extern_path with
        | Some path -> Z.ZigIdent path  (* External: const name = std.time.ns_per_s *)
        | None -> match value with
            | Some v -> translate_expr v
            | None -> Z.ZigLiteral Z.ZigUndefinedLit  (* Shouldn't happen *)
      in
      Z.ZigConstDecl {
        Z.const_name = name;
        Z.const_visibility = translate_visibility visibility;
        Z.const_type = translate_type_opt typ;
        Z.const_value = const_value;
        Z.const_is_comptime = false; (* Zig: 'pub const' is implicit comptime, 'pub comptime const' is invalid *)
      }
  | H.HirGlobalVar { name; visibility = _; typ = _; init = _ } ->
      (* Global mutable vars should go in main() - emit comment *)
      Z.ZigComment (Printf.sprintf "TODO: global var %s should be in main()" name)
  | H.HirImport { name; path } ->
      (* Module import: const Name = @import("path.zig"); *)
      (* Flatten path: std/math -> std_math.zig to match _haplbuild file naming *)
      let flat_path = String.map (fun c -> if c = '/' || c = '\\' then '_' else c) path in
      Z.ZigConstDecl {
        Z.const_name = name;
        Z.const_visibility = Z.ZigPrivate;
        Z.const_type = None;
        Z.const_value = Z.ZigBuiltin ("import", [Z.ZigLiteral (Z.ZigStringLit (flat_path ^ ".zig"))]);
        Z.const_is_comptime = false;
      }
  | H.HirComment text ->
      Z.ZigComment text
  | H.HirExternFnDecl { name; visibility; zig_path; params; return_type } ->
      (* External function binding: const name = std.path.to.fn OR wrapper for builtins *)
      Z.ZigExternImport {
        Z.ext_name = name;
        Z.ext_visibility = translate_visibility visibility;
        Z.ext_zig_path = zig_path;
        Z.ext_params = List.map translate_param params;
        Z.ext_return_type = translate_type return_type;
      }
  | H.HirZigImport { name; zig_path } ->
      (* Zig module import: const Time = @import("std").time; *)
      (* Convert path: "std/time" -> @import("std").time *)
      let parts = String.split_on_char '/' zig_path in
      let import_expr = 
        if String.ends_with ~suffix:".zig" zig_path then
          (* Local file import: flatten path and expect it to be in build dir *)
          (* e.g. "./mylib.zig" -> "._mylib.zig" *)
          let flat_path = String.map (fun c -> if c = '/' || c = '\\' then '_' else c) zig_path in
          Z.ZigBuiltin ("import", [Z.ZigLiteral (Z.ZigStringLit flat_path)])
        else
          match parts with
          | [] ->
              (* Fallback for empty path *)
              Z.ZigBuiltin ("import", [Z.ZigLiteral (Z.ZigStringLit zig_path)])
          | root :: rest ->
              (* "std/debug/print" -> @import("std").debug.print *)
              let base = Z.ZigBuiltin ("import", [Z.ZigLiteral (Z.ZigStringLit root)]) in
              List.fold_left (fun acc field ->
                Z.ZigFieldAccess (acc, field)
              ) base rest
      in
      Z.ZigConstDecl {
        Z.const_name = name;
        Z.const_visibility = Z.ZigPub;
        Z.const_type = None;
        Z.const_value = import_expr;
        Z.const_is_comptime = false;
      }

(* --------------------------------------------------------------------------- *)
(* Module Translation                                                          *)
(* --------------------------------------------------------------------------- *)

let translate_module (hir_mod : H.hir_module) : Z.zig_module =
  (* Translate all declarations *)
  let decls = List.map translate_decl hir_mod.decls in
  
  (* Check if main is already defined in the user's code *)
  let has_user_main = List.exists (fun decl ->
    match decl with
    | H.HirFnDecl { name; _ } -> name = "main"
    | H.HirConstDecl { name; _ } -> name = "main"
    | _ -> false
  ) hir_mod.decls in
  
  (* Generate main() only if not already defined and compiling as executable *)
  let main_decl = if hir_mod.has_main && not has_user_main then
    let main_body = translate_stmts_with_discards hir_mod.main_body in
    Some (Z.ZigFnDecl {
      Z.fn_name = "main";
      Z.fn_visibility = Z.ZigPub;
      Z.fn_params = [];
      Z.fn_return = Z.ZigVoid;
      Z.fn_body = main_body;
      Z.fn_is_inline = false;
      Z.fn_is_extern = false;
    })
  else
    None
  in
  
  let all_decls = decls @ (Option.to_list main_decl) in
  
  {
    Z.module_imports = hir_mod.imports;
    Z.module_decls = all_decls;
  }
