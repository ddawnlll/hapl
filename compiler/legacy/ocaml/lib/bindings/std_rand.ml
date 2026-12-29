(* lib/bindings/std_rand.ml *)
(** Zig std.Random (std.rand) module bindings for HAPL
    
    Provides random number generation.
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_bool = mk_ty Core.TyBool
let ty_uint = mk_ty Core.TyUInt
let ty_float = mk_ty Core.TyFloat
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.Random Bindings                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* DefaultPrng: default pseudo-random number generator *)
    mk_binding
      ~hapl_name:"rand_default_prng"
      ~zig_path:"std.Random.DefaultPrng.init"
      ~params:[mk_param "seed" (ty_ident "u64")]
      ~return_type:(ty_ident "DefaultPrng")
      ~doc:(Some "Initialize default PRNG with seed")
      ();

    (* random: get Random interface from PRNG *)
    mk_binding
      ~hapl_name:"rand_prng_random"
      ~zig_path:"std.Random.DefaultPrng.random"
      ~params:[mk_param "self" (ty_ident "DefaultPrng")]
      ~return_type:(ty_ident "Random")
      ~doc:(Some "Get Random interface from PRNG")
      ();

    (* int: random integer of type T *)
    mk_binding
      ~hapl_name:"rand_int"
      ~zig_path:"std.Random.int"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Generate random integer of type T")
      ();

    (* intRangeAtMost: random in [min, max] *)
    mk_binding
      ~hapl_name:"rand_int_range"
      ~zig_path:"std.Random.intRangeAtMost"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "min" (ty_ident "anytype");
        mk_param "max" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Generate random integer in [min, max]")
      ();

    (* intRangeLessThan: random in [min, max) *)
    mk_binding
      ~hapl_name:"rand_int_range_less"
      ~zig_path:"std.Random.intRangeLessThan"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "min" (ty_ident "anytype");
        mk_param "max" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Generate random integer in [min, max)")
      ();

    (* float: random float in [0, 1) *)
    mk_binding
      ~hapl_name:"rand_float"
      ~zig_path:"std.Random.float"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
      ]
      ~return_type:ty_float
      ~doc:(Some "Generate random float in [0, 1)")
      ();

    (* floatNorm: random float with normal distribution *)
    mk_binding
      ~hapl_name:"rand_float_norm"
      ~zig_path:"std.Random.floatNorm"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
      ]
      ~return_type:ty_float
      ~doc:(Some "Generate random float with standard normal distribution")
      ();

    (* floatExp: random float with exponential distribution *)
    mk_binding
      ~hapl_name:"rand_float_exp"
      ~zig_path:"std.Random.floatExp"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
      ]
      ~return_type:ty_float
      ~doc:(Some "Generate random float with exponential distribution")
      ();

    (* boolean: random bool *)
    mk_binding
      ~hapl_name:"rand_bool"
      ~zig_path:"std.Random.boolean"
      ~params:[mk_param "self" (ty_ident "Random")]
      ~return_type:ty_bool
      ~doc:(Some "Generate random boolean")
      ();

    (* bytes: fill buffer with random bytes *)
    mk_binding
      ~hapl_name:"rand_bytes"
      ~zig_path:"std.Random.bytes"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param "buf" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Fill buffer with random bytes")
      ();

    (* shuffle: randomly shuffle slice *)
    mk_binding
      ~hapl_name:"rand_shuffle"
      ~zig_path:"std.Random.shuffle"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "buf" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Randomly shuffle elements in slice")
      ();

    (* weightedIndex: select weighted random index *)
    mk_binding
      ~hapl_name:"rand_weighted_index"
      ~zig_path:"std.Random.weightedIndex"
      ~params:[
        mk_param "self" (ty_ident "Random");
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "weights" (ty_ident "anytype");
      ]
      ~return_type:ty_uint
      ~doc:(Some "Select random index weighted by given weights")
      ();

    (* seed from system entropy *)
    mk_binding
      ~hapl_name:"rand_seed"
      ~zig_path:"std.crypto.random.seed"
      ~params:[]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Get cryptographically secure random seed")
      ();

    (* crypto random interface *)
    mk_binding
      ~hapl_name:"rand_crypto"
      ~zig_path:"std.crypto.random"
      ~params:[]
      ~return_type:(ty_ident "Random")
      ~doc:(Some "Get cryptographically secure random interface")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
