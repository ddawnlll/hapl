(* lib/bindings/binding.ml *)
(** Zig stdlib binding type definitions for HAPL *)

module Core = Haplc_core.Core

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binding Parameter Type                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type binding_param = {
  bp_name: string;
  bp_type: Core.type_expr;
  bp_is_comptime: bool;
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Contract Types for Bindings                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

type binding_contract =
  | BndRequires of string * string option  (* condition, message *)
  | BndEnsures of string * string option   (* condition, message *)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Zig Binding Definition                                                      *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** A bound abstraction from Zig stdlib *)
type zig_binding = {
  hapl_name: string;              (** HAPL abstraction name *)
  zig_path: string;               (** Full Zig path: "std.math.sqrt" *)
  zig_import: string;             (** Import module: "std" *)
  zig_field: string;              (** Field path after import: "math.sqrt" *)
  params: binding_param list;     (** Function parameters *)
  return_type: Core.type_expr;    (** Return type *)
  contracts: binding_contract list;  (** requires/ensures *)
  is_comptime: bool;              (** Zig comptime function? *)
  is_inline: bool;                (** Should be inlined? *)
  doc: string option;             (** Documentation *)
}

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binding Registry                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Registry of all loaded bindings *)
type binding_registry = {
  bindings: (string, zig_binding) Hashtbl.t;  (** name -> binding *)
  imports: (string, unit) Hashtbl.t;          (** Required @import names *)
}

let create_registry () = {
  bindings = Hashtbl.create 64;
  imports = Hashtbl.create 8;
}

let register_binding registry binding =
  Hashtbl.replace registry.bindings binding.hapl_name binding;
  Hashtbl.replace registry.imports binding.zig_import ()

let lookup_binding registry name =
  Hashtbl.find_opt registry.bindings name

let get_required_imports registry =
  Hashtbl.fold (fun k () acc -> k :: acc) registry.imports []

let binding_count registry =
  Hashtbl.length registry.bindings

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binding Constructors                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Parse a Zig path into import and field components *)
let parse_zig_path path =
  match String.split_on_char '.' path with
  | import :: rest -> (import, String.concat "." rest)
  | [] -> failwith ("Invalid Zig path: " ^ path)

(** Create a binding with default values *)
let mk_binding
    ?(params = [])
    ?(contracts = [])
    ?(is_comptime = false)
    ?(is_inline = false)
    ?(doc = None)
    ~hapl_name
    ~zig_path
    ~return_type
    () =
  let zig_import, zig_field = parse_zig_path zig_path in
  {
    hapl_name;
    zig_path;
    zig_import;
    zig_field;
    params;
    return_type;
    contracts;
    is_comptime;
    is_inline;
    doc;
  }

(** Create a simple parameter *)
let mk_param ?(is_comptime = false) name ty = {
  bp_name = name;
  bp_type = ty;
  bp_is_comptime = is_comptime;
}
