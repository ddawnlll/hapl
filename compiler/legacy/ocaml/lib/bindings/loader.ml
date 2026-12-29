(* lib/bindings/loader.ml *)
(** Binding loader - loads and manages Zig stdlib bindings
    
    Currently uses hardcoded bindings from zig_meta.ml.
    Future: Load from .hapl binding files or JSON metadata.
*)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Global Registry                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** The global binding registry, lazily initialized *)
let global_registry : Binding.binding_registry option ref = ref None

(** Initialize or get the global registry *)
let get_registry () =
  match !global_registry with
  | Some r -> r
  | None ->
      let r = Zig_meta.create_stdlib_registry () in
      global_registry := Some r;
      r

(** Lookup a binding by HAPL name *)
let lookup name =
  Binding.lookup_binding (get_registry ()) name

(** Check if a name is a bound stdlib function *)
let is_stdlib_binding name =
  Option.is_some (lookup name)

(** Get all required imports for used bindings *)
let get_imports () =
  Binding.get_required_imports (get_registry ())

(** Get total binding count *)
let binding_count () =
  Binding.binding_count (get_registry ())

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Binding Resolution                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Resolve a function call to its Zig path if it's a binding *)
let resolve_call name =
  match lookup name with
  | Some binding -> Some binding.Binding.zig_path
  | None -> None

(** Get the Zig import statement parts for a binding *)
let get_import_info name =
  match lookup name with
  | Some binding -> Some (binding.Binding.zig_import, binding.Binding.zig_field)
  | None -> None
