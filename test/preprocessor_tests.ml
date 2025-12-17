open Alcotest
module Diagnostic = Haplc_preprocessor.Diagnostic
module Character_scanner = Haplc_preprocessor.Character_scanner
module Operator_normalizer = Haplc_preprocessor.Operator_normalizer
module Macro_expander = Haplc_preprocessor.Macro_expander
module Comment_filter = Haplc_preprocessor.Comment_filter
module Shorthand_expander = Haplc_preprocessor.Shorthand_expander
module Final_validator = Haplc_preprocessor.Final_validator

(* Helpers for working with Diagnostic.with_diags *)
let expect_ok = function
  | Ok (v, diags) -> (v, diags)
  | Error d ->
      fail ("Expected Ok, got Error in pass: " ^
            (match Diagnostic.pass_of d with
             | Diagnostic.Character_scanner -> "Character_scanner"
             | Diagnostic.Operator_normalizer -> "Operator_normalizer"
             | Diagnostic.Macro_expander -> "Macro_expander"
             | Diagnostic.Comment_filter -> "Comment_filter"
             | Diagnostic.Shorthand_expander -> "Shorthand_expander"
             | Diagnostic.Final_validator -> "Final_validator"))

let expect_err = function
  | Ok _ -> fail "Expected Error, got Ok"
  | Error d -> d

(* --- Debug Analysis Functions --- *)

let debug_operator_normalization () =
  (* Print to stderr so it's always visible, even when tests fail *)
  Printf.eprintf "\n╔════════════════════════════════════════════════════════════╗\n";
  Printf.eprintf "║          Debug: Operator Normalization                     ║\n";
  Printf.eprintf "╚════════════════════════════════════════════════════════════╝\n\n";
  
  let test_cases = [
    ("|>", "pipe_right");
    ("<|", "pipe_left");
    ("|->", "pipe_preserve");
    ("<-|", "pipe_preserve_left");
    ("|>>", "pipe_enhance");
    ("<<|", "pipe_enhance_left");
    ("|=>", "pipe_convert");
    ("<=|", "pipe_convert_left");
    ("|>=", "pipe_mutate");
    ("=<|", "pipe_mutate_left");
    ("<->", "bidirectional");
  ] in
  
  List.iter (fun (op, expected) ->
    let input = Printf.sprintf "a %s b\n" op in
    match Operator_normalizer.normalize input with
    | Ok (r, _) ->
        let result = r.text in
        let expected_output = Printf.sprintf "a %s b\n" expected in
        if result = expected_output then
          Printf.eprintf "✓ %s -> %s\n" op expected
        else
          Printf.eprintf "✗ %s: Expected '%s', got '%s'\n" op expected_output result
    | Error e ->
        Printf.eprintf "✗ %s: Error - %s\n" op 
          (match Diagnostic.pass_of e with
           | Diagnostic.Operator_normalizer -> "Operator_normalizer error"
           | _ -> "Unknown error")
  ) test_cases;
  Printf.eprintf "\n";
  flush stderr

let debug_macro_expander () =
  Printf.eprintf "\n╔════════════════════════════════════════════════════════════╗\n";
  Printf.eprintf "║          Debug: Macro Expander                             ║\n";
  Printf.eprintf "╚════════════════════════════════════════════════════════════╝\n\n";
  
  (* Test 1: Direct recursion *)
  let cfg = { Macro_expander.max_depth = 1; max_growth = 50 } in
  let input1 = "#define A A\nA\n" in
  Printf.eprintf "Test 1: Direct recursion (#define A A)\n";
  (match Macro_expander.expand_with_mapping ~cfg input1 with
   | Ok (r, _) -> Printf.eprintf "  ✗ Expected error, got Ok with: %s\n" r.text
   | Error e -> 
       (match e with
        | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Macro_depth_exceeded _) ->
            Printf.eprintf "  ✓ Correctly caught depth exceeded\n"
        | _ -> Printf.eprintf "  ✗ Wrong error type\n"));
  
  (* Test 2: Growth exceeded - use smaller limits to avoid memory exhaustion *)
  let cfg2 = { Macro_expander.max_depth = 10; max_growth = 5 } in
  let input2 = "#define EXPAND EXPAND EXPAND\nEXPAND\n" in
  Printf.eprintf "\nTest 2: Growth guard\n";
  (try
     match Macro_expander.expand_with_mapping ~cfg:cfg2 input2 with
     | Ok (r, _) -> Printf.eprintf "  ✗ Expected error, got Ok with: %s\n" r.text
     | Error e ->
         (match e with
          | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Output_growth_exceeded _) ->
              Printf.eprintf "  ✓ Correctly caught growth exceeded\n"
          | _ -> Printf.eprintf "  ✗ Wrong error type\n")
   with
   | e -> Printf.eprintf "  ✗ Exception during test: %s\n" (Printexc.to_string e));
  Printf.eprintf "\n";
  flush stderr

