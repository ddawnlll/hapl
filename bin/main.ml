(* bin/main.ml *)
(** HAPL Compiler CLI Frontend *)

module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer
module Parsed = Haplc_parser.Ast
module Elaborate = Haplc_core.Elaborate
module Core = Haplc_core.Core
module Analyze = Haplc_core.Analyze
module Optimize = Haplc_core.Optimize
module Errors = Haplc_core.Errors
module Lower = Haplc_core.Lower
module Hir = Haplc_core.Hir
module Translate = Haplc_codegen.Translate
module Emit = Haplc_codegen.Emit

(* --------------------------------------------------------------------------- *)
(* CLI Configuration                                                           *)
(* --------------------------------------------------------------------------- *)

(* Fields marked [@warning "-69"] are reserved for future compiler phases *)
type config = {
  file : string option;
  debug : bool;
  dump_ast : bool;
  dump_tokens : bool; [@warning "-69"]
  dump_defines : bool; [@warning "-69"]
  dump_preprocessed : bool; [@warning "-69"]
  dump_core : bool;
  dump_types : bool;
  dump_hir : bool;
  dump_zig : bool; [@warning "-69"]
  dump_symboltable : bool; [@warning "-69"]
  target : string option; [@warning "-69"]
  compile_only : bool; [@warning "-69"]
  emit_zig : bool; [@warning "-69"]
  output : string option; [@warning "-69"]
  link_libs : string list; [@warning "-69"]
  lib_paths : string list; [@warning "-69"]
  object_files : string list; [@warning "-69"]
  list_targets : bool;
  optimize : bool;
  dump_optimized : bool;
}

let default_config = {
  file = None;
  debug = false;
  dump_ast = false;
  dump_tokens = false;
  dump_defines = false;
  dump_preprocessed = false;
  dump_core = false;
  dump_types = false;
  dump_hir = false;
  dump_zig = false;
  dump_symboltable = false;
  target = None;
  compile_only = false;
  emit_zig = false;
  output = None;
  link_libs = [];
  lib_paths = [];
  object_files = [];
  list_targets = false;
  optimize = false;
  dump_optimized = false;
}

(* --------------------------------------------------------------------------- *)
(* Pretty Printers                                                             *)
(* --------------------------------------------------------------------------- *)

let rec pp_core_expr = function
  | Core.Literal { value; _ } -> 
      Printf.sprintf "Literal(%s)" (pp_literal value)
  | Core.AbsValue { value = { repr; _ }; _ } ->
      Printf.sprintf "AbsValue(%s)" (pp_abs_repr repr)

and pp_literal = function
  | Core.LitInt n -> Printf.sprintf "Int %d" n
  | Core.LitFloat f -> Printf.sprintf "Float %g" f
  | Core.LitString s -> Printf.sprintf "String %S" s
  | Core.LitBool b -> Printf.sprintf "Bool %b" b
  | Core.LitNull -> "Null"

and pp_abs_repr = function
  | Core.RIdent s -> Printf.sprintf "Ident(%s)" s
  | Core.RTypeIdent s -> Printf.sprintf "TypeIdent(%s)" s
  | Core.RBinop (l, op, r) -> 
      Printf.sprintf "Binop(%s, %s, %s)" (pp_core_expr l) (pp_binop op) (pp_core_expr r)
  | Core.RUnop (op, e) -> Printf.sprintf "Unop(%s, %s)" (pp_unop op) (pp_core_expr e)
  | Core.RCall (fn, args) -> 
      Printf.sprintf "Call(%s, [%s])" (pp_core_expr fn) 
        (String.concat ", " (List.map pp_core_expr args))
  | Core.RArray elems -> 
      Printf.sprintf "Array([%s])" (String.concat ", " (List.map pp_core_expr elems))
  | Core.RTuple elems -> 
      Printf.sprintf "Tuple([%s])" (String.concat ", " (List.map pp_core_expr elems))
  | Core.RGrouped e -> Printf.sprintf "Grouped(%s)" (pp_core_expr e)
  | Core.RLambda (_, _, body) -> Printf.sprintf "Lambda(..., %s)" (pp_core_expr body)
  | Core.RIf (c, t, e) -> 
      Printf.sprintf "If(%s, %s, %s)" (pp_core_expr c) (pp_core_expr t) (pp_core_expr e)
  | Core.RMatch (e, _) -> Printf.sprintf "Match(%s, ...)" (pp_core_expr e)
  | Core.RRange (s, e, incl) -> 
      Printf.sprintf "Range(%s, %s, %b)" (pp_core_expr s) (pp_core_expr e) incl
  | Core.RAssign (l, _, r) -> Printf.sprintf "Assign(%s, %s)" (pp_core_expr l) (pp_core_expr r)
  | Core.RMemberAccess (e, f) -> Printf.sprintf "MemberAccess(%s, %s)" (pp_core_expr e) f
  | Core.RSubscript (e, i) -> Printf.sprintf "Subscript(%s, %s)" (pp_core_expr e) (pp_core_expr i)
  | Core.RUnitLiteral (e, name) -> Printf.sprintf "UnitLiteral(%s, %s)" (pp_core_expr e) name
  | Core.RStringInterpolation _ -> "StringInterpolation(...)"
  | Core.RCast (e, _) -> Printf.sprintf "Cast(%s, ...)" (pp_core_expr e)

