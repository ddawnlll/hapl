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
module Warnings = Haplc_core.Warnings
module Lower = Haplc_core.Lower
module Hir = Haplc_core.Hir
module Translate = Haplc_codegen.Translate
module Emit = Haplc_codegen.Emit
module SemTypes = Haplc_core.Semantic_types

(* --------------------------------------------------------------------------- *)
(* Version                                                                     *)
(* --------------------------------------------------------------------------- *)

let version = "0.2.0"
let version_string = Printf.sprintf "haplc %s" version

(* --------------------------------------------------------------------------- *)
(* CLI Configuration                                                           *)
(* --------------------------------------------------------------------------- *)

(* Fields marked [@warning "-69"] are reserved for future compiler phases *)
type config = {
  file : string option;
  debug : bool;
  verbose : bool;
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
  run_after_compile : bool;
  quiet : bool;
  stdpath : string;  (* Path to HAPL standard library *)
}

let default_config = {
  file = None;
  debug = false;
  verbose = false;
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
  run_after_compile = false;
  quiet = false;
  stdpath = "/usr/lib/haplstd";  (* Default stdlib path *)
}

(* --------------------------------------------------------------------------- *)
(* Progress Display                                                            *)
(* --------------------------------------------------------------------------- *)

let start_time = ref (Unix.gettimeofday ())
let step_start = ref (Unix.gettimeofday ())

let reset_timer () = 
  start_time := Unix.gettimeofday ();
  step_start := Unix.gettimeofday ()

let elapsed_step () =
  let now = Unix.gettimeofday () in
  let dt = now -. !step_start in
  step_start := now;
  dt

let total_elapsed () =
  Unix.gettimeofday () -. !start_time

(* ANSI colors *)
let green = "\027[32m"
let cyan = "\027[36m"
let yellow = "\027[33m"
let red = "\027[31m"
let reset = "\027[0m"
let bold = "\027[1m"
let dim = "\027[2m"

(* --------------------------------------------------------------------------- *)
(* Source Code Snippet Display                                                 *)
(* --------------------------------------------------------------------------- *)

(** Cache for source file contents to avoid re-reading *)
let source_cache : (string, string array) Hashtbl.t = Hashtbl.create 16

(** Read and cache source file lines *)
let get_source_lines (filepath : string) : string array option =
  match Hashtbl.find_opt source_cache filepath with
  | Some lines -> Some lines
  | None ->
      try
        let ic = open_in filepath in
        let lines = ref [] in
        (try
          while true do
            lines := input_line ic :: !lines
          done
        with End_of_file -> ());
        close_in ic;
        let arr = Array.of_list (List.rev !lines) in
        Hashtbl.add source_cache filepath arr;
        Some arr
      with _ -> None

(** Get a specific line from a source file (1-indexed) *)
let read_source_line (filepath : string) (line_num : int) : string option =
  match get_source_lines filepath with
  | Some lines when line_num > 0 && line_num <= Array.length lines ->
      Some lines.(line_num - 1)
  | _ -> None

(** Print a diagnostic with source code snippet *)
let print_diagnostic ~filepath ~line ~col ~end_col ~color ~code ~message =
  let line_str = Printf.sprintf "%d" line in
  let gutter_width = String.length line_str + 1 in
  let gutter_pad = String.make gutter_width ' ' in
  
  (* Print location and message *)
  Printf.eprintf "%s%s--> %s:%d:%d%s\n" dim bold filepath line col reset;
  Printf.eprintf "%s |%s\n" gutter_pad dim;
  
  (* Print the source line if available *)
  begin match read_source_line filepath line with
  | Some source_text ->
      Printf.eprintf "%s%s |%s %s\n" bold line_str reset source_text;
      
      (* Print the caret pointer *)
      let pointer_col = max 0 (col - 1) in
      let pointer_len = max 1 (end_col - col) in
      let spaces = String.make pointer_col ' ' in
      let carets = String.make pointer_len '^' in
      Printf.eprintf "%s |%s %s%s%s%s %s[%s]%s %s\n" 
        gutter_pad dim spaces color carets reset color code reset message
  | None ->
      Printf.eprintf "%s | %s(source unavailable)%s\n" gutter_pad dim reset;
      Printf.eprintf "%s |  %s[%s]%s %s\n" gutter_pad color code reset message
  end;
  Printf.eprintf "%s |%s\n" gutter_pad dim

(** Print a warning with full context *)
let print_warning_full ~filepath ~line ~col ~end_col ~code ~message =
  print_diagnostic ~filepath ~line ~col ~end_col ~color:yellow ~code ~message

(** Print an error with full context *)
let[@warning "-32"] print_error_full ~filepath ~line ~col ~end_col ~code ~message =
  print_diagnostic ~filepath ~line ~col ~end_col ~color:red ~code ~message

let format_time dt =
  if dt < 1.0 then
    Printf.sprintf "%.2fms" (dt *. 1000.0)
  else
    Printf.sprintf "%.2fs" dt

let step_done ~quiet name =
  if not quiet then begin
    let dt = elapsed_step () in
    Printf.printf "%s✓%s %-20s %sdone%s (%s)\n%!" green reset name cyan reset (format_time dt)
  end