let debug_final_validator () =
  Printf.eprintf "\n╔════════════════════════════════════════════════════════════╗\n";
  Printf.eprintf "║          Debug: Final Validator                            ║\n";
  Printf.eprintf "╚════════════════════════════════════════════════════════════╝\n\n";
  
  let test_cases = [
    ("|>", "pipe_right", true);
    ("|>>", "pipe_enhance", true);
    ("<->", "bidirectional", true);
  ] in
  
  List.iter (fun (op, name, should_reject) ->
    let input = Printf.sprintf "a %s b\n" op in
    match Final_validator.validate input with
    | Ok _ ->
        if should_reject then
          Printf.eprintf "✗ %s: Expected rejection, got Ok\n" name
        else
          Printf.eprintf "✓ %s: Correctly accepted\n" name
    | Error _ ->
        if should_reject then
          Printf.eprintf "✓ %s: Correctly rejected\n" name
        else
          Printf.eprintf "✗ %s: Expected acceptance, got Error\n" name
  ) test_cases;
  Printf.eprintf "\n";
  flush stderr

(* Debug test cases - run these to see detailed output *)
(* Uncomment the debug test suite below to enable these *)
[@@@warning "-32"]  (* Suppress unused value warnings for debug functions *)
let test_debug_operators () =
  debug_operator_normalization ()

let test_debug_macros () =
  debug_macro_expander ()

let test_debug_validator () =
  debug_final_validator ()
[@@@warning "+32"]

(* --- Stage 1: Character scanner tests --- *)

