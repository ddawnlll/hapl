(* lib/lexer/token.ml *)
(* Token type definitions for HAPL lexer *)

(** Source location for error reporting *)
type location = {
  pos_fname : string;
  pos_lnum : int;
  pos_bol : int;
  pos_cnum : int;
}

(** Token with location information *)
type 'a located = {
  value : 'a;
  loc : location;
}

(** HAPL token types *)
type t =
  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Keywords                                                                *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | ABSTRACTION
  | ABSTRACTS
  | OF
  | WHICH
  | WITH
  | BIND
  | LAMBDA
  | FUNCTION
  | TYPE
  | MATCH
  | WHEN
  | IF
  | THEN
  | ELSE
  | FORALL
  | LOOP
  | WHILE
  | FOR
  | IN
  | BREAK
  | CONTINUE
  | RETURN
  | ENSURES
  | REQUIRES
  | STATIC
  | CONST
  | TRUE
  | FALSE
  | NULL
  | UNIT
  | VECTOR

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Literals                                                                *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | INT of int
  | FLOAT of float
  | STRING of string
  | DOC_COMMENT of string


  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Identifiers                                                             *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | IDENT of string        (** lowercase identifier *)
  | TYPE_IDENT of string   (** Uppercase type identifier *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Arithmetic Operators                                                    *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | PLUS          (** + *)
  | MINUS         (** - *)
  | STAR          (** * *)
  | SLASH         (** / *)
  | PERCENT       (** % *)
  | STARSTAR      (** ** exponentiation *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Comparison Operators                                                    *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | EQEQ          (** == *)
  | NE            (** != *)
  | LT            (** < *)
  | LE            (** <= *)
  | GT            (** > *)
  | GE            (** >= *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Logical Operators                                                       *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | AND           (** && *)
  | OR            (** || *)
  | NOT           (** ! *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Bitwise Operators                                                       *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | AMPERSAND     (** & *)
  | CARET         (** ^ *)
  | TILDE         (** ~ *)
  | LSHIFT        (** << *)
  | RSHIFT        (** >> *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Pipe Operators (normalized names from preprocessor)                     *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | PIPE_RIGHT          (** |> normalized to pipe_right *)
  | PIPE_LEFT           (** <| normalized to pipe_left *)
  | PIPE_PRESERVE       (** |-> normalized to pipe_preserve *)
  | PIPE_PRESERVE_LEFT  (** <-| normalized to pipe_preserve_left *)
  | PIPE_ENHANCE        (** |>> normalized to pipe_enhance *)
  | PIPE_ENHANCE_LEFT   (** <<| normalized to pipe_enhance_left *)
  | PIPE_CONVERT        (** |=> normalized to pipe_convert *)
  | PIPE_CONVERT_LEFT   (** <=| normalized to pipe_convert_left *)
  | PIPE_MUTATE         (** |>= normalized to pipe_mutate *)
  | PIPE_MUTATE_LEFT    (** =<| normalized to pipe_mutate_left *)
  | BIDIRECTIONAL       (** <-> normalized to bidirectional *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Assignment Operators                                                    *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | EQ                  (** = *)
  | PLUS_EQ             (** += *)
  | MINUS_EQ            (** -= *)
  | STAR_EQ             (** *= *)
  | SLASH_EQ            (** /= *)
  | PERCENT_EQ          (** %= *)
  | EQ_PLUS             (** =+ *)
  | EQ_MINUS            (** =- *)
  | EQ_STAR             (** =* *)
  | EQ_SLASH            (** =/ *)
  | EQ_PERCENT          (** =% *)
  | AMPERSAND_EQ        (** &= *)
  | CARET_EQ            (** ^= *)
  | TILDE_EQ            (** ~= *)
  | LSHIFT_EQ           (** <<= *)
  | RSHIFT_EQ           (** >>= *)
  | PIPE_EQ             (** |= *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Delimiters                                                              *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | LPAREN        (** ( *)
  | RPAREN        (** ) *)
  | LBRACKET      (** [ *)
  | RBRACKET      (** ] *)
  | LBRACE        (** { *)
  | RBRACE        (** } *)
  | COMMA         (** , *)
  | SEMICOLON     (** ; *)
  | COLON         (** : *)
  | PIPE          (** | *)
  | DOT           (** . *)
  | AT            (** @ index operator *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Arrows                                                                  *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | ARROW         (** -> function type / member access *)
  | ARROW_LEFT    (** <- backward arrow for bidirectional *)
  | FAT_ARROW     (** => pattern result *)

  (* ─────────────────────────────────────────────────────────────────────── *)
  (* Special                                                                 *)
  (* ─────────────────────────────────────────────────────────────────────── *)
  | UNDERSCORE    (** _ wildcard *)
  | NEWLINE       (** significant newline *)
  | EOF           (** end of file *)

(** Convert token to string for debugging *)
let to_string = function
  (* Keywords *)
  | ABSTRACTION -> "ABSTRACTION"
  | ABSTRACTS -> "ABSTRACTS"
  | OF -> "OF"
  | WHICH -> "WHICH"
  | WITH -> "WITH"
  | BIND -> "BIND"
  | LAMBDA -> "LAMBDA"
  | FUNCTION -> "FUNCTION"
  | TYPE -> "TYPE"
  | MATCH -> "MATCH"
  | WHEN -> "WHEN"
  | IF -> "IF"
  | THEN -> "THEN"
  | ELSE -> "ELSE"
  | FORALL -> "FORALL"
  | LOOP -> "LOOP"
  | WHILE -> "WHILE"
  | FOR -> "FOR"
  | IN -> "IN"
  | BREAK -> "BREAK"
  | CONTINUE -> "CONTINUE"
  | RETURN -> "RETURN"
  | ENSURES -> "ENSURES"
  | REQUIRES -> "REQUIRES"
  | STATIC -> "STATIC"
  | CONST -> "CONST"
  | TRUE -> "TRUE"
  | FALSE -> "FALSE"
  | NULL -> "NULL"
  | UNIT -> "UNIT"
  | VECTOR -> "VECTOR"
  (* Literals *)
  | INT n -> Printf.sprintf "INT(%d)" n
  | FLOAT f -> Printf.sprintf "FLOAT(%g)" f
  | STRING s -> Printf.sprintf "STRING(%S)" s
  | DOC_COMMENT s -> Printf.sprintf "DOC_COMMENT(%S)" s

  (* Identifiers *)
  | IDENT s -> Printf.sprintf "IDENT(%s)" s
  | TYPE_IDENT s -> Printf.sprintf "TYPE_IDENT(%s)" s
  (* Arithmetic *)
  | PLUS -> "PLUS"
  | MINUS -> "MINUS"
  | STAR -> "STAR"
  | SLASH -> "SLASH"
  | PERCENT -> "PERCENT"
  | STARSTAR -> "STARSTAR"
  (* Comparison *)
  | EQEQ -> "EQEQ"
  | NE -> "NE"
  | LT -> "LT"
  | LE -> "LE"
  | GT -> "GT"
  | GE -> "GE"
  (* Logical *)
  | AND -> "AND"
  | OR -> "OR"
  | NOT -> "NOT"
  (* Bitwise *)
  | AMPERSAND -> "AMPERSAND"
  | CARET -> "CARET"
  | TILDE -> "TILDE"
  | LSHIFT -> "LSHIFT"
  | RSHIFT -> "RSHIFT"
  (* Pipe operators *)
  | PIPE_RIGHT -> "PIPE_RIGHT"
  | PIPE_LEFT -> "PIPE_LEFT"
  | PIPE_PRESERVE -> "PIPE_PRESERVE"
  | PIPE_PRESERVE_LEFT -> "PIPE_PRESERVE_LEFT"
  | PIPE_ENHANCE -> "PIPE_ENHANCE"
  | PIPE_ENHANCE_LEFT -> "PIPE_ENHANCE_LEFT"
  | PIPE_CONVERT -> "PIPE_CONVERT"
  | PIPE_CONVERT_LEFT -> "PIPE_CONVERT_LEFT"
  | PIPE_MUTATE -> "PIPE_MUTATE"
  | PIPE_MUTATE_LEFT -> "PIPE_MUTATE_LEFT"
  | BIDIRECTIONAL -> "BIDIRECTIONAL"
  (* Assignment *)
  | EQ -> "EQ"
  | PLUS_EQ -> "PLUS_EQ"
  | MINUS_EQ -> "MINUS_EQ"
  | STAR_EQ -> "STAR_EQ"
  | SLASH_EQ -> "SLASH_EQ"
  | PERCENT_EQ -> "PERCENT_EQ"
  | EQ_PLUS -> "EQ_PLUS"
  | EQ_MINUS -> "EQ_MINUS"
  | EQ_STAR -> "EQ_STAR"
  | EQ_SLASH -> "EQ_SLASH"
  | EQ_PERCENT -> "EQ_PERCENT"
  | AMPERSAND_EQ -> "AMPERSAND_EQ"
  | CARET_EQ -> "CARET_EQ"
  | TILDE_EQ -> "TILDE_EQ"
  | LSHIFT_EQ -> "LSHIFT_EQ"
  | RSHIFT_EQ -> "RSHIFT_EQ"
  | PIPE_EQ -> "PIPE_EQ"
  (* Delimiters *)
  | LPAREN -> "LPAREN"
  | RPAREN -> "RPAREN"
  | LBRACKET -> "LBRACKET"
  | RBRACKET -> "RBRACKET"
  | LBRACE -> "LBRACE"
  | RBRACE -> "RBRACE"
  | COMMA -> "COMMA"
  | SEMICOLON -> "SEMICOLON"
  | COLON -> "COLON"
  | PIPE -> "PIPE"
  | DOT -> "DOT"
  | AT -> "AT"
  (* Arrows *)
  | ARROW -> "ARROW"
  | ARROW_LEFT -> "ARROW_LEFT"
  | FAT_ARROW -> "FAT_ARROW"
  (* Special *)
  | UNDERSCORE -> "UNDERSCORE"
  | NEWLINE -> "NEWLINE"
  | EOF -> "EOF"

(** Keyword lookup table *)
let keywords = [
  ("abstraction", ABSTRACTION);
  ("abstracts", ABSTRACTS);
  ("of", OF);
  ("which", WHICH);
  ("with", WITH);
  ("bind", BIND);
  ("lambda", LAMBDA);
  ("function", FUNCTION);
  ("type", TYPE);
  ("match", MATCH);
  ("when", WHEN);
  ("if", IF);
  ("then", THEN);
  ("else", ELSE);
  ("forall", FORALL);
  ("loop", LOOP);
  ("while", WHILE);
  ("for", FOR);
  ("in", IN);
  ("break", BREAK);
  ("continue", CONTINUE);
  ("return", RETURN);
  ("ensures", ENSURES);
  ("requires", REQUIRES);
  ("static", STATIC);
  ("const", CONST);
  ("true", TRUE);
  ("false", FALSE);
  ("null", NULL);
  ("Unit", UNIT);
  ("Vector", VECTOR);
  (* Normalized pipe operators from preprocessor *)
  ("pipe_right", PIPE_RIGHT);
  ("pipe_left", PIPE_LEFT);
  ("pipe_preserve", PIPE_PRESERVE);
  ("pipe_preserve_left", PIPE_PRESERVE_LEFT);
  ("pipe_enhance", PIPE_ENHANCE);
  ("pipe_enhance_left", PIPE_ENHANCE_LEFT);
  ("pipe_convert", PIPE_CONVERT);
  ("pipe_convert_left", PIPE_CONVERT_LEFT);
  ("pipe_mutate", PIPE_MUTATE);
  ("pipe_mutate_left", PIPE_MUTATE_LEFT);
  ("bidirectional", BIDIRECTIONAL);
]

let keyword_table = Hashtbl.create (List.length keywords)
let () = List.iter (fun (k, v) -> Hashtbl.add keyword_table k v) keywords

(** Look up identifier - returns keyword token or IDENT/TYPE_IDENT *)
let lookup_ident s =
  match Hashtbl.find_opt keyword_table s with
  | Some tok -> tok
  | None ->
    (* Type identifiers start with uppercase *)
    if s <> "" && s.[0] >= 'A' && s.[0] <= 'Z' then
      TYPE_IDENT s
    else
      IDENT s
