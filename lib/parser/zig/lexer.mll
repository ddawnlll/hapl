(* lib/parser/zig/lexer.mll *)
(* Zig Lexer - menhir/ocamllex specification *)
(* Based on official Zig grammar: https://ziglang.org/documentation/master/ *)

{
  open Parser

  exception Lexer_error of string * Lexing.position

  let error lexbuf msg =
    raise (Lexer_error (msg, lexbuf.Lexing.lex_curr_p))

  let newline lexbuf =
    Lexing.new_line lexbuf

  (* Zig keywords - from official grammar *)
  let keywords = Hashtbl.create 64
  let () = List.iter (fun (k, v) -> Hashtbl.add keywords k v) [
    (* Control flow *)
    ("addrspace", ADDRSPACE); ("align", ALIGN); ("allowzero", ALLOWZERO);
    ("and", AND); ("anyframe", ANYFRAME); ("anytype", ANYTYPE);
    ("asm", ASM); ("async", ASYNC); ("await", AWAIT);
    ("break", BREAK); ("callconv", CALLCONV); ("catch", CATCH);
    ("comptime", COMPTIME); ("const", CONST); ("continue", CONTINUE);
    ("defer", DEFER); ("else", ELSE); ("enum", ENUM);
    ("errdefer", ERRDEFER); ("error", ERROR); ("export", EXPORT);
    ("extern", EXTERN); ("fn", FN); ("for", FOR);
    ("if", IF); ("inline", INLINE); ("linksection", LINKSECTION);
    ("noalias", NOALIAS); ("noinline", NOINLINE); ("nosuspend", NOSUSPEND);
    ("null", NULL); ("opaque", OPAQUE); ("or", OR);
    ("orelse", ORELSE); ("packed", PACKED); ("pub", PUB);
    ("resume", RESUME); ("return", RETURN); ("struct", STRUCT);
    ("suspend", SUSPEND); ("switch", SWITCH); ("test", TEST);
    ("threadlocal", THREADLOCAL); ("try", TRY); ("undefined", UNDEFINED);
    ("union", UNION); ("unreachable", UNREACHABLE);
    ("usingnamespace", USINGNAMESPACE); ("var", VAR);
    ("volatile", VOLATILE); ("while", WHILE);
    (* Boolean literals *)
    ("true", TRUE); ("false", FALSE);
  ]

  let lookup_ident s =
    match Hashtbl.find_opt keywords s with
    | Some tok -> tok
    | None -> IDENTIFIER s
}

(* Character classes *)
let digit = ['0'-'9']
let hex_digit = ['0'-'9' 'a'-'f' 'A'-'F']
let oct_digit = ['0'-'7']
let bin_digit = ['0'-'1']
let letter = ['a'-'z' 'A'-'Z' '_']
let ident_char = letter | digit

let identifier = letter ident_char*

let whitespace = [' ' '\t']+
let newline = '\n' | "\r\n" | '\r'

(* Number patterns *)
let dec_int = digit ('_'? digit)*
let hex_int = hex_digit ('_'? hex_digit)*
let oct_int = oct_digit ('_'? oct_digit)*
let bin_int = bin_digit ('_'? bin_digit)*

let dec_exponent = ['e' 'E'] ['+' '-']? dec_int
let hex_exponent = ['p' 'P'] ['+' '-']? dec_int

(* Main lexer rule *)
rule token = parse
  (* Skip BOM at start of file *)
  | "\xef\xbb\xbf"  { token lexbuf }
  
  (* Whitespace *)
  | whitespace      { token lexbuf }
  | newline         { newline lexbuf; token lexbuf }

  (* Comments *)
  | "////" [^ '\n']* { token lexbuf }  (* Ignore //// comments *)
  | "///" ([^ '\n']* as s) { DOC_COMMENT s }
  | "//" [^ '\n']*  { token lexbuf }  (* Regular comment *)

  (* Multi-character operators - order matters! *)
  
  (* Saturating arithmetic *)
  | "<<|="          { LSHIFT_PIPE_EQ }
  | "<<|"           { LSHIFT_PIPE }
  | "+|="           { PLUS_PIPE_EQ }
  | "+|"            { PLUS_PIPE }
  | "-|="           { MINUS_PIPE_EQ }
  | "-|"            { MINUS_PIPE }
  | "*|="           { STAR_PIPE_EQ }
  | "*|"            { STAR_PIPE }
  
  (* Wrapping arithmetic *)  
  | "+%="           { PLUS_PERCENT_EQ }
  | "+%"            { PLUS_PERCENT }
  | "-%="           { MINUS_PERCENT_EQ }
  | "-%"            { MINUS_PERCENT }
  | "*%="           { STAR_PERCENT_EQ }
  | "*%"            { STAR_PERCENT }
  
  (* Shifts *)
  | "<<="           { LSHIFT_EQ }
  | "<<"            { LSHIFT }
  | ">>="           { RSHIFT_EQ }
  | ">>"            { RSHIFT }
  
  (* Comparisons *)
  | "=="            { EQEQ }
  | "!="            { NE }
  | "<="            { LE }
  | ">="            { GE }
  
  (* Arrows *)
  | "=>"            { FAT_ARROW }
  | "->"            { ARROW }
  
  (* Compound assignments *)
  | "+="            { PLUS_EQ }
  | "-="            { MINUS_EQ }
  | "*="            { STAR_EQ }
  | "/="            { SLASH_EQ }
  | "%="            { PERCENT_EQ }
  | "&="            { AMPERSAND_EQ }
  | "|="            { PIPE_EQ }
  | "^="            { CARET_EQ }
  
  (* Double operators *)
  | "**"            { STAR_STAR }
  | "++"            { PLUS_PLUS }
  | "||"            { PIPE_PIPE }
  
  (* Range/slice *)
  | "..."           { DOT_DOT_DOT }
  | ".."            { DOT_DOT }
  | ".*"            { DOT_STAR }
  | ".?"            { DOT_QUESTION }
  
  (* Single-character operators *)
  | '+'             { PLUS }
  | '-'             { MINUS }
  | '*'             { STAR }
  | '/'             { SLASH }
  | '%'             { PERCENT }
  | '<'             { LT }
  | '>'             { GT }
  | '!'             { BANG }
  | '&'             { AMPERSAND }
  | '|'             { PIPE }
  | '^'             { CARET }
  | '~'             { TILDE }
  | '?'             { QUESTION }
  | '='             { EQ }
  | '@'             { AT }
  
  (* Delimiters *)
  | '('             { LPAREN }
  | ')'             { RPAREN }
  | '['             { LBRACKET }
  | ']'             { RBRACKET }
  | '{'             { LBRACE }
  | '}'             { RBRACE }
  | ','             { COMMA }
  | ';'             { SEMICOLON }
  | ':'             { COLON }
  | '.'             { DOT }
  
  (* Numeric literals *)
  | "0x" (hex_int as n) '.' (hex_int as f) (hex_exponent as e)?
      { FLOAT_LIT (n ^ "." ^ f ^ (match e with Some e -> e | None -> "")) }
  | "0x" (hex_int as n) (hex_exponent as e)
      { FLOAT_LIT (n ^ e) }
  | (dec_int as n) '.' (dec_int as f) (dec_exponent as e)?
      { FLOAT_LIT (n ^ "." ^ f ^ (match e with Some e -> e | None -> "")) }
  | (dec_int as n) (dec_exponent as e)
      { FLOAT_LIT (n ^ e) }
  | "0b" (bin_int as n)   { INT_LIT ("0b" ^ n) }
  | "0o" (oct_int as n)   { INT_LIT ("0o" ^ n) }
  | "0x" (hex_int as n)   { INT_LIT ("0x" ^ n) }
  | dec_int as n          { INT_LIT n }
  
  (* Character literal *)
  | '\'' ([^ '\\' '\'' '\n'] as c) '\''  { CHAR_LIT (String.make 1 c) }
  | '\'' '\\' (_ as c) '\''              { CHAR_LIT (String.make 1 c) }  (* Escaped *)
  
  (* String literals *)
  | '"'             { read_string (Buffer.create 64) lexbuf }
  
  (* Multiline string *)
  | "\\\\"          { read_multiline_string (Buffer.create 64) lexbuf }
  
  (* Builtin identifier *)
  | '@' (identifier as s) { BUILTIN s }
  
  (* Identifiers and keywords *)
  | identifier as s { lookup_ident s }
  
  (* End of file *)
  | eof             { EOF }
  
  (* Unknown character *)
  | _ as c          { error lexbuf (Printf.sprintf "Unexpected character: %C" c) }

and read_string buf = parse
  | '"'               { STRING_LIT (Buffer.contents buf) }
  | "\\n"             { Buffer.add_char buf '\n'; read_string buf lexbuf }
  | "\\t"             { Buffer.add_char buf '\t'; read_string buf lexbuf }
  | "\\r"             { Buffer.add_char buf '\r'; read_string buf lexbuf }
  | "\\\\"            { Buffer.add_char buf '\\'; read_string buf lexbuf }
  | "\\\""            { Buffer.add_char buf '"'; read_string buf lexbuf }
  | "\\'"             { Buffer.add_char buf '\''; read_string buf lexbuf }
  | "\\x" (hex_digit hex_digit as s)
      { Buffer.add_char buf (Char.chr (int_of_string ("0x" ^ s))); read_string buf lexbuf }
  | "\\u{" ([^ '}']+ as s) "}"
      { (* Unicode escape - simplified *)
        Buffer.add_string buf s; read_string buf lexbuf }
  | newline           { error lexbuf "Unterminated string literal" }
  | eof               { error lexbuf "Unterminated string literal" }
  | [^ '"' '\\' '\n' '\r']+ as s
      { Buffer.add_string buf s; read_string buf lexbuf }

and read_multiline_string buf = parse
  | newline           { newline lexbuf; 
                        Buffer.add_char buf '\n'; 
                        check_multiline_continue buf lexbuf }
  | [^ '\n' '\r']+ as s
      { Buffer.add_string buf s; read_multiline_string buf lexbuf }
  | eof               { MULTILINE_STRING_LIT (Buffer.contents buf) }

and check_multiline_continue buf = parse
  | whitespace* "\\\\" { read_multiline_string buf lexbuf }
  | ""                { MULTILINE_STRING_LIT (Buffer.contents buf) }