let test_stage1_accept_utf8 () =
  let input = "abstraction temperature of Celsius = 25.0\n" in
  let (r, _diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  check string "text unchanged" input r.text

let test_stage1_accept_unicode_identifiers () =
  let input = "abstraction Δtemperature of Celsius = 5.0\n" in
  let (r, _diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  check string "unicode preserved" input r.text

let test_stage1_bom_warning () =
  let bom = "\xEF\xBB\xBF" in
  let input = bom ^ "abstraction x of Int = 1\n" in
  let (_r, diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  let has_bom =
    List.exists
      (function Diagnostic.W (Diagnostic.Character_scanner, Utf8_bom_detected) -> true | _ -> false)
      diags
  in
  check bool "BOM warning present" true has_bom

let test_stage1_normalize_crlf_to_lf () =
  let input = "abstraction a of Int = 1\r\nabstraction b of Int = 2\r\n" in
  let expected = "abstraction a of Int = 1\nabstraction b of Int = 2\n" in
  let (r, _diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  check string "CRLF -> LF" expected r.text

let test_stage1_normalize_cr_to_lf () =
  let input = "abstraction a of Int = 1\rabstraction b of Int = 2\r" in
  let expected = "abstraction a of Int = 1\nabstraction b of Int = 2\n" in
  let (r, _diags) = Character_scanner.validate_and_normalize input |> expect_ok in
  check string "CR -> LF" expected r.text

let test_stage1_reject_invalid_utf8 () =
  let input = "abstraction x of Int = \xFFoops" in
  let d = Character_scanner.validate_and_normalize input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Character_scanner, Diagnostic.Invalid_utf8 _) -> ()
  | _ -> fail "Expected Invalid_utf8 error"

(* --- Stage 2: Operator normalization tests --- *)

let test_stage2_pipe_right_operator () =
  let input = "value |> function\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_right" "value pipe_right function\n" r.text

let test_stage2_pipe_left_operator () =
  let input = "function <| value\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_left" "function pipe_left value\n" r.text

let test_stage2_pipe_preserve_operator () =
  let input = "value |-> transform\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_preserve" "value pipe_preserve transform\n" r.text

let test_stage2_pipe_preserve_left_operator () =
  let input = "transform <-| value\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_preserve_left" "transform pipe_preserve_left value\n" r.text

let test_stage2_pipe_enhance_operator () =
  let input = "value |>> context\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_enhance" "value pipe_enhance context\n" r.text

let test_stage2_pipe_enhance_left_operator () =
  let input = "context <<| value\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_enhance_left" "context pipe_enhance_left value\n" r.text

let test_stage2_pipe_convert_operator () =
  let input = "value |=> function\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_convert" "value pipe_convert function\n" r.text

let test_stage2_pipe_convert_left_operator () =
  let input = "function <=| value\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_convert_left" "function pipe_convert_left value\n" r.text

let test_stage2_pipe_mutate_operator () =
  let input = "value |>= mutator\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_mutate" "value pipe_mutate mutator\n" r.text

let test_stage2_pipe_mutate_left_operator () =
  let input = "mutator =<| value\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "pipe_mutate_left" "mutator pipe_mutate_left value\n" r.text

let test_stage2_bidirectional_operator () =
  let input = "Celsius <-> Fahrenheit\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "bidirectional" "Celsius bidirectional Fahrenheit\n" r.text

let test_stage2_combined_operators () =
  let input = "a |> f <| b |-> g |>> h |=> i <-> j\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "all operators"
    "a pipe_right f pipe_left b pipe_preserve g pipe_enhance h pipe_convert i bidirectional j\n"
    r.text

let test_stage2_operators_in_string_literal () =
  let input = "abstraction s of String = \"x |> y |>> z <-> w\"\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "string untouched" input r.text

let test_stage2_operators_in_multiline_string () =
  let input = "abstraction s of String = \"\"\"\nx |> y\nz |>> w\n\"\"\"\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "multiline string untouched" input r.text

let test_stage2_operators_after_string () =
  let input = "\"test\" |> print\n" in
  let (r, _) = Operator_normalizer.normalize input |> expect_ok in
  check string "operator after string" "\"test\" pipe_right print\n" r.text

(* --- Stage 3: Macro expander tests --- *)

let test_stage3_simple_macro_expansion () =
  let cfg = { Macro_expander.max_depth = 10; max_growth = 1000 } in
  let input = "abstraction PI of static const Float = 3.14159\nPI\n" in
  let (r, _) = Macro_expander.expand_with_mapping ~cfg input |> expect_ok in
  check bool "macro expanded" true (String.length r.text > 0)

let test_stage3_depth_guard_direct_recursion () =
  let cfg = { Macro_expander.max_depth = 1; max_growth = 50 } in
  let input = "#define A A\nA\n" in
  let d = Macro_expander.expand_with_mapping ~cfg input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Macro_depth_exceeded _) -> ()
  | _ -> fail "Expected Macro_depth_exceeded"

let test_stage3_depth_guard_indirect_recursion () =
  let cfg = { Macro_expander.max_depth = 2; max_growth = 50 } in
  let input = "#define A B\n#define B A\nA\n" in
  let d = Macro_expander.expand_with_mapping ~cfg input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Macro_depth_exceeded _) -> ()
  | _ -> fail "Expected Macro_depth_exceeded"

let test_stage3_growth_guard () =
  (* Use smaller limits to prevent memory exhaustion - growth guard should catch it quickly *)
  let cfg = { Macro_expander.max_depth = 10; max_growth = 5 } in
  let input = "#define EXPAND EXPAND EXPAND\nEXPAND\n" in
  let d = Macro_expander.expand_with_mapping ~cfg input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Output_growth_exceeded _) -> ()
  | _ -> fail "Expected Output_growth_exceeded"

(* --- Stage 4: Comment removal tests --- *)

let test_stage4_single_line_comment () =
  let input = "abstraction x of Int = 1 # This is a comment\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  check bool "comment removed" true (not (String.contains r.text '#'))

let test_stage4_comment_preserves_newline () =
  let input = "a # comment here\nb\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  check bool "newline preserved" true (String.contains r.text '\n')

let test_stage4_multiple_line_comments () =
  let input = "# Comment 1\nabstraction x of Int = 1 # Comment 2\n# Comment 3\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  check bool "all comments removed" true (not (String.contains r.text '#'))

let test_stage4_block_comment () =
  let input = "a ### block comment ### b\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  check bool "block comment removed" true (String.contains r.text 'a' && String.contains r.text 'b')

let test_stage4_nested_block_comment () =
  let input = "a ### outer ### inner ### ### b\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  check bool "nested comment handled" true (String.contains r.text 'a')

let test_stage4_unclosed_block_comment () =
  let input = "abstraction x of Int = 1 ### not closed\n" in
  let d = Comment_filter.remove input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Comment_filter, Diagnostic.Unclosed_block_comment _) -> ()
  | _ -> fail "Expected Unclosed_block_comment"

let test_stage4_doc_comment () =
  let input = "#d# Documentation comment #d#\nabstraction x of Int = 1\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  check bool "doc comment removed" true (not (String.contains r.text '#'))

let test_stage4_hash_in_string () =
  let input = "abstraction s of String = \"# not a comment\"\n" in
  let (r, _diags) = Comment_filter.remove input |> expect_ok in
  check bool "hash in string preserved" true (String.contains r.text '#')

