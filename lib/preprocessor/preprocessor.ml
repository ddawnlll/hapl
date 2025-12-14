
type position = { line : int; column : int }

type mapping_entry = {
  original_start : position;
  original_end   : position;
  pre_start      : position;
  pre_end        : position;
}

type preprocess_result = {
  code    : string;
  mapping : mapping_entry list;
}

let preprocess_raw_code (input_stream : string) : preprocess_result =
  (* 1. Character Scanner (raw text validator) *)
  let scanned = Character_scanner.validate_and_normalize input_stream in
  (* 2. Unicode / operator normalization *)
  let normalized = Operator_normalizer.normalize scanned in
  (* 3. Macro expansion *)
  let macro_expanded, macro_map =
    Macro_expander.expand_with_mapping normalized
  in
  (* 4. Comment removal + unclosed detection *)
  let uncommented, comment_map =
    Comment_filter.remove_with_mapping macro_expanded
  in
  (* 5. Shorthand expansion *)
  let expanded, shorthand_map =
    Shorthand_expander.expand_with_mapping uncommented
  in
  (* 6. Merge mapping tables *)
  let mapping =
    Mapping.merge [macro_map; comment_map; shorthand_map]
  in
  {
    code = expanded;
    mapping;
  }


