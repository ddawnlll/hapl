(* lib/bindings/zig_meta.ml *)
(** Zig stdlib metadata and type mappings for HAPL bindings
    
    This module provides hardcoded bindings for core Zig stdlib modules.
    In the future, this could be generated from Zig source or JSON metadata.
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Constructors (using Core types with dummy locations)                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc

(* Helper to create a located type expression *)
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_int = mk_ty Core.TyInt
let ty_uint = mk_ty Core.TyUInt
let ty_float = mk_ty Core.TyFloat
let ty_bool = mk_ty Core.TyBool
let ty_string = mk_ty Core.TyString
let ty_unit = mk_ty Core.TyUnit

let ty_ident name = mk_ty (Core.TyIdent name)


(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.math Bindings                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let std_math_bindings =
  let open Binding in
  [
    (* sqrt: Float -> Float *)
    mk_binding
      ~hapl_name:"sqrt"
      ~zig_path:"std.math.sqrt"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndRequires ("x >= 0.0", Some "sqrt requires non-negative input")]
      ~doc:(Some "Square root function")
      ();

    (* pow: Float, Float -> Float *)
    mk_binding
      ~hapl_name:"pow"
      ~zig_path:"std.math.pow"
      ~params:[mk_param "base" ty_float; mk_param "exp" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Power function: base^exp")
      ();

    (* floor: Float -> Float *)
    mk_binding
      ~hapl_name:"floor"
      ~zig_path:"std.math.floor"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Floor function: round down to nearest integer")
      ();

    (* ceil: Float -> Float *)
    mk_binding
      ~hapl_name:"ceil"
      ~zig_path:"std.math.ceil"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Ceiling function: round up to nearest integer")
      ();

    (* abs: Float -> Float *)
    mk_binding
      ~hapl_name:"abs"
      ~zig_path:"std.math.fabs"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndEnsures ("result >= 0.0", Some "abs always returns non-negative")]
      ~doc:(Some "Absolute value")
      ();

    (* sin: Float -> Float *)
    mk_binding
      ~hapl_name:"sin"
      ~zig_path:"std.math.sin"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Sine function (radians)")
      ();

    (* cos: Float -> Float *)
    mk_binding
      ~hapl_name:"cos"
      ~zig_path:"std.math.cos"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Cosine function (radians)")
      ();

    (* tan: Float -> Float *)
    mk_binding
      ~hapl_name:"tan"
      ~zig_path:"std.math.tan"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Tangent function (radians)")
      ();

    (* log: Float -> Float *)
    mk_binding
      ~hapl_name:"log"
      ~zig_path:"std.math.log"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndRequires ("x > 0.0", Some "log requires positive input")]
      ~doc:(Some "Natural logarithm")
      ();

    (* exp: Float -> Float *)
    mk_binding
      ~hapl_name:"exp"
      ~zig_path:"std.math.exp"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Exponential function: e^x")
      ();

    (* min: Float, Float -> Float *)
    mk_binding
      ~hapl_name:"min"
      ~zig_path:"std.math.min"
      ~params:[mk_param "a" ty_float; mk_param "b" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Minimum of two values")
      ();

    (* max: Float, Float -> Float *)
    mk_binding
      ~hapl_name:"max"
      ~zig_path:"std.math.max"
      ~params:[mk_param "a" ty_float; mk_param "b" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Maximum of two values")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.mem Bindings (basic)                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let std_mem_bindings =
  let open Binding in
  [
    (* eql: comptime comparison - simplified for now *)
    mk_binding
      ~hapl_name:"mem_eql"
      ~zig_path:"std.mem.eql"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "Type");
        mk_param "a" ty_string;
        mk_param "b" ty_string;
      ]
      ~return_type:ty_bool
      ~is_comptime:true
      ~doc:(Some "Compare two slices for equality")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registry Population                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Create a registry with all stdlib bindings *)
let create_stdlib_registry () =
  let registry = Binding.create_registry () in
  List.iter (Binding.register_binding registry) std_math_bindings;
  List.iter (Binding.register_binding registry) std_mem_bindings;
  registry

(** Get bindings count for diagnostic *)
let stdlib_binding_count () =
  List.length std_math_bindings + List.length std_mem_bindings
