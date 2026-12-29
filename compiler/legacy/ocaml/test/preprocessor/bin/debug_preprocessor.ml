(* test/debug_preprocessor.ml *)

module Character_scanner = Haplc_preprocessor.Character_scanner
module Operator_normalizer = Haplc_preprocessor.Operator_normalizer
module Comment_filter = Haplc_preprocessor.Comment_filter
module Shorthand_expander = Haplc_preprocessor.Shorthand_expander
module Final_validator = Haplc_preprocessor.Final_validator
module Diagnostic = Haplc_preprocessor.Diagnostic

let print_result name = function
  | Ok (result, diags) ->
      Printf.printf "✓ %s passed\n" name;
      if List.length diags > 0 then
        Printf.printf "  Warnings: %d\n" (List.length diags);
      result
  | Error diag ->
      Printf.printf "✗ %s failed\n" name;
      let pass_name = match Diagnostic.pass_of diag with
        | Diagnostic.Character_scanner -> "Character_scanner"
        | Diagnostic.Operator_normalizer -> "Operator_normalizer"
        | Diagnostic.Macro_expander -> "Macro_expander"
        | Diagnostic.Comment_filter -> "Comment_filter"
        | Diagnostic.Shorthand_expander -> "Shorthand_expander"
        | Diagnostic.Final_validator -> "Final_validator"
      in
      Printf.printf "  Pass: %s\n" pass_name;
      exit 1

let run_pipeline input =
  Printf.printf "\n=== Running Preprocessor Pipeline ===\n";
  Printf.printf "Input:\n%s\n\n" input;
  
  Printf.printf "Stage 1: Character Scanner\n";
  let stage1 = Character_scanner.validate_and_normalize input in
  let result1 = print_result "Stage 1" stage1 in
  
  Printf.printf "\nStage 2: Operator Normalizer\n";
  let stage2 = Operator_normalizer.normalize result1.text in
  let result2 = print_result "Stage 2" stage2 in
  
  Printf.printf "\nStage 4: Comment Filter\n";
  let stage4 = Comment_filter.remove result2.text in
  let result4 = print_result "Stage 4" stage4 in
  
  Printf.printf "\nStage 5: Shorthand Expander\n";
  let stage5 = Shorthand_expander.expand result4.text in
  let result5 = print_result "Stage 5" stage5 in
  
  Printf.printf "\nStage 6: Final Validator\n";
  let stage6 = Final_validator.validate result5.text in
  let result6 = print_result "Stage 6" stage6 in
  
  Printf.printf "\n=== Pipeline Complete ===\n";
  Printf.printf "Final output:\n%s\n" result6.text

let test_cases = [
  ("Simple abstraction with comment",
   "abstraction temperature of Celsius = 25.0 # in degrees\n");
  
  ("Pipeline with multiple operators",
   "25.0 |> celsius |-> normalize |>> kelvin\n");
  
  ("Function with block comment",
   "abstraction square of lambda x of Int -> Int:\n  ### Calculate square ### x * x\n");
  
  ("All operators",
   "a |> b <| c |-> d <-| e |>> f <<| g |=> h <=| i |>= j =<| k <-> l\n");
  
  ("Complex HAPL code",
   "abstraction convert of lambda temp of Celsius -> Fahrenheit:\n  temp |> celsius_to_kelvin |-> kelvin_to_fahrenheit\n");
]

let () =
  Printf.printf "HAPL Preprocessor Debug Tool\n";
  Printf.printf "=============================\n";
  
  List.iteri (fun i (name, input) ->
    Printf.printf "\n\n### Test Case %d: %s ###\n" (i + 1) name;
    try
      run_pipeline input
    with e ->
      Printf.printf "\n✗ Unexpected exception: %s\n" (Printexc.to_string e);
      exit 1
  ) test_cases;
  
  Printf.printf "\n\n✓ All test cases completed successfully!\n"