let step_start_msg ~quiet:_ _name =
  step_start := Unix.gettimeofday ()

let step_error name msg =
  Printf.eprintf "%s✗%s %-20s %serror%s: %s\n%!" "\027[31m" reset name "\027[31m" reset msg

let step_warning ~quiet msg =
  if not quiet then
    Printf.eprintf "%s⚠%s  %s\n%!" yellow reset msg

let print_header ~quiet filename =
  if not quiet then begin
    Printf.printf "\n%s%shaplc %s%s - HAPL Compiler\n" bold cyan version reset;
    Printf.printf "Compiling: %s\n\n" filename
  end

let print_summary ~quiet =
  if not quiet then begin
    let total = total_elapsed () in
    Printf.printf "\n%s✓ Compilation complete%s in %s\n\n" green reset (format_time total)
  end

(* --------------------------------------------------------------------------- *)
(* Zig Compilation                                                             *)
(* --------------------------------------------------------------------------- *)

(* _haplbuild folder management *)
let ensure_build_dir source_file =
  let source_dir = Filename.dirname source_file in
  let build_dir = Filename.concat source_dir "_haplbuild" in
  if not (Sys.file_exists build_dir) then
    Unix.mkdir build_dir 0o755;
  build_dir

let write_zig_to_build ~build_dir ~name zig_code =
  (* Flatten module paths: std/math -> std_math to avoid subdirectory issues *)
  let flat_name = String.map (fun c -> if c = '/' || c = '\\' then '_' else c) name in
  let zig_path = Filename.concat build_dir (flat_name ^ ".zig") in
  let oc = open_out zig_path in
  output_string oc zig_code;
  close_out oc;
  zig_path

(* Collect module imports from Core AST (HAPL modules and Zig files) *)
type import_target = 
  | HaplModule of string * string  (* name, path *)
  | ZigFile of string * string     (* name, path *)

let collect_imports (program : Core.top_level_item list) : import_target list =
  List.filter_map (function
    | Core.TopAbstraction (_, { abst_name; abst_rhs = Core.CAbstModule path; _ }) ->
        Some (HaplModule (abst_name, path))
    | Core.TopAbstraction (_, { abst_name; abst_rhs = Core.CAbstZigModule path; _ }) ->
        if String.ends_with ~suffix:".zig" path then
          Some (ZigFile (abst_name, path))
        else
          None
    | _ -> None
  ) program

let copy_file src dst =
  let ic = open_in_bin src in
  let oc = open_out_bin dst in
  try
    let buf = Bytes.create 4096 in
    let rec copy () =
      let len = input ic buf 0 4096 in
      if len > 0 then output oc buf 0 len;
      if len > 0 then copy ()
    in
    copy ();
    close_in ic;
    close_out oc
  with e ->
    close_in_noerr ic;
    close_out_noerr oc;
    raise e

