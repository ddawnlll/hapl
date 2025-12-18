(* test/lexer/lib/lexer_tests.ml *)
(* Unit tests for HAPL lexer *)

open Alcotest
module Token = Haplc_lexer.Token
module Lexer = Haplc_lexer.Lexer

(** Helper to tokenize a string and return list of tokens *)
let tokenize input =
  let lexbuf = Lexing.from_string input in
  let rec collect acc =
    match Lexer.token lexbuf with
    | Token.EOF -> List.rev (Token.EOF :: acc)
    | Token.NEWLINE -> collect acc  (* Skip newlines for simpler testing *)
    | tok -> collect (tok :: acc)
  in
  collect []

(** Helper to tokenize keeping newlines *)
let tokenize_with_newlines input =
  let lexbuf = Lexing.from_string input in
  let rec collect acc =
    match Lexer.token lexbuf with
    | Token.EOF -> List.rev (Token.EOF :: acc)
    | tok -> collect (tok :: acc)
  in
  collect []

(** Token equality check *)
let token_eq = Alcotest.testable 
  (fun fmt t -> Format.pp_print_string fmt (Token.to_string t))
  (=)

let tokens_eq = Alcotest.list token_eq

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Keyword tests                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_keyword_abstraction () =
  let toks = tokenize "abstraction" in
  check tokens_eq "abstraction" [Token.ABSTRACTION; Token.EOF] toks

let test_keyword_of () =
  let toks = tokenize "of" in
  check tokens_eq "of" [Token.OF; Token.EOF] toks

let test_keyword_which () =
  let toks = tokenize "which" in
  check tokens_eq "which" [Token.WHICH; Token.EOF] toks

let test_keyword_lambda () =
  let toks = tokenize "lambda" in
  check tokens_eq "lambda" [Token.LAMBDA; Token.EOF] toks

let test_keyword_function () =
  let toks = tokenize "function" in
  check tokens_eq "function" [Token.FUNCTION; Token.EOF] toks

let test_keyword_match () =
  let toks = tokenize "match" in
  check tokens_eq "match" [Token.MATCH; Token.EOF] toks

let test_keyword_if_then_else () =
  let toks = tokenize "if then else" in
  check tokens_eq "if then else" [Token.IF; Token.THEN; Token.ELSE; Token.EOF] toks

let test_keyword_true_false () =
  let toks = tokenize "true false" in
  check tokens_eq "booleans" [Token.TRUE; Token.FALSE; Token.EOF] toks

