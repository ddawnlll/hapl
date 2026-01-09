(* lib/core/errors.ml *)
(** Rich error formatting for better debugging *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* ANSI Colors                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let red s = Printf.sprintf "\027[31m%s\027[0m" s
let bold_red s = Printf.sprintf "\027[1;31m%s\027[0m" s
let cyan s = Printf.sprintf "\027[36m%s\027[0m" s
let bold s = Printf.sprintf "\027[1m%s\027[0m" s
let yellow s = Printf.sprintf "\027[33m%s\027[0m" s

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Error Types                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type error_kind =
  | ParseError
  | TypeError
  | SemanticError
  | Warning

type error_info = {
  kind : error_kind;
  code : string;  (* e.g., "E0001" *)
  message : string;
  file : string;
  line : int;
  column : int;
  source_line : string option;
  help : string option;
  suggestion : string option;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Source Line Extraction                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let get_source_line source line_num =
  let lines = String.split_on_char '\n' source in
  if line_num >= 1 && line_num <= List.length lines then
    Some (List.nth lines (line_num - 1))
  else
    None

let get_source_lines source start_line end_line =
  let lines = String.split_on_char '\n' source in
  let len = List.length lines in
  List.filter_map (fun i ->
    if i >= 1 && i <= len then
      Some (i, List.nth lines (i - 1))
    else
      None
  ) (List.init (end_line - start_line + 1) (fun i -> start_line + i))

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Cursor/Pointer Generation                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let make_cursor col len =
  let spaces = String.make (max 0 (col - 1)) ' ' in
  let pointer = String.make (max 1 len) '^' in
  spaces ^ pointer

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Keyword Typo Detection                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** All HAPL keywords and built-in types for typo detection *)
let keywords = [
  (* Keywords *)
  "abstraction"; "abstracts"; "of"; "which"; "with"; "bind"; "lambda"; "function";
  "type"; "match"; "when"; "if"; "then"; "else"; "forall";
  "loop"; "while"; "for"; "in"; "break"; "continue"; "return";
  "ensures"; "requires"; "static"; "const"; "true"; "false"; "null";
  (* Built-in types - skip these, they're not typos *)
  "int"; "uint"; "float"; "string"; "bool"; "void"; "any";
]

(** Levenshtein distance - edit distance between two strings *)
let levenshtein s1 s2 =
  let len1 = String.length s1 in
  let len2 = String.length s2 in
  if len1 = 0 then len2
  else if len2 = 0 then len1
  else begin
    let d = Array.make_matrix (len1 + 1) (len2 + 1) 0 in
    for i = 0 to len1 do d.(i).(0) <- i done;
    for j = 0 to len2 do d.(0).(j) <- j done;
    for i = 1 to len1 do
      for j = 1 to len2 do
        let cost = if s1.[i-1] = s2.[j-1] then 0 else 1 in
        d.(i).(j) <- min (min (d.(i-1).(j) + 1) (d.(i).(j-1) + 1)) (d.(i-1).(j-1) + cost)
      done
    done;
    d.(len1).(len2)
  end

(** Find similar keywords to a given word - only flag true typos (same length, 1 char diff) *)
let find_similar_keyword word =
  let word_lower = String.lowercase_ascii word in
  let word_len = String.length word in
  let candidates = List.filter_map (fun kw ->
    let kw_len = String.length kw in
    let dist = levenshtein word_lower kw in
    (* Only accept if:
       - Edit distance is exactly 1 AND same length (single char substitution typo)
       - This prevents "min" matching "in", "max" matching "match", etc. *)
    if dist = 1 && word_len = kw_len then
      Some (kw, dist)
    else
      None
  ) keywords in
  (* Return best match if any *)
  match candidates with
  | (kw, _) :: _ -> Some kw
  | [] -> None

(** Strip trailing punctuation from a word *)
let strip_punctuation word =
  let is_alpha_or_underscore c = 
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_' || (c >= '0' && c <= '9')
  in
  let len = String.length word in
  let rec find_end i =
    if i <= 0 then 0
    else if is_alpha_or_underscore word.[i-1] then i
    else find_end (i - 1)
  in
  let end_pos = find_end len in
  if end_pos = 0 then "" else String.sub word 0 end_pos

(** Check if a source line contains a likely keyword typo. Returns (typo, correct_keyword, column) *)
let detect_keyword_typo source_line =
  (* Find position of each word manually to track column *)
  let rec find_typo pos remaining =
    if remaining = "" then None
    else
      (* Skip leading spaces *)
      let trimmed = String.trim remaining in
      let skip_count = String.length remaining - String.length trimmed in
      let new_pos = pos + skip_count in
      
      if trimmed = "" then None
      else
        (* Extract next word *)
        let space_idx = try Some (String.index trimmed ' ') with Not_found -> None in
        let (raw_word, rest) = match space_idx with
          | Some idx -> (String.sub trimmed 0 idx, String.sub trimmed idx (String.length trimmed - idx))
          | None -> (trimmed, "")
        in
        
        (* Strip punctuation for comparison *)
        let word = strip_punctuation raw_word in
        
        (* Check if this word is a typo - must be 3+ chars and not a keyword *)
        if String.length word < 3 || List.mem (String.lowercase_ascii word) keywords then
          find_typo (new_pos + String.length raw_word) rest
        else
          match find_similar_keyword word with
          | Some kw -> Some (word, kw, new_pos + 1)  (* +1 for 1-indexed column *)
          | None -> find_typo (new_pos + String.length raw_word) rest
  in
  find_typo 0 source_line

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Error Formatting                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let kind_to_string = function
  | ParseError -> "error"
  | TypeError -> "error"
  | SemanticError -> "error"
  | Warning -> "warning"

let kind_color = function
  | ParseError | TypeError | SemanticError -> bold_red
  | Warning -> yellow

let format_error err =
  let buf = Buffer.create 256 in
  
  (* Header: error[E0001]: message *)
  let kind_str = kind_to_string err.kind in
  let color = kind_color err.kind in
  Buffer.add_string buf (color (Printf.sprintf "%s[%s]" kind_str err.code));
  Buffer.add_string buf ": ";
  Buffer.add_string buf (bold err.message);
  Buffer.add_char buf '\n';
  
  (* Location: --> file:line:column *)
  Buffer.add_string buf (cyan "  --> ");
  Buffer.add_string buf (Printf.sprintf "%s:%d:%d\n" err.file err.line err.column);
  
  (* Source line with pointer *)
  begin match err.source_line with
  | Some src ->
      let line_num_str = string_of_int err.line in
      let padding = String.make (String.length line_num_str) ' ' in
      
      (* Empty line with bar *)
      Buffer.add_string buf (cyan (Printf.sprintf "   %s |\n" padding));
      
      (* Source line *)
      Buffer.add_string buf (cyan (Printf.sprintf " %s | " line_num_str));
      Buffer.add_string buf src;
      Buffer.add_char buf '\n';
      
      (* Pointer line *)
      Buffer.add_string buf (cyan (Printf.sprintf "   %s | " padding));
      Buffer.add_string buf (bold_red (make_cursor err.column 1));
      Buffer.add_char buf '\n';
  | None -> ()
  end;
  
  (* Help message *)
  begin match err.help with
  | Some help ->
      Buffer.add_string buf (cyan "   = ");
      Buffer.add_string buf (bold "help: ");
      Buffer.add_string buf help;
      Buffer.add_char buf '\n';
  | None -> ()
  end;
  
  (* Suggestion *)
  begin match err.suggestion with
  | Some suggestion ->
      Buffer.add_string buf (cyan "   = ");
      Buffer.add_string buf (bold "try: ");
      Buffer.add_string buf suggestion;
      Buffer.add_char buf '\n';
  | None -> ()
  end;
  
  Buffer.contents buf

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Parse Error Helpers                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let suggest_parse_fix token context =
  match (token, context) with
  | (")", _) -> Some "check for missing opening parenthesis '('"
  | ("}", _) -> Some "check for missing opening brace '{'"
  | ("]", _) -> Some "check for missing opening bracket '['"
  | (tok, _) when String.length tok = 1 && tok.[0] >= 'a' && tok.[0] <= 'z' ->
      Some (Printf.sprintf "unexpected identifier '%s', check syntax" tok)
  | (tok, _) when String.length tok = 1 && tok.[0] >= 'A' && tok.[0] <= 'Z' ->
      Some (Printf.sprintf "unexpected type '%s', check syntax" tok)
  | _ -> None

let make_parse_error ~file ~line ~column ~token ~source =
  let source_line = get_source_line source line in
  
  (* Check for keyword typos in the source line *)
  let (help, suggestion, final_column, message) = match source_line with
    | Some src ->
        begin match detect_keyword_typo src with
        | Some (typo, correct_kw, typo_col) ->
            (Some (Printf.sprintf "'%s' is not a keyword - did you mean '%s'?" typo correct_kw),
             Some (Printf.sprintf "Replace '%s' with '%s'" typo correct_kw),
             typo_col,
             Printf.sprintf "unknown keyword '%s'" typo)
        | None -> 
            (suggest_parse_fix token source_line, None, column, 
             Printf.sprintf "unexpected token '%s'" token)
        end
    | None -> 
        (suggest_parse_fix token source_line, None, column,
         Printf.sprintf "unexpected token '%s'" token)
  in
  {
    kind = ParseError;
    code = "E0001";
    message;
    file;
    line;
    column = final_column;
    source_line;
    help;
    suggestion;
  }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Print Functions                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let print_error err =
  prerr_string (format_error err)

let print_parse_error ~file ~line ~column ~token ~source =
  let err = make_parse_error ~file ~line ~column ~token ~source in
  print_error err
