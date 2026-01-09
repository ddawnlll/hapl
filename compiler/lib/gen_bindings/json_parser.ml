(* lib/gen_bindings/json_parser.ml *)
(** Parse scraped Zig stdlib JSON into internal types *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* JSON Binding Types                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type json_param = {
  name: string;
  param_type: string option;
}

type json_binding = {
  zig_path: string;
  params: json_param list;
  return_type: string;
  doc: string option;
}

type json_module = {
  module_name: string;
  bindings: json_binding list;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* JSON Parsing                                                                *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let parse_param json =
  let open Yojson.Basic.Util in
  {
    name = json |> member "name" |> to_string;
    param_type = json |> member "type" |> to_string_option;
  }

let parse_binding json =
  let open Yojson.Basic.Util in
  {
    zig_path = json |> member "zig_path" |> to_string;
    params = json |> member "params" |> to_list |> List.map parse_param;
    return_type = json |> member "return_type" |> to_string;
    doc = json |> member "doc" |> to_string_option;
  }

let parse_module (name, bindings_json) =
  let open Yojson.Basic.Util in
  {
    module_name = name;
    bindings = bindings_json |> to_list |> List.map parse_binding;
  }

(** Parse a JSON file into a list of modules *)
let parse_file path : json_module list =
  let json = Yojson.Basic.from_file path in
  let open Yojson.Basic.Util in
  json |> to_assoc |> List.map parse_module

(** Parse JSON and return only bindings for a specific module *)
let parse_module_from_file path module_name : json_binding list =
  let modules = parse_file path in
  match List.find_opt (fun m -> m.module_name = module_name) modules with
  | Some m -> m.bindings
  | None -> []
