(* lib/parser/zig/parser.mly *)
(* Menhir grammar for Zig *)
(* Based on official Zig PEG grammar *)

%{
  open Zig_ast

  let _mk_loc startpos endpos =
    { zl_start_line = startpos.Lexing.pos_lnum;
      zl_start_col = startpos.Lexing.pos_cnum - startpos.Lexing.pos_bol;
      zl_end_line = endpos.Lexing.pos_lnum;
      zl_end_col = endpos.Lexing.pos_cnum - endpos.Lexing.pos_bol }
%}

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Tokens                                                                      *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

(* Keywords *)
%token ADDRSPACE ALIGN ALLOWZERO AND ANYFRAME ANYTYPE ASM ASYNC AWAIT
%token BREAK CALLCONV CATCH COMPTIME CONST CONTINUE
%token DEFER ELSE ENUM ERRDEFER ERROR EXPORT EXTERN
%token FN FOR IF INLINE LINKSECTION
%token NOALIAS NOINLINE NOSUSPEND NULL OPAQUE OR ORELSE
%token PACKED PUB RESUME RETURN STRUCT SUSPEND SWITCH
%token TEST THREADLOCAL TRY UNDEFINED UNION UNREACHABLE USINGNAMESPACE
%token VAR VOLATILE WHILE
%token TRUE FALSE

(* Literals *)
%token <string> INT_LIT
%token <string> FLOAT_LIT
%token <string> STRING_LIT
%token <string> MULTILINE_STRING_LIT
%token <string> CHAR_LIT

(* Identifiers *)
%token <string> IDENTIFIER
%token <string> BUILTIN
%token <string> DOC_COMMENT

(* Arithmetic operators *)
%token PLUS MINUS STAR SLASH PERCENT
%token PLUS_PERCENT MINUS_PERCENT STAR_PERCENT
%token PLUS_PIPE MINUS_PIPE STAR_PIPE
%token PLUS_PLUS STAR_STAR

(* Comparison/Logical *)
%token EQEQ NE LT LE GT GE
%token AMPERSAND PIPE CARET TILDE
%token LSHIFT RSHIFT LSHIFT_PIPE
%token BANG QUESTION

(* Assignment operators *)
%token EQ
%token PLUS_EQ MINUS_EQ STAR_EQ SLASH_EQ PERCENT_EQ
%token AMPERSAND_EQ PIPE_EQ CARET_EQ
%token LSHIFT_EQ RSHIFT_EQ
%token PLUS_PERCENT_EQ MINUS_PERCENT_EQ STAR_PERCENT_EQ
%token PLUS_PIPE_EQ MINUS_PIPE_EQ STAR_PIPE_EQ LSHIFT_PIPE_EQ
%token PIPE_PIPE

(* Delimiters *)
%token LPAREN RPAREN LBRACKET RBRACKET LBRACE RBRACE
%token COMMA SEMICOLON COLON DOT AT

(* Special operators *)
%token DOT_DOT DOT_DOT_DOT DOT_STAR DOT_QUESTION
%token ARROW FAT_ARROW

(* End of file *)
%token EOF

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Precedence (lowest to highest)                                              *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

%right EQ PLUS_EQ MINUS_EQ STAR_EQ SLASH_EQ PERCENT_EQ AMPERSAND_EQ PIPE_EQ CARET_EQ LSHIFT_EQ RSHIFT_EQ
%left OR
%left AND
%left EQEQ NE
%left LT LE GT GE
%left LSHIFT RSHIFT LSHIFT_PIPE
%left PLUS MINUS PLUS_PERCENT MINUS_PERCENT PLUS_PIPE MINUS_PIPE
%left STAR SLASH PERCENT STAR_PERCENT STAR_PIPE STAR_STAR
%right BANG TILDE
%nonassoc CATCH ORELSE

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Entry point                                                                 *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

%start <Zig_ast.zig_module> zig_module

%%

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Top-level module                                                            *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

zig_module:
  | decls = list(container_member) EOF
    { { module_imports = []; module_decls = decls } }
  ;

container_member:
  | d = container_decl { d }
  ;