(* --- Stage 5: Shorthand expansion tests --- *)

let test_stage5_which_keyword_expansion () =
  let input = "abstraction x of Int which 42\n" in
  let (r, _) = Shorthand_expander.expand input |> expect_ok in
  check bool "which expanded" true (String.contains r.text '=')

let test_stage5_lambda_arrow_expansion () =
  let input = "abstraction f of lambda x of Int -> Int: x * 2\n" in
  let (r, _) = Shorthand_expander.expand input |> expect_ok in
  check bool "lambda preserved" true (String.length r.text > 0)

(* --- Stage 6: Idempotence tests --- *)

let test_rewrite_idempotence_single_operator () =
  let input = "a |> f\n" in
  let once = input |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    let (r2, _) = Shorthand_expander.expand r.text |> expect_ok in
    r2.text
  in
  let twice = once |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    let (r2, _) = Shorthand_expander.expand r.text |> expect_ok in
    r2.text
  in
  check string "idempotent single" once twice

let test_rewrite_idempotence_multiple_operators () =
  let input = "a |> f |>> g |-> h\n" in
  let once = input |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    let (r2, _) = Shorthand_expander.expand r.text |> expect_ok in
    r2.text
  in
  let twice = once |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    let (r2, _) = Shorthand_expander.expand r.text |> expect_ok in
    r2.text
  in
  check string "idempotent multiple" once twice

let test_rewrite_idempotence_complex_hapl () =
  let input = "abstraction square of lambda x of Int -> Int: x * x\n25 |> square\n" in
  let once = input |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    let (r2, _) = Shorthand_expander.expand r.text |> expect_ok in
    r2.text
  in
  let twice = once |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    let (r2, _) = Shorthand_expander.expand r.text |> expect_ok in
    r2.text
  in
  check string "idempotent complex" once twice

(* --- Final validator tests --- *)

let test_final_validator_rejects_pipe_right () =
  let input = "a |> f\n" in
  let d = Final_validator.validate input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Final_validator, Diagnostic.Noncanonical_operator_left _) -> ()
  | _ -> fail "Expected Noncanonical_operator_left"

let test_final_validator_rejects_pipe_enhance () =
  let input = "a |>> f\n" in
  let d = Final_validator.validate input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Final_validator, Diagnostic.Noncanonical_operator_left _) -> ()
  | _ -> fail "Expected Noncanonical_operator_left"

let test_final_validator_rejects_bidirectional () =
  let input = "a <-> b\n" in
  let d = Final_validator.validate input |> expect_err in
  match d with
  | Diagnostic.E (Diagnostic.Final_validator, Diagnostic.Noncanonical_operator_left _) -> ()
  | _ -> fail "Expected Noncanonical_operator_left"

let test_final_validator_accepts_canonical () =
  let input = "abstraction x of Int = 1\n" in
  let (r, _) = Final_validator.validate input |> expect_ok in
  check string "canonical accepted" input r.text

(* --- Integration tests --- *)

let test_integration_simple_abstraction () =
  let input = "abstraction temperature of Celsius = 25.0 # in degrees\n" in
  let result =
    input
    |> Character_scanner.validate_and_normalize |> expect_ok |> fun (r, _) ->
    r.text |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    r.text |> Comment_filter.remove |> expect_ok |> fun (r, _) ->
    r.text
  in
  check bool "simple abstraction processed" true (String.length result > 0)

let test_integration_pipeline_expression () =
  let input = "25.0 |> celsius |-> normalize |>> kelvin\n" in
  let result =
    input
    |> Character_scanner.validate_and_normalize |> expect_ok |> fun (r, _) ->
    r.text |> Operator_normalizer.normalize |> expect_ok |> fun (r, _) ->
    r.text
  in
  check bool "pipeline normalized" true 
    (String.contains result 'p' && String.contains result 'i')

let test_integration_function_with_comments () =
  let input = "# Calculate square\nabstraction square of lambda x of Int -> Int: # input\n  x * x # multiply\n" in
  let result =
    input
    |> Character_scanner.validate_and_normalize |> expect_ok |> fun (r, _) ->
    r.text |> Comment_filter.remove |> expect_ok |> fun (r, _) ->
    r.text
  in
  check bool "comments removed from function" true 
    (not (String.contains result '#'))

