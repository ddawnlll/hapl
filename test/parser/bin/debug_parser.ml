(* test/parser/bin/debug_parser.ml *)
(* Debug tool for HAPL parser *)

module Parser = Haplc_parser.Parser
module Lexer = Haplc_parser.Lexer
open Haplc_parser.Ast

let print_header msg =
  Printf.printf "\n\027[1;34m=== %s ===\027[0m\n" msg

let debug_parse input =
  Printf.printf "Input:\n%s\n" input;
  Printf.printf "Parsing...\n";
  try
    let lexbuf = Lexing.from_string input in
    let prog = Parser.program Lexer.token lexbuf in
    Printf.printf "\027[1;32m✓ Parsed successfully!\027[0m\n";
    Printf.printf "Top-level items: %d\n" (List.length prog)
  with
  | Parser.Error ->
      Printf.printf "\027[1;31m✗ Parser Error\027[0m\n"
  | Lexer.Lexer_error (msg, pos) ->
      Printf.printf "\027[1;31m✗ Lexer Error: %s at line %d\027[0m\n" 
        msg pos.Lexing.pos_lnum

let test_cases = [
  ("Simple Abstraction", 
   "abstraction x of Int = 42");
   
  ("Type Definition",
   "type Option[T] = | Some(T) | None");
   
  ("Function",
   "abstraction add of function(x: Int, y: Int) -> Int:
      return x + y");
      
  ("Lambda",
   "expr = lambda x, y: x * y + 1");
   
  ("Pipe Chain",
   "result = x |> f |>> Unit |=> print");
          
  ("Pattern Match",
   "match opt | Some(val) => val + 1 | None => 0");
   
  ("Loops",
   "for x in list:
      print(x)");
      
  ("Unit Literal",
   "temp = 25.0 |>> Celsius");

  ("Bitwise Operations",
   "flags = read() | WRITE_MASK & !READ_ONLY");
]

let () =
  print_header "HAPL Parser Debug Tool";
  List.iter (fun (name, input) ->
    print_header name;
    debug_parse input
  ) test_cases;
  print_header "Parsing Complete"
