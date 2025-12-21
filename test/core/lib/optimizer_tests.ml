(* test/core/lib/optimizer_tests.ml *)
(** Unit tests for AST Optimizer *)

open Alcotest
module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer
module Elaborate = Haplc_core.Elaborate
module Core = Haplc_core.Core
module Optimize = Haplc_core.Optimize

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let parse_program input =
  let lexbuf = Lexing.from_string input in
  Parser.program Lexer.token lexbuf

let elaborate_program input =
  parse_program input |> Elaborate.elaborate_program

let optimize_program input =
  let core = elaborate_program input in
  let result = Optimize.optimize core in
  result.program

let expr_value expr =
  match expr with
  | Core.Literal { value = Core.LitInt n; _ } -> `Int n
  | Core.Literal { value = Core.LitFloat f; _ } -> `Float f
  | Core.Literal { value = Core.LitBool b; _ } -> `Bool b
  | Core.Literal { value = Core.LitString s; _ } -> `String s
  | _ -> `Other

let get_binding_value prog name =
  List.find_map (fun item ->
    match item with
    | Core.TopStmt stmt ->
        begin match stmt.Haplc_parser.Ast.value with
        | Core.SBind binding ->
            begin match binding.bind_pattern.Haplc_parser.Ast.value with
            | Core.PatIdent n when n = name -> Some binding.bind_rhs
            | _ -> None
            end
        | _ -> None
        end
    | Core.TopBind binding ->
        begin match binding.bind_pattern.Haplc_parser.Ast.value with
        | Core.PatIdent n when n = name -> Some binding.bind_rhs
        | _ -> None
        end
    | _ -> None
  ) prog

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Constant Folding Tests: Arithmetic                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_fold_int_add () =
  let prog = optimize_program "bind x = 2 + 3" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Int n -> string_of_int n | _ -> "other")) (=))
        "2+3=5" (`Int 5) (expr_value expr)
  | None -> fail "binding x not found"

let test_fold_int_mul () =
  let prog = optimize_program "bind x = 4 * 5" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Int n -> string_of_int n | _ -> "other")) (=))
        "4*5=20" (`Int 20) (expr_value expr)
  | None -> fail "binding x not found"

let test_fold_int_sub () =
  let prog = optimize_program "bind x = 10 - 7" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Int n -> string_of_int n | _ -> "other")) (=))
        "10-7=3" (`Int 3) (expr_value expr)
  | None -> fail "binding x not found"

let test_fold_nested () =
  let prog = optimize_program "bind x = (2 + 3) * 4" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Int n -> string_of_int n | _ -> "other")) (=))
        "(2+3)*4=20" (`Int 20) (expr_value expr)
  | None -> fail "binding x not found"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Constant Folding Tests: Comparison & Logical                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_fold_lt () =
  let prog = optimize_program "bind x = 1 < 2" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Bool b -> string_of_bool b | _ -> "other")) (=))
        "1<2=true" (`Bool true) (expr_value expr)
  | None -> fail "binding x not found"

let test_fold_and () =
  let prog = optimize_program "bind x = true && false" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Bool b -> string_of_bool b | _ -> "other")) (=))
        "true&&false=false" (`Bool false) (expr_value expr)
  | None -> fail "binding x not found"

let test_fold_or () =
  let prog = optimize_program "bind x = false || true" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Bool b -> string_of_bool b | _ -> "other")) (=))
        "false||true=true" (`Bool true) (expr_value expr)
  | None -> fail "binding x not found"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Dead Code Elimination Tests                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_fold_if_true () =
  let prog = optimize_program "bind x = if true then 42 else 0" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Int n -> string_of_int n | _ -> "other")) (=))
        "if true then 42 = 42" (`Int 42) (expr_value expr)
  | None -> fail "binding x not found"

let test_fold_if_false () =
  let prog = optimize_program "bind x = if false then 42 else 100" in
  match get_binding_value prog "x" with
  | Some expr -> 
      check (testable (Fmt.of_to_string (fun x -> match x with `Int n -> string_of_int n | _ -> "other")) (=))
        "if false then 42 else 100 = 100" (`Int 100) (expr_value expr)
  | None -> fail "binding x not found"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Optimization Stats                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_stats_counting () =
  let core = elaborate_program "bind x = 2 + 3" in
  let result = Optimize.optimize core in
  check bool "constants folded" true (result.stats.constants_folded > 0)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test Runner                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Check if VERBOSE environment variable is set *)
let is_verbose () =
  match Sys.getenv_opt "VERBOSE" with
  | Some ("1" | "true" | "yes") -> true
  | _ -> false

let () =
  let argv = 
    if is_verbose () then
      Array.append Sys.argv [| "--verbose" |]
    else
      Sys.argv
  in
  Alcotest.run ~argv "haplc-optimizer"
    [ ( "constant-folding-arithmetic"
      , [ test_case "int add" `Quick test_fold_int_add
        ; test_case "int mul" `Quick test_fold_int_mul
        ; test_case "int sub" `Quick test_fold_int_sub
        ; test_case "nested" `Quick test_fold_nested
        ] )
    ; ( "constant-folding-logical"
      , [ test_case "lt" `Quick test_fold_lt
        ; test_case "and" `Quick test_fold_and
        ; test_case "or" `Quick test_fold_or
        ] )
    ; ( "dead-code-elimination"
      , [ test_case "if true" `Quick test_fold_if_true
        ; test_case "if false" `Quick test_fold_if_false
        ] )
    ; ( "stats"
      , [ test_case "counting" `Quick test_stats_counting
        ] )
    ]

