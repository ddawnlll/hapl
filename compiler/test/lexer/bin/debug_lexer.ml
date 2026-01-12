(* test/lexer/bin/debug_lexer.ml *)
(* Debug tool for HAPL lexer - tokenize input and display tokens *)

module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer

(** Token to string for display *)
let token_to_string = function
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
  | Parser.PIPE_STMT -> "PIPE_STMT"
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
  | Parser.DOT -> "DOT"
  | Parser.AT -> "AT"
  | Parser.ARROW -> "ARROW"
  | Parser.ARROW_LEFT -> "ARROW_LEFT"
  | Parser.FAT_ARROW -> "FAT_ARROW"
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

(** Tokenize string and print all tokens *)
let tokenize_and_print input =
  Printf.printf "Input:\n%s\n\n" input;
  Printf.printf "Tokens:\n";
  let lexbuf = Lexing.from_string input in
  let token_count = ref 0 in
  let rec loop () =
    let tok = Lexer.token lexbuf in
    incr token_count;
    Printf.printf "  %3d: %s\n" !token_count (token_to_string tok);
    match tok with
    | Parser.EOF -> ()
    | _ -> loop ()
  in
  try
    loop ();
    Printf.printf "\n✓ Tokenization complete: %d tokens\n" !token_count
  with Lexer.Lexer_error (msg, pos) ->
    Printf.printf "\n✗ Lexer error at line %d, column %d: %s\n"
      pos.Lexing.pos_lnum
      (pos.Lexing.pos_cnum - pos.Lexing.pos_bol)
      msg

(** Test cases demonstrating HAPL syntax *)
let test_cases = [
  ("Simple abstraction",
   "abstraction x of Int = 42");

  ("Zig module import",
   "abstraction Time of module Zig from \"std/time\"");

  ("Lambda expression",
   "lambda x, y: x + y * 2");

  ("Function with type annotation",
   "function(x: Int, y: Int) -> Int");

  ("Pipe operators",
   "x |> f |-> g |>> h");

  ("Match expression",
   "match result | Some(x) => x | None => 0");

  ("Comparison chain",
   "a < b && b <= c || d == e");

  ("Compound assignment",
   "x += 1 -= 2 *= 3");

  ("Alternative assignment",
   "x =+ 1 =- 2");

  ("Array literal",
   "[1, 2, 3, 4, 5]");

  ("Complex expression",
   "abstraction square of lambda x of Int -> Int: x ** 2");

  ("String with escapes",
   {|"hello\nworld\ttab"|});

  ("Float literals",
   "3.14 2.5e10 1.0e-5");

  ("Loop construct",
   "loop while n < 10");

  ("Type definition syntax",
   "type Option[T] = Some(T) | None");
]

let () =
  Printf.printf "HAPL Lexer Debug Tool\n";
  Printf.printf "=====================\n";
  
  List.iteri (fun i (name, input) ->
    Printf.printf "\n\n### Test Case %d: %s ###\n" (i + 1) name;
    Printf.printf "─────────────────────────────────────────\n";
    tokenize_and_print input
  ) test_cases;
  
  Printf.printf "\n\n✓ All test cases completed!\n"
