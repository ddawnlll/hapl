(* lib/core/warnings.ml *)
(** HAPL Compiler Warning System *)

module Parsed = Haplc_parser.Ast

(* --------------------------------------------------------------------------- *)
(* Severity Levels                                                             *)
(* --------------------------------------------------------------------------- *)

type severity =
  | Critical  (** Likely runtime error or semantic violation *)
  | High      (** Significant issue, should be addressed *)
  | Medium    (** Potential problem, review recommended *)
  | Low       (** Style or optimization suggestion *)

let severity_to_string = function
  | Critical -> "critical"
  | High -> "high"
  | Medium -> "medium"
  | Low -> "low"

(* --------------------------------------------------------------------------- *)
(* Warning Codes                                                               *)
(* --------------------------------------------------------------------------- *)

(** Warning codes organized by category *)
type warning_code =
  (* Abstraction & Semantic Warnings: 100-119 *)
  | W100_UnusedAbstraction
  | W101_UnusedLambdaParam
  | W102_UnusedFunctionParam
  | W103_SemanticTypeMismatch
  | W104_LostAbstractionContext
  | W105_RedundantAbstractionCast
  | W106_UnusedBidirectionalTransform
  | W107_AbstractionShadow
  | W108_UnusedTypeDefinition
  | W109_UnusedFieldInType
  | W110_PartialAbstractionApplication
  
  (* Contract & Constraint Warnings: 120-139 *)
  | W120_TriviallyTrueConstraint
  | W121_UnreachablePostcondition
  | W122_MissingPrecondition
  | W123_UnusedConstraint
  | W124_OverlyRestrictiveConstraint
  
  (* Pattern Matching Warnings: 140-159 *)
  | W140_NonExhaustivePatternMatch
  | W141_UnreachablePattern
  | W142_RedundantPatternGuard
  | W143_UnusedMatchBinding
  | W144_OverlappingPatterns
  
  (* Mutation & State Warnings: 160-179 *)
  | W160_UnusedMutableBinding
  | W161_NeverMutatedVariable
  | W162_MutationWithoutEffect
  | W163_UnnecessaryRebinding
  
  (* Pipeline & Operator Warnings: 180-199 *)
  | W180_AmbiguousPipelineType
  | W181_UnnecessaryAutoConversion
  | W182_BrokenPipelineChain
  | W183_InefficientPipeline
  | W184_PrecedenceConfusion
  
  (* Import & Module Warnings: 200-219 *)
  | W200_UnusedImport
  | W201_RedundantImport
  | W202_WildcardImportShadow
  | W203_CircularDependency
  
  (* Performance & Optimization Warnings: 220-239 *)
  | W220_NonTailRecursive
  | W221_InfiniteLoopDetected
  | W222_DeadCodeAfterReturn
  | W223_ExpensiveComputationInLoop
  | W224_UnnecessaryAllocation
  
  (* Deprecation & Style Warnings: 240-259 *)
  | W240_DeprecatedFeature
  | W241_NonIdiomaticPattern
  | W242_VerboseTypeAnnotation
  | W243_MagicNumber
  
  (* Documentation Warnings: 260-279 *)
  | W260_MissingDocumentation
  | W261_IncompleteDocumentation
  | W262_OutdatedDocumentation

