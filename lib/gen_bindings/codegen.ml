(* lib/gen_bindings/codegen.ml *)
(** Generate OCaml binding code from parsed JSON *)

open Json_parser

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Name Conversion                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Convert zig_path to hapl_name
    std.time.Instant.now -> instant_now
    std.time.epoch.isLeapYear -> epoch_is_leap_year
*)
let zig_path_to_hapl_name zig_path =
  let parts = String.split_on_char '.' zig_path in
  (* Skip "std" and module name, keep rest *)
  let relevant = match parts with
    | "std" :: _module :: rest -> rest
    | _ -> parts
  in
  (* Convert CamelCase to snake_case and join with underscore *)
  let to_snake_case s =
    let buf = Buffer.create (String.length s * 2) in
    String.iteri (fun i c ->
      if Char.uppercase_ascii c = c && c <> '_' && i > 0 then begin
        Buffer.add_char buf '_';
        Buffer.add_char buf (Char.lowercase_ascii c)
      end else
        Buffer.add_char buf (Char.lowercase_ascii c)
    ) s;
    Buffer.contents buf
  in
  relevant
  |> List.map to_snake_case
  |> String.concat "_"

(** Convert Zig type string to ty_ident call *)
let type_to_ml_expr type_str =
  match type_str with
  | "void" -> "ty_unit"
  | t -> Printf.sprintf "(ty_ident \"%s\")" t

(** Escape OCaml string *)
let escape_string s =
  String.concat "" (List.map (fun c ->
    match c with
    | '"' -> "\\\""
    | '\\' -> "\\\\"
    | '\n' -> "\\n"
    | c -> String.make 1 c
  ) (List.of_seq (String.to_seq s)))

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Code Generation                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Generate a single mk_binding call *)
let gen_binding binding =
  let hapl_name = zig_path_to_hapl_name binding.zig_path in
  let params_str = 
    if binding.params = [] then
      "[]"
    else
      let param_strs = List.map (fun p ->
        let ty = match p.param_type with
          | Some t -> Printf.sprintf "(ty_ident \"%s\")" t
          | None -> "(ty_ident \"anytype\")"
        in
        Printf.sprintf "mk_param \"%s\" %s" p.name ty
      ) binding.params in
      "[\n        " ^ String.concat ";\n        " param_strs ^ ";\n      ]"
  in
  let return_ty = type_to_ml_expr binding.return_type in
  let doc_str = match binding.doc with
    | Some d -> Printf.sprintf "(Some \"%s\")" (escape_string d)
    | None -> "None"
  in
  Printf.sprintf {|    mk_binding
      ~hapl_name:"%s"
      ~zig_path:"%s"
      ~params:%s
      ~return_type:%s
      ~doc:%s
      ();|}
    hapl_name
    binding.zig_path
    params_str
    return_ty
    doc_str

