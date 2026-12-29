(* lib/codegen/emit.ml *)
(** Zig source code emitter - converts Zig AST to source code strings *)

open Zig_ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Zig Keyword Escaping                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Zig reserved keywords that cannot be used as identifiers *)
let zig_keywords = [
  (* Keywords *)
  "addrspace"; "align"; "allowzero"; "and"; "anyframe"; "anytype"; "asm";
  "async"; "await"; "break"; "catch"; "comptime"; "const"; "continue";
  "defer"; "else"; "enum"; "errdefer"; "error"; "export"; "extern"; "fn";
  "for"; "if"; "inline"; "linksection"; "noalias"; "nosuspend"; "null";
  "opaque"; "or"; "orelse"; "packed"; "pub"; "resume"; "return"; "struct";
  "suspend"; "switch"; "test"; "threadlocal"; "try"; "type"; "undefined";
  "union"; "unreachable"; "usingnamespace"; "var"; "volatile"; "while";
  (* std.testing uses these *)
  "expect"; "expectEqual";
]

(** Escape an identifier if it conflicts with a Zig keyword *)
let escape_ident name =
  if List.mem name zig_keywords then name ^ "_"
  else name

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Indentation Helpers                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let indent_str n = String.make (n * 4) ' '

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Emission                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let rec emit_type = function
  | ZigVoid -> "void"
  | ZigBool -> "bool"
  | ZigI8 -> "i8" | ZigI16 -> "i16" | ZigI32 -> "i32" | ZigI64 -> "i64" | ZigI128 -> "i128"
  | ZigU8 -> "u8" | ZigU16 -> "u16" | ZigU32 -> "u32" | ZigU64 -> "u64" | ZigU128 -> "u128"
  | ZigU0 -> "u0" | ZigU1 -> "u1"
  | ZigF16 -> "f16" | ZigF32 -> "f32" | ZigF64 -> "f64" | ZigF80 -> "f80" | ZigF128 -> "f128"
  | ZigUsize -> "usize" | ZigIsize -> "isize"
  | ZigComptime t -> "comptime " ^ emit_type t
  | ZigPointer (t, kind, is_const, is_vol) ->
      emit_pointer_kind kind ^
      (if is_const then "const " else "") ^
      (if is_vol then "volatile " else "") ^
      emit_type t
  | ZigArray (t, Some 0) -> Printf.sprintf "[_]%s" (emit_type t)  (* Inferred length *)
  | ZigArray (t, Some n) -> Printf.sprintf "[%d]%s" n (emit_type t)
  | ZigArray (t, None) -> Printf.sprintf "[]%s" (emit_type t)
  | ZigSlice t -> Printf.sprintf "[]const %s" (emit_type t)
  | ZigTuple ts ->
      let types_str = String.concat ", " (List.map emit_type ts) in
      Printf.sprintf "struct { %s }" types_str
  | ZigOptional t -> "?" ^ emit_type t
  | ZigError t -> "!" ^ emit_type t
  | ZigStruct name -> name
  | ZigEnum name -> name
  | ZigUnion name -> name
  | ZigFn (params, ret) -> 
      Printf.sprintf "fn(%s) %s" 
        (String.concat ", " (List.map emit_type params))
        (emit_type ret)
  | ZigAnytype -> "anytype"
  | ZigType -> "type"

and emit_pointer_kind = function
  | PtrSingle -> "*"
  | PtrMany -> "[*]"
  | PtrSlice -> "[]"
  | PtrCPointer -> "[*c]"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literal Emission                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_literal = function
  | ZigIntLit n -> string_of_int n
  | ZigFloatLit f -> 
      let s = Printf.sprintf "%g" f in
      if String.contains s '.' || String.contains s 'e' then s else s ^ ".0"
  | ZigStringLit s -> Printf.sprintf "\"%s\"" (String.escaped s)
  | ZigCharLit c -> Printf.sprintf "'%s'" (Char.escaped c)
  | ZigBoolLit true -> "true"
  | ZigBoolLit false -> "false"
  | ZigNullLit -> "null"
  | ZigUndefinedLit -> "undefined"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binary/Unary Operator Emission                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_binop = function
  | ZigAdd -> "+" | ZigSub -> "-" | ZigMul -> "*" | ZigDiv -> "/" | ZigMod -> "%"
  | ZigEq -> "==" | ZigNe -> "!=" | ZigLt -> "<" | ZigLe -> "<=" | ZigGt -> ">" | ZigGe -> ">="
  | ZigAnd -> "and" | ZigOr -> "or"
  | ZigBitAnd -> "&" | ZigBitOr -> "|" | ZigBitXor -> "^"
  | ZigShl -> "<<" | ZigShr -> ">>"