and pp_binop = function
  | Parsed.OpAdd -> "+" | Parsed.OpSub -> "-"
  | Parsed.OpMul -> "*" | Parsed.OpDiv -> "/"
  | Parsed.OpMod -> "%" | Parsed.OpPow -> "**"
  | Parsed.OpEq -> "==" | Parsed.OpNe -> "!="
  | Parsed.OpLt -> "<" | Parsed.OpLe -> "<="
  | Parsed.OpGt -> ">" | Parsed.OpGe -> ">="
  | Parsed.OpAnd -> "and" | Parsed.OpOr -> "or"
  | Parsed.OpPipeRight -> "|>" | Parsed.OpPipeLeft -> "<|"
  | Parsed.OpPipeEnhance -> "|>>" | Parsed.OpPipeEnhanceLeft -> "<<|"
  | Parsed.OpPipePreserve -> "|->" | Parsed.OpPipePreserveLeft -> "<-|"
  | Parsed.OpPipeConvert -> "|=>" | Parsed.OpPipeConvertLeft -> "<=|"
  | Parsed.OpPipeMutate -> "|>=" | Parsed.OpPipeMutateLeft -> "=<|"
  | Parsed.OpBidirectional -> "<->"
  | _ -> "op"

and pp_unop = function
  | Parsed.OpNot -> "!" | Parsed.OpNeg -> "-"
  | Parsed.OpPos -> "+" | Parsed.OpIndex -> "@"

let rec pp_pattern pat = 
  match pat.Parsed.value with
  | Core.PatIdent s -> s
  | Core.PatWildcard -> "_"
  | Core.PatLiteral lit -> pp_literal lit
  | Core.PatConstructor (name, pats, _) -> 
      Printf.sprintf "%s(%s)" name (String.concat ", " (List.map pp_pattern pats))
  | Core.PatArray pats -> 
      Printf.sprintf "[%s]" (String.concat ", " (List.map pp_pattern pats))
  | Core.PatTuple pats -> 
      Printf.sprintf "(%s)" (String.concat ", " (List.map pp_pattern pats))
  | Core.PatOr pats -> 
      String.concat " | " (List.map pp_pattern pats)
  | Core.PatRange (p1, p2) -> 
      Printf.sprintf "%s..%s" (pp_pattern p1) (pp_pattern p2)

let pp_abstraction_rhs = function
  | Core.CAbstType { ty; value; _ } -> 
      let ty_str = match ty.Parsed.value with
        | Core.TyIdent name -> name
        | Core.TyInt -> "Int" | Core.TyFloat -> "Float" | Core.TyBool -> "Bool"
        | Core.TyString -> "String" | Core.TyUnit -> "Unit" | Core.TyUInt -> "UInt"
        | _ -> "..."
      in
      (match value with
       | Some e -> Printf.sprintf "of %s = %s" ty_str (pp_core_expr e)
       | None -> Printf.sprintf "of %s" ty_str)
  | Core.CAbstLambda { body; _ } -> Printf.sprintf "lambda: %s" (pp_core_expr body)
  | Core.CAbstFunction _ -> "function: ..."
  | Core.CAbstTypeDef _ -> "type which ..."
  | Core.CAbstBidirectional _ -> "<-> ..."
  | Core.CAbstExternalFn _ -> "external function(...)"

