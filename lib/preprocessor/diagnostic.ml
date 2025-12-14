(* lib/preprocessor/diagnostic.ml *)

type position = { line : int; column : int }

type severity =
  | Warning
  | Error

type pass =
  | Character_scanner
  | Operator_normalizer
  | Macro_expander
  | Comment_filter
  | Shorthand_expander
  | Final_validator

type warning =
  | Utf8_bom_detected
  | Mixed_newlines of { crlf : int; lf : int; cr : int }
  | Unusual_whitespace of { pos : position; uchar : Uchar.t }

type error =
  (* Stage 1: Character scanning *)
  | Invalid_utf8 of string
  | Forbidden_control_char of { pos : position; uchar : Uchar.t }
  | Unexpected_surrogate of { pos : position; uchar : Uchar.t }

  (* Stage 3: Macros *)
  | Invalid_macro_directive of { pos : position; line : string }
  | Macro_depth_exceeded of { name : string; max_depth : int }
  | Output_growth_exceeded of { max_growth : int; input_len : int; output_len : int }

  (* Stage 4: Comments *)
  | Unclosed_block_comment of { kind : [ `Block | `Doc ]; pos : position }

  (* Stage 6: Shorthand *)
  | Invalid_shorthand of { pos : position; msg : string }

  (* Final validator *)
  | Not_nfc_normalized
  | Comment_delimiter_left of { pos : position; delim : string }
  | Macro_directive_left of { pos : position; delim : string }
  | Shorthand_left of { pos : position; token : string }
  | Noncanonical_operator_left of { pos : position; token : string }

type t =
  | W of pass * warning
  | E of pass * error

type 'a with_diags = ('a * t list, t) result

let pos ~line ~column = { line; column }

let warn (p : pass) (w : warning) : t = W (p, w)
let err (p : pass) (e : error) : t = E (p, e)

let severity = function
  | W _ -> Warning
  | E _ -> Error

let pass_of = function
  | W (p, _) -> p
  | E (p, _) -> p

