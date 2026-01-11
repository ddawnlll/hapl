(* test/core/lib/elaborate_tests.ml *)
(** Unit tests for Core IR elaboration *)

open Alcotest
module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer
module Parsed = Haplc_parser.Ast
module Elaborate = Haplc_core.Elaborate
module Core = Haplc_core.Core

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test Helpers                                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let parse_expr input =
  let lexbuf = Lexing.from_string input in
  Parser.expr_only Lexer.token lexbuf

let parse_program input =
  let lexbuf = Lexing.from_string input in
  Parser.program Lexer.token lexbuf

let elaborate_expr input =
  parse_expr input |> Elaborate.elaborate_expr

let elaborate_program input =
  parse_program input |> Elaborate.elaborate_program

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literal Tests: Atomic literals stay as Core.Literal                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_int_literal () =
  let e = elaborate_expr "42" in
  match e with
  | Core.Literal { value = Core.LitInt 42; _ } -> ()
  | _ -> fail "Expected Literal(LitInt 42)"

let test_float_literal () =
  let e = elaborate_expr "3.14" in
  match e with
  | Core.Literal { value = Core.LitFloat f; _ } when abs_float (f -. 3.14) < 0.001 -> ()
  | _ -> fail "Expected Literal(LitFloat 3.14)"

let test_string_literal () =
  let e = elaborate_expr "\"hello\"" in
  match e with
  | Core.Literal { value = Core.LitString "hello"; _ } -> ()
  | _ -> fail "Expected Literal(LitString \"hello\")"

let test_bool_true_literal () =
  let e = elaborate_expr "true" in
  match e with
  | Core.Literal { value = Core.LitBool true; _ } -> ()
  | _ -> fail "Expected Literal(LitBool true)"

let test_bool_false_literal () =
  let e = elaborate_expr "false" in
  match e with
  | Core.Literal { value = Core.LitBool false; _ } -> ()
  | _ -> fail "Expected Literal(LitBool false)"

