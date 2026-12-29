  (* lib/lexer/lexer.mll *)
  (* HAPL Lexer - ocamllex specification *)

  {
    open Parser

    exception Lexer_error of string * Lexing.position

    let error lexbuf msg =
      raise (Lexer_error (msg, lexbuf.Lexing.lex_curr_p))

    (* Update line number on newlines *)
    let newline lexbuf =
      Lexing.new_line lexbuf

    (* Keyword lookup table - returns keyword token or IDENT *)
    let keywords = Hashtbl.create 32
    let () = List.iter (fun (k, v) -> Hashtbl.add keywords k v) [
      ("abstraction", ABSTRACTION); ("abstracts", ABSTRACTS); ("external", EXTERNAL);
      ("of", OF); ("which", WHICH); ("with", WITH); ("bind", BIND);
      ("lambda", LAMBDA); ("function", FUNCTION); ("type", TYPE);
      ("match", MATCH); ("when", WHEN); ("if", IF); ("then", THEN);
      ("else", ELSE); ("forall", FORALL); ("loop", LOOP); ("while", WHILE);
      ("for", FOR); ("in", IN); ("break", BREAK); ("continue", CONTINUE); ("end", END);
      ("return", RETURN); ("ensures", ENSURES); ("requires", REQUIRES);
      ("static", STATIC); ("const", CONST); ("volatile", VOLATILE);
      ("true", TRUE); ("false", FALSE); ("null", NULL);
      (* Module system keywords *)
      ("module", MODULE); ("from", FROM); ("use", USE); ("pub", PUB); 
      ("runtime", RUNTIME);
      (* Set abstraction keywords *)
      ("set", SET); ("absorbs", ABSORBS); ("closed", CLOSED); ("open", OPEN);
    ]

    let lookup_ident s =
      match Hashtbl.find_opt keywords s with
      | Some tok -> tok
      | None -> IDENT s

    (* Type-level keywords (uppercase) *)
    let type_keywords = Hashtbl.create 8
    let () = List.iter (fun (k, v) -> Hashtbl.add type_keywords k v) [
      ("Module", MODULE);
      ("Zig", ZIG);                 (* Zig module import marker *)
      ("Any", TYPE_IDENT "Any");  (* Any type for Zig anytype interop *)
      ("Set", SET);               (* Set[T] type *)
      ("Self", SELF);             (* Self type reference *)
    ]

    let lookup_type_ident s =
      match Hashtbl.find_opt type_keywords s with
      | Some tok -> tok
      | None -> TYPE_IDENT s

    (* Lookahead to distinguish | keyword from | pattern *)
    let peek_stmt_keyword lexbuf =
      let pos = lexbuf.Lexing.lex_curr_pos in
      let len = lexbuf.Lexing.lex_buffer_len in
      let buf = lexbuf.Lexing.lex_buffer in
      
      let rec skip_whitespace p =
        if p >= len then None
        else
          let c = Bytes.get buf p in
          match c with
          | ' ' | '\t' | '\r' | '\n' -> skip_whitespace (p + 1)
          | _ -> Some p
      in
      
      match skip_whitespace pos with
      | None -> false
      | Some p ->
          (* 1. Check for keywords that definitely start statements *)
          let check_kw kw =
            let kw_len = String.length kw in
            if p + kw_len > len then false
            else
              let s = Bytes.sub_string buf p kw_len in
              if s = kw then
                if p + kw_len >= len then true
                else
                  let c = Bytes.get buf (p + kw_len) in
                  match c with
                  | 'a'..'z' | 'A'..'Z' | '0'..'9' | '_' -> false
                  | _ -> true
              else false
          in
          
          if check_kw "match" || 
             check_kw "bind" ||
             check_kw "return" ||
             check_kw "if" || 
             check_kw "while" || 
             check_kw "loop" || 
             check_kw "for" ||
             check_kw "break" ||
             check_kw "continue" ||
             check_kw "lambda" ||
             check_kw "abstraction" ||
             check_kw "external" then true
          else
            (* 2. Scan line to see if it contains '->' at top level - if NOT, it's a statement *)
            let rec has_arrow i in_string depth =
               if i >= len then false
               else
                 let c = Bytes.get buf i in
                 match c with
                 | '\n' | '\r' -> false
                 | '#' when not in_string -> false (* Comment starts, stop scanning *)
                 | '"' -> 
                     if in_string && i > 0 && Bytes.get buf (i-1) = '\\' then has_arrow (i+1) true depth (* Escaped quote *)
                     else has_arrow (i+1) (not in_string) depth
                 | '(' | '[' | '{' when not in_string -> has_arrow (i+1) in_string (depth + 1)
                 | ')' | ']' | '}' when not in_string -> has_arrow (i+1) in_string (if depth > 0 then depth - 1 else 0)
                 | '-' when not in_string -> 
                     if i + 1 < len && Bytes.get buf (i+1) = '>' then 
                       if depth = 0 then true
                       else has_arrow (i+1) in_string depth
                     else has_arrow (i+1) in_string depth
                 | _ -> has_arrow (i+1) in_string depth
            in
            not (has_arrow p false 0)

    let is_at_line_start lexbuf =
      let pos = lexbuf.Lexing.lex_curr_pos in
      let buf = lexbuf.Lexing.lex_buffer in
      (* pos is after '|', so start scanning from before it *)
      let rec check_back p =
        if p < 0 then true
        else
          match Bytes.get buf p with
          | ' ' | '\t' -> check_back (p - 1)
          | '\n' | '\r' -> true
          | _ -> false
      in
      check_back (pos - 2) (* pos-1 is '|', pos-2 is char before '|' *)
  }

  (* ─────────────────────────────────────────────────────────────────────────── *)
  (* Character classes                                                           *)
  (* ─────────────────────────────────────────────────────────────────────────── *)

  let digit = ['0'-'9']
  let letter = ['a'-'z' 'A'-'Z' '_']
  let lowercase = ['a'-'z' '_']
  let uppercase = ['A'-'Z']
  let ident_char = letter | digit

  let ident = lowercase ident_char*
  let type_ident = uppercase ident_char*

  let whitespace = [' ' '\t']+
  let newline = '\n' | "\r\n" | '\r'

  (* Number patterns *)
  let digit = ['0'-'9']
  let hex_digit = ['0'-'9' 'a'-'f' 'A'-'F']
  let oct_digit = ['0'-'7']
  let bin_digit = ['0'-'1']
  
  let integer = digit+
  let hex_int = "0x" hex_digit+
  let oct_int = "0o" oct_digit+
  let bin_int = "0b" bin_digit+
  
  let exponent = ['e' 'E'] ['+' '-']? digit+
  let float_lit = digit+ '.' digit+ exponent?
              | digit+ exponent

  (* ─────────────────────────────────────────────────────────────────────────── *)
  (* Lexer rules                                                                 *)
  (* ─────────────────────────────────────────────────────────────────────────── *)



  rule token = parse
    (* Whitespace *)
    | whitespace    { token lexbuf }
    | newline       { newline lexbuf; token lexbuf }  (* Skip newlines *)

    (* Comments *)
    | '#'           { line_comment lexbuf }
    | "###"         { block_comment lexbuf }
    | "#d#"         { doc_comment (Buffer.create 128) lexbuf }

    (* ───────────────────────────────────────────────────────────────────────── *)
    (* Pipe operators (CRITICAL - must come before other operators)             *)
    (* ───────────────────────────────────────────────────────────────────────── *)
    
    | "|>>"         { PIPE_ENHANCE }          (* Enhance: 25.0 |>> Celsius *)
    | "<<|"         { PIPE_ENHANCE_LEFT }
    | "|->"         { PIPE_PRESERVE }         (* Preserve: temp |-> normalize *)
    | "<-|"         { PIPE_PRESERVE_LEFT }
    | "|=>"         { PIPE_CONVERT }          (* Auto-convert: joule |=> print *)
    | "<=|"         { PIPE_CONVERT_LEFT }
    | "|>="         { PIPE_MUTATE }           (* Mutate: arr |>= sort *)
    | "=<|"         { PIPE_MUTATE_LEFT }
    | "|>"          { PIPE_RIGHT }            (* Basic: value |> f *)
    | "<|"          { PIPE_LEFT }
    
    (* Bidirectional operator *)
    | "<->"         { BIDIRECTIONAL }         (* Celsius <-> Fahrenheit *)
    
    (* ───────────────────────────────────────────────────────────────────────── *)
    (* Multi-character operators (order matters!)                                *)
    (* ───────────────────────────────────────────────────────────────────────── *)
    
    (* Exponentiation *)
    | "**"          { STARSTAR }
    
    (* Comparison operators *)
    | "=="          { EQEQ }
    | "!="          { NE }
    | "<="          { LE }
    | ">="          { GE }
    
    (* Logical operators *)
    | "&&"          { AND }
    | "||"          { OR }
    
    (* Bitwise shift operators *)
    | "<<="         { LSHIFT_EQ }
    | ">>="         { RSHIFT_EQ }
    | "<<"          { LSHIFT }
    | ">>"          { RSHIFT }
    
    (* Arrows *)
    | "->"          { ARROW }
    | "<-"          { ARROW_LEFT }
    | "=>"          { FAT_ARROW }
    
    (* Compound assignment operators *)
    | "+="          { PLUS_EQ }
    | "-="          { MINUS_EQ }
    | "*="          { STAR_EQ }
    | "/="          { SLASH_EQ }
    | "%="          { PERCENT_EQ }
    | "&="          { AMPERSAND_EQ }
    | "^="          { CARET_EQ }
    | "|="          { PIPE_EQ }
    
    (* Pipe operators *)
    | "|>"          { PIPE_RIGHT }
    | "|>>"         { PIPE_ENHANCE }
    | "|=>"         { PIPE_CONVERT }
    | "|->"         { PIPE_PRESERVE }
    | "<|"          { PIPE_LEFT }
    | "<<|"         { PIPE_ENHANCE_LEFT }
    | "<=|"         { PIPE_CONVERT_LEFT }
    | "<-|"         { PIPE_PRESERVE_LEFT }
    
    (* Alternative compound assignment (right-to-left) *)
    | "=+"          { EQ_PLUS }
    | "=-"          { EQ_MINUS }
    | "=*"          { EQ_STAR }
    | "=/"          { EQ_SLASH }
    | "=%"          { EQ_PERCENT }
    
    (* ───────────────────────────────────────────────────────────────────────── *)
    (* Single-character operators                                                *)
    (* ───────────────────────────────────────────────────────────────────────── *)
    
    (* Arithmetic *)
    | '+'           { PLUS }
    | '-'           { MINUS }
    | '*'           { STAR }
    | '/'           { SLASH }
    | '%'           { PERCENT }
    
    (* Comparison *)
    | '<'           { LT }
    | '>'           { GT }
    
    (* Logical/Bitwise *)
    | '!'           { NOT }
    | '&'           { AMPERSAND }
    | '^'           { CARET }
    | '~'           { TILDE }
    
    (* Assignment *)
    | '='           { EQ }
    
    (* ───────────────────────────────────────────────────────────────────────── *)
    (* Delimiters                                                                *)
    (* ───────────────────────────────────────────────────────────────────────── *)
    | '('           { LPAREN }
    | ')'           { RPAREN }
    | '['           { LBRACKET }
    | ']'           { RBRACKET }
    | '{'           { LBRACE }
    | '}'           { RBRACE }
    | ','           { COMMA }
    | ';'           { SEMICOLON }
    | ':'           { COLON }
    | '|'           { if is_at_line_start lexbuf && peek_stmt_keyword lexbuf then PIPE_STMT else PIPE }
    | ".*"          { DOT_STAR }
    | '.'           { DOT }
    | '@'           { AT }
    | '_'           { UNDERSCORE }
    
    (* ───────────────────────────────────────────────────────────────────────── *)
    (* Literals                                                                  *)
    (* ───────────────────────────────────────────────────────────────────────── *)
    
    (* Float must come before integer *)
    | float_lit as f    { FLOAT (float_of_string f) }
    | integer | hex_int | oct_int | bin_int as n      { INT (int_of_string n) }
    
    (* String literals *)
    | '"'               { read_string (Buffer.create 32) lexbuf }
    
    (* ───────────────────────────────────────────────────────────────────────── *)
    (* Identifiers and keywords                                                  *)
    (* ───────────────────────────────────────────────────────────────────────── *)
    | type_ident as id  { lookup_type_ident id }  (* Uppercase identifiers + type keywords *)
    | ident as id       { lookup_ident id }  (* Lowercase + keywords *)
    
    (* ───────────────────────────────────────────────────────────────────────── *)
    (* End of file                                                               *)
    (* ───────────────────────────────────────────────────────────────────────── *)
    | eof               { EOF }
    
    (* Unknown character *)
    | _ as c            { error lexbuf (Printf.sprintf "Unexpected character: %C" c) }

  (* ─────────────────────────────────────────────────────────────────────────── *)
  (* Comment handling                                                            *)
  (* ─────────────────────────────────────────────────────────────────────────── *)

  and line_comment = parse
    | newline       { newline lexbuf; token lexbuf }  (* Skip newlines after comments *)
    | eof           { EOF }
    | _             { line_comment lexbuf }

  and block_comment = parse
    | "###"         { token lexbuf }
    | newline       { newline lexbuf; block_comment lexbuf }
    | eof           { error lexbuf "Unterminated block comment" }
    | _             { block_comment lexbuf }

  and doc_comment buf = parse
    | "#d#"         { DOC_COMMENT (Buffer.contents buf) }
    | newline       { newline lexbuf; Buffer.add_char buf '\n'; doc_comment buf lexbuf }
    | eof           { error lexbuf "Unterminated documentation comment" }
    | [^ '#' '\n' '\r']+ as s
                    { Buffer.add_string buf s; doc_comment buf lexbuf }
    | _ as c        { Buffer.add_char buf c; doc_comment buf lexbuf }

  (* ─────────────────────────────────────────────────────────────────────────── *)
  (* String literal parsing                                                      *)
  (* ─────────────────────────────────────────────────────────────────────────── *)
  and read_string buf = parse
    | '"'               { STRING (Buffer.contents buf) }
    | "\\n"             { Buffer.add_char buf '\n'; read_string buf lexbuf }
    | "\\t"             { Buffer.add_char buf '\t'; read_string buf lexbuf }
    | "\\r"             { Buffer.add_char buf '\r'; read_string buf lexbuf }
    | "\\\\"            { Buffer.add_char buf '\\'; read_string buf lexbuf }
    | "\\\""            { Buffer.add_char buf '"'; read_string buf lexbuf }
    | "\\'"             { Buffer.add_char buf '\''; read_string buf lexbuf }
    | newline           { error lexbuf "Unterminated string literal (newline in string)" }
    | eof               { error lexbuf "Unterminated string literal (end of file)" }
    | [^ '"' '\\' '\n' '\r']+ as s
                        { Buffer.add_string buf s; read_string buf lexbuf }
    | _ as c            { error lexbuf (Printf.sprintf "Invalid character in string: %C" c) }