let code_number = function
  | W100_UnusedAbstraction -> 100
  | W101_UnusedLambdaParam -> 101
  | W102_UnusedFunctionParam -> 102
  | W103_SemanticTypeMismatch -> 103
  | W104_LostAbstractionContext -> 104
  | W105_RedundantAbstractionCast -> 105
  | W106_UnusedBidirectionalTransform -> 106
  | W107_AbstractionShadow -> 107
  | W108_UnusedTypeDefinition -> 108
  | W109_UnusedFieldInType -> 109
  | W110_PartialAbstractionApplication -> 110
  | W120_TriviallyTrueConstraint -> 120
  | W121_UnreachablePostcondition -> 121
  | W122_MissingPrecondition -> 122
  | W123_UnusedConstraint -> 123
  | W124_OverlyRestrictiveConstraint -> 124
  | W140_NonExhaustivePatternMatch -> 140
  | W141_UnreachablePattern -> 141
  | W142_RedundantPatternGuard -> 142
  | W143_UnusedMatchBinding -> 143
  | W144_OverlappingPatterns -> 144
  | W160_UnusedMutableBinding -> 160
  | W161_NeverMutatedVariable -> 161
  | W162_MutationWithoutEffect -> 162
  | W163_UnnecessaryRebinding -> 163
  | W180_AmbiguousPipelineType -> 180
  | W181_UnnecessaryAutoConversion -> 181
  | W182_BrokenPipelineChain -> 182
  | W183_InefficientPipeline -> 183
  | W184_PrecedenceConfusion -> 184
  | W200_UnusedImport -> 200
  | W201_RedundantImport -> 201
  | W202_WildcardImportShadow -> 202
  | W203_CircularDependency -> 203
  | W220_NonTailRecursive -> 220
  | W221_InfiniteLoopDetected -> 221
  | W222_DeadCodeAfterReturn -> 222
  | W223_ExpensiveComputationInLoop -> 223
  | W224_UnnecessaryAllocation -> 224
  | W240_DeprecatedFeature -> 240
  | W241_NonIdiomaticPattern -> 241
  | W242_VerboseTypeAnnotation -> 242
  | W243_MagicNumber -> 243
  | W260_MissingDocumentation -> 260
  | W261_IncompleteDocumentation -> 261
  | W262_OutdatedDocumentation -> 262

let code_to_string code = Printf.sprintf "W%d" (code_number code)

let code_severity = function
  (* Critical *)
  | W140_NonExhaustivePatternMatch -> Critical
  | W221_InfiniteLoopDetected -> Critical
  (* High *)
  | W103_SemanticTypeMismatch -> High
  | W121_UnreachablePostcondition -> High
  | W182_BrokenPipelineChain -> High
  | W203_CircularDependency -> High
  | W240_DeprecatedFeature -> High
  (* Medium *)
  | W100_UnusedAbstraction -> Medium
  | W104_LostAbstractionContext -> Medium
  | W106_UnusedBidirectionalTransform -> Medium
  | W107_AbstractionShadow -> Medium
  | W110_PartialAbstractionApplication -> Medium
  | W122_MissingPrecondition -> Medium
  | W124_OverlyRestrictiveConstraint -> Medium
  | W141_UnreachablePattern -> Medium
  | W144_OverlappingPatterns -> Medium
  | W160_UnusedMutableBinding -> Medium
  | W162_MutationWithoutEffect -> Medium
  | W180_AmbiguousPipelineType -> Medium
  | W184_PrecedenceConfusion -> Medium
  | W202_WildcardImportShadow -> Medium
  | W220_NonTailRecursive -> Medium
  | W222_DeadCodeAfterReturn -> Medium
  (* Low *)
  | W101_UnusedLambdaParam -> Low
  | W102_UnusedFunctionParam -> Low
  | W105_RedundantAbstractionCast -> Low
  | W108_UnusedTypeDefinition -> Low
  | W109_UnusedFieldInType -> Low
  | W120_TriviallyTrueConstraint -> Low
  | W123_UnusedConstraint -> Low
  | W142_RedundantPatternGuard -> Low
  | W143_UnusedMatchBinding -> Low
  | W161_NeverMutatedVariable -> Low
  | W163_UnnecessaryRebinding -> Low
  | W181_UnnecessaryAutoConversion -> Low
  | W183_InefficientPipeline -> Low
  | W200_UnusedImport -> Low
  | W201_RedundantImport -> Low
  | W223_ExpensiveComputationInLoop -> Low
  | W224_UnnecessaryAllocation -> Low
  | W241_NonIdiomaticPattern -> Low
  | W242_VerboseTypeAnnotation -> Low
  | W243_MagicNumber -> Low
  | W260_MissingDocumentation -> Low
  | W261_IncompleteDocumentation -> Low
  | W262_OutdatedDocumentation -> Low

(* --------------------------------------------------------------------------- *)
(* Warning Structure                                                           *)
(* --------------------------------------------------------------------------- *)

type loc = {
  file: string;
  line: int;
  column: int;
}

let dummy_loc = { file = "<unknown>"; line = 0; column = 0 }

let loc_of_core_loc (loc : Core.loc) : loc =
  { file = Option.value loc.source_file ~default:"<unknown>"; 
    line = loc.start_line; 
    column = loc.start_col }