let test_null_literal () =
  let e = elaborate_expr "null" in
  match e with
  | Core.Literal { value = Core.LitNull; _ } -> ()
  | _ -> fail "Expected Literal(LitNull)"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* AbsValue Tests: Non-literals become Core.AbsValue                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_ident_becomes_absvalue () =
  let e = elaborate_expr "x" in
  match e with
  | Core.AbsValue { value = { repr = Core.RIdent "x"; _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RIdent \"x\")"

let test_type_ident_becomes_absvalue () =
  let e = elaborate_expr "Celsius" in
  match e with
  | Core.AbsValue { value = { repr = Core.RTypeIdent "Celsius"; _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RTypeIdent \"Celsius\")"

let test_binop_becomes_absvalue () =
  let e = elaborate_expr "1 + 2" in
  match e with
  | Core.AbsValue { value = { repr = Core.RBinop (_, Parsed.OpAdd, _); _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RBinop(_, OpAdd, _))"

let test_call_becomes_absvalue () =
  let e = elaborate_expr "f(x)" in
  match e with
  | Core.AbsValue { value = { repr = Core.RCall (_, _); _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RCall(...))"

let test_array_becomes_absvalue () =
  let e = elaborate_expr "[1, 2, 3]" in
  match e with
  | Core.AbsValue { value = { repr = Core.RArray _; _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RArray(...))"

let test_lambda_becomes_absvalue () =
  let e = elaborate_expr "lambda x: x + 1" in
  match e with
  | Core.AbsValue { value = { repr = Core.RLambda (_, _, _); _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RLambda(...))"

let test_if_becomes_absvalue () =
  let e = elaborate_expr "if true then 1 else 0" in
  match e with
  | Core.AbsValue { value = { repr = Core.RIf (_, _, _); _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RIf(...))"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* EUnitLiteral Test: Enhance becomes AbsValue with RUnitLiteral               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_unit_literal_becomes_absvalue () =
  let e = elaborate_expr "25.0 |>> Celsius" in
  match e with
  | Core.AbsValue { value = { repr = Core.RUnitLiteral (_, "Celsius"); _ }; _ } -> ()
  | Core.AbsValue { value = { repr = Core.RCast (_, _); _ }; _ } -> ()
  | _ -> fail "Expected AbsValue(RUnitLiteral(_, \"Celsius\")) or AbsValue(RCast(...))"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binder Tests: Names live in binders, not in expressions                     *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_abstraction_name_in_binder () =
  let prog = elaborate_program "abstraction x of Int = 42" in
  match prog with
  | [Core.TopAbstraction (_, ad)] ->
      (* Name is in the abstraction_decl binder *)
      check string "name in binder" "x" ad.abst_name;
      (* RHS is a Literal, not "named" *)
      (match ad.abst_rhs with
       | Core.CAbstType { value = Some (Core.Literal { value = Core.LitInt 42; _ }); _ } -> ()
       | _ -> fail "Expected RHS to be CAbstType with Literal(42)")
  | _ -> fail "Expected single TopAbstraction"

let test_bind_name_in_binder () =
  let prog = elaborate_program "bind x = 42" in
  match prog with
  | [Core.TopStmt { value = Core.SBind b; _ }] ->
      (* Name is in the binding pattern *)
      (match b.bind_pattern.value with
       | Core.PatIdent "x" -> ()
       | _ -> fail "Expected bind pattern to be PatIdent \"x\"");
      (* RHS is a Literal *)
      (match b.bind_rhs with
       | Core.Literal { value = Core.LitInt 42; _ } -> ()
       | _ -> fail "Expected bind RHS to be Literal(42)")
  | [Core.TopBind b] ->
      (* Alternative: TopBind variant *)
      (match b.bind_pattern.value with
       | Core.PatIdent "x" -> ()
       | _ -> fail "Expected bind pattern to be PatIdent \"x\"");
      (match b.bind_rhs with
       | Core.Literal { value = Core.LitInt 42; _ } -> ()
       | _ -> fail "Expected bind RHS to be Literal(42)")
  | _ -> fail "Expected single TopStmt with SBind or TopBind"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Location Preservation Tests                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_literal_location_preserved () =
  let e = elaborate_expr "42" in
  let loc = Core.expr_loc e in
  check bool "start_line > 0" true (loc.start_line > 0);
  check bool "end_line > 0" true (loc.end_line > 0)

let test_absvalue_location_preserved () =
  let e = elaborate_expr "x + y" in
  let loc = Core.expr_loc e in
  check bool "start_line > 0" true (loc.start_line > 0);
  check bool "end_line > 0" true (loc.end_line > 0)

let test_abstraction_location_preserved () =
  let prog = elaborate_program "abstraction foo of Int = 1" in
  match prog with
  | [Core.TopAbstraction (_, ad)] ->
      check bool "abst_loc not dummy" true (ad.abst_loc.start_line > 0)
  | _ -> fail "Expected single TopAbstraction"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test Runner                                                                 *)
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
  Alcotest.run ~argv "haplc-core-elaborate"
    [ ( "literals"
      , [ test_case "int literal" `Quick test_int_literal
        ; test_case "float literal" `Quick test_float_literal
        ; test_case "string literal" `Quick test_string_literal
        ; test_case "bool true literal" `Quick test_bool_true_literal
        ; test_case "bool false literal" `Quick test_bool_false_literal
        ; test_case "null literal" `Quick test_null_literal
        ] )
    ; ( "absvalue"
      , [ test_case "ident becomes absvalue" `Quick test_ident_becomes_absvalue
        ; test_case "type ident becomes absvalue" `Quick test_type_ident_becomes_absvalue
        ; test_case "binop becomes absvalue" `Quick test_binop_becomes_absvalue
        ; test_case "call becomes absvalue" `Quick test_call_becomes_absvalue
        ; test_case "array becomes absvalue" `Quick test_array_becomes_absvalue
        ; test_case "lambda becomes absvalue" `Quick test_lambda_becomes_absvalue
        ; test_case "if becomes absvalue" `Quick test_if_becomes_absvalue
        ; test_case "unit literal becomes absvalue" `Quick test_unit_literal_becomes_absvalue
        ] )
    ; ( "binders"
      , [ test_case "abstraction name in binder" `Quick test_abstraction_name_in_binder
        ; test_case "bind name in binder" `Quick test_bind_name_in_binder
        ] )
    ; ( "locations"
      , [ test_case "literal location preserved" `Quick test_literal_location_preserved
        ; test_case "absvalue location preserved" `Quick test_absvalue_location_preserved
        ; test_case "abstraction location preserved" `Quick test_abstraction_location_preserved
        ] )
    ]

