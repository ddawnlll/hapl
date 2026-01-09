(* lib/bindings/std_sort.ml *)
(** Zig std.sort module bindings for HAPL
    
    Provides sorting and searching algorithms.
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
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.sort Bindings                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* sort: sorts slice in place using introsort *)
    mk_binding
      ~hapl_name:"sort"
      ~zig_path:"std.sort.sort"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Sort slice in-place using introsort algorithm")
      ();

    (* insertion: insertion sort *)
    mk_binding
      ~hapl_name:"sort_insertion"
      ~zig_path:"std.sort.insertion"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Sort using insertion sort (good for small/nearly sorted)")
      ();

    (* heap: heap sort *)
    mk_binding
      ~hapl_name:"sort_heap"
      ~zig_path:"std.sort.heap"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Sort using heap sort")
      ();

    (* block: block merge sort *)
    mk_binding
      ~hapl_name:"sort_block"
      ~zig_path:"std.sort.block"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Sort using block merge sort")
      ();

    (* pdq: pattern-defeating quicksort *)
    mk_binding
      ~hapl_name:"sort_pdq"
      ~zig_path:"std.sort.pdq"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "void")
      ~doc:(Some "Sort using pattern-defeating quicksort")
      ();

    (* isSorted: check if already sorted *)
    mk_binding
      ~hapl_name:"is_sorted"
      ~zig_path:"std.sort.isSorted"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Check if slice is sorted")
      ();

    (* binarySearch: binary search *)
    mk_binding
      ~hapl_name:"binary_search"
      ~zig_path:"std.sort.binarySearch"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "key" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "cmp" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "Option")  (* ?usize *)
      ~doc:(Some "Binary search for key, returns index or null")
      ();

    (* lowerBound: find first element not less than key *)
    mk_binding
      ~hapl_name:"lower_bound"
      ~zig_path:"std.sort.lowerBound"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "key" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:ty_uint
      ~doc:(Some "Find index of first element not less than key")
      ();

    (* upperBound: find first element greater than key *)
    mk_binding
      ~hapl_name:"upper_bound"
      ~zig_path:"std.sort.upperBound"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "key" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:ty_uint
      ~doc:(Some "Find index of first element greater than key")
      ();

    (* argMin: find index of minimum element *)
    mk_binding
      ~hapl_name:"arg_min"
      ~zig_path:"std.sort.argMin"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "Option")  (* ?usize *)
      ~doc:(Some "Find index of minimum element")
      ();

    (* argMax: find index of maximum element *)
    mk_binding
      ~hapl_name:"arg_max"
      ~zig_path:"std.sort.argMax"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "Option")  (* ?usize *)
      ~doc:(Some "Find index of maximum element")
      ();

    (* min: get minimum element *)
    mk_binding
      ~hapl_name:"sort_min"
      ~zig_path:"std.sort.min"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "Option")  (* ?T *)
      ~doc:(Some "Get minimum element or null if empty")
      ();

    (* max: get maximum element *)
    mk_binding
      ~hapl_name:"sort_max"
      ~zig_path:"std.sort.max"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "items" (ty_ident "anytype");
        mk_param "context" (ty_ident "anytype");
        mk_param "lessThan" (ty_ident "fn");
      ]
      ~return_type:(ty_ident "Option")  (* ?T *)
      ~doc:(Some "Get maximum element or null if empty")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
