(* lib/preprocessor/preprocessor.ml *)

type preprocess_result =
  { code : string
  ; (* Mapping is still WIP in your codebase: Macro_expander emits mapping,
       but Comment_filter/Shorthand_expander currently don't.
       Keep it as a list for now so you can extend later. *)
    mapping : Macro_expander.mapping_entry list
  ; diagnostics : Diagnostic.t list
  }

let ( let* ) r f =
  match r with
  | Ok (v, diags1) ->
      (match f v with
       | Ok (v2, diags2) -> Ok (v2, diags1 @ diags2)
       | Error e -> Error e)
  | Error e -> Error e

let ( let+ ) r f =
  match r with
  | Ok (v, diags) -> Ok (f v, diags)
  | Error e -> Error e

let preprocess_raw_code (input_stream : string) : preprocess_result Diagnostic.with_diags =
  (* Stage 1: Character Scanner *)
  let* scanned = Character_scanner.validate_and_normalize input_stream in

  (* Stage 2: Unicode & operator normalization (pure) *)
  let* normalized = Operator_normalizer.normalize scanned.text in

  (* Stage 3: Macro expansion (with mapping) *)
  let* macro_res = Macro_expander.expand_with_mapping normalized.text in

  (* Stage 4: Comment removal (HAPL syntax) *)
  let* uncommented = Comment_filter.remove macro_res.text in

  (* Stage 6: Shorthand expansion *)
  let* expanded = Shorthand_expander.expand uncommented.text in

  (* Final output validation *)
  let* validated = Final_validator.validate expanded.text in

  (* Return *)
  Ok
    ( { code = validated.text
      ; mapping = macro_res.mapping
      ; diagnostics = []
      }
    , [] )
  |> fun r ->
  (* Move collected diagnostics from the with_diags wrapper into the record too,
     so downstream code can just read preprocess_result.diagnostics. *)
  match r with
  | Error e -> Error e
  | Ok (res, diags) -> Ok ({ res with diagnostics = diags }, diags)

