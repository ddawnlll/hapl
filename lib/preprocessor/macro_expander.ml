(* lib/preprocessor/macro_expander.ml *)

(* Stage 3: Macro Pass (static defines / expansion)
   Minimal, deterministic, terminating macro system:

   Directives supported (line-oriented):
     #define NAME replacement...
     #undef  NAME

   Expansion:
     - Replaces whole-word occurrences of NAME in non-string regions.
     - No function-like macros in this stage (keep it predictable).
     - Guards:
         * max_depth: maximum nested expansion depth
         * max_growth: maximum output_size / input_size ratio
     - Mapping:
         * Each replaced occurrence contributes a mapping entry:
             expanded span -> original invocation span
*)

module StrMap = Map.Make (String)

type mapping_entry =
  { pre_start : Diagnostic.position
  ; pre_end : Diagnostic.position
  ; original_start : Diagnostic.position
  ; original_end : Diagnostic.position
  }

type config =
  { max_depth : int
  ; max_growth : int
  }

type result =
  { text : string
  ; mapping : mapping_entry list
  }

type macro =
  { name : string
  ; body : string
  ; def_pos : Diagnostic.position
  }

type error =
  | Macro_depth_exceeded of { name : string; max_depth : int }
  | Output_growth_exceeded of { max_growth : int; input_len : int; output_len : int }
  | Invalid_directive of { pos : Diagnostic.position; line : string }

let default_config = { max_depth = 32; max_growth = 20 }

let is_ident_char = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' -> true
  | _ -> false

let is_boundary s i =
  if i < 0 || i >= String.length s then true else not (is_ident_char s.[i])

let line_col_advance (line, col) c =
  if c = '\n' then (line + 1, 1) else (line, col + 1)

let emit_and_track (buf : Buffer.t) (pos : (int * int) ref) (s : string) =
  Buffer.add_string buf s;
  String.iter (fun c -> pos := line_col_advance !pos c) s

let trim_left (s : string) : string =
  let i = ref 0 in
  while !i < String.length s && (s.[!i] = ' ' || s.[!i] = '\t') do
    incr i
  done;
  String.sub s !i (String.length s - !i)