let pp_top_level = function
  | Core.TopAbstraction (_, ad) ->
      Printf.printf "abstraction %s %s\n" ad.abst_name (pp_abstraction_rhs ad.abst_rhs)
  | Core.TopType (_, td) ->
      Printf.printf "type %s = ...\n" td.td_name
  | Core.TopStmt { value = Core.SBind b; _ } ->
      Printf.printf "bind %s = %s\n" 
        (pp_pattern b.bind_pattern)
        (pp_core_expr b.bind_rhs)
  | Core.TopStmt { value = Core.SExpr e; _ } ->
      Printf.printf "expr: %s\n" (pp_core_expr e)
  | Core.TopStmt { value = Core.SReturn (Some e); _ } ->
      Printf.printf "return %s\n" (pp_core_expr e)
  | Core.TopStmt { value = Core.SReturn None; _ } ->
      Printf.printf "return\n"
  | Core.TopStmt { value = Core.SBreak; _ } ->
      Printf.printf "break\n"
  | Core.TopStmt { value = Core.SContinue; _ } ->
      Printf.printf "continue\n"
  | Core.TopStmt { value = Core.SLoop _; _ } ->
      Printf.printf "loop ...\n"
  | Core.TopStmt { value = Core.SWhile _; _ } ->
      Printf.printf "while ...\n"
  | Core.TopStmt { value = Core.SFor _; _ } ->
      Printf.printf "for ...\n"
  | Core.TopBind b ->
      Printf.printf "bind %s = %s\n"
        (pp_pattern b.bind_pattern)
        (pp_core_expr b.bind_rhs)
  | Core.TopImport { imp_module; _ } -> 
      Printf.printf "import %s\n" imp_module
  | Core.TopExport names -> 
      Printf.printf "export %s\n" (String.concat ", " names)

(* --------------------------------------------------------------------------- *)
(* Parsed AST Printer                                                          *)
(* --------------------------------------------------------------------------- *)

let rec pp_parsed_expr e =
  match e.Parsed.expr_desc with
  | Parsed.ELiteral lit -> pp_parsed_literal lit
  | Parsed.EIdent s -> s
  | Parsed.ETypeIdent s -> s
  | Parsed.EBinop (l, op, r) -> 
      Printf.sprintf "(%s %s %s)" (pp_parsed_expr l) (pp_binop op) (pp_parsed_expr r)
  | Parsed.EUnop (op, e) -> Printf.sprintf "(%s%s)" (pp_unop op) (pp_parsed_expr e)
  | Parsed.ECall (f, args) -> 
      Printf.sprintf "%s(%s)" (pp_parsed_expr f) 
        (String.concat ", " (List.map pp_parsed_expr args))
  | Parsed.EArray elems -> 
      Printf.sprintf "[%s]" (String.concat ", " (List.map pp_parsed_expr elems))
  | Parsed.ELambda _ -> "lambda ..."
  | Parsed.EIf (c, t, e) -> 
      Printf.sprintf "if %s then %s else %s" 
        (pp_parsed_expr c) (pp_parsed_expr t) (pp_parsed_expr e)
  | Parsed.EMatch _ -> "match ..."
  | Parsed.EGrouped e -> Printf.sprintf "(%s)" (pp_parsed_expr e)
  | Parsed.EUnitLiteral (e, u) -> Printf.sprintf "%s |>> %s" (pp_parsed_expr e) u
  | _ -> "..."

and pp_parsed_literal = function
  | Parsed.LitInt n -> string_of_int n
  | Parsed.LitFloat f -> string_of_float f
  | Parsed.LitString s -> Printf.sprintf "%S" s
  | Parsed.LitBool b -> string_of_bool b
  | Parsed.LitNull -> "null"
  | Parsed.LitUnit -> "()"

let pp_parsed_top = function
  | Parsed.TopAbstraction (_, a) -> 
      Printf.printf "abstraction %s of ...\n" a.value.abst_name
  | Parsed.TopType (_, t) -> 
      Printf.printf "type %s = ...\n" t.value.td_name
  | Parsed.TopStmt s -> 
      (match s.value with
       | Parsed.SBind _ -> Printf.printf "bind ...\n"
       | Parsed.SExpr e -> Printf.printf "expr: %s\n" (pp_parsed_expr e)
       | _ -> Printf.printf "stmt\n")
  | Parsed.TopBind _ -> Printf.printf "bind ...\n"
  | Parsed.TopImport _ -> Printf.printf "import ...\n"
  | Parsed.TopExport _ -> Printf.printf "export ...\n"

