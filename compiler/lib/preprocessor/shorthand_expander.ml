(* lib/preprocessor/shorthand_expander.ml *)
(* Stage 5: Shorthand Expansion
   - Expand remaining syntax sugar into canonical core syntax.
   - Must not introduce new Unicode/operator variance:
       this pass emits ONLY the canonical operator identifiers from Stage 2.
   Current sugar rules (minimal, safe):
   1) Expand "which" keyword to "= " (assignment)
   2) Expand lambda arrow "->" (handled separately)
   
   Notes:
   - Does not expand inside string literals.
   - Assumes comments already removed (Stage 4) and operators normalized (Stage 2).
*)
type result = { text : string }
type error =
  (* Keep a placeholder for future sugar rules that may need errors. *)
  | Invalid_shorthand of { pos : Diagnostic.position; msg : string }

let starts_with (s : string) (i : int) (lit : string) : bool =
  let n = String.length lit in
  i + n <= String.length s && String.sub s i n = lit

let is_word_boundary (s : string) (i : int) : bool =
  i >= String.length s || 
  let c = s.[i] in
  not (('a' <= c && c <= 'z') || ('A' <= c && c <= 'Z') || 
       ('0' <= c && c <= '9') || c = '_')

type state = { in_string : bool; escape : bool }
let initial_state = { in_string = false; escape = false }

let expand (input : string) : result Diagnostic.with_diags =
  let b = Buffer.create (String.length input) in
  let diags = ref [] in
  let i = ref 0 in
  let line = ref 1 in
  let col = ref 1 in
  let advance c =
    if c = '\n' then (incr line; col := 1) else incr col
  in
  let emit_char c =
    Buffer.add_char b c;
    advance c
  in
  let emit_string s =
    Buffer.add_string b s;
    String.iter advance s
  in
  let st = ref initial_state in
  let rec loop () =
    if !i >= String.length input then ()
    else
      let c = input.[!i] in
      if (!st).in_string then (
        emit_char c;
        if (!st).escape then st := { !st with escape = false }
        else if c = '\\' then st := { !st with escape = true }
        else if c = '"' then st := { in_string = false; escape = false };
        incr i;
        loop ()
      ) else (
        if c = '"' then (
          emit_char c;
          st := { in_string = true; escape = false };
          incr i;
          loop ()
        ) 
        (* Expand "which" keyword to "=" *)
        else if starts_with input !i "which" && is_word_boundary input (!i + 5) then (
          emit_string "=";
          i := !i + 5;
          loop ()
        )
        (* Pass through canonical operators *)
        else if starts_with input !i "pipe_enhance" then (
          emit_string "pipe_enhance";
          i := !i + String.length "pipe_enhance";
          loop ()
        ) else if starts_with input !i "pipe_enhance_left" then (
          emit_string "pipe_enhance_left";
          i := !i + String.length "pipe_enhance_left";
          loop ()
        ) else if starts_with input !i "pipe_preserve" then (
          emit_string "pipe_preserve";
          i := !i + String.length "pipe_preserve";
          loop ()
        ) else if starts_with input !i "pipe_preserve_left" then (
          emit_string "pipe_preserve_left";
          i := !i + String.length "pipe_preserve_left";
          loop ()
        ) else if starts_with input !i "pipe_convert" then (
          emit_string "pipe_convert";
          i := !i + String.length "pipe_convert";
          loop ()
        ) else if starts_with input !i "pipe_convert_left" then (
          emit_string "pipe_convert_left";
          i := !i + String.length "pipe_convert_left";
          loop ()
        ) else if starts_with input !i "pipe_mutate" then (
          emit_string "pipe_mutate";
          i := !i + String.length "pipe_mutate";
          loop ()
        ) else if starts_with input !i "pipe_mutate_left" then (
          emit_string "pipe_mutate_left";
          i := !i + String.length "pipe_mutate_left";
          loop ()
        ) else if starts_with input !i "pipe_right" then (
          emit_string "pipe_right";
          i := !i + String.length "pipe_right";
          loop ()
        ) else if starts_with input !i "pipe_left" then (
          emit_string "pipe_left";
          i := !i + String.length "pipe_left";
          loop ()
        ) else if starts_with input !i "bidirectional" then (
          emit_string "bidirectional";
          i := !i + String.length "bidirectional";
          loop ()
        )
        (* Safety net for any remaining operators that might have slipped through *)
        else if starts_with input !i "|>>" then (
          emit_string "pipe_enhance";
          i := !i + 3;
          loop ()
        ) else (
          emit_char c;
          incr i;
          loop ()
        )
      )
  in
  loop ();
  Ok ({ text = Buffer.contents b }, List.rev !diags)