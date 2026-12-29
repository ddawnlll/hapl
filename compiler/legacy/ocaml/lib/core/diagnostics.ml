(* lib/core/diagnostics.ml *)
(** Diagnostic Output Engine for HAPL
    
    Pretty-prints type errors with source context,
    suggestions, and actionable fix hints.
*)

module Ty = Sem_ty

(* ─────────────────────────────────────────────────────────────────────────── *)
(* ANSI Colors                                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let use_colors = ref true

let red s = if !use_colors then "\027[31m" ^ s ^ "\027[0m" else s
let yellow s = if !use_colors then "\027[33m" ^ s ^ "\027[0m" else s
let blue s = if !use_colors then "\027[34m" ^ s ^ "\027[0m" else s
let cyan s = if !use_colors then "\027[36m" ^ s ^ "\027[0m" else s
let bold s = if !use_colors then "\027[1m" ^ s ^ "\027[0m" else s
let dim s = if !use_colors then "\027[2m" ^ s ^ "\027[0m" else s

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Source Context                                                               *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Read lines from a file *)
let read_source_lines (filename : string) : string array option =
  try
    let ic = open_in filename in
    let lines = ref [] in
    begin try
      while true do
        lines := input_line ic :: !lines
      done
    with End_of_file -> ()
    end;
    close_in ic;
    Some (Array.of_list (List.rev !lines))
  with _ -> None

(** Get a specific line from source (1-indexed) *)
let get_source_line (lines : string array) (line_num : int) : string option =
  if line_num >= 1 && line_num <= Array.length lines then
    Some lines.(line_num - 1)
  else
    None

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Error Formatting                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Format location *)
let format_loc (loc : Core.loc) : string =
  let file = match loc.source_file with Some f -> f | None -> "<unknown>" in
  Printf.sprintf "%s:%d:%d" file loc.start_line loc.start_col

(** Format a type for display *)
let format_type (ty : Ty.t) : string =
  cyan (Ty.pp ty)

(** Format a fix suggestion *)
let format_suggestion (sug : Typecheck.fix_suggestion) : string =
  match sug with
  | Typecheck.SuggestChangeType (what, ty) ->
      Printf.sprintf "change %s to type %s" what (format_type ty)
  | Typecheck.SuggestAddCast ty ->
      Printf.sprintf "add explicit cast: %s" (cyan (Printf.sprintf ">> %s" (Ty.pp ty)))
  | Typecheck.SuggestUseIntCast ->
      "use integer cast operator " ^ cyan ">> Usize" ^ " for signed→unsigned conversion"
  | Typecheck.SuggestCheckPointer ->
      "ensure pointer types match"

(** Format a type error with full context *)
let format_error ?(source_lines : string array option) (err : Typecheck.type_error) : string =
  let buf = Buffer.create 256 in
  
  (* Header: error[CODE]: message *)
  Buffer.add_string buf (red (bold (Printf.sprintf "error[%s]" err.error_code)));
  Buffer.add_string buf ": ";
  Buffer.add_string buf (bold err.message);
  Buffer.add_char buf '\n';
  
  (* Location *)
  Buffer.add_string buf (blue "  --> ");
  Buffer.add_string buf (format_loc err.loc);
  Buffer.add_char buf '\n';
  
  (* Source context if available *)
  begin match source_lines with
  | Some lines ->
      begin match get_source_line lines err.loc.start_line with
      | Some source_line ->
          let line_num_str = Printf.sprintf "%4d" err.loc.start_line in
          Buffer.add_string buf (blue "   |");
          Buffer.add_char buf '\n';
          Buffer.add_string buf (blue (line_num_str ^ " | "));
          Buffer.add_string buf source_line;
          Buffer.add_char buf '\n';
          (* Underline the problematic position *)
          Buffer.add_string buf (blue "   | ");
          Buffer.add_string buf (String.make (max 0 (err.loc.start_col - 1)) ' ');
          Buffer.add_string buf (red "^");
          Buffer.add_char buf '\n'
      | None -> ()
      end
  | None -> ()
  end;
  
  (* Expected/Found *)
  begin match (err.expected, err.found) with
  | (Some exp, Some fnd) ->
      Buffer.add_string buf (blue "   |");
      Buffer.add_char buf '\n';
      Buffer.add_string buf (blue "   = ");
      Buffer.add_string buf (dim "note: ");
      Buffer.add_string buf "expected ";
      Buffer.add_string buf (format_type exp);
      Buffer.add_string buf ", found ";
      Buffer.add_string buf (format_type fnd);
      Buffer.add_char buf '\n'
  | _ -> ()
  end;
  
  (* Suggestions *)
  if err.suggestions <> [] then begin
    Buffer.add_char buf '\n';
    List.iter (fun sug ->
      Buffer.add_string buf (cyan "   tip: ");
      Buffer.add_string buf (format_suggestion sug);
      Buffer.add_char buf '\n'
    ) err.suggestions
  end;
  
  Buffer.contents buf

(** Format a warning *)
let format_warning ?(source_lines : string array option) (warn : Typecheck.type_error) : string =
  let buf = Buffer.create 256 in
  
  (* Header: warning[CODE]: message *)
  Buffer.add_string buf (yellow (bold (Printf.sprintf "warning[%s]" warn.error_code)));
  Buffer.add_string buf ": ";
  Buffer.add_string buf warn.message;
  Buffer.add_char buf '\n';
  
  (* Location *)
  Buffer.add_string buf (blue "  --> ");
  Buffer.add_string buf (format_loc warn.loc);
  Buffer.add_char buf '\n';
  
  (* Source context if available *)
  begin match source_lines with
  | Some lines ->
      begin match get_source_line lines warn.loc.start_line with
      | Some source_line ->
          let line_num_str = Printf.sprintf "%4d" warn.loc.start_line in
          Buffer.add_string buf (blue (line_num_str ^ " | "));
          Buffer.add_string buf source_line;
          Buffer.add_char buf '\n'
      | None -> ()
      end
  | None -> ()
  end;
  
  Buffer.contents buf

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Result Formatting                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Format all results for a file *)
let format_results ?(filename : string option) (result : Typecheck.check_result) : string =
  let source_lines = match filename with
    | Some f -> read_source_lines f
    | None -> None
  in
  let buf = Buffer.create 1024 in
  
  (* Errors first *)
  List.iter (fun err ->
    Buffer.add_string buf (format_error ?source_lines err);
    Buffer.add_char buf '\n'
  ) (List.rev result.errors);
  
  (* Then warnings *)
  List.iter (fun warn ->
    Buffer.add_string buf (format_warning ?source_lines warn);
    Buffer.add_char buf '\n'
  ) (List.rev result.warnings);
  
  (* Summary *)
  let n_errors = List.length result.errors in
  let n_warnings = List.length result.warnings in
  if n_errors > 0 || n_warnings > 0 then begin
    Buffer.add_string buf (bold (Printf.sprintf "Type check: %d error(s), %d warning(s)\n" n_errors n_warnings))
  end;
  
  Buffer.contents buf

(** Print results to stderr *)
let print_results ?(filename : string option) (result : Typecheck.check_result) : unit =
  let output = format_results ?filename result in
  if output <> "" then
    Printf.eprintf "%s" output

(** Check if there are any errors *)
let has_errors (result : Typecheck.check_result) : bool =
  result.errors <> []
