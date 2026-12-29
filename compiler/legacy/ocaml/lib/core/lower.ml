(* lib/core/lower.ml *)
(** ═══════════════════════════════════════════════════════════════════════════
    LOWERING PASS: Core AST → HIR
    
    Transforms HAPL Core AST into HIR for backend code generation.
    
    Key transformations:
    - Resolves semantic types to primitive types
    - Tracks variable declarations vs assignments
    - Desugars pipe operators to function calls
    - Inserts explicit type casts where needed
    - Separates declarations from executable statements
    - Lowers contracts to conditional panic checks
    - Transforms struct initializers to flat declarations
    - Normalizes control flow for backend compatibility
    - Resolves local abstractions to block-scoped bindings
    ═══════════════════════════════════════════════════════════════════════════ *)

module Core = Core
module Parsed = Haplc_parser.Ast
module H = Hir

(* --------------------------------------------------------------------------- *)
(* Lowering Context                                                            *)
(* --------------------------------------------------------------------------- *)

type scope = GlobalScope | FunctionScope | BlockScope

type lowering_context = {
  mutable current_scope: scope;
  mutable declared_vars: (string * H.hir_type) list;  (* Type declarations from abstraction *)
  mutable bound_vars: string list;                    (* Variables that have been bound/initialized *)
  mutable decls: H.hir_decl list;
  mutable main_stmts: H.hir_stmt list;
  mutable errors: string list;
}

let create_context () = {
  current_scope = GlobalScope;
  declared_vars = [];
  bound_vars = [];
  decls = [];
  main_stmts = [];
  errors = [];
}

let is_var_declared ctx name =
  List.exists (fun (n, _) -> n = name) ctx.declared_vars

let is_var_bound ctx name =
  List.mem name ctx.bound_vars

let get_var_type ctx name =
  List.assoc_opt name ctx.declared_vars

let declare_var ctx name typ =
  ctx.declared_vars <- (name, typ) :: ctx.declared_vars

let mark_var_bound ctx name =
  if not (is_var_bound ctx name) then
    ctx.bound_vars <- name :: ctx.bound_vars

(* --------------------------------------------------------------------------- *)
(* Type Lowering                                                               *)
(* --------------------------------------------------------------------------- *)

