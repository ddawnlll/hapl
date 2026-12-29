(* lib/preprocessor/operator_normalizer.ml *)
type result = { text : string }
let starts_with (s : string) (i : int) (lit : string) : bool =
  let n = String.length lit in
  i + n <= String.length s && String.sub s i n = lit
type state = { in_string : bool; escape : bool }
let initial_state = { in_string = false; escape = false }
let normalize_operators (s : string) : string =
  let b = Buffer.create (String.length s) in
  let rec loop st i =
    if i >= String.length s then ()
    else
      let c = s.[i] in
      if st.in_string then (
        Buffer.add_char b c;
        if st.escape then loop { st with escape = false } (i + 1)
        else if c = '\\' then loop { st with escape = true } (i + 1)
        else if c = '"' then loop { in_string = false; escape = false } (i + 1)
        else loop st (i + 1)
      ) else (
        if c = '"' then (Buffer.add_char b c; loop { in_string = true; escape = false } (i + 1))
        (* 3-character operators - check these first *)
        else if starts_with s i "|>>" then (Buffer.add_string b "pipe_enhance"; loop st (i + 3))
        else if starts_with s i "<<|" then (Buffer.add_string b "pipe_enhance_left"; loop st (i + 3))
        else if starts_with s i "|->" then (Buffer.add_string b "pipe_preserve"; loop st (i + 3))
        else if starts_with s i "<-|" then (Buffer.add_string b "pipe_preserve_left"; loop st (i + 3))
        else if starts_with s i "|=>" then (Buffer.add_string b "pipe_convert"; loop st (i + 3))
        else if starts_with s i "<=|" then (Buffer.add_string b "pipe_convert_left"; loop st (i + 3))
        else if starts_with s i "|>=" then (Buffer.add_string b "pipe_mutate"; loop st (i + 3))
        else if starts_with s i "=<|" then (Buffer.add_string b "pipe_mutate_left"; loop st (i + 3))
        else if starts_with s i "<->" then (Buffer.add_string b "bidirectional"; loop st (i + 3))
        (* 2-character operators - check these after 3-character ones *)
        else if starts_with s i "|>" then (Buffer.add_string b "pipe_right"; loop st (i + 2))
        else if starts_with s i "<|" then (Buffer.add_string b "pipe_left"; loop st (i + 2))
        else (Buffer.add_char b c; loop st (i + 1))
      )
  in
  loop initial_state 0;
  Buffer.contents b
let normalize (input : string) : result Diagnostic.with_diags =
  (* NFC: keep it explicit and avoid compatibility normalization. *)
  let nfc = Uunf_string.normalize_utf_8 `NFC input in
  let text = normalize_operators nfc in
  Ok ({ text }, [])