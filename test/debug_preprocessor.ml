(* Debug script to test preprocessor stages *)
open Haplc_preprocessor

let test_operator_normalization () =
  print_endline "=== Testing Operator Normalization ===\n";
  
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
          Printf.printf "✓ %s -> %s\n" op expected
        else
          Printf.printf "✗ %s: Expected '%s', got '%s'\n" op expected_output result
    | Error _ ->
        Printf.printf "✗ %s: Error during normalization\n" op
  ) test_cases;
  print_endline ""

let test_macro_expander () =
  print_endline "=== Testing Macro Expander ===\n";
  
  let cfg = { Macro_expander.max_depth = 1; max_growth = 50 } in
  
  (* Test 1: Direct recursion *)
  let input1 = "abstraction A of A\nA\n" in
  (match Macro_expander.expand_with_mapping ~cfg input1 with
   | Ok (r, _) -> Printf.printf "✗ Direct recursion: Expected error, got Ok with: %s\n" r.text
   | Error e -> 
       (match e with
        | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Macro_depth_exceeded _) ->
            Printf.printf "✓ Direct recursion: Correctly caught depth exceeded\n"
        | _ -> Printf.printf "✗ Direct recursion: Wrong error type\n"));
  
  (* Test 2: Indirect recursion *)
  let cfg2 = { Macro_expander.max_depth = 2; max_growth = 50 } in
  let input2 = "abstraction A of B\nabstraction B of A\nA\n" in
  (match Macro_expander.expand_with_mapping ~cfg:cfg2 input2 with
   | Ok (r, _) -> Printf.printf "✗ Indirect recursion: Expected error, got Ok with: %s\n" r.text
   | Error e ->
       (match e with
        | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Macro_depth_exceeded _) ->
            Printf.printf "✓ Indirect recursion: Correctly caught depth exceeded\n"
        | _ -> Printf.printf "✗ Indirect recursion: Wrong error type\n"));
  
  (* Test 3: Growth exceeded *)
  let cfg3 = { Macro_expander.max_depth = 100; max_growth = 10 } in
  let input3 = "abstraction EXPAND of EXPAND EXPAND\nEXPAND\n" in
  (match Macro_expander.expand_with_mapping ~cfg:cfg3 input3 with
   | Ok (r, _) -> Printf.printf "✗ Growth guard: Expected error, got Ok with: %s\n" r.text
   | Error e ->
       (match e with
        | Diagnostic.E (Diagnostic.Macro_expander, Diagnostic.Output_growth_exceeded _) ->
            Printf.printf "✓ Growth guard: Correctly caught growth exceeded\n"
        | _ -> Printf.printf "✗ Growth guard: Wrong error type\n"));
  
  print_endline ""

let test_shorthand_expander () =
  print_endline "=== Testing Shorthand Expander ===\n";
  
  let input = "abstraction x of Int which 42\n" in
  match Shorthand_expander.expand input with
  | Ok (r, _) ->
      if String.contains r.text '=' then
        Printf.printf "✓ 'which' keyword: Correctly expanded to '='\n"
      else
        Printf.printf "✗ 'which' keyword: Expected '=' in output, got: %s\n" r.text
  | Error _ ->
      Printf.printf "✗ 'which' keyword: Error during expansion\n";
  
  print_endline ""

let test_final_validator () =
  print_endline "=== Testing Final Validator ===\n";
  
  let test_cases = [
    ("|>", "pipe_right", true);
    ("|>>", "pipe_enhance", true);
    ("<->", "bidirectional", true);
    ("pipe_right", "canonical", false);
  ] in
  
  List.iter (fun (input, name, should_reject) ->
    let test_input = Printf.sprintf "a %s b\n" input in
    match Final_validator.validate test_input with
    | Ok _ ->
        if should_reject then
          Printf.printf "✗ %s: Expected rejection, got Ok\n" name
        else
          Printf.printf "✓ %s: Correctly accepted\n" name
    | Error _ ->
        if should_reject then
          Printf.printf "✓ %s: Correctly rejected\n" name
        else
          Printf.printf "✗ %s: Expected acceptance, got Error\n" name
  ) test_cases;
  
  print_endline ""

let () =
  print_endline "\n╔════════════════════════════════════════════════════════════╗";
  print_endline "║          HAPL Preprocessor Debug Analysis                 ║";
  print_endline "╚════════════════════════════════════════════════════════════╝\n";
  
  test_operator_normalization ();
  test_macro_expander ();
  test_shorthand_expander ();
  test_final_validator ();
  
  print_endline "╔════════════════════════════════════════════════════════════╗";
  print_endline "║                    Analysis Complete                       ║";
  print_endline "╚════════════════════════════════════════════════════════════╝\n"