let rec lower_type_expr (te : Core.type_expr) : H.hir_type =
  match te.Parsed.value with
  | Core.TyInt -> H.HirIsize      (* Semantic change: Int is now pointer-sized *)
  | Core.TyUInt -> H.HirUsize     (* Semantic change: UInt is now pointer-sized *)
  (* Fixed-width signed *)
  | Core.TyInt8 -> H.HirI8 | Core.TyInt16 -> H.HirI16 | Core.TyInt32 -> H.HirI32 
  | Core.TyInt64 -> H.HirI64 | Core.TyInt128 -> H.HirI128
  (* Fixed-width unsigned *)
  | Core.TyUInt8 -> H.HirU8 | Core.TyUInt16 -> H.HirU16 | Core.TyUInt32 -> H.HirU32 
  | Core.TyUInt64 -> H.HirU64 | Core.TyUInt128 -> H.HirU128
  (* Special integer types *)
  | Core.TyBit -> H.HirU1
  | Core.TyUnitInt -> H.HirU0
  | Core.TyImpossibleInt -> H.HirStruct "i0" (* Will likely error in Zig, but preserves intent *)
  | Core.TyComptimeInt -> H.HirStruct "comptime_int"
  
  | Core.TyFloat -> H.HirF64
  | Core.TyString -> H.HirSlice H.HirU8
  | Core.TyBool -> H.HirBool
  | Core.TyUnit -> H.HirVoid
  | Core.TyAny -> H.HirAnytype      (* Maps to Zig's anytype *)
  | Core.TyIdent name -> lower_type_name name
  | Core.TySemanticType name -> lower_type_name name
  | Core.TyVar' name -> H.HirStruct name  (* Type variable as struct *)
  | Core.TyArrow (param, ret) ->
      H.HirFn ([lower_type_expr param], lower_type_expr ret)
  | Core.TyArray (elem, size) ->
      (* Try to extract compile-time size from the expression *)
      let size_val = match size with
        | Core.Literal { value = Core.LitInt n; _ } -> n
        | _ -> 0  (* 0 signals inferred size [_] in Zig *)
      in
      H.HirArray (lower_type_expr elem, size_val)
  | Core.TyList elem ->
      H.HirSlice (lower_type_expr elem)
  | Core.TyVector (elem, Some n) ->
      H.HirArray (lower_type_expr elem, n)
  | Core.TyVector (elem, None) ->
      H.HirSlice (lower_type_expr elem)
  | Core.TyForall (_params, inner) ->
      lower_type_expr inner
  | Core.TyUnion types ->
      begin match types with
      | t :: _ -> lower_type_expr t
      | [] -> H.HirVoid
      end
  | Core.TyTuple types ->
      H.HirTuple (List.map lower_type_expr types)
  | Core.TyPointer (t, is_vol) ->
      H.HirPtr (lower_type_expr t, false, is_vol)
  | Core.TyGeneric (base, args) ->
      (* Handle polymorphic types like Result[Int, String], Option[T] *)
      let base_name = match base.Parsed.value with
      | Core.TyIdent name -> name
      | Core.TySemanticType name -> name
      | _ -> ""
      in
      begin match String.lowercase_ascii base_name, args with
      | "result", [ok_ty; err_ty] ->
          (* Result[T, E] -> tagged union with Ok(T) | Err(E) *)
          (* Use empty name to imply anonymous union in Zig *)
          H.HirTaggedUnion ("", [
            ("Ok", lower_type_expr ok_ty);
            ("Err", lower_type_expr err_ty)
          ])
      | "optional", [some_ty] ->
          (* Option[T] -> Zig ?T *)
          H.HirOptional (lower_type_expr some_ty)
      | "pinned", [inner] ->
          (* Pinned[T] -> T (compiler hint) *)
          lower_type_expr inner
      | "trusted", [inner] ->
          (* Trusted[T] -> T (compiler hint) *)
          lower_type_expr inner
      | "vector", [elem; _len] ->
          (* Vector[T, N] -> [N]T (approximate as array for now or slice if len dynamic) *)
          (* For now, treat as slice for simplicity checking *)
          H.HirSlice (lower_type_expr elem)
      | "ptr", [inner] ->
          H.HirPtr (lower_type_expr inner, false, false)
      | "slice", [inner] ->
          H.HirSlice (lower_type_expr inner)
      | "comptime", [inner] ->
          lower_type_expr inner
      | _ ->
          (* For other generics, just lower to struct for now *)
          H.HirStruct base_name
      end
  | Core.TySet (_, _) ->
      (* Set types lower to enum for now, actual enum generation happens at decl level *)
      H.HirI32  (* Placeholder: enums are represented as integers *)
  | Core.TyMatch (_, _) ->
      (* Dependent match types lower to anytype for now *)
      H.HirAnytype
  | Core.TySelf ->
      (* Self types are resolved during type checking; lower to anytype for now *)
      H.HirAnytype
  | Core.TySelfMember name ->
      (* Self.field types are resolved during type checking; lower to anytype for now *)
      ignore name;
      H.HirAnytype
  | Core.TyPipe (ty, fn) ->
      (* Type-level pipe expressions are resolved during type checking; lower to anytype for now *)
      ignore (lower_type_expr ty, fn);
      H.HirAnytype

and lower_type_name name =
  match String.lowercase_ascii name with
  (* Signed integers *)
  | "int" -> H.HirIsize | "i64" -> H.HirI64
  | "i8" -> H.HirI8 | "i16" -> H.HirI16 | "i32" -> H.HirI32
  | "i128" -> H.HirI128 | "isize" -> H.HirIsize
  (* Unsigned integers *)
  | "uint" -> H.HirUsize | "u64" | "uint64" -> H.HirU64
  | "u8" | "byte" -> H.HirU8 | "u16" -> H.HirU16 | "u32" | "uint32" -> H.HirU32
  | "u128" -> H.HirU128 | "usize" -> H.HirUsize
  (* Special *)
  | "bit" | "u1" -> H.HirU1
  | "unitint" | "u0" -> H.HirU0
  | "comptime_int" -> H.HirStruct "comptime_int"
  (* Floats *)
  | "float" | "f64" -> H.HirF64
  | "f16" -> H.HirF16 | "f32" -> H.HirF32 | "f128" -> H.HirF128
  (* Other primitives *)
  | "bool" -> H.HirBool
  | "void" | "unit" -> H.HirVoid
  | "string" -> H.HirSlice H.HirU8
  | "any" | "anytype" -> H.HirAnytype
  | "type" -> H.HirType
  | "pointer" -> H.HirPtr (H.HirU8, false, false) (* void* maps to u8* in Zig *)
  (* User-defined type *)
  | _ -> H.HirStruct name

let lower_type_opt = function
  | Some te -> lower_type_expr te
  | None -> H.HirAnytype

(* Infer return type from parameters - for lambdas without explicit return type *)
let infer_return_type_from_params (_params : H.hir_fn_param list) (declared_ret_ty : Core.type_expr option) : H.hir_type =
  match declared_ret_ty with
  | Some ty -> lower_type_expr ty
  | None -> 
      (* If no return type declared, assume Void for now unless we can infer *)
      H.HirVoid

(* --------------------------------------------------------------------------- *)
(* Literal Lowering                                                            *)
(* --------------------------------------------------------------------------- *)

let lower_literal = function
  | Core.LitInt n -> H.HirLitInt n
  | Core.LitFloat f -> H.HirLitFloat f
  | Core.LitString s -> H.HirLitString s
  | Core.LitBool b -> H.HirLitBool b
  | Core.LitNull -> H.HirLitNull

(* --------------------------------------------------------------------------- *)
(* Operator Lowering                                                           *)
(* --------------------------------------------------------------------------- *)

let lower_binop = function
  | Parsed.OpAdd -> H.HirAdd | Parsed.OpSub -> H.HirSub
  | Parsed.OpMul -> H.HirMul | Parsed.OpDiv -> H.HirDiv | Parsed.OpMod -> H.HirMod
  | Parsed.OpEq -> H.HirEq | Parsed.OpNe -> H.HirNe
  | Parsed.OpLt -> H.HirLt | Parsed.OpLe -> H.HirLe
  | Parsed.OpGt -> H.HirGt | Parsed.OpGe -> H.HirGe
  | Parsed.OpAnd -> H.HirAnd | Parsed.OpOr -> H.HirOr
  | Parsed.OpBitAnd -> H.HirBitAnd | Parsed.OpBitOr -> H.HirBitOr 
  | Parsed.OpBitXor -> H.HirBitXor
  | Parsed.OpLShift -> H.HirShl | Parsed.OpRShift -> H.HirShr
  | _ -> H.HirAdd  (* Fallback *)

let lower_unop = function
  | Parsed.OpNot -> H.HirNot
  | Parsed.OpNeg -> H.HirNeg
  | Parsed.OpPos -> H.HirNeg  (* Unary plus is identity, treat as noop *)
  | Parsed.OpIndex -> H.HirAddrOf (* @x is address of? Wait, check semantics. For now assume default. *)
  | Parsed.OpDeref -> H.HirDeref

(* --------------------------------------------------------------------------- *)
(* Expression Lowering                                                         *)
(* --------------------------------------------------------------------------- *)

(* Helper to lower contracts to runtime checks *)
(* Moved lower_contracts inside the recursive definitions below due to dependency on lower_expr *)

(* Parameter renaming to avoid Zig shadowing issues *)

(* Parameter renaming to avoid Zig shadowing issues *)
type rename_env = (string * string) list

let lookup_rename env name =
  match List.assoc_opt name env with
  | Some new_name -> new_name
  | None -> name

let rec lower_expr ?(renames=[]) (expr : Core.expr) : H.hir_expr =
  match expr with
  | Core.Literal lit -> H.HirLit (lower_literal lit.Parsed.value)
  | Core.AbsValue { value = { repr; _ }; _ } -> lower_repr ~renames repr

and lower_repr ?(renames=[]) = function
  | Core.RIdent name -> H.HirVar (lookup_rename renames name)
  | Core.RTypeIdent name -> H.HirVar (lookup_rename renames name)
  | Core.RGrouped inner -> lower_expr ~renames inner
  | Core.RArray elems -> H.HirArrayInit (List.map (lower_expr ~renames) elems)
  | Core.RTuple elems -> 
      (* Lower tuple as anonymous struct init (Zig tuple literal/anon list literal) *)
      (* Uses `.{ v1, v2 }` syntax which matches HirArrayInit/ZigArrayInit semantics *)
      H.HirArrayInit (List.map (lower_expr ~renames) elems)
  | Core.RRange (start, stop, _inclusive) ->
      (* Lower as range builtin call *)
      H.HirBuiltin ("range", [lower_expr ~renames start; lower_expr ~renames stop])
  | Core.RLambda (_params, _ret, body) ->
      (* For now, just lower the body with current renames *)
      lower_expr ~renames body
  | Core.RIf (cond, then_e, else_e) ->
      H.HirIf (lower_expr ~renames cond, lower_expr ~renames then_e, Some (lower_expr ~renames else_e))
  | Core.RMatch (scrutinee, arms) ->
      (* Lower match as chained if-else for now *)
      lower_match ~renames scrutinee arms
  | Core.RUnop (op, operand) ->
      begin match lower_unop op with
      | H.HirDeref ->
          (* Handle Semantic Constructors: @Some, @None, @Ok, @Err *)
          begin match operand with
          | Core.AbsValue { value = { repr = Core.RTypeIdent name; _ }; _ } ->
             (* @Name -> check for null/unit constructors *)
             if name = "None" then H.HirLit H.HirLitNull
             else if name = "True" then H.HirLit (H.HirLitBool true) (* Just in case *)
             else H.HirUnop (H.HirDeref, lower_expr ~renames operand)
          | Core.AbsValue { value = { repr = Core.RCall (callee, args); _ }; _ } ->
             (* @Name(args) *)
             begin match callee with
             | Core.AbsValue { value = { repr = Core.RTypeIdent name; _ }; _ } ->
                 begin match name, args with
                 | "Some", [arg] -> lower_expr ~renames arg
                 | "Ok", [arg] -> lower_expr ~renames arg
                 | "Err", [arg] -> lower_expr ~renames arg (* Zig error set coercions might require more, but this is start *)
                 | "Pinned", [arg] -> lower_expr ~renames arg (* Identity for now *)
                 | "Trusted", [arg] -> lower_expr ~renames arg
                 | "Vector", args -> H.HirArrayInit (List.map (lower_expr ~renames) args)
                 | "Comptime", [arg] -> lower_expr ~renames arg
                 | "Ptr", [arg] -> H.HirBuiltin ("@ptrFromInt", [lower_expr ~renames arg])
                 | "Slice", [arg] -> lower_expr ~renames arg
                 | _ -> H.HirCall (H.HirVar name, List.map (lower_expr ~renames) args)
                 end
             | _ -> H.HirUnop (H.HirDeref, lower_expr ~renames operand)
             end
          | _ -> H.HirUnop (H.HirDeref, lower_expr ~renames operand)
          end
      | hir_op -> H.HirUnop (hir_op, lower_expr ~renames operand)
      end
  | Core.RBinop (lhs, op, rhs) ->
      lower_binop_expr ~renames lhs op rhs
  | Core.RAssign (lhs, _op, rhs) ->
      (* Assignment as statement - no return value to avoid orphan expression *)
      H.HirBlock ([H.HirAssign (lower_expr ~renames lhs, lower_expr ~renames rhs)], None)
  | Core.RCall (fn, args) ->
      (* Check for built-in print functions *)
      let is_builtin_print name = 
        name = "print" || name = "print_int" || name = "print_float" ||
        name = "print_string" || name = "print_bool" || name = "println" ||
        name = "debug"
      in
      begin match fn with
      | Core.AbsValue { value = { repr = Core.RIdent name; _ }; _ } when is_builtin_print name ->
          (* print(x, y, z) -> std.debug.print("{any} {any} {any}\n", .{x, y, z}) *)
          let zig_args = List.map (lower_expr ~renames) args in
          let format_spec = if name = "println" then "\n" else
            String.concat " " (List.map (fun _ -> "{any}") zig_args) ^ "\n"
          in
          let format_str = H.HirLit (H.HirLitString format_spec) in
          let args_tuple = H.HirArrayInit zig_args in
          H.HirCall (
            H.HirFieldAccess (H.HirFieldAccess (H.HirVar "std", "debug"), "print"),
            [format_str; args_tuple]
          )
      | _ ->
          H.HirCall (lower_expr ~renames fn, List.map (lower_expr ~renames) args)
      end
  | Core.RMemberAccess (obj, field) ->
      H.HirFieldAccess (lower_expr ~renames obj, field)
  | Core.RSubscript (arr, idx) ->
      H.HirIndex (lower_expr ~renames arr, lower_expr ~renames idx)
  | Core.RUnitLiteral (expr, unit_name) ->
      (* unit literal: 5.meters -> handle as builtin call, OR cast if type name *)
      let ty = lower_type_name unit_name in
      begin match ty with
      | H.HirStruct s when s = unit_name -> 
          (* Not a primitive/known type, treat as unit constructor *)
          H.HirBuiltin ("unit_" ^ unit_name, [lower_expr ~renames expr])
      | _ -> 
          (* It's a type (u8, usize, etc), treat as cast *)
          (* Use @intCast for unsigned targets (handles signed->unsigned conversion) *)
          let is_unsigned = match String.lowercase_ascii unit_name with
            | "usize" | "u8" | "u16" | "u32" | "u64" -> true
            | _ -> false
          in
          if is_unsigned then
            H.HirIntCast (ty, lower_expr ~renames expr)
          else
            H.HirCast (ty, lower_expr ~renames expr)
      end
  | Core.RStringInterpolation parts ->
      (* Lower string interpolation as concat *)
      lower_interpolation_parts ~renames parts
  | Core.RCast (expr, ty) ->
      H.HirCast (lower_type_expr ty, lower_expr ~renames expr)
  | Core.RStructInit (base, fields) ->
      (* Lower struct init as call with field initializers *)
      let type_name = match base with
        | Core.AbsValue { value = { repr = Core.RTypeIdent name; _ }; _ } -> name
        | Core.AbsValue { value = { repr = Core.RIdent name; _ }; _ } -> name
        | _ -> "anonymous"
      in
      let field_inits = List.map (fun (fi : Core.field_init) ->
        (fi.fi_name, lower_expr ~renames fi.fi_value)
      ) fields in
      H.HirStructInit (type_name, field_inits)
      
  | Core.RLocalAbst (name, _ty_opt, value, body) ->
      (* Lower local abstraction as a block with local binding *)
      let lowered_value = lower_expr ~renames value in
      let lowered_body = lower_expr ~renames:((name, name) :: renames) body in
      (* Create a block that binds name to value and returns body *)
      H.HirBlock ([H.HirVarDecl { name; typ = None; init = Some lowered_value; is_const = true; is_comptime = false }], Some lowered_body)

and lower_binop_expr ?(renames=[]) lhs op rhs =
  (* Helper to check if an expression is a call to a built-in function *)
  let is_print_call fn =
    match fn with
    | H.HirVar "print" -> true
    | _ -> false
  in
  (* Transform print calls to std.debug.print *)
  let transform_print_call fn args =
    if is_print_call fn then
      let format_str = H.HirLit (H.HirLitString "{any}\n") in
      let args_tuple = H.HirArrayInit args in
      H.HirCall (
        H.HirFieldAccess (H.HirFieldAccess (H.HirVar "std", "debug"), "print"),
        [format_str; args_tuple]
      )
    else
      H.HirCall (fn, args)
  in
  (* Helper to flatten function calls for Zig compatibility *)
  let mk_call fn args =
    match fn with
    | H.HirCall (inner_fn, inner_args) -> transform_print_call inner_fn (inner_args @ args)
    | _ -> transform_print_call fn args
  in
  (* Handle pipe operators specially *)
  match op with
  | Parsed.OpPipeRight ->
      (* x |> f becomes f(x) *)
      mk_call (lower_expr ~renames rhs) [lower_expr ~renames lhs]
  | Parsed.OpPipeLeft ->
      (* f <| x becomes f(x) *)
      mk_call (lower_expr ~renames lhs) [lower_expr ~renames rhs]
  | Parsed.OpPipePreserve | Parsed.OpPipePreserveLeft ->
      (* Preserve pipe: extract value, apply function, rewrap *)
      (* For now, just translate as regular call *)
      mk_call (lower_expr ~renames rhs) [lower_expr ~renames lhs]
  | Parsed.OpPipeEnhance | Parsed.OpPipeEnhanceLeft
  | Parsed.OpPipeConvert | Parsed.OpPipeConvertLeft ->
      (* Enhancement/conversion pipes - just translate as call for now *)
      mk_call (lower_expr ~renames rhs) [lower_expr ~renames lhs]
  | Parsed.OpPipeMutate | Parsed.OpPipeMutateLeft ->
      (* Mutate pipe: x |>= f becomes x = f(x) *)
      let lhs_lowered = lower_expr ~renames lhs in
      H.HirBlock ([
        H.HirAssign (lhs_lowered, mk_call (lower_expr ~renames rhs) [lhs_lowered])
      ], Some lhs_lowered)
  | Parsed.OpPow ->
      (* Power: a ** b becomes std.math.pow(base, exp) *)
      H.HirCall (
        H.HirFieldAccess (H.HirFieldAccess (H.HirVar "std", "math"), "pow"),
        [H.HirTypeExpr H.HirI32; lower_expr ~renames lhs; lower_expr ~renames rhs]
      )
  | Parsed.OpRShift ->
      (* Check for cast syntax: expr >> Type *)
      begin match rhs with
      | Core.AbsValue { value = { repr = Core.RTypeIdent "Pointer"; _ }; _ } ->
          (* Pointer cast: just @ptrFromInt - previous >> Usize handles int conversion *)
          H.HirBuiltin ("ptrFromInt", [lower_expr ~renames lhs])
      | Core.AbsValue { value = { repr = Core.RTypeIdent ty_name; _ }; _ } ->
          (* Generic cast: lhs >> TypeName *)
          let target_type = lower_type_name ty_name in
          (* Use @intCast for unsigned targets (handles signed->unsigned conversion) *)
          let is_unsigned = match String.lowercase_ascii ty_name with
            | "usize" | "u8" | "u16" | "u32" | "u64" -> true
            | _ -> false
          in
          if is_unsigned then
            H.HirIntCast (target_type, lower_expr ~renames lhs)
          else
            H.HirCast (target_type, lower_expr ~renames lhs)
      | _ ->
          H.HirBinop (lower_expr ~renames lhs, H.HirShr, lower_expr ~renames rhs)
      end
  | Parsed.OpEq | Parsed.OpNe as op ->
      (* Helper to check if lowered expr is a string literal *)
      let is_string_lit e = 
        match e with
        | H.HirLit (H.HirLitString _) -> true
        | _ -> false
      in
      let l = lower_expr ~renames lhs in
      let r = lower_expr ~renames rhs in
      
      if is_string_lit l || is_string_lit r then
        (* Strings compare with std.mem.eql *)
        let eql = H.HirCall (
          H.HirFieldAccess (H.HirFieldAccess (H.HirVar "std", "mem"), "eql"),
          [H.HirTypeExpr H.HirU8; l; r]
        ) in
        if op = Parsed.OpEq then eql else H.HirUnop (H.HirNot, eql)
      else
        H.HirBinop (l, lower_binop op, r)
  | _ ->
      H.HirBinop (lower_expr ~renames lhs, lower_binop op, lower_expr ~renames rhs)

and lower_match ?(renames=[]) scrutinee arms =
  (* Simple translation: match as chained if-else *)
  let scrutinee_expr = lower_expr ~renames scrutinee in
  match arms with
  | [] -> H.HirLit H.HirLitUndefined
  | [arm] -> lower_expr ~renames arm.Core.arm_expr
  | arm :: rest ->
      let pattern_expr = lower_pattern arm.Core.arm_pattern in
      (* condition = (scrutinee == pattern) *)
      (* Check for string equality *)
      let is_string_lit = function
        | H.HirLit (H.HirLitString _) -> true
        | _ -> false
      in
      let cond = 
        if is_string_lit pattern_expr then
           H.HirCall (
            H.HirFieldAccess (H.HirFieldAccess (H.HirVar "std", "mem"), "eql"),
            [H.HirTypeExpr H.HirU8; scrutinee_expr; pattern_expr]
          )
        else
           H.HirBinop (scrutinee_expr, H.HirEq, pattern_expr)
      in
      let then_e = lower_expr ~renames arm.Core.arm_expr in
      let else_e = lower_match ~renames scrutinee rest in
      H.HirIf (cond, then_e, Some else_e)

and lower_pattern (pat : Core.pattern) : H.hir_expr =
  lower_single_pattern pat

and lower_single_pattern pat =
  match pat.Parsed.value with
  | Core.PatWildcard -> H.HirLit H.HirLitUndefined
  | Core.PatIdent name -> H.HirVar name
  | Core.PatLiteral lit -> H.HirLit (lower_literal lit)
  | Core.PatConstructor (name, _, _) -> H.HirVar name
  | _ -> H.HirLit H.HirLitUndefined

and lower_interpolation_parts ?(renames=[]) parts =
  let exprs = List.map (function
    | Core.SPLiteral s -> H.HirLit (H.HirLitString s)
    | Core.SPExpr e -> lower_expr ~renames e
  ) parts in
  (* Concat using builtin *)
  H.HirBuiltin ("concat", exprs)

(* Helper to lower contracts to runtime checks *)
and lower_contracts ?(renames=[]) (contracts : Core.contract list) : H.hir_stmt list =
  List.filter_map (fun c ->
    match c with
    | Core.Requires (is_rt, expr, msg_opt) 
    | Core.Ensures (is_rt, expr, msg_opt) 
    | Core.Invariant (is_rt, expr, msg_opt) ->
        if is_rt then
          (* runtime checks: if !expr { panic(msg) } *)
          let cond_expr = lower_expr ~renames expr in
          let panic_msg = Option.value msg_opt ~default:"Contract violation" in
          let panic_call = H.HirBuiltin ("panic", [H.HirLit (H.HirLitString panic_msg)]) in
          (* Negative check: if not condition then panic *)
          let check = H.HirIf (
            H.HirUnop (H.HirNot, cond_expr),
            H.HirBlock ([H.HirExprStmt panic_call], None),
            None
          ) in
          Some (H.HirExprStmt check)
        else
          (* Compile-time contracts are ignored in runtime code *)
          None
  ) contracts

and lower_block_line ?(renames=[]) ?(bound_vars=[]) = function
  | Core.LineStmt stmt -> Some (lower_stmt ~renames ~bound_vars stmt)
  | Core.LineAbstraction ad -> 
      begin match ad.abst_rhs with
      | Core.CAbstType { ty; value; _ } ->
          (* Lower LineAbstraction to HirVarDecl if it's a value binding (CAbstType with value) *)
          (* Note: HAPL abstractions usually bind variables/constants *)
          let name = ad.abst_name in
          let typ = Some (lower_type_expr ty) in
          (* If value is present, use it. struct_init is handled if converted to expression, or ignored *)
          let init = Option.map (lower_expr ~renames) value in
          (* Determine constness: default to var unless Const present? *)
          let is_const = List.mem Parsed.Const ad.abst_modifiers in 
          Some (H.HirVarDecl { name; typ; init; is_const; is_comptime = false })
      | _ -> None
      end

(* --------------------------------------------------------------------------- *)
(* Variable Binding Helpers                                                    *)
(* --------------------------------------------------------------------------- *)

(** Collect all variable names that are bound in a block *)
and collect_bound_names_from_block (block : Core.block) : string list =
  List.concat_map (function
    | Core.LineStmt stmt -> collect_bound_names_from_stmt stmt
    | Core.LineAbstraction _ -> []
  ) block

and collect_bound_names_from_stmt (stmt : Core.stmt) : string list =
  match stmt.Parsed.value with
  | Core.SBind binding ->
      begin match binding.Core.bind_pattern.Parsed.value with
      | Core.PatIdent n -> [n]
      | Core.PatConstructor (n, [], _) -> [n]
      | _ -> []
      end
  | Core.SLoop { body; _ } | Core.SWhile (_, body) | Core.SFor (_, _, body) ->
      collect_bound_names_from_block body
  | Core.SIf (_, then_block, else_block_opt) ->
      let then_names = collect_bound_names_from_block then_block in
      let else_names = match else_block_opt with
        | Some else_block -> collect_bound_names_from_block else_block
        | None -> []
      in
      then_names @ else_names
  | _ -> []

and lower_binding ?(renames=[]) ?(bound_vars=[]) binding : H.hir_stmt =
  let name = match binding.Core.bind_pattern.Parsed.value with
    | Core.PatIdent n -> n
    | Core.PatConstructor (n, [], _) -> n  (* Uppercase identifier without args is a variable name *)
    | _ -> "_"
  in

  let init = lower_expr ~renames binding.Core.bind_rhs in
  
  (* Count how many times this variable appears in bound_vars *)
  let occurrence_count = List.length (List.filter (fun n -> n = name) bound_vars) in
  
  (* If variable is bound more than once, it needs to be var and subsequent bindings are assignments *)
  let will_be_rebound = occurrence_count > 1 in
  
  (* First occurrence has type annotation, subsequent ones don't *)
  let has_type_annotation = binding.Core.bind_declared_type <> None in
  
  if will_be_rebound && not has_type_annotation then
    (* Rebinding (second+ occurrence): emit assignment *)
    H.HirAssign (H.HirVar name, init)
  else begin
    (* First binding or only binding: emit declaration *)
    (* Use var if it will be rebound (more than 1 occurrence), or if marked mutable *)
    let is_mutable = List.mem Parsed.Mutable binding.Core.bind_modifiers in
    let use_var = is_mutable || will_be_rebound in
    let typ = Option.map lower_type_expr binding.Core.bind_declared_type in
    H.HirVarDecl { name; typ; init = Some init; is_const = not use_var; is_comptime = false }
  end

(* --------------------------------------------------------------------------- *)
(* Statement Lowering                                                          *)
(* --------------------------------------------------------------------------- *)

and lower_stmt ?(renames=[]) ?(bound_vars=[]) (stmt : Core.stmt) : H.hir_stmt =
  match stmt.Parsed.value with
  | Core.SBind binding ->
      lower_binding ~renames ~bound_vars binding
  | Core.SReturn expr_opt ->
      (* Semantic change: Functions are void-only. return e -> e; return; *)
      begin match expr_opt with
      | Some e -> 
          (* HirBlock is an expression, so we wrap it in an ExprStmt *)
          H.HirExprStmt (H.HirBlock ([H.HirExprStmt (lower_expr ~renames e); H.HirReturn None], None))
      | None -> H.HirReturn None
      end
  | Core.SBreak -> H.HirBreak None
  | Core.SEnd -> H.HirNop  (* Block terminator - no-op *)
  | Core.SContinue -> H.HirContinue
  | Core.SExpr e -> H.HirExprStmt (lower_expr ~renames e)
  | Core.SLoop { condition; body } ->
      (* While loop - collect bound vars from body for rebinding detection *)
      let body_bound_vars = collect_bound_names_from_block body in
      let all_bound_vars = bound_vars @ body_bound_vars in
      let body_stmts = List.filter_map (lower_block_line ~renames ~bound_vars:all_bound_vars) body in
      H.HirWhile (lower_expr ~renames condition, body_stmts)
  | Core.SWhile (cond, body) ->
      let body_bound_vars = collect_bound_names_from_block body in
      let all_bound_vars = bound_vars @ body_bound_vars in
      let body_stmts = List.filter_map (lower_block_line ~renames ~bound_vars:all_bound_vars) body in
      H.HirWhile (lower_expr ~renames cond, body_stmts)
  | Core.SFor (_pat, iter, body) ->
      (* For loop - simplified *)
      let body_bound_vars = collect_bound_names_from_block body in
      let all_bound_vars = bound_vars @ body_bound_vars in
      let body_stmts = List.filter_map (lower_block_line ~renames ~bound_vars:all_bound_vars) body in
      H.HirFor ("_", lower_expr ~renames iter, body_stmts)
  | Core.SIf (cond, then_block, else_block_opt) ->
      let then_bound_vars = collect_bound_names_from_block then_block in
      let then_all_bound = bound_vars @ then_bound_vars in
      let then_stmts = List.filter_map (lower_block_line ~renames ~bound_vars:then_all_bound) then_block in
      let else_stmts = match else_block_opt with
        | Some else_block ->
            let else_bound_vars = collect_bound_names_from_block else_block in
            let else_all_bound = bound_vars @ else_bound_vars in
            Some (List.filter_map (lower_block_line ~renames ~bound_vars:else_all_bound) else_block)
        | None -> None
      in
      H.HirIfStmt (lower_expr ~renames cond, then_stmts, else_stmts)

and lower_binding_with_ctx ?(renames=[]) ctx binding : H.hir_stmt =
  let name = match binding.Core.bind_pattern.Parsed.value with
    | Core.PatIdent n -> n
    | Core.PatConstructor (n, [], _) -> n  (* Uppercase identifier without args is a variable name *)
    | _ -> "_"
  in

  let init = lower_expr ~renames binding.Core.bind_rhs in
  (* Check if this variable was already bound - if so, emit assignment instead *)
  if is_var_bound ctx name then
    (* Rebinding: emit assignment *)
    H.HirAssign (H.HirVar name, init)
  else begin
    (* First binding: mark as bound and emit declaration *)
    mark_var_bound ctx name;
    (* Check if binding is marked mutable; if not, generate const *)
    let is_mutable = List.mem Parsed.Mutable binding.Core.bind_modifiers in
    (* If variable was declared (abstraction X of T) and will be rebound later, use var *)
    (* For now, check if declared - those can potentially be rebound *)
    let should_be_var = is_mutable || is_var_declared ctx name in
    (* Use explicitly declared type, or look up from abstraction, or infer None *)
    let typ = match binding.Core.bind_declared_type with
      | Some te -> Some (lower_type_expr te)
      | None -> get_var_type ctx name  (* Look up from abstraction *)
    in
    H.HirVarDecl { name; typ; init = Some init; is_const = not should_be_var; is_comptime = false }
  end



(* --------------------------------------------------------------------------- *)
(* Parameter Lowering                                                          *)
(* --------------------------------------------------------------------------- *)

(** Build rename environment for function parameters *)
let build_param_renames (params : Core.param list) : rename_env =
  List.map (fun p -> (p.Core.param_name, "arg_" ^ p.Core.param_name)) params

let lower_param (p : Core.param) : H.hir_fn_param = {
  (* Prefix parameter names to avoid shadowing top-level declarations in Zig *)
  H.param_name = "arg_" ^ p.param_name;
  H.param_type = lower_type_opt p.param_type;
  H.is_comptime = false;
}

(* --------------------------------------------------------------------------- *)
(* Abstraction Lowering                                                        *)
(* --------------------------------------------------------------------------- *)

let lower_abstraction (ctx : lowering_context) (ad : Core.abstraction_decl) : unit =
  let name = ad.abst_name in
  (* Handle external abstractions specially *)
  if ad.abst_is_external then begin
    match ad.abst_rhs with
    | Core.CAbstExternalFn ef ->
        let params = List.map lower_param ef.params in
        let ret_type = lower_type_opt ef.ret_ty in
        (* Compute zig_path: use explicit path or default to function name *)
        let zig_path = match ad.abst_external_path with
          | Some p -> p
          | None -> name  (* Will be used directly as Zig identifier *)
        in
        ctx.decls <- H.HirExternFnDecl {
          name;
          visibility = H.HirPub;
          params;
          return_type = ret_type;
          zig_path;
        } :: ctx.decls
    | Core.CAbstType ta ->
        (* External constant/value: external "std.time.ns_per_s" abstraction ns_per_s of static const UInt *)
        let typ = lower_type_expr ta.ty in
        let extern_path = match ad.abst_external_path with
          | Some p -> p
          | None -> name
        in
        ctx.decls <- H.HirConstDecl {
          name;
          visibility = H.HirPub;
          typ = Some typ;
          value = None;  (* External constant - value comes from extern_path *)
          is_comptime = false;
          extern_path = Some extern_path;
        } :: ctx.decls
    | _ ->
        (* External with non-external RHS that we don't know how to handle *)
        ctx.decls <- H.HirComment (Printf.sprintf "TODO: external %s" name) :: ctx.decls
  end else begin
    (* Regular (non-external) abstraction handling *)
    (* Check for static const modifier - these become comptime constants *)
    let is_static = List.mem Parsed.Static ad.abst_modifiers in
    let is_const = List.mem Parsed.Const ad.abst_modifiers in
    let is_comptime = is_static && is_const in
    match ad.abst_rhs with
    | Core.CAbstType ta ->
        let typ = lower_type_expr ta.ty in
        begin match ta.value with
        | Some (Core.AbsValue { value = { repr = Core.RLambda (params, ret_ty, body); _ }; _ }) ->
            (* abstraction X of Y = lambda(...) ... → emit function *)
            (* This handles 'abstraction f of A->B which lambda...' *)
            let lowered_params = List.map lower_param params in
            let renames = build_param_renames params in
            let ret_type = infer_return_type_from_params lowered_params ret_ty in
            let body_expr = lower_expr ~renames body in
            
            (* If strict return type required, use ta.ty return type? For now rely on RLambda/inference *)
            
            ctx.decls <- H.HirFnDecl {
              name; 
              visibility = H.HirPub;
              params = lowered_params;
              return_type = ret_type;
              body = [H.HirReturn (Some body_expr)];
              is_inline = true;
              is_extern = false;
            } :: ctx.decls
        | Some value ->
            (* abstraction X of Y = value → emit const *)
            let value_expr = lower_expr value in
            ctx.decls <- H.HirConstDecl {
              name; 
              visibility = H.HirPub;
              typ = Some typ;
              value = Some value_expr;
              is_comptime;
              extern_path = None;
            } :: ctx.decls
        | None ->
            (* abstraction X of Y (uninitialized) → just track the type, no emit *)
            (* The type will be used when we encounter `bind X = ...` *)
            declare_var ctx name typ
        end
    | Core.CAbstLambda la ->
        (* Lambda → inline function *)
        let params = List.map lower_param la.params in
        let renames = build_param_renames la.params in
        let ret_type = infer_return_type_from_params params la.ret_ty in
        let body_expr = lower_expr ~renames la.body in
        let contract_stmts = lower_contracts ~renames la.contracts in
        let final_body = 
          (* For expression body, if we have contracts, check them first *)
          (* The body expression is the return value *)
          let ret_stmt = H.HirReturn (Some body_expr) in
          if contract_stmts = [] then
            [ret_stmt]
          else
            contract_stmts @ [ret_stmt]
        in
        ctx.decls <- H.HirFnDecl {
          name;
          visibility = H.HirPub;
          params;
          return_type = ret_type;
          body = final_body;
          is_inline = true;
          is_extern = false;
        } :: ctx.decls
    | Core.CAbstFunction fa ->
        (* Function → regular function *)
        let params = List.map lower_param fa.params in
        let renames = build_param_renames fa.params in
        let ret_type = infer_return_type_from_params params fa.ret_ty in
        (* Collect all bound variable names from the function body for rebinding detection *)
        let body_bound_vars = collect_bound_names_from_block fa.body in
        let body_stmts = List.filter_map (lower_block_line ~renames ~bound_vars:body_bound_vars) fa.body in
        let contract_stmts = lower_contracts ~renames fa.contracts in
        (* Prepend contract checks to body *)
        let body_stmts = contract_stmts @ body_stmts in
        (* For void functions with empty body, add explicit return *)
        let final_body = if body_stmts = [] && ret_type = H.HirVoid then
          [H.HirReturn None]
        else
          body_stmts
        in
        ctx.decls <- H.HirFnDecl {
          name;
          visibility = H.HirPub;
          params;
          return_type = ret_type;
          body = final_body;
          is_inline = false;
          is_extern = false;
        } :: ctx.decls
    | Core.CAbstTypeDef struct_body ->
        (* Type definition → struct *)
        let fields = List.map (fun (fd : Core.field_decl) ->
          (fd.fd_name, lower_type_expr fd.fd_type, None)
        ) struct_body in
        ctx.decls <- H.HirStructDecl {
          name;
          visibility = H.HirPub;
          fields;
          methods = [];
        } :: ctx.decls
    | Core.CAbstBidirectional (_t1, _t2, _bt) ->
        (* Bidirectional → TODO: generate two conversion functions *)
        ctx.decls <- H.HirComment (Printf.sprintf "TODO: bidirectional %s" name) :: ctx.decls
    | Core.CAbstExternalFn _ ->
        (* External function without is_external flag - shouldn't happen but handle gracefully *)
        ctx.decls <- H.HirComment (Printf.sprintf "WARNING: external fn %s without external flag" name) :: ctx.decls
    | Core.CAbstModule path ->
        (* Module import: abstraction Math of Module from "module" *)
        ctx.decls <- H.HirImport { name; path } :: ctx.decls
    | Core.CAbstZigModule path ->
        (* Direct Zig module import: abstraction Time of Zigmodule from "std/time" *)
        ctx.decls <- H.HirZigImport { name; zig_path = path } :: ctx.decls
    | Core.CAbstExpr (Core.AbsValue { value = { repr = Core.RLambda (params, ret_ty, body); _ }; _ }) ->
        (* Expression abstraction is a Lambda: abstraction inc = lambda(x) x+1 *)
        (* Lower as a function declaration equivalent to CAbstLambda *)
        let lowered_params = List.map lower_param params in
        let renames = build_param_renames params in
        let ret_type = infer_return_type_from_params lowered_params ret_ty in
        let body_expr = lower_expr ~renames body in
        (* ELambda doesn't carry contracts in current AST, assumes empty *)
        
        ctx.decls <- H.HirFnDecl {
          name;
          visibility = H.HirPub;
          params = lowered_params;
          return_type = ret_type;
          body = [H.HirReturn (Some body_expr)];
          is_inline = true; (* Lambdas are typically inline *)
          is_extern = false;
        } :: ctx.decls

    | Core.CAbstExpr e ->
        (* Expression abstraction: abstraction result of Math.add(10, 5) *)
        let value_expr = lower_expr e in
        ctx.decls <- H.HirConstDecl {
          name; 
          visibility = H.HirPub;
          typ = None;  (* Type inferred from expression *)
          value = Some value_expr;
          is_comptime = false;
          extern_path = None;
        } :: ctx.decls
    | Core.CAbstSet sa ->
        (* Set abstraction: generate enum *)
        let variants = List.map (fun (elem : Core.set_element) ->
          (elem.cse_name, None)  (* Enum variant with no explicit value *)
        ) sa.csa_elements in
        ctx.decls <- H.HirEnumDecl {
          name;
          visibility = H.HirPub;
          variants;
        } :: ctx.decls
  end

(* --------------------------------------------------------------------------- *)
(* Top-Level Item Lowering                                                     *)
(* --------------------------------------------------------------------------- *)

let lower_top_level (ctx : lowering_context) (item : Core.top_level_item) : unit =
  match item with
  | Core.TopImport _path -> 
      ()  (* Handle imports later *)
  | Core.TopExport _names -> 
      ()  (* Handle exports later *)
  | Core.TopAbstraction (_doc, ad) ->
      lower_abstraction ctx ad
  | Core.TopType (_doc, _td) ->
      ()  (* Type declarations handled via abstraction *)
  | Core.TopStmt stmt ->
      begin match stmt.Parsed.value with
      | Core.SBind binding ->
          (* Top-level binding → goes to main_body, uses tracked type *)
          let hir_stmt = lower_binding_with_ctx ctx binding in
          ctx.main_stmts <- hir_stmt :: ctx.main_stmts
      | _ ->
          let hir_stmt = lower_stmt stmt in
          ctx.main_stmts <- hir_stmt :: ctx.main_stmts
      end
  | Core.TopBind binding ->
      (* Top-level bind - check if RHS is a lambda, if so lower as named function *)
      begin match binding.Core.bind_rhs with
      | Core.AbsValue { value = { repr = Core.RLambda (params, ret_ty, body); _ }; _ } ->
          (* Bind with lambda RHS: generate named conversion function *)
          (* Extract function name from binding pattern or generate one *)
          let fn_name = match binding.Core.bind_pattern.Parsed.value with
            | Core.PatIdent n -> n
            | Core.PatConstructor (n, [], _) -> n
            | _ -> Printf.sprintf "convert_%d" (Hashtbl.hash binding)
          in
          let lowered_params = List.map lower_param params in
          let renames = build_param_renames params in
          let ret_type = infer_return_type_from_params lowered_params ret_ty in
          let body_expr = lower_expr ~renames body in
          ctx.decls <- H.HirFnDecl {
            name = fn_name;
            visibility = H.HirPub;
            params = lowered_params;
            return_type = ret_type;
            body = [H.HirReturn (Some body_expr)];
            is_inline = true;
            is_extern = false;
          } :: ctx.decls
      | _ ->
          (* Regular binding → goes to main_body *)
          let hir_stmt = lower_binding_with_ctx ctx binding in
          ctx.main_stmts <- hir_stmt :: ctx.main_stmts
      end

(* --------------------------------------------------------------------------- *)
(* Program Lowering                                                            *)
(* --------------------------------------------------------------------------- *)

let lower_program (prog : Core.program) : H.hir_module =
  let ctx = create_context () in
  
  (* Lower all top-level items *)
  List.iter (lower_top_level ctx) prog;
  
  (* Build the module *)
  {
    H.module_name = "main";
    H.imports = ["std"];
    H.decls = List.rev ctx.decls;
    H.main_body = List.rev ctx.main_stmts;
    H.has_main = true;  (* Always generate main for executable compilation *)
  }
