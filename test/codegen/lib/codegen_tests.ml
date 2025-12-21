(* test/codegen/lib/codegen_tests.ml *)
(** Integration tests for HAPL to Zig Code Generation
    
    These tests compile HAPL source to Zig and verify the output.
*)

open Alcotest
module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer
module Elaborate = Haplc_core.Elaborate
module Lower = Haplc_core.Lower
module Translate = Haplc_codegen.Translate
module Emit = Haplc_codegen.Emit

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let parse_program input =
  let lexbuf = Lexing.from_string input in
  Parser.program Lexer.token lexbuf

let compile_to_zig input =
  let parsed = parse_program input in
  let core = Elaborate.elaborate_program parsed in
  let hir = Lower.lower_program core in
  let zig_ast = Translate.translate_module hir in
  Emit.emit_module zig_ast

let contains_substring str sub =
  try
    let _ = Str.search_forward (Str.regexp_string sub) str 0 in
    true
  with Not_found -> false

(** Check that a string contains a substring, with diagnostic output *)
let check_contains ~msg zig_code expected =
  if not (contains_substring zig_code expected) then begin
    Printf.eprintf "\n=== GENERATED ZIG ===\n%s\n=== END ===\n" zig_code;
    Printf.eprintf "Expected to find: %s\n" expected
  end;
  check bool msg true (contains_substring zig_code expected)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test 1: Basic Constant Declaration                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_basic_const_decl () =
  let hapl = "abstraction x of Int = 42" in
  let zig = compile_to_zig hapl in
  (* Int maps to i64 in the lowering *)
  check_contains ~msg:"contains const x" zig "const x";
  check_contains ~msg:"contains 42" zig "42"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test 2: Lambda Functions                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_lambda_function () =
  let hapl = "abstraction square of lambda (x of Int) -> Int: x * x" in
  let zig = compile_to_zig hapl in
  check_contains ~msg:"contains inline" zig "inline";
  check_contains ~msg:"contains fn square" zig "fn square"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test 5: If-Else Expressions                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_if_else_expr () =
  let hapl = "abstraction max of lambda (a of Int, b of Int) -> Int: if a > b then a else b" in
  let zig = compile_to_zig hapl in
  check_contains ~msg:"contains if" zig "if";
  check_contains ~msg:"contains else" zig "else"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test 13: Boolean Operations                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_boolean_ops () =
  let hapl = "abstraction bothTrue of lambda (a of Bool, b of Bool) -> Bool: a && b" in
  let zig = compile_to_zig hapl in
  check_contains ~msg:"uses 'and' not '&&'" zig " and "

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test: Pipe Operator                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_pipe_operator () =
  let hapl = {|
abstraction double of lambda (x of Int) -> Int: x * 2
abstraction x of Int
bind x = 5
abstraction y of Int = x |> double
|} in
  let zig = compile_to_zig hapl in
  (* Pipe should desugar to double(x) *)
  check_contains ~msg:"contains double call" zig "double"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test Runner                                                                   *)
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
  Alcotest.run ~argv "haplc-codegen"
    [ ( "basic-declarations"
      , [ test_case "const declaration" `Quick test_basic_const_decl
        ] )
    ; ( "functions"
      , [ test_case "lambda function" `Quick test_lambda_function
        ; test_case "if-else expression" `Quick test_if_else_expr
        ] )
    ; ( "operators"
      , [ test_case "boolean operators" `Quick test_boolean_ops
        ; test_case "pipe operator" `Quick test_pipe_operator
        ] )
    ]