let parse_define (pos : Diagnostic.position) (line : string) :
    (string * string, error) Stdlib.Result.t =
  (* #define NAME rest... *)
  let payload = trim_left (String.sub line 7 (String.length line - 7)) in
  let j = ref 0 in
  while !j < String.length payload && payload.[!j] <> ' ' && payload.[!j] <> '\t' do
    incr j
  done;
  if !j = 0 then Error (Invalid_directive { pos; line })
  else
    let name = String.sub payload 0 !j in
    let body =
      if !j >= String.length payload then ""
      else trim_left (String.sub payload !j (String.length payload - !j))
    in
    Ok (name, body)

let parse_undef (pos : Diagnostic.position) (line : string) :
    (string, error) Stdlib.Result.t =
  (* #undef NAME *)
  let payload = trim_left (String.sub line 6 (String.length line - 6)) in
  let name = String.trim payload in
  if name = "" then Error (Invalid_directive { pos; line }) else Ok name

let expand_once ~(macros : macro StrMap.t) ~(track_pos : (int * int) ref)
    ~(mapping : mapping_entry list ref) ~(in_string0 : bool) (input : string) :
    string * bool =
  (* Returns (expanded_text, in_string_end). Only expands object-like macros. *)
  let b = Buffer.create (String.length input) in
  let in_string = ref in_string0 in
  let escape = ref false in
  let i = ref 0 in

  let pre_line, pre_col = !track_pos in
  ignore (pre_line, pre_col);

  while !i < String.length input do
    let c = input.[!i] in

    if !in_string then (
      Buffer.add_char b c;
      track_pos := line_col_advance !track_pos c;
      if !escape then escape := false
      else if c = '\\' then escape := true
      else if c = '"' then in_string := false;
      incr i
    ) else (
      if c = '"' then (
        Buffer.add_char b c;
        track_pos := line_col_advance !track_pos c;
        in_string := true;
        incr i
      ) else if is_ident_char c then (
        (* read word *)
        let j = ref !i in
        while !j < String.length input && is_ident_char input.[!j] do
          incr j
        done;
        let word = String.sub input !i (!j - !i) in

        match StrMap.find_opt word macros with
        | None ->
            (* emit literal word *)
            emit_and_track b track_pos word;
            i := !j
        | Some m ->
            (* boundary check: only expand whole word *)
            if is_boundary input (!i - 1) && is_boundary input !j then (
              let (l, c0) = !track_pos in
              let inv_start = Diagnostic.pos ~line:l ~column:c0 in

              (* consume invocation *)
              (* advance pos as if we read the invocation text *)
              let () =
                String.iter (fun ch -> track_pos := line_col_advance !track_pos ch) word
              in
              let (l2, c2) = !track_pos in
              let inv_end = Diagnostic.pos ~line:l2 ~column:c2 in

              (* emit expansion; record mapping from expansion span to invocation span *)
              let (pl, pc) = !track_pos in
              let pre_start = Diagnostic.pos ~line:pl ~column:pc in
              emit_and_track b track_pos m.body;
              let (pl2, pc2) = !track_pos in
              let pre_end = Diagnostic.pos ~line:pl2 ~column:pc2 in

              mapping :=
                { pre_start; pre_end; original_start = inv_start; original_end = inv_end }
                :: !mapping;

              i := !j
            ) else (
              emit_and_track b track_pos word;
              i := !j
            )
      ) else (
        Buffer.add_char b c;
        track_pos := line_col_advance !track_pos c;
        incr i
      )
    )
  done;

  (Buffer.contents b, !in_string)

let enforce_growth ~(cfg : config) ~(input_len : int) ~(output_len : int) :
    (unit, error) Stdlib.Result.t =
  if input_len = 0 then Ok ()
  else if output_len > cfg.max_growth * input_len then
    Error
      (Output_growth_exceeded
         { max_growth = cfg.max_growth; input_len; output_len })
  else Ok ()

let expand_all ~(cfg : config) ~(macros : macro StrMap.t) ~(pos0 : (int * int) ref)
    ~(mapping : mapping_entry list ref) (s : string) : (string, error) Stdlib.Result.t =
  let rec loop depth in_string cur =
    let before_len = String.length cur in
    let mapping_before = List.length !mapping in
    let expanded, in_string' =
      expand_once ~macros ~track_pos:pos0 ~mapping ~in_string0:in_string cur
    in
    let mapping_after = List.length !mapping in
    let expansion_occurred = mapping_after > mapping_before in
    let after_len = String.length expanded in
    match enforce_growth ~cfg ~input_len:before_len ~output_len:after_len with
    | Error e -> Error e
    | Ok () ->
        if String.equal expanded cur then
          (* No change in string *)
          if expansion_occurred then
            (* Expansion occurred but result is same - this is recursion *)
            (* Check if we've exceeded depth limit after this expansion *)
            if depth + 1 > cfg.max_depth then
              Error (Macro_depth_exceeded { name = "<unknown>"; max_depth = cfg.max_depth })
            else
              (* Continue to next depth to detect the recursion *)
              loop (depth + 1) in_string' expanded
          else
            (* No expansion attempted - we're done *)
            Ok expanded
        else
          (* String changed - continue expansion *)
          (* Check depth limit before continuing *)
          if depth + 1 > cfg.max_depth then
            Error (Macro_depth_exceeded { name = "<unknown>"; max_depth = cfg.max_depth })
          else
            loop (depth + 1) in_string' expanded
  in
  loop 0 false s

let expand_with_mapping ?(cfg = default_config) (input : string) :
    result Diagnostic.with_diags =
  let diags = ref [] in

  (* First pass: strip directives, build macro table, and preserve newlines. *)
  let macros = ref StrMap.empty in
  let content = Buffer.create (String.length input) in

  let line_no = ref 1 in

  let lines =
    (* Keep '\n' out; we add it back to preserve line structure. *)
    String.split_on_char '\n' input
  in

  let add_diag_err (e : error) =
    let diag_error = match e with
      | Macro_depth_exceeded { name; max_depth } -> Diagnostic.Macro_depth_exceeded { name; max_depth }
      | Output_growth_exceeded { max_growth; input_len; output_len } -> Diagnostic.Output_growth_exceeded { max_growth; input_len; output_len }
      | Invalid_directive { pos; line } -> Diagnostic.Invalid_macro_directive { pos; line }
    in
    Error (Diagnostic.err Macro_expander diag_error)
  in

  let rec handle_lines = function
    | [] -> ()
    | ln :: rest ->
        let pos = Diagnostic.pos ~line:!line_no ~column:1 in
        if String.length ln >= 7 && String.sub ln 0 7 = "#define" then (
          match parse_define pos ln with
          | Error e -> raise (Failure ("INVALID_DIRECTIVE:" ^ (match e with _ -> "")))
          | Ok (name, body) ->
              let m = { name; body; def_pos = pos } in
              macros := StrMap.add name m !macros;
              (* remove directive from output but keep newline *)
              Buffer.add_char content '\n'
        ) else if String.length ln >= 6 && String.sub ln 0 6 = "#undef" then (
          match parse_undef pos ln with
          | Error _ -> Buffer.add_char content '\n'
          | Ok name ->
              macros := StrMap.remove name !macros;
              Buffer.add_char content '\n'
        ) else (
          Buffer.add_string content ln;
          Buffer.add_char content '\n'
        );
        incr line_no;
        handle_lines rest
  in

  (* Use result-based error return, keep pass deterministic. *)
  try
    handle_lines lines;

    let directive_stripped = Buffer.contents content in
    let mapping = ref [] in
    let pos0 = ref (1, 1) in

    match expand_all ~cfg ~macros:!macros ~pos0 ~mapping directive_stripped with
    | Error e -> add_diag_err e
    | Ok text -> Ok ({ text; mapping = List.rev !mapping }, List.rev !diags)
  with
  | Failure _ ->
      (* Convert any parsing failures into a single structured error. *)
      add_diag_err (Invalid_directive { pos = Diagnostic.pos ~line:!line_no ~column:1; line = "" })

