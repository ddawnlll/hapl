(* lib/codegen/zig_ast.ml *)
(** Zig AST representation and builder API for HAPL code generation *)

(** ═══════════════════════════════════════════════════════════════════════════
    ZIG TYPE SYSTEM
    ═══════════════════════════════════════════════════════════════════════════ *)

type zig_type =
  | ZigVoid
  | ZigBool
  | ZigI8 | ZigI16 | ZigI32 | ZigI64 | ZigI128
  | ZigU8 | ZigU16 | ZigU32 | ZigU64 | ZigU128
  | ZigF16 | ZigF32 | ZigF64 | ZigF80 | ZigF128
  | ZigUsize | ZigIsize
  | ZigComptime of zig_type  (** comptime T *)
  | ZigPointer of zig_type * pointer_kind  (** *T, [*]T, []T *)
  | ZigArray of zig_type * int option  (** [N]T or []T *)
  | ZigSlice of zig_type  (** []const T *)
  | ZigOptional of zig_type  (** ?T *)
  | ZigError of zig_type  (** !T *)
  | ZigStruct of string  (** Named struct *)
  | ZigEnum of string  (** Named enum *)
  | ZigUnion of string  (** Named union *)
  | ZigFn of zig_type list * zig_type  (** fn(Args) RetType *)
  | ZigAnytype  (** anytype *)
  | ZigType  (** type *)

and pointer_kind =
  | PtrSingle  (** *T *)
  | PtrMany  (** [*]T *)
  | PtrSlice  (** []T *)
  | PtrCPointer  (** [*c]T *)

(** ═══════════════════════════════════════════════════════════════════════════
    ZIG EXPRESSIONS
    ═══════════════════════════════════════════════════════════════════════════ *)

type zig_expr =
  | ZigLiteral of zig_literal
  | ZigIdent of string
  | ZigFieldAccess of zig_expr * string  (** expr.field *)
  | ZigArrayAccess of zig_expr * zig_expr  (** expr[index] *)
  | ZigCall of zig_expr * zig_expr list  (** func(args) *)
  | ZigBinOp of zig_expr * zig_binop * zig_expr
  | ZigUnOp of zig_unop * zig_expr
  | ZigCast of zig_type * zig_expr  (** @as(T, expr) *)
  | ZigStructInit of zig_type * (string * zig_expr) list  (** .{ .field = val } *)
  | ZigArrayInit of zig_expr list  (** .{ elem1, elem2 } *)
  | ZigBlock of string option * zig_stmt list  (** blk: { stmts } *)
  | ZigIf of zig_expr * zig_expr * zig_expr option  (** if (cond) then else *)
  | ZigSwitch of zig_expr * zig_switch_case list  (** switch (expr) { cases } *)
  | ZigComptime of zig_expr  (** comptime expr *)
  | ZigTry of zig_expr  (** try expr *)
  | ZigCatch of zig_expr * zig_expr  (** expr catch default *)
  | ZigOrelse of zig_expr * zig_expr  (** expr orelse default *)
  | ZigDeref of zig_expr  (** expr.* *)
  | ZigAddressOf of zig_expr  (** &expr *)
  | ZigBuiltin of string * zig_expr list  (** @builtinName(args) *)

and zig_literal =
  | ZigIntLit of int
  | ZigFloatLit of float
  | ZigStringLit of string
  | ZigCharLit of char
  | ZigBoolLit of bool
  | ZigNullLit
  | ZigUndefinedLit

and zig_binop =
  | ZigAdd | ZigSub | ZigMul | ZigDiv | ZigMod
  | ZigEq | ZigNe | ZigLt | ZigLe | ZigGt | ZigGe
  | ZigAnd | ZigOr
  | ZigBitAnd | ZigBitOr | ZigBitXor
  | ZigShl | ZigShr

and zig_unop =
  | ZigNeg | ZigNot | ZigBitNot

and zig_switch_case = {
  case_pattern: zig_expr list;  (** Can be multiple patterns *)
  case_body: zig_expr;
}

(** ═══════════════════════════════════════════════════════════════════════════
    ZIG STATEMENTS
    ═══════════════════════════════════════════════════════════════════════════ *)

and zig_stmt =
  | ZigVarDecl of var_decl
  | ZigAssign of zig_expr * zig_expr
  | ZigReturn of zig_expr option
  | ZigBreak of string option * zig_expr option
  | ZigContinue of string option
  | ZigExpr of zig_expr
  | ZigDefer of zig_expr
  | ZigErrdefer of zig_expr
  | ZigWhile of zig_expr * zig_stmt list  (** while (cond) { body } *)
  | ZigFor of string * zig_expr * zig_expr * zig_stmt list  (** for (start..end) |i| { body } *)

and var_decl = {
  var_name: string;
  var_type: zig_type option;
  var_is_const: bool;
  var_is_comptime: bool;
  var_init: zig_expr option;
}

