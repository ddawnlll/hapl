(* lib/preprocessor/character_scanner.ml *)

type result = { text : string }

let is_surrogate (u : Uchar.t) : bool =
  let n = Uchar.to_int u in
  0xD800 <= n && n <= 0xDFFF

let is_allowed_control (u : Uchar.t) : bool =
  match Uchar.to_int u with
  | 0x09 | 0x0A | 0x0D -> true
  | _ -> false

let is_control (u : Uchar.t) : bool =
  let n = Uchar.to_int u in
  (n <= 0x1F) || (0x7F <= n && n <= 0x9F)

let is_unusual_whitespace (u : Uchar.t) : bool =
  match Uchar.to_int u with
  | 0x00A0 | 0x200B | 0x3000 -> true
  | _ -> false

let nfc_normalize (uchars : Uchar.t list) : string =
  let norm = Uunf.create `NFC in
  let b = Buffer.create 256 in
  let rec pump v =
    match Uunf.add norm v with
    | `Uchar u -> Uutf.Buffer.add_utf_8 b u; pump `Await
    | `Await | `End -> ()
  in
  List.iter (fun u -> pump (`Uchar u)) uchars;
  pump `End;
  Buffer.contents b

let validate_and_normalize (input : string) : result Diagnostic.with_diags =
  let diags = ref [] in

  let has_bom =
    String.length input >= 3
    && Char.code input.[0] = 0xEF
    && Char.code input.[1] = 0xBB
    && Char.code input.[2] = 0xBF
  in
  let start_idx = if has_bom then 3 else 0 in
  if has_bom then diags := Diagnostic.warn Character_scanner Utf8_bom_detected :: !diags;

  let d = Uutf.String.decoder ~pos:start_idx input in

  let line = ref 1 in
  let col = ref 1 in

  let lf_count = ref 0 in
  let crlf_count = ref 0 in
  let cr_count = ref 0 in

  let uchars_rev = ref [] in
  let pending_cr = ref false in

  let emit_lf () =
    uchars_rev := (Uchar.of_int 0x0A) :: !uchars_rev;
    incr line;
    col := 1
  in

  let flush_pending_cr_as_lf () =
    if !pending_cr then (
      pending_cr := false;
      incr cr_count;
      emit_lf ()
    )
  in

  let fail e =
    Error (Diagnostic.err Character_scanner e)
  in

  let add_uchar (u : Uchar.t) =
    let pos = Diagnostic.pos ~line:!line ~column:!col in

    if is_surrogate u then
      raise (Failure "SURROGATE") (* replaced below in decode loop; keeps function small *)
    else if is_control u && not (is_allowed_control u) then
      raise (Failure "CONTROL")
    else (
      if is_unusual_whitespace u then
        diags := Diagnostic.warn Character_scanner (Unusual_whitespace { pos; uchar = u }) :: !diags;

      uchars_rev := u :: !uchars_rev;
      incr col
    )
  in

  let rec loop () =
    match Uutf.decode d with
    | `Uchar u ->
        if Uchar.to_int u = 0x0D then (
          flush_pending_cr_as_lf ();
          pending_cr := true;
          loop ()
        ) else if Uchar.to_int u = 0x0A then (
          if !pending_cr then (pending_cr := false; incr crlf_count) else incr lf_count;
          emit_lf ();
          loop ()
        ) else (
          flush_pending_cr_as_lf ();
          let pos = Diagnostic.pos ~line:!line ~column:!col in
          (try
             add_uchar u
           with
           | Failure "SURROGATE" ->
               (* Surrogates are invalid Unicode scalar values; reject. *)
               raise (Diagnostic.Scan_error (Unexpected_surrogate { pos; uchar = u }))
           | Failure "CONTROL" ->
               raise (Diagnostic.Scan_error (Forbidden_control_char { pos; uchar = u })));
          loop ()
        )
    | `End ->
        flush_pending_cr_as_lf ();
        ()
    | `Malformed bytes ->
        raise (Diagnostic.Scan_error (Invalid_utf8 bytes))
    | `Await -> loop ()
  in

  (* Convert exceptions to result, keeping main path readable. *)
  (try
     loop ();

     let kinds =
       (if !lf_count > 0 then 1 else 0)
       + (if !crlf_count > 0 then 1 else 0)
       + (if !cr_count > 0 then 1 else 0)
     in
     if kinds > 1 then
       diags :=
         Diagnostic.warn Character_scanner
           (Mixed_newlines { crlf = !crlf_count; lf = !lf_count; cr = !cr_count })
         :: !diags;

     let uchars = List.rev !uchars_rev in
     let text = nfc_normalize uchars in
     Ok ({ text }, List.rev !diags)
   with
   | Diagnostic.Scan_error e -> fail e
   | Diagnostic.Scan_error _ as exn -> raise exn)

