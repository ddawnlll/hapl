(* lib/preprocessor/final_validator.ml *)

(* Final Output Validation:
   - valid UTF-8 and only Unicode scalar values
   - NFC applied (policy check)
   - no comments remain (HAPL syntax)
   - no macros remain (#define/#undef or chosen markers)
   - no shorthand remains (e.g. raw |>>)
   - operators canonicalized (no raw |> <| |-> |>> tokens)
*)

type result = { text : string }

type error =
  | Invalid_utf8 of string
  | Unexpected_surrogate of { pos : Diagnostic.position; uchar : Uchar.t }
  | Not_nfc_normalized
  | Comment_delimiter_left of { pos : Diagnostic.position; delim : string }
  | Macro_directive_left of { pos : Diagnostic.position; delim : string }
  | Shorthand_left of { pos : Diagnostic.position; token : string }
  | Noncanonical_operator_left of { pos : Diagnostic.position; token : string }

let is_surrogate (u : Uchar.t) : bool =
  let n = Uchar.to_int u in
  0xD800 <= n && n <= 0xDFFF

let find_substring (s : string) (needle : string) : int option =
  let n = String.length needle in
  if n = 0 then Some 0
  else
    let rec loop i =
      if i + n > String.length s then None
      else if String.sub s i n = needle then Some i
      else loop (i + 1)
    in
    loop 0

let line_col_of_byte_offset (s : string) (off : int) : Diagnostic.position =
  let line = ref 1 in
  let col = ref 1 in
  let limit = min off (String.length s) in
  for i = 0 to limit - 1 do
    if s.[i] = '\n' then (incr line; col := 1) else incr col
  done;
  Diagnostic.pos ~line:!line ~column:!col

let require_absent (s : string) (needle : string)
    ~(mk_err : Diagnostic.position -> error) : (unit, error) Stdlib.Result.t =
  match find_substring s needle with
  | None -> Ok ()
  | Some off ->
      let pos = line_col_of_byte_offset s off in
      Error (mk_err pos)

let validate_utf8_and_scalars (s : string) : (unit, error) Stdlib.Result.t =
  let d = Uutf.decoder (`String s) in
  let line = ref 1 in
  let col = ref 1 in
  let advance_uchar (u : Uchar.t) =
    if Uchar.to_int u = 0x0A then (incr line; col := 1) else incr col
  in
  let rec loop () =
    match Uutf.decode d with
    | `Uchar u ->
        if is_surrogate u then
          Error
            (Unexpected_surrogate
               { pos = Diagnostic.pos ~line:!line ~column:!col; uchar = u })
        else (
          advance_uchar u;
          loop ()
        )
    | `End -> Ok ()
    | `Malformed bytes -> Error (Invalid_utf8 bytes)
    | `Await -> loop ()
  in
  loop ()

let convert_error (e : error) : Diagnostic.error =
  match e with
  | Invalid_utf8 s -> Diagnostic.Invalid_utf8 s
  | Unexpected_surrogate { pos; uchar } -> Diagnostic.Unexpected_surrogate { pos; uchar }
  | Not_nfc_normalized -> Diagnostic.Not_nfc_normalized
  | Comment_delimiter_left { pos; delim } -> Diagnostic.Comment_delimiter_left { pos; delim }
  | Macro_directive_left { pos; delim } -> Diagnostic.Macro_directive_left { pos; delim }
  | Shorthand_left { pos; token } -> Diagnostic.Shorthand_left { pos; token }
  | Noncanonical_operator_left { pos; token } -> Diagnostic.Noncanonical_operator_left { pos; token }

let validate (text : string) : result Diagnostic.with_diags =
  let diags = [] in

  (* 1) UTF-8 + scalar values *)
  match validate_utf8_and_scalars text with
  | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
  | Ok () -> (
      (* 2) NFC check (do not silently fix here; assert policy) *)
      let nfc = Uunf_string.normalize_utf_8 `NFC text in
      if not (String.equal nfc text) then
        Error (Diagnostic.err Final_validator Not_nfc_normalized)
      else
        (* 3) No comment delimiters left (HAPL comment syntax) *)
        match require_absent text "###"
          ~mk_err:(fun pos -> Comment_delimiter_left { pos; delim = "###" }) with
        | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
        | Ok () -> (
            match require_absent text "#d#"
              ~mk_err:(fun pos -> Comment_delimiter_left { pos; delim = "#d#" }) with
            | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
            | Ok () -> (
                (* line comment marker '#' is too common to ban globally; rely on Stage 4 *)

                (* 4) No macro directives left *)
                match require_absent text "#define"
                  ~mk_err:(fun pos -> Macro_directive_left { pos; delim = "#define" }) with
                | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
                | Ok () -> (
                    match require_absent text "#undef"
                      ~mk_err:(fun pos -> Macro_directive_left { pos; delim = "#undef" }) with
                    | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
                    | Ok () -> (
                        (* 5) No shorthand left (raw operator spellings) *)
                        match require_absent text "|>>"
                          ~mk_err:(fun pos -> Shorthand_left { pos; token = "|>>" }) with
                        | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
                        | Ok () -> (
                            (* 6) Operators must be canonical spellings from Stage 2 *)
                            match require_absent text "|>"
                              ~mk_err:(fun pos -> Noncanonical_operator_left { pos; token = "|>" }) with
                            | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
                            | Ok () -> (
                                match require_absent text "<|"
                                  ~mk_err:(fun pos -> Noncanonical_operator_left { pos; token = "<|" }) with
                                | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
                                | Ok () -> (
                                    match require_absent text "|->"
                                      ~mk_err:(fun pos -> Noncanonical_operator_left { pos; token = "|->" }) with
                                    | Error e -> Error (Diagnostic.err Final_validator (convert_error e))
                                    | Ok () -> Ok ({ text }, diags)
                                  )
                              )
                          )
                      )
                  )
              )
          )
    )