(** ═══════════════════════════════════════════════════════════════════════════
    ZIG TOP-LEVEL DECLARATIONS
    ═══════════════════════════════════════════════════════════════════════════ *)

type zig_visibility = ZigPub | ZigPrivate | ZigExport

type zig_decl =
  | ZigFnDecl of fn_decl
  | ZigStructDecl of struct_decl
  | ZigEnumDecl of enum_decl
  | ZigConstDecl of const_decl
  | ZigComment of string
  | ZigExternImport of extern_import  (** External binding: const name = @import("std").path *)

and extern_import = {
  ext_name: string;              (** HAPL function name *)
  ext_visibility: zig_visibility;
  ext_zig_path: string;          (** e.g., "std.mem.copy" or "@max" *)
  ext_params: fn_param list;     (** Parameters for wrapper function generation *)
  ext_return_type: zig_type;     (** Return type for wrapper function generation *)
}

and fn_decl = {
  fn_name: string;
  fn_visibility: zig_visibility;
  fn_params: fn_param list;
  fn_return: zig_type;
  fn_is_inline: bool;
  fn_is_extern: bool;
  fn_body: zig_stmt list;
}

and fn_param = {
  param_name: string;
  param_type: zig_type;
  param_is_comptime: bool;
}

and struct_decl = {
  struct_name: string;
  struct_visibility: zig_visibility;
  struct_fields: struct_field list;
  struct_methods: fn_decl list;
}

and struct_field = {
  field_name: string;
  field_type: zig_type;
  field_default: zig_expr option;
}

and enum_decl = {
  enum_name: string;
  enum_visibility: zig_visibility;
  enum_variants: (string * int option) list;
}

and const_decl = {
  const_name: string;
  const_visibility: zig_visibility;
  const_type: zig_type option;
  const_is_comptime: bool;
  const_value: zig_expr;
}

type zig_module = {
  module_imports: string list;
  module_decls: zig_decl list;
}

(** ═══════════════════════════════════════════════════════════════════════════
    CODE GENERATION BUILDER API
    ═══════════════════════════════════════════════════════════════════════════ *)

(** Builder context for generating Zig code *)
type builder = {
  mutable current_indent: int;
  mutable current_block: zig_stmt list;
  mutable declarations: zig_decl list;
}

let create_builder () = {
  current_indent = 0;
  current_block = [];
  declarations = [];
}

(** ─────────────────────────────────────────────────────────────────────────
    TYPE CONSTRUCTORS
    ───────────────────────────────────────────────────────────────────────── *)

let void_type = ZigVoid
let bool_type = ZigBool
let i8_type = ZigI8
let i16_type = ZigI16
let i32_type = ZigI32
let i64_type = ZigI64
let u8_type = ZigU8
let u16_type = ZigU16
let u32_type = ZigU32
let u64_type = ZigU64
let f32_type = ZigF32
let f64_type = ZigF64
let usize_type = ZigUsize

let comptime_type t = ZigComptime t
let pointer_type t = ZigPointer (t, PtrSingle)
let slice_type t = ZigPointer (t, PtrSlice)
let optional_type t = ZigOptional t
let error_type t = ZigError t
let array_type t size = ZigArray (t, Some size)
let dynamic_array_type t = ZigArray (t, None)
let struct_type name = ZigStruct name
let fn_type params ret = ZigFn (params, ret)

(** ─────────────────────────────────────────────────────────────────────────
    LITERAL CONSTRUCTORS
    ───────────────────────────────────────────────────────────────────────── *)

let int_lit n = ZigLiteral (ZigIntLit n)
let float_lit f = ZigLiteral (ZigFloatLit f)
let string_lit s = ZigLiteral (ZigStringLit s)
let bool_lit b = ZigLiteral (ZigBoolLit b)
let null_lit = ZigLiteral ZigNullLit
let undefined_lit = ZigLiteral ZigUndefinedLit

(** ─────────────────────────────────────────────────────────────────────────
    EXPRESSION CONSTRUCTORS
    ───────────────────────────────────────────────────────────────────────── *)

let ident name = ZigIdent name

let field_access obj field = ZigFieldAccess (obj, field)

let array_access arr index = ZigArrayAccess (arr, index)

let call func args = ZigCall (func, args)

let binop left op right = ZigBinOp (left, op, right)

let add a b = binop a ZigAdd b
let sub a b = binop a ZigSub b
let mul a b = binop a ZigMul b
let div a b = binop a ZigDiv b
let modulo a b = binop a ZigMod b

let eq a b = binop a ZigEq b
let ne a b = binop a ZigNe b
let lt a b = binop a ZigLt b
let le a b = binop a ZigLe b
let gt a b = binop a ZigGt b
let ge a b = binop a ZigGe b

let logical_and a b = binop a ZigAnd b
let logical_or a b = binop a ZigOr b

let unop op expr = ZigUnOp (op, expr)
let neg expr = unop ZigNeg expr
let logical_not expr = unop ZigNot expr

let cast ty expr = ZigCast (ty, expr)