(* --------------------------------------------------------------------------- *)
(* Compiler Pipeline                                                           *)
(* --------------------------------------------------------------------------- *)

let read_file filename =
  let ic = open_in filename in
  let n = in_channel_length ic in
  let s = really_input_string ic n in
  close_in ic;
  s

let parse_source filename source =
  let lexbuf = Lexing.from_string source in
  (* Set filename for better error messages *)
  lexbuf.lex_curr_p <- { lexbuf.lex_curr_p with pos_fname = filename };
  try
    Parser.program Lexer.token lexbuf
  with
  | Parser.Error ->
      let pos = lexbuf.lex_curr_p in
      let line = pos.pos_lnum in
      let col = pos.pos_cnum - pos.pos_bol + 1 in
      let token = Lexing.lexeme lexbuf in
      Errors.print_parse_error ~file:filename ~line ~column:col ~token ~source;
      exit 1

let compile config filename source =
  (* Step 1: Parse *)
  if config.debug then Printf.eprintf "[DEBUG] Parsing...\n%!";
  let parsed_ast = parse_source filename source in
  
  if config.dump_ast then begin
    Printf.printf "=== Parsed AST ===\n";
    List.iter pp_parsed_top parsed_ast;
    Printf.printf "\n"
  end;

  (* Step 2: Elaborate to Core IR *)
  if config.debug then Printf.eprintf "[DEBUG] Elaborating to Core IR...\n%!";
  let core_ast = Elaborate.elaborate_program parsed_ast in
  
  if config.dump_core then begin
    Printf.printf "=== Core IR ===\n";
    List.iter pp_top_level core_ast;
    Printf.printf "\n"
  end;

  (* Step 3: Semantic Analysis *)
  if config.debug then Printf.eprintf "[DEBUG] Running semantic analysis...\n%!";
  let analysis = Analyze.analyze core_ast in

  if config.dump_types then begin
    Analyze.dump_types analysis core_ast
  end;

  (* Report any semantic errors *)
  if Analyze.error_count analysis > 0 then begin
    Analyze.report_errors analysis;
    if config.debug then
      Printf.eprintf "[DEBUG] Semantic analysis found %d error(s)\n%!" 
        (Analyze.error_count analysis)
  end;

  (* Step 4: Optimization (if enabled) *)
  let optimized_ast = 
    if config.optimize then begin
      if config.debug then Printf.eprintf "[DEBUG] Running optimizer...\n%!";
      let opt_result = Optimize.optimize core_ast in
      if config.debug then Optimize.print_stats opt_result.stats;
      opt_result.program
    end else
      core_ast
  in

  if config.dump_optimized then begin
    Printf.printf "=== Optimized Core IR ===\n";
    List.iter pp_top_level optimized_ast;
    Printf.printf "\n"
  end;

  (* Step 5: Code Generation (if --emit-zig or --dump-hir) *)
  if config.emit_zig || config.dump_zig || config.dump_hir then begin
    if config.debug then Printf.eprintf "[DEBUG] Lowering to HIR...\n%!";
    let hir_module = Lower.lower_program optimized_ast in
    
    (* Dump HIR if requested *)
    if config.dump_hir then begin
      Printf.printf "=== HIR (HAPL Intermediate Representation) ===\n";
      Printf.printf "Module: %s\n" hir_module.Hir.module_name;
      Printf.printf "Imports: %s\n" (String.concat ", " hir_module.Hir.imports);
      Printf.printf "\n--- Declarations ---\n";
      List.iter (fun decl -> 
        match decl with
        | Hir.HirFnDecl { name; params; return_type; is_inline; _ } ->
            let params_str = String.concat ", " (List.map (fun p -> 
              Printf.sprintf "%s: %s" p.Hir.param_name (Hir.type_to_string p.Hir.param_type)
            ) params) in
            Printf.printf "%sfn %s(%s) %s { ... }\n" 
              (if is_inline then "inline " else "")
              name params_str (Hir.type_to_string return_type)
        | Hir.HirConstDecl { name; typ; value; _ } ->
            let ty_str = match typ with Some t -> ": " ^ Hir.type_to_string t | None -> "" in
            let val_str = match value with
              | Hir.HirLit Hir.HirLitUndefined -> "undefined"
              | Hir.HirLit (Hir.HirLitInt n) -> string_of_int n
              | _ -> "..."
            in
            Printf.printf "const %s%s = %s\n" name ty_str val_str
        | Hir.HirTypeAlias { name; aliased_type; _ } ->
            Printf.printf "type %s = %s\n" name (Hir.type_to_string aliased_type)
        | Hir.HirStructDecl { name; fields; _ } ->
            Printf.printf "struct %s { %d fields }\n" name (List.length fields)
        | Hir.HirEnumDecl { name; variants; _ } ->
            Printf.printf "enum %s { %d variants }\n" name (List.length variants)
        | Hir.HirGlobalVar { name; typ; _ } ->
            Printf.printf "var %s: %s\n" name (Hir.type_to_string typ)
        | Hir.HirImport path ->
            Printf.printf "import \"%s\"\n" path
        | Hir.HirComment c ->
            Printf.printf "// %s\n" c
        | Hir.HirExternFnDecl { name; zig_path; params; return_type; _ } ->
            let params_str = String.concat ", " (List.map (fun p -> 
              Printf.sprintf "%s: %s" p.Hir.param_name (Hir.type_to_string p.Hir.param_type)
            ) params) in
            Printf.printf "extern fn %s(%s) -> %s = %s\n"
              name params_str (Hir.type_to_string return_type) zig_path
      ) hir_module.Hir.decls;
      Printf.printf "\n--- Main Body ---\n";
      List.iter (fun stmt ->
        match stmt with
        | Hir.HirVarDecl { name; typ; init; _ } ->
            let ty_str = match typ with Some t -> ": " ^ Hir.type_to_string t | None -> "" in
            let init_str = match init with Some _ -> " = ..." | None -> "" in
            Printf.printf "var %s%s%s\n" name ty_str init_str
        | Hir.HirAssign _ -> Printf.printf "assign ...\n"
        | Hir.HirReturn _ -> Printf.printf "return ...\n"
        | Hir.HirExprStmt _ -> Printf.printf "expr ...\n"
        | _ -> Printf.printf "stmt ...\n"
      ) hir_module.Hir.main_body;
      Printf.printf "\n"
    end;
    
    if config.debug then Printf.eprintf "[DEBUG] Generating Zig code...\n%!";
    let zig_module = Translate.translate_module hir_module in
    let zig_code = Emit.emit_module zig_module in
    if config.dump_zig then begin
      Printf.printf "=== Generated Zig ===\n";
      print_string zig_code
    end;
    if config.emit_zig then begin
      match config.output with
      | Some out_file ->
          let oc = open_out out_file in
          output_string oc zig_code;
          close_out oc;
          if config.debug then Printf.eprintf "[DEBUG] Zig code written to %s\n%!" out_file
      | None ->
          print_string zig_code
    end
  end;

  if config.debug then 
    Printf.eprintf "[DEBUG] Compilation complete. %d items processed.\n%!" 
      (List.length optimized_ast);
  
  (optimized_ast, analysis)

