(* test/lexer/lib/lexer_tests.ml *)
(* Unit tests for HAPL lexer *)

open Alcotest
module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer

(** Token to string for debugging - Menhir doesn't generate this *)
let token_to_string = function
  (* Keywords *)
  | Parser.ABSTRACTION -> "ABSTRACTION"
  | Parser.ABSTRACTS -> "ABSTRACTS"
  | Parser.OF -> "OF"
  | Parser.WHICH -> "WHICH"
  | Parser.WITH -> "WITH"
  | Parser.BIND -> "BIND"
  | Parser.LAMBDA -> "LAMBDA"
  | Parser.FUNCTION -> "FUNCTION"
  | Parser.TYPE -> "TYPE"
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
  | Parser.EXTERNAL -> "EXTERNAL"
  | Parser.TRUE -> "TRUE"
  | Parser.FALSE -> "FALSE"
  | Parser.NULL -> "NULL"
  (* Literals *)
  | Parser.INT n -> Printf.sprintf "INT(%d)" n
  | Parser.FLOAT f -> Printf.sprintf "FLOAT(%g)" f
  | Parser.STRING s -> Printf.sprintf "STRING(%S)" s
  | Parser.DOC_COMMENT s -> Printf.sprintf "DOC_COMMENT(%S)" s
  (* Identifiers *)
  | Parser.IDENT s -> Printf.sprintf "IDENT(%s)" s
  | Parser.TYPE_IDENT s -> Printf.sprintf "TYPE_IDENT(%s)" s
  (* Arithmetic *)
  | Parser.PLUS -> "PLUS"
  | Parser.MINUS -> "MINUS"
  | Parser.STAR -> "STAR"
  | Parser.SLASH -> "SLASH"
  | Parser.PERCENT -> "PERCENT"
  | Parser.STARSTAR -> "STARSTAR"
  (* Comparison *)
  | Parser.EQEQ -> "EQEQ"
  | Parser.NE -> "NE"
  | Parser.LT -> "LT"
  | Parser.LE -> "LE"
  | Parser.GT -> "GT"
  | Parser.GE -> "GE"
  (* Logical *)
  | Parser.AND -> "AND"
  | Parser.OR -> "OR"
  | Parser.NOT -> "NOT"
  (* Bitwise *)
  | Parser.AMPERSAND -> "AMPERSAND"
  | Parser.CARET -> "CARET"
  | Parser.TILDE -> "TILDE"
  | Parser.LSHIFT -> "LSHIFT"
  | Parser.RSHIFT -> "RSHIFT"
  (* Pipe operators *)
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
  | Parser.PIPE_STMT -> "PIPE_STMT"
  (* Assignment *)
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
  (* Delimiters *)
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
  | Parser.DOT -> "DOT"
  | Parser.AT -> "AT"
  (* Arrows *)
  | Parser.ARROW -> "ARROW"
  | Parser.ARROW_LEFT -> "ARROW_LEFT"
  | Parser.FAT_ARROW -> "FAT_ARROW"
  (* Special *)
  | Parser.UNDERSCORE -> "UNDERSCORE"
  | Parser.NEWLINE -> "NEWLINE"
  (* Module system *)
  | Parser.MODULE -> "MODULE"
  | Parser.FROM -> "FROM"
  | Parser.USE -> "USE"
  | Parser.PUB -> "PUB"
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

(** Helper to tokenize a string and return list of tokens *)
let tokenize input =
  let lexbuf = Lexing.from_string input in
  let rec collect acc =
    match Lexer.token lexbuf with
    | Parser.EOF -> List.rev (Parser.EOF :: acc)
    | Parser.NEWLINE -> collect acc  (* Skip newlines for simpler testing *)
    | tok -> collect (tok :: acc)
  in
  collect []

(** Helper to tokenize keeping newlines *)
let tokenize_with_newlines input =
  let lexbuf = Lexing.from_string input in
  let rec collect acc =
    match Lexer.token lexbuf with
    | Parser.EOF -> List.rev (Parser.EOF :: acc)
    | tok -> collect (tok :: acc)
  in
  collect []

(** Token equality check *)
let token_eq = Alcotest.testable 
  (fun fmt t -> Format.pp_print_string fmt (token_to_string t))
  (=)

let tokens_eq = Alcotest.list token_eq

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Keyword tests                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_keyword_abstraction () =
  let toks = tokenize "abstraction" in
  check tokens_eq "abstraction" [Parser.ABSTRACTION; Parser.EOF] toks

let test_keyword_of () =
  let toks = tokenize "of" in
  check tokens_eq "of" [Parser.OF; Parser.EOF] toks

let test_keyword_which () =
  let toks = tokenize "which" in
  check tokens_eq "which" [Parser.WHICH; Parser.EOF] toks

let test_keyword_lambda () =
  let toks = tokenize "lambda" in
  check tokens_eq "lambda" [Parser.LAMBDA; Parser.EOF] toks

let test_keyword_function () =
  let toks = tokenize "function" in
  check tokens_eq "function" [Parser.FUNCTION; Parser.EOF] toks

let test_keyword_match () =
  let toks = tokenize "match" in
  check tokens_eq "match" [Parser.MATCH; Parser.EOF] toks

let test_keyword_if_then_else () =
  let toks = tokenize "if then else" in
  check tokens_eq "if then else" [Parser.IF; Parser.THEN; Parser.ELSE; Parser.EOF] toks

let test_keyword_true_false () =
  let toks = tokenize "true false" in
  check tokens_eq "booleans" [Parser.TRUE; Parser.FALSE; Parser.EOF] toks

let test_keyword_loop () =
  let toks = tokenize "loop while for in" in
  check tokens_eq "loop keywords" 
    [Parser.LOOP; Parser.WHILE; Parser.FOR; Parser.IN; Parser.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Literal tests                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_integer_literal () =
  let toks = tokenize "42" in
  check tokens_eq "integer" [Parser.INT 42; Parser.EOF] toks

let test_integer_literals () =
  let toks = tokenize "1 23 456 0" in
  check tokens_eq "integers" 
    [Parser.INT 1; Parser.INT 23; Parser.INT 456; Parser.INT 0; Parser.EOF] toks

let test_float_literal () =
  let toks = tokenize "3.14" in
  check tokens_eq "float" [Parser.FLOAT 3.14; Parser.EOF] toks

let test_float_with_exponent () =
  let toks = tokenize "1.5e10" in
  check tokens_eq "float exp" [Parser.FLOAT 1.5e10; Parser.EOF] toks

let test_float_negative_exponent () =
  let toks = tokenize "2.5e-3" in
  check tokens_eq "float neg exp" [Parser.FLOAT 2.5e-3; Parser.EOF] toks

let test_string_literal () =
  let toks = tokenize {|"hello"|} in
  check tokens_eq "string" [Parser.STRING "hello"; Parser.EOF] toks

let test_string_with_escapes () =
  let toks = tokenize {|"a\nb\tc"|} in
  check tokens_eq "string escapes" [Parser.STRING "a\nb\tc"; Parser.EOF] toks

let test_empty_string () =
  let toks = tokenize {|""|} in
  check tokens_eq "empty string" [Parser.STRING ""; Parser.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Identifier tests                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_lowercase_identifier () =
  let toks = tokenize "foo" in
  check tokens_eq "ident" [Parser.IDENT "foo"; Parser.EOF] toks

let test_uppercase_identifier () =
  let toks = tokenize "Foo" in
  check tokens_eq "type ident" [Parser.TYPE_IDENT "Foo"; Parser.EOF] toks

let test_underscore_identifier () =
  let toks = tokenize "foo_bar" in
  check tokens_eq "underscore ident" [Parser.IDENT "foo_bar"; Parser.EOF] toks

let test_identifier_with_numbers () =
  let toks = tokenize "foo123" in
  check tokens_eq "ident with numbers" [Parser.IDENT "foo123"; Parser.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Operator tests                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_arithmetic_operators () =
  let toks = tokenize "+ - * / %" in
  check tokens_eq "arithmetic" 
    [Parser.PLUS; Parser.MINUS; Parser.STAR; Parser.SLASH; Parser.PERCENT; Parser.EOF] toks

let test_exponentiation () =
  let toks = tokenize "**" in
  check tokens_eq "exponent" [Parser.STARSTAR; Parser.EOF] toks

let test_comparison_operators () =
  let toks = tokenize "== != < <= > >=" in
  check tokens_eq "comparison"
    [Parser.EQEQ; Parser.NE; Parser.LT; Parser.LE; Parser.GT; Parser.GE; Parser.EOF] toks

let test_logical_operators () =
  let toks = tokenize "&& || !" in
  check tokens_eq "logical" [Parser.AND; Parser.OR; Parser.NOT; Parser.EOF] toks

let test_arrow_operators () =
  let toks = tokenize "-> =>" in
  check tokens_eq "arrows" [Parser.ARROW; Parser.FAT_ARROW; Parser.EOF] toks

let test_assignment_operators () =
  let toks = tokenize "= += -= *= /= %=" in
  check tokens_eq "assignment"
    [Parser.EQ; Parser.PLUS_EQ; Parser.MINUS_EQ; Parser.STAR_EQ; 
     Parser.SLASH_EQ; Parser.PERCENT_EQ; Parser.EOF] toks

let test_alternative_assignment () =
  let toks = tokenize "=+ =- =*" in
  check tokens_eq "alt assignment"
    [Parser.EQ_PLUS; Parser.EQ_MINUS; Parser.EQ_STAR; Parser.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Pipe operator tests                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_pipe_right () =
  let toks = tokenize "|>" in
  check tokens_eq "pipe_right" [Parser.PIPE_RIGHT; Parser.EOF] toks

let test_pipe_left () =
  let toks = tokenize "<|" in
  check tokens_eq "pipe_left" [Parser.PIPE_LEFT; Parser.EOF] toks

let test_pipe_preserve () =
  let toks = tokenize "|->" in
  check tokens_eq "pipe_preserve" [Parser.PIPE_PRESERVE; Parser.EOF] toks

let test_pipe_enhance () =
  let toks = tokenize "|>>" in
  check tokens_eq "pipe_enhance" [Parser.PIPE_ENHANCE; Parser.EOF] toks

let test_bidirectional () =
  let toks = tokenize "<->" in
  check tokens_eq "bidirectional" [Parser.BIDIRECTIONAL; Parser.EOF] toks

let test_all_pipe_operators () =
  let toks = tokenize "|> <| |-> |>> |=> <->" in
  check tokens_eq "all pipes"
    [Parser.PIPE_RIGHT; Parser.PIPE_LEFT; Parser.PIPE_PRESERVE; 
     Parser.PIPE_ENHANCE; Parser.PIPE_CONVERT; Parser.BIDIRECTIONAL; Parser.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Delimiter tests                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_delimiters () =
  let toks = tokenize "( ) [ ] { } , ; : | ." in
  check tokens_eq "delimiters"
    [Parser.LPAREN; Parser.RPAREN; Parser.LBRACKET; Parser.RBRACKET;
     Parser.LBRACE; Parser.RBRACE; Parser.COMMA; Parser.SEMICOLON;
     Parser.COLON; Parser.PIPE; Parser.DOT; Parser.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Integration tests                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let test_abstraction_declaration () =
  let toks = tokenize "abstraction x of Int = 42" in
  check tokens_eq "abstraction decl"
    [Parser.ABSTRACTION; Parser.IDENT "x"; Parser.OF; Parser.TYPE_IDENT "Int";
     Parser.EQ; Parser.INT 42; Parser.EOF] toks

let test_lambda_expression () =
  let toks = tokenize "lambda x: x * 2" in
  check tokens_eq "lambda"
    [Parser.LAMBDA; Parser.IDENT "x"; Parser.COLON; Parser.IDENT "x";
     Parser.STAR; Parser.INT 2; Parser.EOF] toks

let test_function_with_arrow () =
  let toks = tokenize "function(x: Int) -> Int" in
  check tokens_eq "function"
    [Parser.FUNCTION; Parser.LPAREN; Parser.IDENT "x"; Parser.COLON;
     Parser.TYPE_IDENT "Int"; Parser.RPAREN; Parser.ARROW; 
     Parser.TYPE_IDENT "Int"; Parser.EOF] toks

let test_pipe_expression () =
  let toks = tokenize "x |> f |-> g" in
  check tokens_eq "pipe expression"
    [Parser.IDENT "x"; Parser.PIPE_RIGHT; Parser.IDENT "f";
     Parser.PIPE_PRESERVE; Parser.IDENT "g"; Parser.EOF] toks

let test_match_expression () =
  let toks = tokenize "match x | _ => 0" in
  check tokens_eq "match"
    [Parser.MATCH; Parser.IDENT "x"; Parser.PIPE; Parser.UNDERSCORE;
     Parser.FAT_ARROW; Parser.INT 0; Parser.EOF] toks

let test_newline_handling () =
  (* Lexer skips newlines - tokenize_with_newlines still won't see them *)
  let toks = tokenize_with_newlines "a\nb" in
  check tokens_eq "newlines"
    [Parser.IDENT "a"; Parser.IDENT "b"; Parser.EOF] toks

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Test suite                                                                  *)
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
  Alcotest.run ~argv "haplc-lexer"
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

