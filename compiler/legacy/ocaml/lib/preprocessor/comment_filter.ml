(* lib/preprocessor/comment_filter.ml *)

(* Stage 4: Comment Removal (HAPL comment syntax)
   - Line comment:      # ... \n
   - Block comment:     ### ... ###
   - Doc block comment: #d# ... #d#

   Policy:
   - Always preserve '\n'.
   - For removed comment content, emit ' ' for non-newline characters.

   Output invariant: no comments remain; line structure preserved.
*)

type config =
  { keep_newlines : bool }

let default_config = { keep_newlines = true }

type result = { text : string }

type error =
  | Unclosed_block_comment of { kind : [ `Block | `Doc ]; pos : Diagnostic.position }

let starts_with (s : string) (i : int) (lit : string) : bool =
  let n = String.length lit in
  i + n <= String.length s && String.sub s i n = lit

type state = { in_string : bool; escape : bool }
let initial_state = { in_string = false; escape = false }

type block_kind = [ `Block | `Doc ]

let remove ?(cfg = default_config) (input : string) : result Diagnostic.with_diags =
  let b = Buffer.create (String.length input) in
  let diags = ref [] in

  let i = ref 0 in
  let line = ref 1 in
  let col = ref 1 in

  let st = ref initial_state in

  let in_block : block_kind option ref = ref None in
  let block_start_pos = ref (Diagnostic.pos ~line:1 ~column:1) in

  let advance c =
    if c = '\n' then (incr line; col := 1) else incr col
  in

  let emit c =
    Buffer.add_char b c;
    advance c
  in

  let emit_ws_like c =
    if cfg.keep_newlines && c = '\n' then emit '\n' else emit ' '
  in

  let start_block kind =
    in_block := Some kind;
    block_start_pos := Diagnostic.pos ~line:!line ~column:!col
  in

  let end_block () = in_block := None in

  let rec loop () =
    if !i >= String.length input then ()
    else
      let c = input.[!i] in

      match !in_block with
      | Some `Block ->
          (* Inside ### ... ### *)
          if starts_with input !i "###" then (
            (* replace the delimiter with spaces (same width) *)
            emit_ws_like '#'; emit_ws_like '#'; emit_ws_like '#';
            i := !i + 3;
            end_block ();
            loop ()
          ) else (
            emit_ws_like c;
            incr i;
            loop ()
          )
      | Some `Doc ->
          (* Inside #d# ... #d# *)
          if starts_with input !i "#d#" then (
            emit_ws_like '#'; emit_ws_like 'd'; emit_ws_like '#';
            i := !i + 3;
            end_block ();
            loop ()
          ) else (
            emit_ws_like c;
            incr i;
            loop ()
          )
      | None ->
          if (!st).in_string then (
            (* In string literal: do not treat comment delimiters as comments. *)
            emit c;
            if (!st).escape then st := { !st with escape = false }
            else if c = '\\' then st := { !st with escape = true }
            else if c = '"' then st := { in_string = false; escape = false };
            incr i;
            loop ()
          ) else (
            (* Normal scanning (not in string, not in block comment). *)
            if c = '"' then (
              emit c;
              st := { in_string = true; escape = false };
              incr i;
              loop ()
            ) else if starts_with input !i "###" then (
              (* Block comment start *)
              start_block `Block;
              emit_ws_like '#'; emit_ws_like '#'; emit_ws_like '#';
              i := !i + 3;
              loop ()
            ) else if starts_with input !i "#d#" then (
              (* Doc comment start *)
              start_block `Doc;
              emit_ws_like '#'; emit_ws_like 'd'; emit_ws_like '#';
              i := !i + 3;
              loop ()
            ) else if c = '#' then (
              (* Line comment start: '#' but NOT '###' nor '#d#' (already handled) *)
              emit_ws_like '#';
              incr i;
              while !i < String.length input && input.[!i] <> '\n' do
                emit_ws_like input.[!i];
                incr i
              done;
              if !i < String.length input && input.[!i] = '\n' then (emit '\n'; incr i);
              loop ()
            ) else (
              emit c;
              incr i;
              loop ()
            )
          )
  in


  loop ();

  match !in_block with
  | None ->
      Ok ({ text = Buffer.contents b }, List.rev !diags)
  | Some kind ->
      Error
        (Diagnostic.err Comment_filter
           (Diagnostic.Unclosed_block_comment { kind; pos = !block_start_pos }))