container_decl:
  | doc = option(DOC_COMMENT) vis = option(PUB) d = decl
    { match d with
      | ZigFnDecl fn -> 
          let visibility = if vis = None then ZigPrivate else ZigPub in
          ZigFnDecl { fn with fn_visibility = visibility }
      | ZigConstDecl c ->
          let visibility = if vis = None then ZigPrivate else ZigPub in
          ZigConstDecl { c with const_visibility = visibility }
      | ZigStructDecl s ->
          let visibility = if vis = None then ZigPrivate else ZigPub in
          ZigStructDecl { s with struct_visibility = visibility }
      | ZigEnumDecl e ->
          let visibility = if vis = None then ZigPrivate else ZigPub in
          ZigEnumDecl { e with enum_visibility = visibility }
      | ZigComment _ -> ZigComment (Option.value doc ~default:"")
      | _ -> d }
  | TEST name = option(test_name) _body = block
    { ZigComment ("test " ^ Option.value name ~default:"anonymous") }
  ;

test_name:
  | s = STRING_LIT { s }
  | id = IDENTIFIER { id }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Declarations                                                                *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

decl:
  | f = fn_decl { f }
  | v = var_decl { v }
  | c = const_decl { c }
  | s = struct_decl { s }
  | e = enum_decl { e }
  | u = union_decl { u }
  ;

fn_decl:
  | linkage = fn_linkage FN name = IDENTIFIER 
    LPAREN params = separated_list(COMMA, fn_param) RPAREN
    ret = option(type_expr) body = fn_body
    { ZigFnDecl {
        fn_name = name;
        fn_visibility = ZigPrivate;
        fn_params = params;
        fn_return = Option.value ret ~default:ZigVoid;
        fn_body = body;
        fn_is_inline = List.mem "inline" linkage;
        fn_is_extern = List.mem "extern" linkage;
      } }
  ;

fn_linkage:
  | (* empty *) { [] }
  | EXPORT { ["export"] }
  | EXTERN option(STRING_LIT) { ["extern"] }
  | INLINE { ["inline"] }
  | NOINLINE { ["noinline"] }
  ;

fn_param:
  | COMPTIME name = IDENTIFIER COLON ty = param_type
    { { param_name = name; param_type = ty; param_is_comptime = true } }
  | NOALIAS name = IDENTIFIER COLON ty = param_type
    { { param_name = name; param_type = ty; param_is_comptime = false } }
  | name = IDENTIFIER COLON ty = param_type
    { { param_name = name; param_type = ty; param_is_comptime = false } }
  | DOT_DOT_DOT
    { { param_name = "..."; param_type = ZigAnytype; param_is_comptime = false } }
  ;

param_type:
  | ANYTYPE { ZigAnytype }
  | t = type_expr { t }
  ;

fn_body:
  | b = block { b }
  | SEMICOLON { [] }
  ;

var_decl:
  | THREADLOCAL? VAR name = IDENTIFIER ty = option(preceded(COLON, type_expr))
    init = option(preceded(EQ, expr)) SEMICOLON
    { ZigConstDecl {
        const_name = name;
        const_visibility = ZigPrivate;
        const_type = ty;
        const_value = Option.value init ~default:(ZigLiteral ZigUndefinedLit);
        const_is_comptime = false;
      } }
  ;

const_decl:
  | COMPTIME? CONST name = IDENTIFIER ty = option(preceded(COLON, type_expr))
    EQ value = expr SEMICOLON
    { ZigConstDecl {
        const_name = name;
        const_visibility = ZigPrivate;
        const_type = ty;
        const_value = value;
        const_is_comptime = false;
      } }
  ;

struct_decl:
  | _kind = struct_kind name = IDENTIFIER? LBRACE
    fields = list(struct_field) RBRACE
    { ZigStructDecl {
        struct_name = Option.value name ~default:"anonymous";
        struct_visibility = ZigPrivate;
        struct_fields = fields;
        struct_methods = [];
      } }
  ;

struct_kind:
  | EXTERN? PACKED? STRUCT { () }
  ;

struct_field:
  | _doc = option(DOC_COMMENT) COMPTIME? name = IDENTIFIER COLON ty = type_expr
    default = option(preceded(EQ, expr)) COMMA?
    { { field_name = name; field_type = ty; field_default = default } }
  ;

enum_decl:
  | ENUM _ty = option(paren_expr) LBRACE variants = list(enum_variant) RBRACE
    { ZigEnumDecl {
        enum_name = "anonymous";
        enum_visibility = ZigPrivate;
        enum_variants = variants;
      } }
  ;

paren_expr:
  | LPAREN e = expr RPAREN { e }
  ;

