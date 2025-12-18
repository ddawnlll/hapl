(* test/lexer/bin/debug_lexer.ml *)
(* Debug tool for HAPL lexer - tokenize input and display tokens *)

module Token = Haplc_lexer.Token
module Lexer = Haplc_lexer.Lexer

(** Tokenize string and print all tokens *)
let tokenize_and_print input =
  Printf.printf "Input:\n%s\n\n" input;
  Printf.printf "Tokens:\n";
  let lexbuf = Lexing.from_string input in
  let token_count = ref 0 in
  let rec loop () =
    let tok = Lexer.token lexbuf in
    incr token_count;
    Printf.printf "  %3d: %s\n" !token_count (Token.to_string tok);
    match tok with
    | Token.EOF -> ()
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

  ("Lambda expression",
   "lambda x, y: x + y * 2");

  ("Function with type annotation",
   "function(x: Int, y: Int) -> Int");

  ("Pipe operators (normalized)",
   "x pipe_right f pipe_preserve g pipe_enhance h");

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