(* --------------------------------------------------------------------------- *)
(* Argument Parsing                                                            *)
(* --------------------------------------------------------------------------- *)

let usage = {|haplc - HAPL Compiler

USAGE:
    haplc [OPTIONS] [FILE]

OPTIONS:
    -h, --help              Show this help message
    -d, --debug             Enable debug output
    -O, --optimize          Enable optimizations
    -da, --dump-ast         Dump the parsed AST
    -dc, --dump-core        Dump the Core IR
    -do, --dump-optimized   Dump the optimized Core IR
    -dty, --dump-types      Dump inferred types
    -dt, --dump-tokens      Dump token list
    -df, --dump-defines     Dump preprocessor defines
    -dp, --dump-preprocessed Dump preprocessed source
    -dz, --dump-zig         Dump generated Zig code
    -ds, --dump-symboltable Dump symbol table
    --target <TARGET>       Target triple (e.g., x86_64-linux-gnu)
    -S                      Compile only, do not assemble
    -c, --compile-only      Compile to object file, do not link
    --emit-zig              Generate Zig source code
    -o, --output <FILE>     Output file name
    -l <LIB>                Link against library
    -L <PATH>               Library search path
    --obj <FILE>            Object file to link
    --list-targets          List available targets

EXAMPLES:
    haplc main.hapl
    haplc -da main.hapl           # Dump AST
    haplc -dc main.hapl           # Dump Core IR
    haplc -o out main.hapl        # Specify output
    haplc --debug main.hapl       # Debug mode
|}