let emit_unop = function
  | ZigNeg -> "-" | ZigNot -> "!" | ZigBitNot -> "~"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Expression Emission                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if an expression represents the unit value () *)
let is_unit_expr = function
  | ZigIdent "()" -> true
  | _ -> false

let rec emit_expr = function
  | ZigLiteral lit -> emit_literal lit
  (* Handle unit literal "()" specially - convert to correct Zig void value *)
  | ZigIdent "()" -> "void{}"
  | ZigIdent name -> escape_ident name
  | ZigFieldAccess (obj, field) ->
      (* Numeric fields (tuple access) need @"0" syntax in Zig *)
      let field_str = 
        if String.length field > 0 && field.[0] >= '0' && field.[0] <= '9' 
        then Printf.sprintf "@\"%s\"" field
        else field
      in
      Printf.sprintf "%s.%s" (emit_expr obj) field_str
  | ZigArrayAccess (arr, idx) -> Printf.sprintf "%s[%s]" (emit_expr arr) (emit_expr idx)
  | ZigCall (func, args) ->
      (* Filter out unit () arguments *)
      let non_unit_args = List.filter (fun arg -> not (is_unit_expr arg)) args in
      Printf.sprintf "%s(%s)" (emit_expr func) (String.concat ", " (List.map emit_expr non_unit_args))
  | ZigBinOp (l, op, r) -> Printf.sprintf "(%s %s %s)" (emit_expr l) (emit_binop op) (emit_expr r)
  | ZigUnOp (op, e) -> Printf.sprintf "%s%s" (emit_unop op) (emit_expr e)
  | ZigCast (ty, e) -> Printf.sprintf "@as(%s, %s)" (emit_type ty) (emit_expr e)
  | ZigStructInit (ty, fields) ->
      let field_strs = List.map (fun (name, value) -> Printf.sprintf ".%s = %s" name (emit_expr value)) fields in
      Printf.sprintf "%s{ %s }" (emit_type ty) (String.concat ", " field_strs)
  | ZigArrayInit elems ->
      Printf.sprintf ".{ %s }" (String.concat ", " (List.map emit_expr elems))
  | ZigBlock (label, stmts) ->
      let label_str = match label with Some l -> l ^ ": " | None -> "" in
      Printf.sprintf "%s{\n%s}" label_str (emit_stmts 1 stmts)
  | ZigIf (cond, then_e, else_e) ->
      begin match else_e with
      | Some e -> Printf.sprintf "if (%s) %s else %s" (emit_expr cond) (emit_expr then_e) (emit_expr e)
      | None -> Printf.sprintf "if (%s) %s" (emit_expr cond) (emit_expr then_e)
      end
  | ZigSwitch (scrutinee, cases) ->
      Printf.sprintf "switch (%s) {\n%s}" (emit_expr scrutinee) (emit_switch_cases 1 cases)
  | ZigComptime e -> Printf.sprintf "comptime %s" (emit_expr e)
  | ZigTry e -> Printf.sprintf "try %s" (emit_expr e)
  | ZigCatch (e, default) -> Printf.sprintf "%s catch %s" (emit_expr e) (emit_expr default)
  | ZigOrelse (e, default) -> Printf.sprintf "%s orelse %s" (emit_expr e) (emit_expr default)
  | ZigDeref e -> Printf.sprintf "%s.*" (emit_expr e)
  | ZigAddressOf e -> Printf.sprintf "&%s" (emit_expr e)
  | ZigBuiltin (name, args) ->
      let name = if String.length name > 0 && name.[0] = '@' then name else "@" ^ name in
      Printf.sprintf "%s(%s)" name (String.concat ", " (List.map emit_expr args))

and emit_switch_cases indent cases =
  String.concat "" (List.map (emit_switch_case indent) cases)

and emit_switch_case indent case =
  let pat_str = String.concat ", " (List.map emit_expr case.case_pattern) in
  Printf.sprintf "%s%s => %s,\n" (indent_str indent) pat_str (emit_expr case.case_body)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Statement Emission                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