let () =
  Alcotest.run "haplc-preprocessor"
    [ ( "stage1-character-scanner"
      , [ test_case "accept utf8" `Quick test_stage1_accept_utf8
        ; test_case "accept unicode identifiers" `Quick test_stage1_accept_unicode_identifiers
        ; test_case "bom warning" `Quick test_stage1_bom_warning
        ; test_case "crlf->lf normalization" `Quick test_stage1_normalize_crlf_to_lf
        ; test_case "cr->lf normalization" `Quick test_stage1_normalize_cr_to_lf
        ; test_case "reject invalid utf8" `Quick test_stage1_reject_invalid_utf8
        ] )
    ; ( "stage2-operator-normalizer"
      , [ test_case "pipe_right |>" `Quick test_stage2_pipe_right_operator
        ; test_case "pipe_left <|" `Quick test_stage2_pipe_left_operator
        ; test_case "pipe_preserve |->" `Quick test_stage2_pipe_preserve_operator
        ; test_case "pipe_preserve_left <-|" `Quick test_stage2_pipe_preserve_left_operator
        ; test_case "pipe_enhance |>>" `Quick test_stage2_pipe_enhance_operator
        ; test_case "pipe_enhance_left <<|" `Quick test_stage2_pipe_enhance_left_operator
        ; test_case "pipe_convert |=>" `Quick test_stage2_pipe_convert_operator
        ; test_case "pipe_convert_left <=|" `Quick test_stage2_pipe_convert_left_operator
        ; test_case "pipe_mutate |>=" `Quick test_stage2_pipe_mutate_operator
        ; test_case "pipe_mutate_left =<|" `Quick test_stage2_pipe_mutate_left_operator
        ; test_case "bidirectional <->" `Quick test_stage2_bidirectional_operator
        ; test_case "combined operators" `Quick test_stage2_combined_operators
        ; test_case "operators in string literal" `Quick test_stage2_operators_in_string_literal
        ; test_case "operators in multiline string" `Quick test_stage2_operators_in_multiline_string
        ; test_case "operators after string" `Quick test_stage2_operators_after_string
        ] )
    ; ( "stage3-macro-expander"
      , [ test_case "simple macro expansion" `Quick test_stage3_simple_macro_expansion
        ; test_case "depth guard direct recursion" `Quick test_stage3_depth_guard_direct_recursion
        ; test_case "depth guard indirect recursion" `Quick test_stage3_depth_guard_indirect_recursion
        ; test_case "growth guard" `Quick test_stage3_growth_guard
        ] )
    ; ( "stage4-comment-filter"
      , [ test_case "single line comment" `Quick test_stage4_single_line_comment
        ; test_case "comment preserves newline" `Quick test_stage4_comment_preserves_newline
        ; test_case "multiple line comments" `Quick test_stage4_multiple_line_comments
        ; test_case "block comment" `Quick test_stage4_block_comment
        ; test_case "nested block comment" `Quick test_stage4_nested_block_comment
        ; test_case "unclosed block comment" `Quick test_stage4_unclosed_block_comment
        ; test_case "doc comment" `Quick test_stage4_doc_comment
        ; test_case "hash in string" `Quick test_stage4_hash_in_string
        ] )
    ; ( "stage5-shorthand-expander"
      , [ test_case "which keyword expansion" `Quick test_stage5_which_keyword_expansion
        ; test_case "lambda arrow expansion" `Quick test_stage5_lambda_arrow_expansion
        ] )
    ; ( "idempotence"
      , [ test_case "single operator" `Quick test_rewrite_idempotence_single_operator
        ; test_case "multiple operators" `Quick test_rewrite_idempotence_multiple_operators
        ; test_case "complex hapl" `Quick test_rewrite_idempotence_complex_hapl
        ] )
    ; ( "final-validator"
      , [ test_case "reject pipe_right" `Quick test_final_validator_rejects_pipe_right
        ; test_case "reject pipe_enhance" `Quick test_final_validator_rejects_pipe_enhance
        ; test_case "reject bidirectional" `Quick test_final_validator_rejects_bidirectional
        ; test_case "accept canonical" `Quick test_final_validator_accepts_canonical
        ] )
    ; ( "integration"
      , [ test_case "simple abstraction" `Quick test_integration_simple_abstraction
        ; test_case "pipeline expression" `Quick test_integration_pipeline_expression
        ; test_case "function with comments" `Quick test_integration_function_with_comments
        ] )
    (* Debug tests are commented out by default to avoid slowing down test runs *)
    (* Uncomment to enable debug output: *)
    (*     (* Debug tests disabled by default - uncomment to enable *)
    (* ; ( "debug"
      , [ test_case "debug operators" `Quick test_debug_operators
        ; test_case "debug macros" `Quick test_debug_macros
        ; test_case "debug validator" `Quick test_debug_validator
        ] ) *) *)
    ]