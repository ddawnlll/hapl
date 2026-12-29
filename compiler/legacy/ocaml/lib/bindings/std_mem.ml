(* lib/bindings/std_mem.ml *)
(** Zig std.mem module bindings for HAPL
    
    Provides memory manipulation functions.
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
let ty_string = mk_ty Core.TyString
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.mem Bindings                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* eql: comptime comparison *)
    mk_binding
      ~hapl_name:"mem_eql"
      ~zig_path:"std.mem.eql"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "a" ty_string;
        mk_param "b" ty_string;
      ]
      ~return_type:ty_bool
      ~is_comptime:true
      ~doc:(Some "Compare two slices for equality")
      ();

    (* len: get length of slice *)
    mk_binding
      ~hapl_name:"mem_len"
      ~zig_path:"std.mem.len"
      ~params:[mk_param "slice" (ty_ident "anytype")]
      ~return_type:ty_uint
      ~doc:(Some "Get length of a slice")
      ();

    (* indexOfScalar: find first occurrence *)
    mk_binding
      ~hapl_name:"mem_index_of"
      ~zig_path:"std.mem.indexOfScalar"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "slice" (ty_ident "anytype");
        mk_param "value" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "Option")  (* Returns ?usize *)
      ~doc:(Some "Find first index of value in slice, or null if not found")
      ();

    (* lastIndexOfScalar: find last occurrence *)
    mk_binding
      ~hapl_name:"mem_last_index_of"
      ~zig_path:"std.mem.lastIndexOfScalar"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "slice" (ty_ident "anytype");
        mk_param "value" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "Option")
      ~doc:(Some "Find last index of value in slice, or null if not found")
      ();

    (* containsAtLeast: check if slice contains value *)
    mk_binding
      ~hapl_name:"mem_contains"
      ~zig_path:"std.mem.containsAtLeast"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "haystack" (ty_ident "anytype");
        mk_param "count" ty_uint;
        mk_param "needle" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Check if slice contains at least count occurrences of needle")
      ();

    (* startsWith: check prefix *)
    mk_binding
      ~hapl_name:"mem_starts_with"
      ~zig_path:"std.mem.startsWith"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "haystack" (ty_ident "anytype");
        mk_param "needle" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Check if slice starts with needle")
      ();

    (* endsWith: check suffix *)
    mk_binding
      ~hapl_name:"mem_ends_with"
      ~zig_path:"std.mem.endsWith"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "haystack" (ty_ident "anytype");
        mk_param "needle" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Check if slice ends with needle")
      ();

    (* reverse: reverse slice in place *)
    mk_binding
      ~hapl_name:"mem_reverse"
      ~zig_path:"std.mem.reverse"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "slice" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Reverse a slice in place")
      ();

    (* zeroes: create zero-initialized memory *)
    mk_binding
      ~hapl_name:"mem_zeroes"
      ~zig_path:"std.mem.zeroes"
      ~params:[mk_param ~is_comptime:true "T" (ty_ident "type")]
      ~return_type:(ty_ident "anytype")
      ~is_comptime:true
      ~doc:(Some "Return zero-initialized memory of type T")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