and emit_stmt indent = function
  | ZigVarDecl decl -> emit_var_decl indent decl
  | ZigAssign (lhs, rhs) -> 
      Printf.sprintf "%s%s = %s;\n" (indent_str indent) (emit_expr lhs) (emit_expr rhs)
  | ZigReturn (Some e) when is_unit_expr e -> 
      Printf.sprintf "%sreturn;\n" (indent_str indent)
  | ZigReturn (Some e) -> Printf.sprintf "%sreturn %s;\n" (indent_str indent) (emit_expr e)
  | ZigReturn None -> Printf.sprintf "%sreturn;\n" (indent_str indent)
  | ZigBreak (label, value) ->
      let label_str = match label with Some l -> " :" ^ l | None -> "" in
      let value_str = match value with Some v -> " " ^ emit_expr v | None -> "" in
      Printf.sprintf "%sbreak%s%s;\n" (indent_str indent) label_str value_str
  | ZigContinue label ->
      let label_str = match label with Some l -> " :" ^ l | None -> "" in
      Printf.sprintf "%scontinue%s;\n" (indent_str indent) label_str
  | ZigExpr (ZigIf (_, ZigBlock _, _) as e)
  | ZigExpr (ZigSwitch _ as e)
  | ZigExpr (ZigBlock _ as e) -> 
      Printf.sprintf "%s%s\n" (indent_str indent) (emit_expr e)
  | ZigExpr e -> Printf.sprintf "%s%s;\n" (indent_str indent) (emit_expr e)
  | ZigDefer e -> Printf.sprintf "%sdefer %s;\n" (indent_str indent) (emit_expr e)
  | ZigErrdefer e -> Printf.sprintf "%serrdefer %s;\n" (indent_str indent) (emit_expr e)
  | ZigWhile (cond, body) ->
      let body_str = emit_stmts (indent + 1) body in
      Printf.sprintf "%swhile (%s) {\n%s%s}\n" (indent_str indent) (emit_expr cond) body_str (indent_str indent)
  | ZigFor (var, start_e, end_e, body) ->
      (* Emit as: var i: usize = start; while (i < end) : (i += 1) { body } *)
      let body_str = emit_stmts (indent + 1) body in
      Printf.sprintf "%svar %s: usize = %s;\n%swhile (%s < %s) : (%s += 1) {\n%s%s}\n"
        (indent_str indent) var (emit_expr start_e)
        (indent_str indent) var (emit_expr end_e) var
        body_str (indent_str indent)

and emit_var_decl indent decl =
  (* Handle discard variable "_" specially: emit as assignment "_ = expr" *)
  if decl.var_name = "_" then
    match decl.var_init with
    | Some e -> Printf.sprintf "%s_ = %s;\n" (indent_str indent) (emit_expr e)
    | None -> "" (* Discarding undefined/nothing is a no-op *)
  else
    let const_or_var = if decl.var_is_const then "const" else "var" in
    let comptime_str = if decl.var_is_comptime then "comptime " else "" in
    let type_str = match decl.var_type with 
      | Some t -> 
          let s = emit_type t in
          if s = "" then "" else ": " ^ s
      | None -> "" 
    in
    let init_str = match decl.var_init with Some e -> " = " ^ emit_expr e | None -> " = undefined" in
    Printf.sprintf "%s%s%s %s%s%s;\n" (indent_str indent) comptime_str const_or_var decl.var_name type_str init_str

and emit_stmts indent stmts =
  String.concat "" (List.map (emit_stmt indent) stmts)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Function Emission                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_visibility = function
  | ZigPub -> "pub "
  | ZigPrivate -> ""
  | ZigExport -> "export "

let emit_fn_param param =
  let comptime_str = if param.param_is_comptime then "comptime " else "" in
  Printf.sprintf "%s%s: %s" comptime_str param.param_name (emit_type param.param_type)