let parse_args () =
  let config = ref default_config in
  let args = Array.to_list Sys.argv |> List.tl in
  
  let rec parse = function
    | [] -> !config
    | "-h" :: _ | "--help" :: _ -> 
        print_string usage; exit 0
    | "-d" :: rest | "--debug" :: rest -> 
        config := { !config with debug = true }; parse rest
    | "-O" :: rest | "--optimize" :: rest -> 
        config := { !config with optimize = true }; parse rest
    | "-da" :: rest | "--dump-ast" :: rest -> 
        config := { !config with dump_ast = true }; parse rest
    | "-dc" :: rest | "--dump-core" :: rest -> 
        config := { !config with dump_core = true }; parse rest
    | "-do" :: rest | "--dump-optimized" :: rest -> 
        config := { !config with dump_optimized = true }; parse rest
    | "-dty" :: rest | "--dump-types" :: rest -> 
        config := { !config with dump_types = true }; parse rest
    | "-dt" :: rest | "--dump-tokens" :: rest -> 
        config := { !config with dump_tokens = true }; parse rest
    | "-df" :: rest | "--dump-defines" :: rest -> 
        config := { !config with dump_defines = true }; parse rest
    | "-dp" :: rest | "--dump-preprocessed" :: rest -> 
        config := { !config with dump_preprocessed = true }; parse rest
    | "-dz" :: rest | "--dump-zig" :: rest -> 
        config := { !config with dump_zig = true }; parse rest
    | "-dh" :: rest | "--dump-hir" :: rest -> 
        config := { !config with dump_hir = true }; parse rest
    | "-ds" :: rest | "--dump-symboltable" :: rest -> 
        config := { !config with dump_symboltable = true }; parse rest
    | "--target" :: t :: rest -> 
        config := { !config with target = Some t }; parse rest
    | "-S" :: rest -> 
        config := { !config with compile_only = true }; parse rest
    | "-c" :: rest | "--compile-only" :: rest -> 
        config := { !config with compile_only = true }; parse rest
    | "--emit-zig" :: rest -> 
        config := { !config with emit_zig = true }; parse rest
    | "-o" :: out :: rest | "--output" :: out :: rest -> 
        config := { !config with output = Some out }; parse rest
    | "-l" :: lib :: rest -> 
        config := { !config with link_libs = lib :: !config.link_libs }; parse rest
    | "-L" :: path :: rest -> 
        config := { !config with lib_paths = path :: !config.lib_paths }; parse rest
    | "--obj" :: obj :: rest -> 
        config := { !config with object_files = obj :: !config.object_files }; parse rest
    | "--list-targets" :: _ -> 
        config := { !config with list_targets = true }; parse []
    | arg :: rest when not (String.starts_with ~prefix:"-" arg) ->
        config := { !config with file = Some arg }; parse rest
    | arg :: _ -> 
        Printf.eprintf "Unknown option: %s\n" arg;
        Printf.eprintf "Run 'haplc --help' for usage.\n";
        exit 1
  in
  parse args

(* --------------------------------------------------------------------------- *)
(* Main Entry Point                                                            *)
(* --------------------------------------------------------------------------- *)

let list_targets () =
  print_endline "Available targets:";
  print_endline "  x86_64-linux-gnu";
  print_endline "  x86_64-linux-musl";
  print_endline "  x86_64-windows-msvc";
  print_endline "  x86_64-macos";
  print_endline "  aarch64-linux-gnu";
  print_endline "  aarch64-macos";
  print_endline "  wasm32-freestanding";
  print_endline "  (more available via Zig backend)"

let () =
  let config = parse_args () in
  
  if config.list_targets then begin
    list_targets ();
    exit 0
  end;
  
  match config.file with
  | None ->
      Printf.eprintf "haplc: no input file\n";
      Printf.eprintf "Run 'haplc --help' for usage.\n";
      exit 1
  | Some filename ->
      if config.debug then 
        Printf.eprintf "[DEBUG] Compiling: %s\n%!" filename;
      
      let source = 
        try read_file filename 
        with Sys_error msg ->
          Printf.eprintf "Error: %s\n" msg;
          exit 1
      in
      
      let (_core, analysis) = compile config filename source in
      
      (* Exit with error code if semantic analysis found errors *)
      if Analyze.error_count analysis > 0 then
        exit 1;

      if config.debug then
        Printf.eprintf "[DEBUG] Done.\n%!"

