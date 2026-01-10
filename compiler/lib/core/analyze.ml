(* lib/core/analyze.ml *)
(** Main Semantic Analysis Pass for HAPL *)

module Ty = Sem_ty
module Ctx = Sem_ty.Context

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Analysis Result                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Complete result of semantic analysis *)
type analysis_result = {
  context : Ctx.t;                              (** Final type context *)
  validation_errors : Validate.validation_error list;
  validation_warnings : Validate.validation_warning list;
  type_check_result : Typecheck.check_result;   (** Type compatibility checks *)
  contract_summary : Contract.analysis_summary;
  contract_details : Contract.program_contracts;
}

(** Check if analysis succeeded without errors *)
let is_success result = 
  result.validation_errors = [] &&
  result.type_check_result.errors = [] &&
  result.contract_summary.invalid = 0

(** Check if analysis has any issues (errors or warnings) *)
let has_issues result =
  result.validation_errors <> [] ||
  result.validation_warnings <> [] ||
  result.type_check_result.errors <> [] ||
  result.type_check_result.warnings <> [] ||
  result.contract_summary.invalid > 0

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Main Analysis Entry Point                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Run complete semantic analysis on a Core program *)
let analyze (prog : Core.program) : analysis_result =
  (* Step 1: Type inference - build the context *)
  let ctx = Infer.infer_program prog in
  
  (* Step 2: Create a type lookup function for validation *)
  let type_of expr = Infer.annotate_expr ctx expr in
  
  (* Step 3: Abstraction validation *)
  let validation = Validate.validate_program ctx type_of prog in
  
  (* Step 4: Type compatibility checking *)
  let type_checks = Typecheck.check_program ctx prog in
  
  (* Step 5: Contract analysis *)
  let contracts = Contract.analyze_program_contracts ctx prog in
  
  {
    context = ctx;
    validation_errors = validation.errors;
    validation_warnings = validation.warnings;
    type_check_result = type_checks;
    contract_summary = contracts.summary;
    contract_details = contracts;
  }

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Dumping                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Dump types for all top-level items *)
let dump_types result prog =
  Printf.printf "=== Inferred Types ===\n";
  List.iter (fun item ->
    match item with
    | Core.TopAbstraction (_, ad) ->
        let name = ad.abst_name in
        begin match Ctx.lookup name result.context with
        | Some ty -> Printf.printf "abstraction %s : %s\n" name (Ty.pp_detailed ty)
        | None -> Printf.printf "abstraction %s : <unbound>\n" name
        end
    
    | Core.TopType (_, td) ->
        let name = td.td_name in
        begin match Ctx.expand_type name result.context with
        | Some ty -> Printf.printf "type %s = %s\n" name (Ty.pp ty)
        | None -> Printf.printf "type %s = <undefined>\n" name
        end
    
    | Core.TopBind binding ->
        begin match binding.bind_pattern.value with
        | Core.PatIdent name ->
            begin match Ctx.lookup name result.context with
            | Some ty -> Printf.printf "bind %s : %s\n" name (Ty.pp ty)
            | None -> Printf.printf "bind %s : <unbound>\n" name
            end
        | _ -> ()
        end
    
    | Core.TopStmt { value = Core.SBind binding; _ } ->
        begin match binding.bind_pattern.value with
        | Core.PatIdent name ->
            begin match Ctx.lookup name result.context with
            | Some ty -> Printf.printf "let %s : %s\n" name (Ty.pp ty)
            | None -> Printf.printf "let %s : <unbound>\n" name
            end
        | _ -> ()
        end
    
    | _ -> ()
  ) prog;
  Printf.printf "\n"

(** Dump abstraction registry *)
let dump_abstractions result =
  Printf.printf "=== Abstractions ===\n";
  List.iter (fun (entry : Ty.AbstRegistry.entry) ->
    Printf.printf "%s<%s>" entry.name (Ty.pp entry.underlying);
    if entry.transforms <> [] then begin
      Printf.printf " transforms: [";
      List.iter (fun (target, _) -> Printf.printf "%s " target) entry.transforms;
      Printf.printf "]"
    end;
    Printf.printf "\n"
  ) result.context.abstractions;
  Printf.printf "\n"

(** Dump validation results *)
let dump_validation result =
  if result.validation_errors <> [] then begin
    Printf.printf "=== Validation Errors ===\n";
    List.iter (fun err ->
      Printf.printf "  %s\n" (Validate.pp_error err)
    ) result.validation_errors;
    Printf.printf "\n"
  end;
  if result.validation_warnings <> [] then begin
    Printf.printf "=== Validation Warnings ===\n";
    List.iter (fun warn ->
      let (code, msg) = Validate.pp_warning warn in
      Printf.printf "  [%s] %s\n" code msg
    ) result.validation_warnings;
    Printf.printf "\n"
  end

(** Dump contract analysis *)
let dump_contracts result =
  if result.contract_summary.total_contracts > 0 then begin
    Printf.printf "=== Contract Analysis ===\n";
    Printf.printf "%s\n\n" (Contract.pp_program_contracts result.contract_details)
  end

(** Dump all semantic analysis information *)
let dump_all result prog =
  dump_types result prog;
  dump_abstractions result;
  dump_validation result;
  dump_contracts result

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Error Reporting                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Report all errors to stderr *)
let report_errors result =
  List.iter (fun err ->
    Printf.eprintf "Error: %s\n" (Validate.pp_error err)
  ) result.validation_errors;
  List.iter (fun warn ->
    let (code, msg) = Validate.pp_warning warn in
    Printf.eprintf "Warning [%s]: %s\n" code msg
  ) result.validation_warnings

(** Get error count *)
let error_count result = 
  List.length result.validation_errors + 
  List.length result.type_check_result.errors +
  result.contract_summary.invalid

(** Get warning count *)
let warning_count result =
  List.length result.validation_warnings +
  List.length result.type_check_result.warnings

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Summary                                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Print analysis summary *)
let print_summary result =
  let errors = error_count result in
  let warnings = warning_count result in
  if errors > 0 then
    Printf.eprintf "Analysis: %d error(s), %d warning(s)\n" errors warnings
  else if warnings > 0 then
    Printf.eprintf "Analysis: %d warning(s)\n" warnings
  else
    Printf.eprintf "Analysis: OK\n"