let emit_fn_decl fn =
  let vis = emit_visibility fn.fn_visibility in
  let inline_str = if fn.fn_is_inline then "inline " else "" in
  let extern_str = if fn.fn_is_extern then "extern " else "" in
  let name = escape_ident fn.fn_name in
  let params_str = String.concat ", " (List.map emit_fn_param fn.fn_params) in
  let body_str = emit_stmts 1 fn.fn_body in
  (* Zig functions can't return 'anytype' - default to 'void' *)
  let return_type_str = match fn.fn_return with
    | ZigAnytype -> "void"
    | t -> emit_type t
  in
  Printf.sprintf "%s%s%sfn %s(%s) %s {\n%s}\n" 
    vis extern_str inline_str name params_str return_type_str body_str

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Struct Emission                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_struct_field field =
  let default_str = match field.field_default with 
    | Some e -> " = " ^ emit_expr e 
    | None -> "" 
  in
  Printf.sprintf "    %s: %s%s,\n" field.field_name (emit_type field.field_type) default_str

let emit_struct_decl s =
  let vis = emit_visibility s.struct_visibility in
  let fields_str = String.concat "" (List.map emit_struct_field s.struct_fields) in
  let methods_str = String.concat "\n" (List.map (fun fn -> 
    "    " ^ String.trim (emit_fn_decl fn)
  ) s.struct_methods) in
  Printf.sprintf "%sconst %s = struct {\n%s%s};\n" vis s.struct_name fields_str methods_str

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Const/Enum Emission                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_const_decl c =
  let vis = emit_visibility c.const_visibility in
  let comptime_str = if c.const_is_comptime then "comptime " else "" in
  let type_str = match c.const_type with Some t -> ": " ^ emit_type t | None -> "" in
  Printf.sprintf "%s%sconst %s%s = %s;\n" vis comptime_str c.const_name type_str (emit_expr c.const_value)

let emit_enum_decl e =
  let vis = emit_visibility e.enum_visibility in
  let variants_str = String.concat "" (List.map (fun (name, value) ->
    match value with
    | Some n -> Printf.sprintf "    %s = %d,\n" name n
    | None -> Printf.sprintf "    %s,\n" name
  ) e.enum_variants) in
  Printf.sprintf "%sconst %s = enum {\n%s};\n" vis e.enum_name variants_str

let emit_union_decl u =
  let vis = emit_visibility u.union_visibility in
  let tag_type_str = match u.union_tag_type with 
    | Some t -> Printf.sprintf "(enum(%s))" (emit_type t) 
    | None -> "" 
  in
  let fields_str = String.concat "" (List.map (fun field ->
    Printf.sprintf "    %s: %s,\n" field.union_field_name (emit_type field.union_field_type)
  ) u.union_fields) in
  Printf.sprintf "%sconst %s = union%s {\n%s};\n" vis u.union_name tag_type_str fields_str

(* ─────────────────────────────────────────────────────────────────────────── *)
(* External Import Emission                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_extern_import ei =
  let vis = emit_visibility ei.ext_visibility in
  let path = ei.ext_zig_path in
  let name = ei.ext_name in
  
  (* If path equals name, it means no explicit path was given *)
  if path = name then
    Printf.sprintf "// extern: %s (no explicit path)\n" name
  (* Check if path starts with "@" - these are Zig builtins that need wrapper functions *)
  else if String.length path > 0 && path.[0] = '@' then begin
    (* Generate wrapper function for builtin *)
    (* e.g., @max -> pub inline fn max(a: i64, b: i64) i64 { return @max(a, b); } *)
    let builtin_name = String.sub path 1 (String.length path - 1) in
    let inline_str = "inline " in
    let escaped_name = escape_ident name in
    let params_str = String.concat ", " (List.map emit_fn_param ei.ext_params) in
    let arg_names = List.map (fun p -> p.param_name) ei.ext_params in
    let args_str = String.concat ", " arg_names in
    let ret_type = emit_type ei.ext_return_type in
    let body = Printf.sprintf "return @%s(%s);" builtin_name args_str in
    Printf.sprintf "%s%sfn %s(%s) %s {\n    %s\n}\n" 
      vis inline_str escaped_name params_str ret_type body
  end
  else
    (* Standard library or other imports - generate const alias *)
    let import_expr = 
      (* Check if path starts with "std." *)
      if String.length path >= 4 && String.sub path 0 4 = "std." then
        (* Extract the part after "std." *)
        let rest = String.sub path 4 (String.length path - 4) in
        Printf.sprintf "std.%s" rest
      else
        (* Use as direct identifier reference *)
        path
    in
    Printf.sprintf "%sconst %s = %s;\n" vis name import_expr

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Declaration Emission                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_decl = function
  | ZigFnDecl fn -> emit_fn_decl fn
  | ZigStructDecl s -> emit_struct_decl s
  | ZigEnumDecl e -> emit_enum_decl e
  | ZigUnionDecl u -> emit_union_decl u
  | ZigConstDecl c -> emit_const_decl c
  | ZigComment text -> Printf.sprintf "// %s\n" text
  | ZigExternImport ei -> emit_extern_import ei

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Module Emission                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let emit_import name =
  Printf.sprintf "const std = @import(\"%s\");\n" name

let emit_module m =
  let imports_str = String.concat "" (List.map emit_import m.module_imports) in
  let decls_str = String.concat "\n" (List.map emit_decl m.module_decls) in
  let header = "// Generated by HAPL compiler\n\n" in
  header ^ imports_str ^ (if imports_str <> "" then "\n" else "") ^ decls_str
