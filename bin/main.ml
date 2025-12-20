(* bin/main.ml *)
(** HAPL Compiler Entry Point *)

module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer
module Parsed = Haplc_parser.Ast
module Elaborate = Haplc_core.Elaborate
module Core = Haplc_core.Core

(** Parse source code into Parsed AST *)
let parse_source source =
  let lexbuf = Lexing.from_string source in
  Parser.program Lexer.token lexbuf

(** Simple Core expression printer for debugging *)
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
  | Core.RIdent s -> Printf.sprintf "Ident %s" s
  | Core.RTypeIdent s -> Printf.sprintf "TypeIdent %s" s
  | Core.RBinop (_, op, _) -> Printf.sprintf "Binop(%s)" (pp_binop op)
  | Core.RUnop (op, _) -> Printf.sprintf "Unop(%s)" (pp_unop op)
  | Core.RCall (fn, _) -> Printf.sprintf "Call(%s, ...)" (pp_core_expr fn)
  | Core.RArray _ -> "Array"
  | Core.RTuple _ -> "Tuple"
  | Core.RGrouped e -> Printf.sprintf "Grouped(%s)" (pp_core_expr e)
  | Core.RLambda _ -> "Lambda"
  | Core.RIf _ -> "If"
  | Core.RMatch _ -> "Match"
  | Core.RRange _ -> "Range"
  | Core.RAssign _ -> "Assign"
  | Core.RMemberAccess _ -> "MemberAccess"
  | Core.RSubscript _ -> "Subscript"
  | Core.RUnitLiteral (_, name) -> Printf.sprintf "UnitLiteral(%s)" name
  | Core.RStringInterpolation _ -> "StringInterpolation"
  | Core.RCast _ -> "Cast"

and pp_binop = function
  | Parsed.OpAdd -> "+" | Parsed.OpSub -> "-"
  | Parsed.OpMul -> "*" | Parsed.OpDiv -> "/"
  | Parsed.OpMod -> "%" | Parsed.OpPow -> "**"
  | Parsed.OpEq -> "==" | Parsed.OpNe -> "!="
  | Parsed.OpLt -> "<" | Parsed.OpLe -> "<="
  | Parsed.OpGt -> ">" | Parsed.OpGe -> ">="
  | Parsed.OpAnd -> "and" | Parsed.OpOr -> "or"
  | Parsed.OpPipeRight -> "|>" | Parsed.OpPipeLeft -> "<|"
  | _ -> "op"

and pp_unop = function
  | Parsed.OpNot -> "!" | Parsed.OpNeg -> "-"
  | Parsed.OpPos -> "+" | Parsed.OpIndex -> "@"

(** Print Core top-level item *)
let rec pp_top_level = function
  | Core.TopAbstraction (_, ad) ->
      Printf.printf "abstraction %s = ...\n" ad.abst_name
  | Core.TopType (_, td) ->
      Printf.printf "type %s = ...\n" td.td_name
  | Core.TopStmt { value = Core.SBind b; _ } ->
      Printf.printf "bind %s = %s\n" 
        (pp_pattern b.bind_pattern)
        (pp_core_expr b.bind_rhs)
  | Core.TopStmt { value = Core.SExpr e; _ } ->
      Printf.printf "expr: %s\n" (pp_core_expr e)
  | Core.TopStmt _ -> 
      Printf.printf "stmt\n"
  | Core.TopBind b ->
      Printf.printf "top bind %s = %s\n"
        (pp_pattern b.bind_pattern)
        (pp_core_expr b.bind_rhs)
  | Core.TopImport _ -> Printf.printf "import ...\n"
  | Core.TopExport _ -> Printf.printf "export ...\n"

and pp_pattern pat = 
  match pat.value with
  | Core.PatIdent s -> s
  | Core.PatWildcard -> "_"
  | _ -> "<pattern>"

(** Main pipeline: preprocess → parse → elaborate *)
let run source =
  Printf.printf "=== HAPL Compiler Pipeline ===\n\n";
  
  (* Step 1: Parse *)
  Printf.printf "[1] Parsing...\n";
  let parsed_ast = parse_source source in
  Printf.printf "    Parsed %d top-level items\n" (List.length parsed_ast);
  
  (* Step 2: Elaborate *)
  Printf.printf "\n[2] Elaborating to Core IR...\n";
  let core_ast = Elaborate.elaborate_program parsed_ast in
  Printf.printf "    Elaborated to %d Core items\n" (List.length core_ast);
  
  (* Step 3: Print Core *)
  Printf.printf "\n[3] Core IR:\n";
  List.iter pp_top_level core_ast;
  
  Printf.printf "\n=== Done ===\n"

let demo_source = {|
abstraction x of Int = 42

abstraction add of lambda (a: Int, b: Int) -> Int: a + b

bind result = add(1, 2)

25.0 |>> Celsius
|}

let () =
  print_endline "HAPL Compiler - Core IR Demo\n";
  run demo_source