enum_variant:
  | _doc = option(DOC_COMMENT) name = IDENTIFIER _value = option(preceded(EQ, expr)) COMMA?
    { (name, None) }  (* Simplified - not tracking values *)
  ;

union_decl:
  | UNION _ty = option(paren_expr) LBRACE fields = list(struct_field) RBRACE
    { ZigStructDecl {
        struct_name = "anonymous_union";
        struct_visibility = ZigPrivate;
        struct_fields = fields;
        struct_methods = [];
      } }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Type expressions                                                            *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

type_expr:
  | t = prefix_type_expr { t }
  ;

prefix_type_expr:
  | QUESTION t = prefix_type_expr { ZigOptional t }
  | ANYFRAME ARROW t = prefix_type_expr { t }  (* Simplified *)
  | t = slice_type { t }
  | t = ptr_type { t }
  | t = array_type { t }
  | t = suffix_type_expr { t }
  ;

slice_type:
  | LBRACKET _sentinel = option(preceded(COLON, expr)) RBRACKET 
    _mods = list(ptr_modifier) t = suffix_type_expr
    { ZigSlice t }
  ;

ptr_type:
  | STAR mods = list(ptr_modifier) t = suffix_type_expr
    { 
      let is_const = List.mem "const" mods in
      let is_vol = List.mem "volatile" mods in
      ZigPointer (t, PtrSingle, is_const, is_vol)
    }
  | LBRACKET STAR mods = list(ptr_modifier) RBRACKET t = suffix_type_expr
    { 
      let is_const = List.mem "const" mods in
      let is_vol = List.mem "volatile" mods in
      ZigPointer (t, PtrMany, is_const, is_vol)
    }
  ;

ptr_modifier:
  | CONST { "const" }
  | VOLATILE { "volatile" }
  | ALLOWZERO { "allowzero" }
  | ALIGN LPAREN _e = expr RPAREN { "align" }
  | ADDRSPACE LPAREN _e = expr RPAREN { "addrspace" }
  ;

array_type:
  | LBRACKET _size = expr _sentinel = option(preceded(COLON, expr)) RBRACKET t = suffix_type_expr
    { ZigArray (t, None) }  (* Simplified - not evaluating size *)
  ;

suffix_type_expr:
  | t = primary_type_expr _suffixes = list(type_suffix) { t }
  ;

type_suffix:
  | DOT _id = IDENTIFIER { () }
  | LBRACKET _e = expr RBRACKET { () }
  ;

primary_type_expr:
  (* Primitive types *)
  | id = IDENTIFIER
    { match id with
      | "void" -> ZigVoid | "bool" -> ZigBool
      | "i8" -> ZigI8 | "i16" -> ZigI16 | "i32" -> ZigI32 | "i64" -> ZigI64 | "i128" -> ZigI128
      | "u8" -> ZigU8 | "u16" -> ZigU16 | "u32" -> ZigU32 | "u64" -> ZigU64 | "u128" -> ZigU128
      | "isize" -> ZigIsize | "usize" -> ZigUsize
      | "f16" -> ZigF16 | "f32" -> ZigF32 | "f64" -> ZigF64 | "f80" -> ZigF80 | "f128" -> ZigF128
      | "anytype" -> ZigAnytype | "type" -> ZigType
      | "comptime_int" -> ZigComptime ZigI64
      | "comptime_float" -> ZigComptime ZigF64
      | _ -> ZigStruct id }
  | b = BUILTIN _args = fn_call_args
    { ZigStruct ("@" ^ b) }
  | COMPTIME t = type_expr { ZigComptime t }
  | ERROR DOT id = IDENTIFIER { ZigStruct ("error." ^ id) }
  | LPAREN t = type_expr RPAREN { t }
  ;

fn_call_args:
  | LPAREN args = separated_list(COMMA, expr) RPAREN { args }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Statements                                                                  *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

block:
  | LBRACE stmts = list(statement) RBRACE { stmts }
  ;

statement:
  | s = labeled_statement { s }
  | s = simple_statement { s }
  ;

labeled_statement:
  | _label = IDENTIFIER COLON s = block_or_loop
    { s }
  ;

block_or_loop:
  | b = block { ZigExpr (ZigBlock (None, b)) }
  | s = loop_statement { s }
  | s = switch_stmt { s }
  ;

loop_statement:
  | s = for_stmt { s }
  | s = while_stmt { s }
  ;