(** Generate full module file content *)
let gen_module_file module_name bindings =
  let std_module = "std." ^ module_name in
  let bindings_code = 
    bindings
    |> List.map gen_binding
    |> String.concat "\n\n"
  in
  Printf.sprintf {|(* lib/bindings/gen/gen_std_%s.ml *)
(** Generated Zig %s module bindings for HAPL
    
    Auto-generated from scraped Zig stdlib documentation.
    Based on: https://ziglang.org/documentation/master/std/#%s
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_unit = mk_ty Core.TyUnit
let ty_ident name = mk_ty (Core.TyIdent name)

let mk_param name ty = Binding.{
  bp_name = name;
  bp_type = ty;
  bp_is_comptime = false;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* %s Bindings                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
%s
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
|}
    module_name
    std_module
    std_module
    std_module
    bindings_code

(** Generate and write a module file *)
let generate_module_file ~output_dir ~module_name bindings =
  let content = gen_module_file module_name bindings in
  let filename = Printf.sprintf "%s/gen_std_%s.ml" output_dir module_name in
  let oc = open_out filename in
  output_string oc content;
  close_out oc;
  filename

(* ─────────────────────────────────────────────────────────────────────────── *)
(* HAPL Stdlib Generation                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Convert Zig type string to HAPL type *)
let zig_type_to_hapl type_str =
  match type_str with
  | "void" -> "Void"
  | "bool" -> "Bool"
  | "u4" | "u5" | "u6" | "u8" | "u9" | "u16" | "u32" | "u64" | "usize" -> "UInt"
  | "i8" | "i16" | "i32" | "i64" | "isize" -> "Int"
  | "f32" | "f64" -> "Float"
  (* Error unions, complex types -> Any for flexibility *)
  | t when String.length t > 0 && t.[0] = '*' -> "Any"  (* pointers *)
  | t when String.contains t '!' -> "Any"  (* error unions *)
  | _ -> "Any"  (* struct types, enums, etc. *)

(** Generate a single HAPL external abstraction *)
let gen_hapl_binding binding =
  let hapl_name = zig_path_to_hapl_name binding.zig_path in
  let params_str =
    if binding.params = [] then
      ""
    else
      let param_strs = List.map (fun p ->
        let ty = match p.param_type with
          | Some t -> zig_type_to_hapl t
          | None -> "Any"
        in
        Printf.sprintf "%s of %s" p.name ty
      ) binding.params in
      String.concat ", " param_strs
  in
  let return_ty = zig_type_to_hapl binding.return_type in
  let doc_comment = match binding.doc with
    | Some d -> 
        let truncated = if String.length d > 80 
          then String.sub d 0 77 ^ "..." 
          else d in
        Printf.sprintf "# %s\n" truncated
    | None -> ""
  in
  let sig_str = 
    if binding.params = [] && return_ty = "Void" then
      "function()"
    else if binding.params = [] then
      Printf.sprintf "function() -> %s" return_ty
    else if return_ty = "Void" then
      Printf.sprintf "function(%s)" params_str
    else
      Printf.sprintf "function(%s) -> %s" params_str return_ty
  in
  Printf.sprintf "%spub external \"%s\" abstraction %s of %s"
    doc_comment
    binding.zig_path
    hapl_name
    sig_str

(** Generate full HAPL stdlib file content *)
let gen_hapl_file module_name bindings =
  let std_module = "std." ^ module_name in
  let header = Printf.sprintf {|#
# Auto-generated HAPL standard library bindings for %s
#
# Generated from Zig stdlib documentation.
# Do not edit manually - regenerate with: make gen-stdlib-%s
#

|} std_module module_name in
  
  let extra_content = 
    if module_name = "time" then
      {|
pub external "std.time.ns_per_us" abstraction ns_per_us of static const UInt
pub external "std.time.ns_per_ms" abstraction ns_per_ms of static const UInt
pub external "std.time.ns_per_s" abstraction ns_per_s of static const UInt
pub external "std.time.ns_per_min" abstraction ns_per_min of static const UInt
pub external "std.time.ns_per_hour" abstraction ns_per_hour of static const UInt
pub external "std.time.ns_per_day" abstraction ns_per_day of static const UInt
pub external "std.time.ns_per_week" abstraction ns_per_week of static const UInt
pub external "std.time.us_per_ms" abstraction us_per_ms of static const UInt
pub external "std.time.us_per_s" abstraction us_per_s of static const UInt
pub external "std.time.us_per_min" abstraction us_per_min of static const UInt
pub external "std.time.us_per_hour" abstraction us_per_hour of static const UInt
pub external "std.time.us_per_day" abstraction us_per_day of static const UInt
pub external "std.time.us_per_week" abstraction us_per_week of static const UInt
pub external "std.time.ms_per_s" abstraction ms_per_s of static const UInt
pub external "std.time.ms_per_min" abstraction ms_per_min of static const UInt
pub external "std.time.ms_per_hour" abstraction ms_per_hour of static const UInt
pub external "std.time.ms_per_day" abstraction ms_per_day of static const UInt
pub external "std.time.ms_per_week" abstraction ms_per_week of static const UInt
pub external "std.time.s_per_min" abstraction s_per_min of static const UInt
pub external "std.time.s_per_hour" abstraction s_per_hour of static const UInt
pub external "std.time.s_per_day" abstraction s_per_day of static const UInt
pub external "std.time.s_per_week" abstraction s_per_week of static const UInt
pub external "std.time.milliTimestamp" abstraction milli_timestamp of function() -> Int
pub external "std.time.microTimestamp" abstraction micro_timestamp of function() -> Int
pub external "std.time.nanoTimestamp" abstraction nano_timestamp of function() -> Int
pub external "std.time.sleep" abstraction sleep of function(nanoseconds of UInt)

|}
    else ""
  in

  let bindings_code =
    bindings
    |> List.map gen_hapl_binding
    |> String.concat "\n\n"
  in
  header ^ extra_content ^ bindings_code ^ "\n"

(** Generate and write a HAPL stdlib file *)
let generate_hapl_stdlib_file ~output_dir ~module_name bindings =
  let content = gen_hapl_file module_name bindings in
  let filename = Printf.sprintf "%s/%s.hapl" output_dir module_name in
  let oc = open_out filename in
  output_string oc content;
  close_out oc;
  filename

