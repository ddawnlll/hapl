(* lib/bindings/std_math.ml *)
(** Zig std.math module bindings for HAPL
    
    Provides mathematical functions.
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_float = mk_ty Core.TyFloat
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.math Bindings                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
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

    (* abs/fabs: Float -> Float *)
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

    (* asin: Float -> Float *)
    mk_binding
      ~hapl_name:"asin"
      ~zig_path:"std.math.asin"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndRequires ("x >= -1.0 and x <= 1.0", Some "asin input must be in [-1, 1]")]
      ~doc:(Some "Arcsine function (returns radians)")
      ();

    (* acos: Float -> Float *)
    mk_binding
      ~hapl_name:"acos"
      ~zig_path:"std.math.acos"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndRequires ("x >= -1.0 and x <= 1.0", Some "acos input must be in [-1, 1]")]
      ~doc:(Some "Arccosine function (returns radians)")
      ();

    (* atan: Float -> Float *)
    mk_binding
      ~hapl_name:"atan"
      ~zig_path:"std.math.atan"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Arctangent function (returns radians)")
      ();

    (* atan2: Float, Float -> Float *)
    mk_binding
      ~hapl_name:"atan2"
      ~zig_path:"std.math.atan2"
      ~params:[mk_param "y" ty_float; mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Two-argument arctangent (returns radians)")
      ();

    (* log: Float -> Float (natural log) *)
    mk_binding
      ~hapl_name:"log"
      ~zig_path:"std.math.log"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndRequires ("x > 0.0", Some "log requires positive input")]
      ~doc:(Some "Natural logarithm")
      ();

    (* log10: Float -> Float *)
    mk_binding
      ~hapl_name:"log10"
      ~zig_path:"std.math.log10"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndRequires ("x > 0.0", Some "log10 requires positive input")]
      ~doc:(Some "Base-10 logarithm")
      ();

    (* log2: Float -> Float *)
    mk_binding
      ~hapl_name:"log2"
      ~zig_path:"std.math.log2"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~contracts:[BndRequires ("x > 0.0", Some "log2 requires positive input")]
      ~doc:(Some "Base-2 logarithm")
      ();

    (* exp: Float -> Float *)
    mk_binding
      ~hapl_name:"exp"
      ~zig_path:"std.math.exp"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Exponential function: e^x")
      ();

    (* exp2: Float -> Float *)
    mk_binding
      ~hapl_name:"exp2"
      ~zig_path:"std.math.exp2"
      ~params:[mk_param "x" ty_float]
      ~return_type:ty_float
      ~doc:(Some "Base-2 exponential: 2^x")
      ();

    (* min: anytype, anytype -> anytype *)
    mk_binding
      ~hapl_name:"min"
      ~zig_path:"std.math.min"
      ~params:[mk_param "a" (ty_ident "anytype"); mk_param "b" (ty_ident "anytype")]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Minimum of two values")
      ();

    (* max: anytype, anytype -> anytype *)
    mk_binding
      ~hapl_name:"max"
      ~zig_path:"std.math.max"
      ~params:[mk_param "a" (ty_ident "anytype"); mk_param "b" (ty_ident "anytype")]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Maximum of two values")
      ();

    (* clamp: anytype, anytype, anytype -> anytype *)
    mk_binding
      ~hapl_name:"clamp"
      ~zig_path:"std.math.clamp"
      ~params:[
        mk_param "val" (ty_ident "anytype");
        mk_param "lower" (ty_ident "anytype");
        mk_param "upper" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Clamp value between lower and upper bounds")
      ();

    (* Constants *)
    mk_binding
      ~hapl_name:"pi"
      ~zig_path:"std.math.pi"
      ~params:[]
      ~return_type:ty_float
      ~is_comptime:true
      ~doc:(Some "Mathematical constant π")
      ();

    mk_binding
      ~hapl_name:"e"
      ~zig_path:"std.math.e"
      ~params:[]
      ~return_type:ty_float
      ~is_comptime:true
      ~doc:(Some "Mathematical constant e (Euler's number)")
      ();

    mk_binding
      ~hapl_name:"tau"
      ~zig_path:"std.math.tau"
      ~params:[]
      ~return_type:ty_float
      ~is_comptime:true
      ~doc:(Some "Mathematical constant τ (2π)")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