simple_statement:
  | COMPTIME s = comptime_statement { s }
  | NOSUSPEND s = block_expr_stmt { s }
  | SUSPEND s = block_expr_stmt { s }
  | DEFER e = expr SEMICOLON { ZigDefer e }
  | ERRDEFER _payload = option(payload) e = expr SEMICOLON { ZigErrdefer e }
  | s = if_stmt { s }
  | s = var_stmt { s }
  | e = expr SEMICOLON { ZigExpr e }
  | e = expr _op = assign_op rhs = expr SEMICOLON { ZigAssign (e, rhs) }
  | RETURN e = option(expr) SEMICOLON { ZigReturn e }
  | BREAK label = option(preceded(COLON, IDENTIFIER)) value = option(expr) SEMICOLON
    { ZigBreak (label, value) }
  | CONTINUE label = option(preceded(COLON, IDENTIFIER)) SEMICOLON
    { ZigContinue label }
  ;

comptime_statement:
  | b = block { ZigExpr (ZigBlock (None, b)) }
  | s = var_stmt { s }
  ;

block_expr_stmt:
  | b = block { ZigExpr (ZigBlock (None, b)) }
  | e = expr SEMICOLON { ZigExpr e }
  ;

payload:
  | PIPE id = IDENTIFIER PIPE { id }
  ;

assign_op:
  | EQ { () }
  | PLUS_EQ | MINUS_EQ | STAR_EQ | SLASH_EQ | PERCENT_EQ { () }
  | AMPERSAND_EQ | PIPE_EQ | CARET_EQ { () }
  | LSHIFT_EQ | RSHIFT_EQ { () }
  ;

var_stmt:
  | CONST name = IDENTIFIER ty = option(preceded(COLON, type_expr)) EQ value = expr SEMICOLON
    { ZigVarDecl { var_name = name; var_type = ty; var_init = Some value; 
                   var_is_const = true; var_is_comptime = false } }
  | VAR name = IDENTIFIER ty = option(preceded(COLON, type_expr)) 
    init = option(preceded(EQ, expr)) SEMICOLON
    { ZigVarDecl { var_name = name; var_type = ty; var_init = init;
                   var_is_const = false; var_is_comptime = false } }
  ;