(* Compile a single module and write to build folder *)
let compile_module ~quiet ~build_dir ~source_dir ~stdpath module_path =
  (* Try to find module: 
     1. Relative to source_dir
     2. Relative to project root (cwd)
     3. In stdpath (for std/* modules) *)
  let hapl_path_source = Filename.concat source_dir (module_path ^ ".hapl") in
  let hapl_path_root = module_path ^ ".hapl" in
  let hapl_path_std = Filename.concat stdpath (module_path ^ ".hapl") in
  let hapl_path = 
    if Sys.file_exists hapl_path_source then hapl_path_source
    else if Sys.file_exists hapl_path_root then hapl_path_root
    else if Sys.file_exists hapl_path_std then hapl_path_std
    else begin
      Printf.eprintf "error: module '%s' not found\n" module_path;
      Printf.eprintf "  searched: %s\n" hapl_path_source;
      Printf.eprintf "  searched: %s\n" hapl_path_root;
      Printf.eprintf "  searched: %s\n" hapl_path_std;
      exit 1
    end
  in
  if not quiet then Printf.printf "  → Compiling module: %s\n%!" module_path;
  let ic = open_in hapl_path in
  let source = really_input_string ic (in_channel_length ic) in
  close_in ic;
  let lexbuf = Lexing.from_string source in
  lexbuf.lex_curr_p <- { lexbuf.lex_curr_p with pos_fname = hapl_path };
  
  (* Parse user code directly - no prelude merging for simpler/faster compilation *)
  let parsed = 
    try Parser.program Lexer.token lexbuf 
    with Parser.Error ->
      let pos = lexbuf.Lexing.lex_curr_p in
      let line = pos.Lexing.pos_lnum in
      let col = pos.Lexing.pos_cnum - pos.Lexing.pos_bol in
      let token = Lexing.lexeme lexbuf in
      Printf.eprintf "error: parse error in module '%s'\n" module_path;
      Printf.eprintf "  --> %s:%d:%d\n" hapl_path line col;
      Printf.eprintf "  unexpected token: %s\n" token;
      exit 1
  in
  
  let core_ast = Elaborate.elaborate_program parsed in
  (* Handle Zig dependencies *)
  let imports = collect_imports core_ast in
  List.iter (function
    | ZigFile (_, zig_path) ->
        (* Resolve source path relative to source dir *)
        let src_path = Filename.concat source_dir zig_path in
        if not (Sys.file_exists src_path) then begin
          Printf.eprintf "error: imported Zig file not found: %s\n" src_path;
          exit 1
        end;
        (* Flatten name and resolve destination *)
        let flat_name = String.map (fun c -> if c = '/' || c = '\\' then '_' else c) zig_path in
        let dst_path = Filename.concat build_dir flat_name in
        if not quiet then Printf.printf "  → Copying dependency: %s -> %s\n%!" zig_path flat_name;
        copy_file src_path dst_path
    | _ -> ()
  ) imports;

  let hir = Lower.lower_program core_ast in
  let zig_ast = Translate.translate_module hir in
  let zig_code = Emit.emit_module zig_ast in
  ignore (write_zig_to_build ~build_dir ~name:module_path zig_code)

let compile_with_zig ~quiet zig_path output_path =
  step_start_msg ~quiet "Compile Zig";
  let zig_args = try Sys.getenv "ZGARGS" with Not_found -> "" in
  let cmd = Printf.sprintf "zig build-exe %s -femit-bin=%s %s 2>&1" zig_path output_path zig_args in
  let ic = Unix.open_process_in cmd in
  let output = Buffer.create 256 in
  begin try
    while true do
      Buffer.add_string output (input_line ic);
      Buffer.add_char output '\n'
    done
  with End_of_file -> ()
  end;
  let status = Unix.close_process_in ic in
  match status with
  | Unix.WEXITED 0 -> 
      step_done ~quiet "Compile Zig";
      Ok output_path
  | _ -> 
      step_error "Compile Zig" (Buffer.contents output);
      Error (Buffer.contents output)

let run_executable ~quiet path =
  step_start_msg ~quiet "Execute";
  let exit_code = Sys.command path in
  if exit_code = 0 then
    step_done ~quiet "Execute"
  else
    step_error "Execute" (Printf.sprintf "exit code %d" exit_code);
  exit_code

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
  | Core.RStructInit (e, _) -> Printf.sprintf "StructInit(%s, ...)" (pp_core_expr e)
  | Core.RLocalAbst (name, _, value, body) -> 
      Printf.sprintf "LocalAbst(%s, %s, %s)" name (pp_core_expr value) (pp_core_expr body)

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
  | Parsed.OpDeref -> ".*"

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
        | Core.TySemanticType name -> "@" ^ name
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
  | Core.CAbstModule path -> Printf.sprintf "Module from \"%s\"" path
  | Core.CAbstZigModule path -> Printf.sprintf "Zigmodule from \"%s\"" path
  | Core.CAbstExpr e -> Printf.sprintf "expr: %s" (pp_core_expr e)
  | Core.CAbstSet sa ->
      Printf.sprintf "Set[...] { %s }" (String.concat ", " (List.map (fun (e : Core.set_element) -> e.cse_name) sa.csa_elements))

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
  | Core.TopStmt { value = Core.SIf _; _ } ->
      Printf.printf "if ...\n"
  | Core.TopStmt { value = Core.SEnd; _ } ->
      ()  (* End block marker - no output *)
  | Core.TopBind b ->
      Printf.printf "bind %s = %s\n"
        (pp_pattern b.bind_pattern)
        (pp_core_expr b.bind_rhs)
  | Core.TopImport { imp_kind; _ } -> 
      let desc = match imp_kind with
        | Core.ImpModule (name, path) -> Printf.sprintf "Module %s from \"%s\"" name path
        | Core.ImpFrom (path, fn) -> Printf.sprintf "from \"%s\" use %s" path fn
      in
      Printf.printf "import %s\n" desc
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

let parse_source ?(verbose=false) filename source =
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
      
      (* Verbose mode: show token context around the error *)
      if verbose then begin
        Printf.eprintf "\n=== Verbose Token Context ===\n";
        Printf.eprintf "Error at line %d, column %d\n" line col;
        Printf.eprintf "Current token: '%s'\n\n" token;
        
        (* Re-lex to show tokens around error line *)
        let verbose_lexbuf = Lexing.from_string source in
        verbose_lexbuf.lex_curr_p <- { verbose_lexbuf.lex_curr_p with pos_fname = filename };
        
        let token_to_string tok = match tok with
          | Parser.ABSTRACTION -> "ABSTRACTION"
          | Parser.ABSTRACTS -> "ABSTRACTS"
          | Parser.OF -> "OF"
          | Parser.WHICH -> "WHICH"
          | Parser.WITH -> "WITH"
          | Parser.BIND -> "BIND"
          | Parser.LAMBDA -> "LAMBDA"
          | Parser.FUNCTION -> "FUNCTION"
          | Parser.TYPE -> "TYPE"
          | Parser.EXTERNAL -> "EXTERNAL"
          | Parser.MATCH -> "MATCH"
          | Parser.WHEN -> "WHEN"
          | Parser.IF -> "IF"
          | Parser.THEN -> "THEN"
          | Parser.ELSE -> "ELSE"
          | Parser.FORALL -> "FORALL"
          | Parser.LOOP -> "LOOP"
          | Parser.WHILE -> "WHILE"
          | Parser.FOR -> "FOR"
          | Parser.IN -> "IN"
          | Parser.BREAK -> "BREAK"
          | Parser.CONTINUE -> "CONTINUE"
          | Parser.RETURN -> "RETURN"
          | Parser.ENSURES -> "ENSURES"
          | Parser.REQUIRES -> "REQUIRES"
          | Parser.STATIC -> "STATIC"
          | Parser.CONST -> "CONST"
          | Parser.MODULE -> "MODULE"
          | Parser.FROM -> "FROM"
          | Parser.USE -> "USE"
          | Parser.PUB -> "PUB"
          | Parser.TRUE -> "TRUE"
          | Parser.FALSE -> "FALSE"
          | Parser.NULL -> "NULL"
          | Parser.INT n -> Printf.sprintf "INT(%d)" n
          | Parser.FLOAT f -> Printf.sprintf "FLOAT(%g)" f
          | Parser.STRING s -> Printf.sprintf "STRING(%S)" s
          | Parser.DOC_COMMENT s -> Printf.sprintf "DOC_COMMENT(%S)" s
          | Parser.IDENT s -> Printf.sprintf "IDENT(%s)" s
          | Parser.TYPE_IDENT s -> Printf.sprintf "TYPE_IDENT(%s)" s
          | Parser.PLUS -> "PLUS" | Parser.MINUS -> "MINUS"
          | Parser.STAR -> "STAR" | Parser.SLASH -> "SLASH"
          | Parser.PERCENT -> "PERCENT" | Parser.STARSTAR -> "STARSTAR"
          | Parser.EQEQ -> "EQEQ" | Parser.NE -> "NE"
          | Parser.LT -> "LT" | Parser.LE -> "LE"
          | Parser.GT -> "GT" | Parser.GE -> "GE"
          | Parser.AND -> "AND" | Parser.OR -> "OR" | Parser.NOT -> "NOT"
          | Parser.AMPERSAND -> "AMPERSAND" | Parser.CARET -> "CARET"
          | Parser.TILDE -> "TILDE"
          | Parser.LSHIFT -> "LSHIFT" | Parser.RSHIFT -> "RSHIFT"
          | Parser.PIPE_RIGHT -> "PIPE_RIGHT" | Parser.PIPE_LEFT -> "PIPE_LEFT"
          | Parser.PIPE_PRESERVE -> "PIPE_PRESERVE" 
          | Parser.PIPE_PRESERVE_LEFT -> "PIPE_PRESERVE_LEFT"
          | Parser.PIPE_ENHANCE -> "PIPE_ENHANCE"
          | Parser.PIPE_ENHANCE_LEFT -> "PIPE_ENHANCE_LEFT"
          | Parser.PIPE_CONVERT -> "PIPE_CONVERT"
          | Parser.PIPE_CONVERT_LEFT -> "PIPE_CONVERT_LEFT"
          | Parser.PIPE_MUTATE -> "PIPE_MUTATE"
          | Parser.PIPE_MUTATE_LEFT -> "PIPE_MUTATE_LEFT"
          | Parser.BIDIRECTIONAL -> "BIDIRECTIONAL"
          | Parser.EQ -> "EQ"
          | Parser.PLUS_EQ -> "PLUS_EQ" | Parser.MINUS_EQ -> "MINUS_EQ"
          | Parser.STAR_EQ -> "STAR_EQ" | Parser.SLASH_EQ -> "SLASH_EQ"
          | Parser.PERCENT_EQ -> "PERCENT_EQ"
          | Parser.EQ_PLUS -> "EQ_PLUS" | Parser.EQ_MINUS -> "EQ_MINUS"
          | Parser.EQ_STAR -> "EQ_STAR" | Parser.EQ_SLASH -> "EQ_SLASH"
          | Parser.EQ_PERCENT -> "EQ_PERCENT"
          | Parser.AMPERSAND_EQ -> "AMPERSAND_EQ"
          | Parser.CARET_EQ -> "CARET_EQ" | Parser.TILDE_EQ -> "TILDE_EQ"
          | Parser.LSHIFT_EQ -> "LSHIFT_EQ" | Parser.RSHIFT_EQ -> "RSHIFT_EQ"
          | Parser.PIPE_EQ -> "PIPE_EQ"
          | Parser.LPAREN -> "LPAREN" | Parser.RPAREN -> "RPAREN"
          | Parser.LBRACKET -> "LBRACKET" | Parser.RBRACKET -> "RBRACKET"
          | Parser.LBRACE -> "LBRACE" | Parser.RBRACE -> "RBRACE"
          | Parser.COMMA -> "COMMA" | Parser.SEMICOLON -> "SEMICOLON"
          | Parser.COLON -> "COLON" | Parser.PIPE -> "PIPE"
          | Parser.PIPE_STMT -> "PIPE_STMT"
          | Parser.DOT -> "DOT" | Parser.AT -> "AT"
          | Parser.ARROW -> "ARROW" | Parser.ARROW_LEFT -> "ARROW_LEFT"
          | Parser.FAT_ARROW -> "FAT_ARROW"
          | Parser.UNDERSCORE -> "UNDERSCORE"
          | Parser.NEWLINE -> "NEWLINE"
          | Parser.RUNTIME -> "RUNTIME"
          | Parser.END -> "END"
          | Parser.VOLATILE -> "VOLATILE"
          | Parser.DOT_STAR -> "DOT_STAR"
          | Parser.SET -> "SET"
          | Parser.ABSORBS -> "ABSORBS"
          | Parser.CLOSED -> "CLOSED"
          | Parser.OPEN -> "OPEN"
          | Parser.CONSTRUCTOR -> "CONSTRUCTOR"
          | Parser.VALUE -> "VALUE"
          | Parser.SELF -> "SELF"
          | Parser.ZIG -> "ZIG"
          | Parser.EOF -> "EOF"
        in
        
        Printf.eprintf "Tokens around error (lines %d-%d):\n" (max 1 (line - 2)) (line + 2);
        let rec dump_context () =
          let tok = Lexer.token verbose_lexbuf in
          let tok_pos = verbose_lexbuf.lex_curr_p in
          let tok_line = tok_pos.pos_lnum in
          let tok_col = tok_pos.pos_cnum - tok_pos.pos_bol in
          (* Show tokens within range of error line *)
          if tok_line >= (max 1 (line - 2)) && tok_line <= line + 2 then begin
            let marker = if tok_line = line && tok_col >= col - 2 && tok_col <= col + 2 
                         then " <-- ERROR HERE" else "" in
            Printf.eprintf "  %d:%d %s%s\n" tok_line tok_col (token_to_string tok) marker
          end;
          if tok <> Parser.EOF && tok_line <= line + 3 then dump_context ()
        in
        (try dump_context () with _ -> ());
        Printf.eprintf "=== End Verbose Context ===\n\n"
      end;
      exit 1

let compile config filename source =
  let quiet = config.quiet || config.emit_zig in
  
  (* Dump tokens if requested *)
  if config.dump_tokens then begin
    Printf.printf "=== Tokens for %s ===\n" filename;
    let lexbuf = Lexing.from_string source in
    lexbuf.lex_curr_p <- { lexbuf.lex_curr_p with pos_fname = filename };
    let rec dump_all () =
      let tok = Lexer.token lexbuf in
      let pos = lexbuf.lex_curr_p in
      Printf.printf "%d:%d %s\n" pos.pos_lnum (pos.pos_cnum - pos.pos_bol) (
        match tok with
        | Parser.ABSTRACTION -> "ABSTRACTION"
        | Parser.ABSTRACTS -> "ABSTRACTS"
        | Parser.OF -> "OF"
        | Parser.WHICH -> "WHICH"
        | Parser.WITH -> "WITH"
        | Parser.BIND -> "BIND"
        | Parser.LAMBDA -> "LAMBDA"
        | Parser.FUNCTION -> "FUNCTION"
        | Parser.TYPE -> "TYPE"
        | Parser.EXTERNAL -> "EXTERNAL"
        | Parser.MATCH -> "MATCH"
        | Parser.WHEN -> "WHEN"
        | Parser.IF -> "IF"
        | Parser.THEN -> "THEN"
        | Parser.ELSE -> "ELSE"
        | Parser.FORALL -> "FORALL"
        | Parser.LOOP -> "LOOP"
        | Parser.WHILE -> "WHILE"
        | Parser.FOR -> "FOR"
        | Parser.IN -> "IN"
        | Parser.BREAK -> "BREAK"
        | Parser.CONTINUE -> "CONTINUE"
        | Parser.RETURN -> "RETURN"
        | Parser.ENSURES -> "ENSURES"
        | Parser.REQUIRES -> "REQUIRES"
        | Parser.STATIC -> "STATIC"
        | Parser.CONST -> "CONST"
        | Parser.MODULE -> "MODULE"
        | Parser.FROM -> "FROM"
        | Parser.USE -> "USE"
        | Parser.PUB -> "PUB"
        | Parser.TRUE -> "TRUE"
        | Parser.FALSE -> "FALSE"
        | Parser.NULL -> "NULL"
        | Parser.INT n -> Printf.sprintf "INT(%d)" n
        | Parser.FLOAT f -> Printf.sprintf "FLOAT(%g)" f
        | Parser.STRING s -> Printf.sprintf "STRING(%S)" s
        | Parser.DOC_COMMENT s -> Printf.sprintf "DOC_COMMENT(%S)" s
        | Parser.IDENT s -> Printf.sprintf "IDENT(%s)" s
        | Parser.TYPE_IDENT s -> Printf.sprintf "TYPE_IDENT(%s)" s
        | Parser.PLUS -> "PLUS"
        | Parser.MINUS -> "MINUS"
        | Parser.STAR -> "STAR"
        | Parser.SLASH -> "SLASH"
        | Parser.PERCENT -> "PERCENT"
        | Parser.STARSTAR -> "STARSTAR"
        | Parser.EQEQ -> "EQEQ"
        | Parser.NE -> "NE"
        | Parser.LT -> "LT"
        | Parser.LE -> "LE"
        | Parser.GT -> "GT"
        | Parser.GE -> "GE"
        | Parser.AND -> "AND"
        | Parser.OR -> "OR"
        | Parser.NOT -> "NOT"
        | Parser.AMPERSAND -> "AMPERSAND"
        | Parser.CARET -> "CARET"
        | Parser.TILDE -> "TILDE"
        | Parser.LSHIFT -> "LSHIFT"
        | Parser.RSHIFT -> "RSHIFT"
        | Parser.PIPE_RIGHT -> "PIPE_RIGHT"
        | Parser.PIPE_LEFT -> "PIPE_LEFT"
        | Parser.PIPE_PRESERVE -> "PIPE_PRESERVE"
        | Parser.PIPE_PRESERVE_LEFT -> "PIPE_PRESERVE_LEFT"
        | Parser.PIPE_ENHANCE -> "PIPE_ENHANCE"
        | Parser.PIPE_ENHANCE_LEFT -> "PIPE_ENHANCE_LEFT"
        | Parser.PIPE_CONVERT -> "PIPE_CONVERT"
        | Parser.PIPE_CONVERT_LEFT -> "PIPE_CONVERT_LEFT"
        | Parser.PIPE_MUTATE -> "PIPE_MUTATE"
        | Parser.PIPE_MUTATE_LEFT -> "PIPE_MUTATE_LEFT"
        | Parser.BIDIRECTIONAL -> "BIDIRECTIONAL"
        | Parser.EQ -> "EQ"
        | Parser.PLUS_EQ -> "PLUS_EQ"
        | Parser.MINUS_EQ -> "MINUS_EQ"
        | Parser.STAR_EQ -> "STAR_EQ"
        | Parser.SLASH_EQ -> "SLASH_EQ"
        | Parser.PERCENT_EQ -> "PERCENT_EQ"
        | Parser.EQ_PLUS -> "EQ_PLUS"
        | Parser.EQ_MINUS -> "EQ_MINUS"
        | Parser.EQ_STAR -> "EQ_STAR"
        | Parser.EQ_SLASH -> "EQ_SLASH"
        | Parser.EQ_PERCENT -> "EQ_PERCENT"
        | Parser.AMPERSAND_EQ -> "AMPERSAND_EQ"
        | Parser.CARET_EQ -> "CARET_EQ"
        | Parser.TILDE_EQ -> "TILDE_EQ"
        | Parser.LSHIFT_EQ -> "LSHIFT_EQ"
        | Parser.RSHIFT_EQ -> "RSHIFT_EQ"
        | Parser.PIPE_EQ -> "PIPE_EQ"
        | Parser.LPAREN -> "LPAREN"
        | Parser.RPAREN -> "RPAREN"
        | Parser.LBRACKET -> "LBRACKET"
        | Parser.RBRACKET -> "RBRACKET"
        | Parser.LBRACE -> "LBRACE"
        | Parser.RBRACE -> "RBRACE"
        | Parser.COMMA -> "COMMA"
        | Parser.SEMICOLON -> "SEMICOLON"
        | Parser.COLON -> "COLON"
        | Parser.PIPE -> "PIPE"
        | Parser.PIPE_STMT -> "PIPE_STMT"
        | Parser.DOT -> "DOT"
        | Parser.AT -> "AT"
        | Parser.ARROW -> "ARROW"
        | Parser.ARROW_LEFT -> "ARROW_LEFT"
        | Parser.FAT_ARROW -> "FAT_ARROW"
        | Parser.UNDERSCORE -> "UNDERSCORE"
        | Parser.NEWLINE -> "NEWLINE"
        | Parser.RUNTIME -> "RUNTIME"
        | Parser.END -> "END"
        | Parser.VOLATILE -> "VOLATILE"
        | Parser.DOT_STAR -> "DOT_STAR"
        | Parser.SET -> "SET"
        | Parser.ABSORBS -> "ABSORBS"
        | Parser.CLOSED -> "CLOSED"
        | Parser.OPEN -> "OPEN"
        | Parser.CONSTRUCTOR -> "CONSTRUCTOR"
        | Parser.VALUE -> "VALUE"
        | Parser.SELF -> "SELF"
        | Parser.ZIG -> "ZIG"
        | Parser.EOF -> "EOF"
      );
      if tok <> Parser.EOF then dump_all ()
    in
    dump_all ();
    Printf.printf "=== End Tokens ===\n\n"
  end;
  
  (* Step 1: Parse *)
  step_start_msg ~quiet "Parse";
  if config.debug then Printf.eprintf "[DEBUG] Parsing...\n%!";
  let parsed_ast = parse_source ~verbose:config.verbose filename source in
  step_done ~quiet "Parse";
  
  if config.dump_ast then begin
    Printf.printf "=== Parsed AST ===\n";
    List.iter pp_parsed_top parsed_ast;
    Printf.printf "\n"
  end;

  (* Step 2: Elaborate to Core IR *)
  step_start_msg ~quiet "Elaborate";
  if config.debug then Printf.eprintf "[DEBUG] Elaborating to Core IR...\n%!";
  let core_ast = Elaborate.elaborate_program parsed_ast in
  step_done ~quiet "Elaborate";
  
  if config.dump_core then begin
    Printf.printf "=== Core IR ===\n";
    List.iter pp_top_level core_ast;
    Printf.printf "\n"
  end;

  (* Step 3: Semantic Analysis *)
  step_start_msg ~quiet "Analyze";
  if config.debug then Printf.eprintf "[DEBUG] Running semantic analysis...\n%!";
  let analysis = Analyze.analyze core_ast in
  step_done ~quiet "Analyze";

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
  
  (* Report warnings using rich diagnostic display *)
  if Analyze.warning_count analysis > 0 then begin
    (* Display validation warnings *)
    List.iter (fun w -> 
      let (code, msg) = Haplc_core.Validate.pp_warning w in
      let loc_opt = Haplc_core.Validate.warning_loc w in
      match loc_opt with
      | Some loc when config.verbose ->
          let filepath = Option.value loc.source_file ~default:filename in
          print_warning_full ~filepath ~line:loc.start_line ~col:loc.start_col 
            ~end_col:(loc.end_col + 1) ~code ~message:msg
      | Some loc ->
          Printf.eprintf "%s⚠%s  [%s] %s at %s:%d:%d\n%!" yellow reset code msg 
            (Option.value loc.source_file ~default:filename) loc.start_line loc.start_col
      | None when not quiet ->
          step_warning ~quiet (Printf.sprintf "[%s] %s" code msg)
      | None -> ()
    ) analysis.validation_warnings;
    
    (* Display typecheck warnings *)
    List.iter (fun (w : Haplc_core.Typecheck.type_error) ->
      if config.verbose then begin
        let filepath = Option.value w.loc.source_file ~default:filename in
        print_warning_full ~filepath ~line:w.loc.start_line ~col:w.loc.start_col
          ~end_col:(w.loc.end_col + 1) ~code:w.error_code ~message:w.message
      end else
        Printf.eprintf "%s⚠%s  [%s] %s at %s:%d:%d\n%!" yellow reset 
          w.error_code w.message 
          (Option.value w.loc.source_file ~default:filename) 
          w.loc.start_line w.loc.start_col
    ) analysis.type_check_result.warnings
  end;

  (* Step 4: Optimization (if enabled) *)
  let optimized_ast = 
    if config.optimize then begin
      step_start_msg ~quiet "Optimize";
      if config.debug then Printf.eprintf "[DEBUG] Running optimizer...\n%!";
      let opt_result = Optimize.optimize core_ast in
      step_done ~quiet "Optimize";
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
    step_start_msg ~quiet "Lower to HIR";
    if config.debug then Printf.eprintf "[DEBUG] Lowering to HIR...\n%!";
    let hir_module = Lower.lower_program optimized_ast in
    step_done ~quiet "Lower to HIR";
    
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
        | Hir.HirConstDecl { name; typ; value; extern_path; _ } ->
            let ty_str = match typ with Some t -> ": " ^ Hir.type_to_string t | None -> "" in
            let val_str = match extern_path with
              | Some path -> path
              | None -> match value with
                  | Some (Hir.HirLit Hir.HirLitUndefined) -> "undefined"
                  | Some (Hir.HirLit (Hir.HirLitInt n)) -> string_of_int n
                  | Some _ -> "..."
                  | None -> "undefined"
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
        | Hir.HirImport { name; path } ->
            Printf.printf "import %s from \"%s\"\n" name path
        | Hir.HirComment c ->
            Printf.printf "// %s\n" c
        | Hir.HirExternFnDecl { name; zig_path; params; return_type; _ } ->
            let params_str = String.concat ", " (List.map (fun p -> 
              Printf.sprintf "%s: %s" p.Hir.param_name (Hir.type_to_string p.Hir.param_type)
            ) params) in
            Printf.printf "extern fn %s(%s) -> %s = %s\n"
              name params_str (Hir.type_to_string return_type) zig_path
        | Hir.HirZigImport { name; zig_path } ->
            Printf.printf "zig import %s from \"%s\"\n" name zig_path
        | Hir.HirUnionDecl { name; variants; _ } ->
            Printf.printf "union %s { %d variants }\n" name (List.length variants)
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
    
    step_start_msg ~quiet "Generate Zig";
    if config.debug then Printf.eprintf "[DEBUG] Generating Zig code...\n%!";
    let zig_module = Translate.translate_module hir_module in
    let zig_code = Emit.emit_module zig_module in
    step_done ~quiet "Generate Zig";
    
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
    -v, --version           Show version
    -d, --debug             Enable debug output
    -V, --verbose           Verbose error messages (show token context)
    -q, --quiet             Suppress progress output
    -O, --optimize          Enable optimizations
    --run                   Compile and run immediately
    -da, --dump-ast         Dump the parsed AST
    -dc, --dump-core        Dump the Core IR
    -do, --dump-optimized   Dump the optimized Core IR
    -dty, --dump-types      Dump inferred types
    -dt, --dump-tokens      Dump token list
    -df, --dump-defines     Dump preprocessor defines
    -dp, --dump-preprocessed Dump preprocessed source
    -dz, --dump-zig         Dump generated Zig code
    -dh, --dump-hir         Dump HIR
    -ds, --dump-symboltable Dump symbol table
    --target <TARGET>       Target triple (e.g., x86_64-linux-gnu)
    -S                      Compile only, do not assemble
    -c, --compile-only      Compile to object file, do not link
    --emit-zig              Generate Zig source code only
    -o, --output <FILE>     Output file name
    -l <LIB>                Link against library
    -L <PATH>               Library search path
    --obj <FILE>            Object file to link
    --list-targets          List available targets

EXAMPLES:
    haplc main.hapl                # Compile to executable
    haplc main.hapl -o myapp       # Specify output name
    haplc main.hapl --run          # Compile and run
    haplc main.hapl --emit-zig     # Generate Zig code only
    haplc -da main.hapl            # Dump AST
    haplc --version                # Show version
|}

let parse_args () =
  let config = ref default_config in
  let args = Array.to_list Sys.argv |> List.tl in
  
  let rec parse = function
    | [] -> !config
    | "-h" :: _ | "--help" :: _ -> 
        print_string usage; exit 0
    | "-v" :: _ | "--version" :: _ ->
        print_endline version_string; exit 0
    | "-d" :: rest | "--debug" :: rest -> 
        config := { !config with debug = true }; parse rest
    | "-V" :: rest | "--verbose" :: rest ->
        config := { !config with verbose = true }; parse rest
    | "-q" :: rest | "--quiet" :: rest ->
        config := { !config with quiet = true }; parse rest
    | "--run" :: rest ->
        config := { !config with run_after_compile = true }; parse rest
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
    | "--stdpath" :: path :: rest ->
        config := { !config with stdpath = path }; parse rest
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

let derive_output_name filename =
  (* Remove .hapl extension and use as output name *)
  let basename = Filename.basename filename in
  let name = 
    if Filename.check_suffix basename ".hapl" then
      Filename.chop_suffix basename ".hapl"
    else
      basename
  in
  (* Check if a directory with this name exists - if so, append _bin *)
  if Sys.file_exists name && Sys.is_directory name then
    name ^ "_bin"
  else
    name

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
      reset_timer ();
      let quiet = config.quiet || config.emit_zig in
      
      print_header ~quiet filename;
      
      if config.debug then 
        Printf.eprintf "[DEBUG] Compiling: %s\n%!" filename;
      
      let source = 
        try read_file filename 
        with Sys_error msg ->
          step_error "Read" msg;
          exit 1
      in
      
      let (_core, analysis) = compile config filename source in
      
      (* Exit with error code if semantic analysis found errors *)
      if Analyze.error_count analysis > 0 then
        exit 1;
      
      (* If emit-zig is specified, we're done (Zig code already printed/written) *)
      if config.emit_zig then begin
        if config.debug then Printf.eprintf "[DEBUG] Zig source emitted.\n%!";
        exit 0
      end;
      
      (* Otherwise, compile the generated Zig to an executable *)
      let output_name = match config.output with
        | Some name -> name
        | None -> derive_output_name filename
      in
      
      (* Create _haplbuild folder and write Zig code there *)
      let build_dir = ensure_build_dir filename in
      let source_dir = Filename.dirname filename in
      let base_name = Filename.remove_extension (Filename.basename filename) in
      
      (* Generate Zig code for compilation *)
      let source = read_file filename in
      let lexbuf = Lexing.from_string source in
      lexbuf.lex_curr_p <- { lexbuf.lex_curr_p with pos_fname = filename };
      let parsed = Parser.program Lexer.token lexbuf in
      let core_ast = Elaborate.elaborate_program parsed in
      let optimized = 
        if config.optimize then (Optimize.optimize core_ast).Optimize.program
        else core_ast
      in
      
      (* Compile imported modules first *)
      (* Compile imported modules and copy Zig dependencies *)
      let imports = collect_imports optimized in
      List.iter (function
        | HaplModule (_name, path) ->
            compile_module ~quiet ~build_dir ~source_dir ~stdpath:config.stdpath path
        | ZigFile (_name, zig_path) ->
            let src_path = Filename.concat source_dir zig_path in
            if not (Sys.file_exists src_path) then begin
              Printf.eprintf "error: imported Zig file not found: %s\n" src_path;
              exit 1
            end;
            let flat_name = String.map (fun c -> if c = '/' || c = '\\' then '_' else c) zig_path in
            let dst_path = Filename.concat build_dir flat_name in
            if not quiet then Printf.printf "  → Copying dependency: %s -> %s\n%!" zig_path flat_name;
            copy_file src_path dst_path
      ) imports;
      
      let hir = Lower.lower_program optimized in
      let zig_ast = Translate.translate_module hir in
      let zig_code = Emit.emit_module zig_ast in
      
      (* Write Zig to _haplbuild folder *)
      let zig_path = write_zig_to_build ~build_dir ~name:base_name zig_code in
      if config.debug then Printf.eprintf "[DEBUG] Wrote Zig to %s\n%!" zig_path;
      
      (* Compile with Zig from build folder *)
      match compile_with_zig ~quiet zig_path output_name with
      | Ok output_path ->
          print_summary ~quiet;
          if config.run_after_compile then begin
            let abs_path = 
              if Filename.is_relative output_path then
                "./" ^ output_path
              else
                output_path
            in
            let exit_code = run_executable ~quiet abs_path in
            exit exit_code
          end
      | Error _msg ->
          exit 1