type warning = {
  code: warning_code;
  loc: loc;
  message: string;
  name: string option;  (** Name of the problematic item, if applicable *)
  help: string option;
}

(* --------------------------------------------------------------------------- *)
(* Warning Creation Helpers                                                    *)
(* --------------------------------------------------------------------------- *)

let make_warning ?(help=None) ?(name=None) code loc message =
  { code; loc; message; name; help }

let unused_abstraction ~loc name =
  make_warning W100_UnusedAbstraction loc
    (Printf.sprintf "abstraction '%s' is declared but never used" name)
    ~name:(Some name)
    ~help:(Some "remove unused abstraction or prefix with underscore")

let unused_lambda_param ~loc name =
  make_warning W101_UnusedLambdaParam loc
    (Printf.sprintf "lambda parameter '%s' is never used" name)
    ~name:(Some name)
    ~help:(Some ("prefix with underscore to silence: _" ^ name))

let unused_function_param ~loc name =
  make_warning W102_UnusedFunctionParam loc
    (Printf.sprintf "function parameter '%s' is never used" name)
    ~name:(Some name)
    ~help:(Some ("prefix with underscore to silence: _" ^ name))

let never_mutated ~loc name =
  make_warning W161_NeverMutatedVariable loc
    (Printf.sprintf "variable '%s' is never mutated" name)
    ~name:(Some name)
    ~help:(Some "consider making it immutable")

let unused_import ~loc module_name =
  make_warning W200_UnusedImport loc
    (Printf.sprintf "import '%s' is never used" module_name)
    ~name:(Some module_name)
    ~help:(Some "remove unused import")

let dead_code_after_return ~loc =
  make_warning W222_DeadCodeAfterReturn loc
    "unreachable code after return statement"
    ~help:(Some "remove dead code")

let abstraction_shadow ~loc name =
  make_warning W107_AbstractionShadow loc
    (Printf.sprintf "abstraction '%s' shadows a previous definition" name)
    ~name:(Some name)
    ~help:(Some "use a different name to avoid confusion")

(* --------------------------------------------------------------------------- *)
(* Formatting                                                                  *)
(* --------------------------------------------------------------------------- *)

(* ANSI colors *)
let yellow s = "\027[33m" ^ s ^ "\027[0m"
let bold s = "\027[1m" ^ s ^ "\027[0m"
let cyan s = "\027[36m" ^ s ^ "\027[0m"

let format_warning w =
  let severity = code_severity w.code in
  let code_str = code_to_string w.code in
  let loc_str = 
    if w.loc.line > 0 then
      Printf.sprintf "%s:%d:%d" w.loc.file w.loc.line w.loc.column
    else
      w.loc.file
  in
  let buf = Buffer.create 128 in
  
  (* Header: warning[W100]: message *)
  Buffer.add_string buf (yellow (Printf.sprintf "warning[%s]" code_str));
  Buffer.add_string buf (Printf.sprintf ": %s\n" w.message);
  
  (* Location *)
  Buffer.add_string buf (cyan "  --> ");
  Buffer.add_string buf loc_str;
  Buffer.add_char buf '\n';
  
  (* Severity indicator *)
  Buffer.add_string buf (cyan "   = ");
  Buffer.add_string buf (bold "severity: ");
  Buffer.add_string buf (severity_to_string severity);
  Buffer.add_char buf '\n';
  
  (* Help message *)
  begin match w.help with
  | Some help ->
      Buffer.add_string buf (cyan "   = ");
      Buffer.add_string buf (bold "help: ");
      Buffer.add_string buf help;
      Buffer.add_char buf '\n'
  | None -> ()
  end;
  
  Buffer.contents buf

let print_warning w =
  prerr_string (format_warning w)

(* --------------------------------------------------------------------------- *)
(* Warning Collection                                                          *)
(* --------------------------------------------------------------------------- *)

type warning_collector = {
  mutable warnings: warning list;
}

let create_collector () = { warnings = [] }

let add_warning collector w =
  collector.warnings <- w :: collector.warnings

let get_warnings collector =
  List.rev collector.warnings

let warning_count collector =
  List.length collector.warnings

let has_warnings collector =
  collector.warnings <> []