if_stmt:
  | IF LPAREN cond = expr RPAREN _payload = option(ptr_payload)
    then_body = block_or_expr
    else_branch = option(else_branch)
    { match then_body, else_branch with
      | `Block b, None -> ZigWhile (cond, b)  (* Simplified *)
      | `Block b, Some (`Block _eb) -> ZigWhile (cond, b)
      | `Expr e, _ -> ZigExpr (ZigIf (cond, e, Option.map (function
          | `Block b -> ZigBlock (None, b)
          | `Expr e -> e) else_branch))
      | _, _ -> ZigExpr cond }
  ;

ptr_payload:
  | PIPE STAR? id = IDENTIFIER PIPE { id }
  ;

block_or_expr:
  | b = block { `Block b }
  | e = expr { `Expr e }
  ;

else_branch:
  | ELSE _payload = option(payload) body = block_or_expr { body }
  ;

for_stmt:
  | FOR LPAREN _args = for_args RPAREN _payload = option(ptr_list_payload)
    body = block
    _else_body = option(preceded(ELSE, block))
    { ZigFor ("_", ZigLiteral (ZigIntLit 0), ZigLiteral (ZigIntLit 0), body) }
  ;

for_args:
  | items = separated_nonempty_list(COMMA, for_arg) { items }
  ;

for_arg:
  | e = expr range = option(range_suffix) { (e, range) }
  ;

range_suffix:
  | DOT_DOT end_e = option(expr) { end_e }
  ;

ptr_list_payload:
  | PIPE ids = separated_nonempty_list(COMMA, ptr_id) PIPE { ids }
  ;

ptr_id:
  | STAR? id = IDENTIFIER { id }
  ;

while_stmt:
  | WHILE LPAREN cond = expr RPAREN _payload = option(ptr_payload)
    _cont = option(while_continue) body = block
    _else_body = option(else_branch)
    { ZigWhile (cond, body) }
  ;

while_continue:
  | COLON LPAREN e = expr RPAREN { e }
  ;

switch_stmt:
  | SWITCH LPAREN scrutinee = expr RPAREN LBRACE
    prongs = list(switch_prong) RBRACE
    { ZigExpr (ZigSwitch (scrutinee, prongs)) }
  ;

switch_prong:
  | INLINE? cases = switch_cases FAT_ARROW _payload = option(ptr_index_payload) 
    body = expr COMMA?
    { { case_pattern = cases; case_body = body } }
  ;

switch_cases:
  | ELSE { [ZigLiteral ZigUndefinedLit] }
  | items = separated_nonempty_list(COMMA, switch_item) { items }
  ;

switch_item:
  | e = expr _range = option(preceded(DOT_DOT_DOT, expr)) { e }
  ;

ptr_index_payload:
  | PIPE STAR? id = IDENTIFIER index = option(preceded(COMMA, IDENTIFIER)) PIPE { (id, index) }
  ;

(* ═══════════════════════════════════════════════════════════════════════════ *)
(* Expressions                                                                 *)
(* ═══════════════════════════════════════════════════════════════════════════ *)

expr:
  | e = bool_or_expr { e }
  ;

bool_or_expr:
  | e1 = bool_or_expr OR e2 = bool_and_expr
    { ZigBinOp (e1, ZigOr, e2) }
  | e = bool_and_expr { e }
  ;

bool_and_expr:
  | e1 = bool_and_expr AND e2 = compare_expr
    { ZigBinOp (e1, ZigAnd, e2) }
  | e = compare_expr { e }
  ;

compare_expr:
  | e1 = bitwise_expr op = compare_op e2 = bitwise_expr
    { ZigBinOp (e1, op, e2) }
  | e = bitwise_expr { e }
  ;

compare_op:
  | EQEQ { ZigEq } | NE { ZigNe }
  | LT { ZigLt } | LE { ZigLe } | GT { ZigGt } | GE { ZigGe }
  ;

bitwise_expr:
  | e1 = bitwise_expr AMPERSAND e2 = shift_expr { ZigBinOp (e1, ZigBitAnd, e2) }
  | e1 = bitwise_expr CARET e2 = shift_expr { ZigBinOp (e1, ZigBitXor, e2) }
  | e1 = bitwise_expr PIPE e2 = shift_expr { ZigBinOp (e1, ZigBitOr, e2) }
  | e1 = bitwise_expr ORELSE e2 = shift_expr { ZigOrelse (e1, e2) }
  | e1 = bitwise_expr CATCH _payload = option(payload) e2 = shift_expr
    { ZigCatch (e1, e2) }
  | e = shift_expr { e }
  ;

shift_expr:
  | e1 = shift_expr LSHIFT e2 = add_expr { ZigBinOp (e1, ZigShl, e2) }
  | e1 = shift_expr RSHIFT e2 = add_expr { ZigBinOp (e1, ZigShr, e2) }
  | e1 = shift_expr LSHIFT_PIPE e2 = add_expr { ZigBinOp (e1, ZigShl, e2) }
  | e = add_expr { e }
  ;

add_expr:
  | e1 = add_expr PLUS e2 = mul_expr { ZigBinOp (e1, ZigAdd, e2) }
  | e1 = add_expr MINUS e2 = mul_expr { ZigBinOp (e1, ZigSub, e2) }
  | e1 = add_expr PLUS_PERCENT e2 = mul_expr { ZigBinOp (e1, ZigAdd, e2) }
  | e1 = add_expr MINUS_PERCENT e2 = mul_expr { ZigBinOp (e1, ZigSub, e2) }
  | e1 = add_expr PLUS_PIPE e2 = mul_expr { ZigBinOp (e1, ZigAdd, e2) }
  | e1 = add_expr MINUS_PIPE e2 = mul_expr { ZigBinOp (e1, ZigSub, e2) }
  | e = mul_expr { e }
  ;

mul_expr:
  | e1 = mul_expr STAR e2 = prefix_expr { ZigBinOp (e1, ZigMul, e2) }
  | e1 = mul_expr SLASH e2 = prefix_expr { ZigBinOp (e1, ZigDiv, e2) }
  | e1 = mul_expr PERCENT e2 = prefix_expr { ZigBinOp (e1, ZigMod, e2) }
  | e1 = mul_expr STAR_PERCENT e2 = prefix_expr { ZigBinOp (e1, ZigMul, e2) }
  | e1 = mul_expr STAR_PIPE e2 = prefix_expr { ZigBinOp (e1, ZigMul, e2) }
  | e1 = mul_expr STAR_STAR e2 = prefix_expr { ZigBinOp (e1, ZigMul, e2) }
  | e1 = mul_expr PIPE_PIPE e2 = prefix_expr { ZigBinOp (e1, ZigMul, e2) }
  | e = prefix_expr { e }
  ;

prefix_expr:
  | BANG e = prefix_expr { ZigUnOp (ZigNot, e) }
  | MINUS e = prefix_expr { ZigUnOp (ZigNeg, e) }
  | TILDE e = prefix_expr { ZigUnOp (ZigBitNot, e) }
  | MINUS_PERCENT e = prefix_expr { ZigUnOp (ZigNeg, e) }
  | AMPERSAND e = prefix_expr { ZigAddressOf e }
  | TRY e = prefix_expr { ZigTry e }
  | e = suffix_expr { e }
  ;

suffix_expr:
  | e = suffix_expr LPAREN args = separated_list(COMMA, expr) RPAREN
    { ZigCall (e, args) }
  | e = suffix_expr LBRACKET idx = expr _slice = option(slice_suffix) RBRACKET
    { ZigArrayAccess (e, idx) }
  | e = suffix_expr DOT id = IDENTIFIER
    { ZigFieldAccess (e, id) }
  | e = suffix_expr DOT_STAR
    { ZigDeref e }
  | e = suffix_expr DOT_QUESTION
    { ZigOrelse (e, ZigLiteral ZigNullLit) }
  | e = primary_expr { e }
  ;

slice_suffix:
  | DOT_DOT end_e = option(expr) sentinel = option(preceded(COLON, expr)) { (end_e, sentinel) }
  ;

primary_expr:
  (* Literals *)
  | n = INT_LIT { ZigLiteral (ZigIntLit (int_of_string n)) }
  | f = FLOAT_LIT { ZigLiteral (ZigFloatLit (float_of_string f)) }
  | s = STRING_LIT { ZigLiteral (ZigStringLit s) }
  | s = MULTILINE_STRING_LIT { ZigLiteral (ZigStringLit s) }
  | c = CHAR_LIT { ZigLiteral (ZigCharLit (String.get c 0)) }
  | TRUE { ZigLiteral (ZigBoolLit true) }
  | FALSE { ZigLiteral (ZigBoolLit false) }
  | NULL { ZigLiteral ZigNullLit }
  | UNDEFINED { ZigLiteral ZigUndefinedLit }
  | UNREACHABLE { ZigIdent "unreachable" }
  
  (* Identifiers *)
  | id = IDENTIFIER { ZigIdent id }
  
  (* Builtins *)
  | b = BUILTIN args = fn_call_args { ZigBuiltin (b, args) }
  
  (* Expressions *)
  | LPAREN e = expr RPAREN { e }
  | COMPTIME e = expr { ZigComptime e }
  | ERROR DOT id = IDENTIFIER { ZigIdent ("error." ^ id) }
  | ANYFRAME { ZigIdent "anyframe" }
  
  (* Container literals *)
  | DOT id = IDENTIFIER { ZigIdent ("." ^ id) }
  | DOT LBRACE fields = init_list RBRACE { ZigStructInit (ZigAnytype, fields) }
  
  (* If expression *)
  | IF LPAREN cond = expr RPAREN _payload = option(ptr_payload)
    then_e = expr ELSE else_e = expr
    { ZigIf (cond, then_e, Some else_e) }
  
  (* Block *)
  | label = option(block_label) b = block
    { ZigBlock (label, b) }
  
  (* Switch *)
  | SWITCH LPAREN scrutinee = expr RPAREN LBRACE prongs = list(switch_prong) RBRACE
    { ZigSwitch (scrutinee, prongs) }
  
  (* Loops as expressions *)
  | INLINE? FOR LPAREN _args = for_args RPAREN _payload = option(ptr_list_payload)
    body = expr _else_body = option(preceded(ELSE, expr))
    { body }
  | INLINE? WHILE LPAREN _cond = expr RPAREN _payload = option(ptr_payload)
    _cont = option(while_continue) body = expr _else_body = option(else_suffix)
    { body }
  ;

block_label:
  | id = IDENTIFIER COLON { id }
  ;

else_suffix:
  | ELSE _payload = option(payload) e = expr { e }
  ;

init_list:
  | fields = separated_list(COMMA, field_init) { fields }
  ;

field_init:
  | DOT id = IDENTIFIER EQ e = expr { (id, e) }
  ;