let test_keyword_loop () =
  let toks = tokenize "loop while for in" in
  check tokens_eq "loop keywords" 
    [Token.LOOP; Token.WHILE; Token.FOR; Token.IN; Token.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literal tests                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_integer_literal () =
  let toks = tokenize "42" in
  check tokens_eq "integer" [Token.INT 42; Token.EOF] toks

let test_integer_literals () =
  let toks = tokenize "1 23 456 0" in
  check tokens_eq "integers" 
    [Token.INT 1; Token.INT 23; Token.INT 456; Token.INT 0; Token.EOF] toks

let test_float_literal () =
  let toks = tokenize "3.14" in
  check tokens_eq "float" [Token.FLOAT 3.14; Token.EOF] toks

let test_float_with_exponent () =
  let toks = tokenize "1.5e10" in
  check tokens_eq "float exp" [Token.FLOAT 1.5e10; Token.EOF] toks

let test_float_negative_exponent () =
  let toks = tokenize "2.5e-3" in
  check tokens_eq "float neg exp" [Token.FLOAT 2.5e-3; Token.EOF] toks

let test_string_literal () =
  let toks = tokenize {|"hello"|} in
  check tokens_eq "string" [Token.STRING "hello"; Token.EOF] toks

let test_string_with_escapes () =
  let toks = tokenize {|"a\nb\tc"|} in
  check tokens_eq "string escapes" [Token.STRING "a\nb\tc"; Token.EOF] toks

let test_empty_string () =
  let toks = tokenize {|""|} in
  check tokens_eq "empty string" [Token.STRING ""; Token.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Identifier tests                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_lowercase_identifier () =
  let toks = tokenize "foo" in
  check tokens_eq "ident" [Token.IDENT "foo"; Token.EOF] toks

let test_uppercase_identifier () =
  let toks = tokenize "Foo" in
  check tokens_eq "type ident" [Token.TYPE_IDENT "Foo"; Token.EOF] toks

let test_underscore_identifier () =
  let toks = tokenize "foo_bar" in
  check tokens_eq "underscore ident" [Token.IDENT "foo_bar"; Token.EOF] toks

let test_identifier_with_numbers () =
  let toks = tokenize "foo123" in
  check tokens_eq "ident with numbers" [Token.IDENT "foo123"; Token.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Operator tests                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_arithmetic_operators () =
  let toks = tokenize "+ - * / %" in
  check tokens_eq "arithmetic" 
    [Token.PLUS; Token.MINUS; Token.STAR; Token.SLASH; Token.PERCENT; Token.EOF] toks

let test_exponentiation () =
  let toks = tokenize "**" in
  check tokens_eq "exponent" [Token.STARSTAR; Token.EOF] toks

let test_comparison_operators () =
  let toks = tokenize "== != < <= > >=" in
  check tokens_eq "comparison"
    [Token.EQEQ; Token.NE; Token.LT; Token.LE; Token.GT; Token.GE; Token.EOF] toks

let test_logical_operators () =
  let toks = tokenize "&& || !" in
  check tokens_eq "logical" [Token.AND; Token.OR; Token.NOT; Token.EOF] toks

let test_arrow_operators () =
  let toks = tokenize "-> =>" in
  check tokens_eq "arrows" [Token.ARROW; Token.FAT_ARROW; Token.EOF] toks

let test_assignment_operators () =
  let toks = tokenize "= += -= *= /= %=" in
  check tokens_eq "assignment"
    [Token.EQ; Token.PLUS_EQ; Token.MINUS_EQ; Token.STAR_EQ; 
     Token.SLASH_EQ; Token.PERCENT_EQ; Token.EOF] toks

let test_alternative_assignment () =
  let toks = tokenize "=+ =- =*" in
  check tokens_eq "alt assignment"
    [Token.EQ_PLUS; Token.EQ_MINUS; Token.EQ_STAR; Token.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Pipe operator tests (normalized from preprocessor)                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_pipe_right () =
  let toks = tokenize "pipe_right" in
  check tokens_eq "pipe_right" [Token.PIPE_RIGHT; Token.EOF] toks

let test_pipe_left () =
  let toks = tokenize "pipe_left" in
  check tokens_eq "pipe_left" [Token.PIPE_LEFT; Token.EOF] toks

let test_pipe_preserve () =
  let toks = tokenize "pipe_preserve" in
  check tokens_eq "pipe_preserve" [Token.PIPE_PRESERVE; Token.EOF] toks

let test_pipe_enhance () =
  let toks = tokenize "pipe_enhance" in
  check tokens_eq "pipe_enhance" [Token.PIPE_ENHANCE; Token.EOF] toks

let test_bidirectional () =
  let toks = tokenize "bidirectional" in
  check tokens_eq "bidirectional" [Token.BIDIRECTIONAL; Token.EOF] toks

let test_all_pipe_operators () =
  let toks = tokenize "pipe_right pipe_left pipe_preserve pipe_enhance pipe_convert bidirectional" in
  check tokens_eq "all pipes"
    [Token.PIPE_RIGHT; Token.PIPE_LEFT; Token.PIPE_PRESERVE; 
     Token.PIPE_ENHANCE; Token.PIPE_CONVERT; Token.BIDIRECTIONAL; Token.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Delimiter tests                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_delimiters () =
  let toks = tokenize "( ) [ ] { } , ; : | ." in
  check tokens_eq "delimiters"
    [Token.LPAREN; Token.RPAREN; Token.LBRACKET; Token.RBRACKET;
     Token.LBRACE; Token.RBRACE; Token.COMMA; Token.SEMICOLON;
     Token.COLON; Token.PIPE; Token.DOT; Token.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Integration tests                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_abstraction_declaration () =
  let toks = tokenize "abstraction x of Int = 42" in
  check tokens_eq "abstraction decl"
    [Token.ABSTRACTION; Token.IDENT "x"; Token.OF; Token.TYPE_IDENT "Int";
     Token.EQ; Token.INT 42; Token.EOF] toks

let test_lambda_expression () =
  let toks = tokenize "lambda x: x * 2" in
  check tokens_eq "lambda"
    [Token.LAMBDA; Token.IDENT "x"; Token.COLON; Token.IDENT "x";
     Token.STAR; Token.INT 2; Token.EOF] toks

let test_function_with_arrow () =
  let toks = tokenize "function(x: Int) -> Int" in
  check tokens_eq "function"
    [Token.FUNCTION; Token.LPAREN; Token.IDENT "x"; Token.COLON;
     Token.TYPE_IDENT "Int"; Token.RPAREN; Token.ARROW; 
     Token.TYPE_IDENT "Int"; Token.EOF] toks

let test_pipe_expression () =
  let toks = tokenize "x pipe_right f pipe_preserve g" in
  check tokens_eq "pipe expression"
    [Token.IDENT "x"; Token.PIPE_RIGHT; Token.IDENT "f";
     Token.PIPE_PRESERVE; Token.IDENT "g"; Token.EOF] toks

let test_match_expression () =
  let toks = tokenize "match x | _ => 0" in
  check tokens_eq "match"
    [Token.MATCH; Token.IDENT "x"; Token.PIPE; Token.UNDERSCORE;
     Token.FAT_ARROW; Token.INT 0; Token.EOF] toks

let test_newline_handling () =
  let toks = tokenize_with_newlines "a\nb" in
  check tokens_eq "newlines"
    [Token.IDENT "a"; Token.NEWLINE; Token.IDENT "b"; Token.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test suite                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let () =
  Alcotest.run "haplc-lexer"
    [ ( "keywords"
      , [ test_case "abstraction" `Quick test_keyword_abstraction
        ; test_case "of" `Quick test_keyword_of
        ; test_case "which" `Quick test_keyword_which
        ; test_case "lambda" `Quick test_keyword_lambda
        ; test_case "function" `Quick test_keyword_function
        ; test_case "match" `Quick test_keyword_match
        ; test_case "if then else" `Quick test_keyword_if_then_else
        ; test_case "true false" `Quick test_keyword_true_false
        ; test_case "loop keywords" `Quick test_keyword_loop
        ] )
    ; ( "literals"
      , [ test_case "integer" `Quick test_integer_literal
        ; test_case "integers" `Quick test_integer_literals
        ; test_case "float" `Quick test_float_literal
        ; test_case "float exponent" `Quick test_float_with_exponent
        ; test_case "float neg exponent" `Quick test_float_negative_exponent
        ; test_case "string" `Quick test_string_literal
        ; test_case "string escapes" `Quick test_string_with_escapes
        ; test_case "empty string" `Quick test_empty_string
        ] )
    ; ( "identifiers"
      , [ test_case "lowercase" `Quick test_lowercase_identifier
        ; test_case "uppercase" `Quick test_uppercase_identifier
        ; test_case "underscore" `Quick test_underscore_identifier
        ; test_case "with numbers" `Quick test_identifier_with_numbers
        ] )
    ; ( "operators"
      , [ test_case "arithmetic" `Quick test_arithmetic_operators
        ; test_case "exponentiation" `Quick test_exponentiation
        ; test_case "comparison" `Quick test_comparison_operators
        ; test_case "logical" `Quick test_logical_operators
        ; test_case "arrows" `Quick test_arrow_operators
        ; test_case "assignment" `Quick test_assignment_operators
        ; test_case "alt assignment" `Quick test_alternative_assignment
        ] )
    ; ( "pipe-operators"
      , [ test_case "pipe_right" `Quick test_pipe_right
        ; test_case "pipe_left" `Quick test_pipe_left
        ; test_case "pipe_preserve" `Quick test_pipe_preserve
        ; test_case "pipe_enhance" `Quick test_pipe_enhance
        ; test_case "bidirectional" `Quick test_bidirectional
        ; test_case "all pipes" `Quick test_all_pipe_operators
        ] )
    ; ( "delimiters"
      , [ test_case "delimiters" `Quick test_delimiters
        ] )
    ; ( "integration"
      , [ test_case "abstraction decl" `Quick test_abstraction_declaration
        ; test_case "lambda" `Quick test_lambda_expression
        ; test_case "function" `Quick test_function_with_arrow
        ; test_case "pipe expression" `Quick test_pipe_expression
        ; test_case "match" `Quick test_match_expression
        ; test_case "newlines" `Quick test_newline_handling
        ] )
    ]