let struct_init ty fields = ZigStructInit (ty, fields)

let array_init elems = ZigArrayInit elems

let if_expr cond then_branch else_branch = 
  ZigIf (cond, then_branch, else_branch)

let comptime_expr expr = ZigComptime expr

let try_expr expr = ZigTry expr

let catch_expr expr default = ZigCatch (expr, default)

let orelse_expr expr default = ZigOrelse (expr, default)

let deref expr = ZigDeref expr

let address_of expr = ZigAddressOf expr

let builtin name args = ZigBuiltin (name, args)

(** Common builtins *)
let compile_error msg = builtin "compileError" [string_lit msg]
let sizeof _ty = builtin "sizeOf" [ZigIdent "type"]
let as_cast _ty expr = builtin "as" [ZigIdent "type"; expr]

(** ─────────────────────────────────────────────────────────────────────────
    STATEMENT CONSTRUCTORS
    ───────────────────────────────────────────────────────────────────────── *)

let var_decl ?(is_const=false) ?(is_comptime=false) ?typ ?init name =
  ZigVarDecl {
    var_name = name;
    var_type = typ;
    var_is_const = is_const;
    var_is_comptime = is_comptime;
    var_init = init;
  }

let const_decl ?(is_comptime=false) ?typ name init =
  var_decl ~is_const:true ~is_comptime ?typ ~init name

let comptime_const_decl ?typ name init =
  const_decl ~is_comptime:true ?typ name init

let assign lhs rhs = ZigAssign (lhs, rhs)

let return_stmt expr = ZigReturn expr

let return_void = ZigReturn None

let break_stmt ?label ?value () = ZigBreak (label, value)

let continue_stmt ?label () = ZigContinue label

let expr_stmt expr = ZigExpr expr

let defer_stmt expr = ZigDefer expr

let errdefer_stmt expr = ZigErrdefer expr

(** ─────────────────────────────────────────────────────────────────────────
    BLOCK MANAGEMENT
    ───────────────────────────────────────────────────────────────────────── *)

let enter_block builder =
  builder.current_indent <- builder.current_indent + 1;
  let old_block = builder.current_block in
  builder.current_block <- [];
  old_block

let exit_block builder old_block =
  builder.current_indent <- builder.current_indent - 1;
  let block_stmts = List.rev builder.current_block in
  builder.current_block <- old_block;
  block_stmts

let with_block builder f =
  let old_block = enter_block builder in
  let result = f () in
  let stmts = exit_block builder old_block in
  (result, stmts)

let emit_stmt builder stmt =
  builder.current_block <- stmt :: builder.current_block

(** ─────────────────────────────────────────────────────────────────────────
    FUNCTION DECLARATION
    ───────────────────────────────────────────────────────────────────────── *)

let create_param ?(is_comptime=false) name param_type = {
  param_name = name;
  param_type;
  param_is_comptime = is_comptime;
}

let create_function 
    ?(visibility=ZigPub) 
    ?(is_inline=false) 
    ?(is_extern=false)
    name 
    params 
    return_type 
    body =
  ZigFnDecl {
    fn_name = name;
    fn_visibility = visibility;
    fn_params = params;
    fn_return = return_type;
    fn_is_inline = is_inline;
    fn_is_extern = is_extern;
    fn_body = body;
  }

let add_function builder fn_decl =
  builder.declarations <- fn_decl :: builder.declarations

(** ─────────────────────────────────────────────────────────────────────────
    STRUCT DECLARATION
    ───────────────────────────────────────────────────────────────────────── *)

let create_field ?default name field_type = {
  field_name = name;
  field_type;
  field_default = default;
}

let create_struct ?(visibility=ZigPub) name fields methods =
  ZigStructDecl {
    struct_name = name;
    struct_visibility = visibility;
    struct_fields = fields;
    struct_methods = methods;
  }

let add_struct builder struct_decl =
  builder.declarations <- struct_decl :: builder.declarations

(** ─────────────────────────────────────────────────────────────────────────
    CONSTANT DECLARATION
    ───────────────────────────────────────────────────────────────────────── *)

let create_const ?(visibility=ZigPub) ?(is_comptime=false) ?typ name value =
  ZigConstDecl {
    const_name = name;
    const_visibility = visibility;
    const_type = typ;
    const_is_comptime = is_comptime;
    const_value = value;
  }

let add_const builder const_decl =
  builder.declarations <- const_decl :: builder.declarations

(** ─────────────────────────────────────────────────────────────────────────
    COMMENT GENERATION
    ───────────────────────────────────────────────────────────────────────── *)

let add_comment builder text =
  builder.declarations <- ZigComment text :: builder.declarations

let add_doc_comment builder text =
  add_comment builder ("/// " ^ text)

(** ─────────────────────────────────────────────────────────────────────────
    MODULE FINALIZATION
    ───────────────────────────────────────────────────────────────────────── *)

let finalize_module builder imports =
  {
    module_imports = imports;
    module_decls = List.rev builder.declarations;
  }
