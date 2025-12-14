open Alcotest

(* Helpers for working with Diagnostic.with_diags *)
let expect_ok = function
  | Ok (v, diags) -> (v, diags)
  | Error d ->
      fail ("Expected Ok, got Error in pass: " ^
            (match Diagnostic.pass_of d with
             | Character_scanner -> "Character_scanner"
             | Operator_normalizer -> "Operator_normalizer"
             | Macro_expander -> "Macro_expander"
             | Comment_filter -> "Comment_filter"
             | Shorthand_expander -> "Shorthand_expander"
             | Final_validator -> "Final_validator"))

let expect_err = function
  | Ok _ -> fail "Expected Error, got Ok"
  | Error d -> d

(* --- Stage 1: Character scanner tests --- *)

let test_stage1_accept_utf8 () =
  let input = "abstraction x of Int = 1\n" in
  let (r, _diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  check string "text unchanged" input r.text

let test_stage1_bom_warning () =
  let bom = "\xEF\xBB\xBF" in
  let input = bom ^ "x\n" in
  let (_r, diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  let has_bom =
    List.exists
      (function Diagnostic.W (Diagnostic.Character_scanner, Utf8_bom_detected) -> true | _ -> false)
      diags
  in
  check bool "BOM warning present" true has_bom

let test_stage1_normalize_crlf_to_lf () =
  let input = "a\r\nb\r\n" in
  let expected = "a\nb\n" in
  let (r, _diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  check string "CRLF -> LF" expected r.text

(* This uses an invalid UTF-8 byte sequence as a hard error case. *)
let test_stage1_reject_invalid_utf8 () =
  let input = "a\xFFb" in
  let d = Character_scanner.validate_and_normalize input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Character_scanner, Diagnostic.Invalid_utf8 _) -> ()
  | _ -> fail "Expected Invalid_utf8 error"

(* --- Stage 2: Operator normalization tests --- *)

let test_stage2_operator_rewrites () =
  let input = "a |> f <| b |-> g |>> h\n" in
  let out = Operator_normalizer.normalize input in
  check string "operators canonicalized"
    "a pipe_right f pipe_left b pipe_preserve g pipe_enhance h\n"
    out

let test_stage2_does_not_rewrite_in_string () =
  let input = "abstraction s of String = \"x |> y |>> z\"\n" in
  let out = Operator_normalizer.normalize input in
  check string "string untouched" input out

(* --- Stage 3: Macro expander termination tests --- *)

let test_stage3_depth_guard () =
  let cfg = { Macro_expander.max_depth = 1; max_growth = 50 } in
  let input = "#define A A\nA\n" in
  let d = Macro_expander.expand_with_mapping ~cfg input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Macro_depth_exceeded _) -> ()
  | _ -> fail "Expected Macro_depth_exceeded"

(* --- Stage 4: Comment removal tests (HAPL syntax) --- *)

let test_stage4_remove_line_comment () =
  let input = "a # comment here\nb\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  (* '# comment here' should be replaced by spaces, newline preserved *)
  check bool "newline preserved" true (String.contains r.text '\n')

let test_stage4_unclosed_block_comment () =
  let input = "a ### not closed\nb\n" in
  let d = Comment_filter.remove input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Comment_filter, Diagnostic.Unclosed_block_comment _) -> ()
  | _ -> fail "Expected Unclosed_block_comment"

(* --- Stage 6: Idempotence / closure (2->6 twice) --- *)

let test_rewrite_idempotence () =
  let input = "a |> f |>> g\n" in
  let once = input |> Operator_normalizer.normalize |> fun s ->
    let (r, _) = Shorthand_expander.expand s |> expect_ok in
    r.text
  in
  let twice = once |> Operator_normalizer.normalize |> fun s ->
    let (r, _) = Shorthand_expander.expand s |> expect_ok in
    r.text
  in
  check string "idempotent" once twice

(* --- Final validator tests --- *)

let test_final_validator_rejects_noncanonical_operator () =
  let input = "a |> f\n" in
  let d = Final_validator.validate input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Final_validator, Diagnostic.Noncanonical_operator_left _) -> ()
  | _ -> fail "Expected Noncanonical_operator_left"

let () =
  Alcotest.run "haplc-preprocessor"
    [ ( "stage1"
      , [ test_case "accept utf8" `Quick test_stage1_accept_utf8
        ; test_case "bom warning" `Quick test_stage1_bom_warning
        ; test_case "crlf->lf" `Quick test_stage1_normalize_crlf_to_lf
        ; test_case "reject invalid utf8" `Quick test_stage1_reject_invalid_utf8
        ] )
    ; ( "stage2"
      , [ test_case "operator rewrites" `Quick test_stage2_operator_rewrites
        ; test_case "no rewrite in string" `Quick test_stage2_does_not_rewrite_in_string
        ] )
    ; ( "stage3"
      , [ test_case "depth guard" `Quick test_stage3_depth_guard ] )
    ; ( "stage4"
      , [ test_case "remove line comment" `Quick test_stage4_remove_line_comment
        ; test_case "unclosed block comment" `Quick test_stage4_unclosed_block_comment
        ] )
    ; ( "rewrite"
      , [ test_case "idempotence 2->6 twice" `Quick test_rewrite_idempotence ] )
    ; ( "final"
      , [ test_case "reject noncanonical operator" `Quick
            test_final_validator_rejects_noncanonical_operator
        ] )
    ]

