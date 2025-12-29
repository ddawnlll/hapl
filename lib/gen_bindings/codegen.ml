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
