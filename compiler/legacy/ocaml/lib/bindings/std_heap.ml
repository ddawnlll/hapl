(* lib/bindings/std_heap.ml *)
(** Zig std.heap module bindings for HAPL
    
    Provides memory allocators.
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_unit = mk_ty Core.TyUnit
let ty_uint = mk_ty Core.TyUInt
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.heap Bindings                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* page_allocator: system page allocator *)
    mk_binding
      ~hapl_name:"heap_page_allocator"
      ~zig_path:"std.heap.page_allocator"
      ~params:[]
      ~return_type:(ty_ident "Allocator")
      ~doc:(Some "Get system page allocator")
      ();

    (* c_allocator: C malloc/free allocator *)
    mk_binding
      ~hapl_name:"heap_c_allocator"
      ~zig_path:"std.heap.c_allocator"
      ~params:[]
      ~return_type:(ty_ident "Allocator")
      ~doc:(Some "Get C library allocator (malloc/free)")
      ();

    (* GeneralPurposeAllocator: configurable allocator *)
    mk_binding
      ~hapl_name:"heap_gpa_init"
      ~zig_path:"std.heap.GeneralPurposeAllocator(.{}).init"
      ~params:[]
      ~return_type:(ty_ident "GeneralPurposeAllocator")
      ~doc:(Some "Initialize general purpose allocator")
      ();

    mk_binding
      ~hapl_name:"heap_gpa_allocator"
      ~zig_path:"std.heap.GeneralPurposeAllocator.allocator"
      ~params:[mk_param "self" (ty_ident "GeneralPurposeAllocator")]
      ~return_type:(ty_ident "Allocator")
      ~doc:(Some "Get allocator interface from GPA")
      ();

    mk_binding
      ~hapl_name:"heap_gpa_deinit"
      ~zig_path:"std.heap.GeneralPurposeAllocator.deinit"
      ~params:[mk_param "self" (ty_ident "GeneralPurposeAllocator")]
      ~return_type:ty_unit
      ~doc:(Some "Deinitialize GPA, check for leaks")
      ();

    (* ArenaAllocator: arena allocator *)
    mk_binding
      ~hapl_name:"heap_arena_init"
      ~zig_path:"std.heap.ArenaAllocator.init"
      ~params:[mk_param "child_allocator" (ty_ident "Allocator")]
      ~return_type:(ty_ident "ArenaAllocator")
      ~doc:(Some "Initialize arena allocator backed by child allocator")
      ();

    mk_binding
      ~hapl_name:"heap_arena_allocator"
      ~zig_path:"std.heap.ArenaAllocator.allocator"
      ~params:[mk_param "self" (ty_ident "ArenaAllocator")]
      ~return_type:(ty_ident "Allocator")
      ~doc:(Some "Get allocator interface from arena")
      ();

    mk_binding
      ~hapl_name:"heap_arena_deinit"
      ~zig_path:"std.heap.ArenaAllocator.deinit"
      ~params:[mk_param "self" (ty_ident "ArenaAllocator")]
      ~return_type:ty_unit
      ~doc:(Some "Deinitialize arena, freeing all memory")
      ();

    mk_binding
      ~hapl_name:"heap_arena_reset"
      ~zig_path:"std.heap.ArenaAllocator.reset"
      ~params:[mk_param "self" (ty_ident "ArenaAllocator")]
      ~return_type:ty_unit
      ~doc:(Some "Reset arena, making all memory available for reuse")
      ();

    (* FixedBufferAllocator: allocator from fixed buffer *)
    mk_binding
      ~hapl_name:"heap_fixed_buffer_init"
      ~zig_path:"std.heap.FixedBufferAllocator.init"
      ~params:[mk_param "buffer" (ty_ident "anytype")]
      ~return_type:(ty_ident "FixedBufferAllocator")
      ~doc:(Some "Initialize allocator from fixed buffer")
      ();

    mk_binding
      ~hapl_name:"heap_fixed_buffer_allocator"
      ~zig_path:"std.heap.FixedBufferAllocator.allocator"
      ~params:[mk_param "self" (ty_ident "FixedBufferAllocator")]
      ~return_type:(ty_ident "Allocator")
      ~doc:(Some "Get allocator interface from fixed buffer allocator")
      ();

    mk_binding
      ~hapl_name:"heap_fixed_buffer_reset"
      ~zig_path:"std.heap.FixedBufferAllocator.reset"
      ~params:[mk_param "self" (ty_ident "FixedBufferAllocator")]
      ~return_type:ty_unit
      ~doc:(Some "Reset fixed buffer allocator")
      ();

    (* Allocator interface methods *)
    mk_binding
      ~hapl_name:"heap_alloc"
      ~zig_path:"std.mem.Allocator.alloc"
      ~params:[
        mk_param "self" (ty_ident "Allocator");
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "n" ty_uint;
      ]
      ~return_type:(ty_ident "anytype")  (* []T or error *)
      ~doc:(Some "Allocate slice of n elements")
      ();

    mk_binding
      ~hapl_name:"heap_create"
      ~zig_path:"std.mem.Allocator.create"
      ~params:[
        mk_param "self" (ty_ident "Allocator");
        mk_param ~is_comptime:true "T" (ty_ident "type");
      ]
      ~return_type:(ty_ident "anytype")  (* *T or error *)
      ~doc:(Some "Allocate single element")
      ();

    mk_binding
      ~hapl_name:"heap_free"
      ~zig_path:"std.mem.Allocator.free"
      ~params:[
        mk_param "self" (ty_ident "Allocator");
        mk_param "ptr" (ty_ident "anytype");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Free allocated memory")
      ();

    mk_binding
      ~hapl_name:"heap_destroy"
      ~zig_path:"std.mem.Allocator.destroy"
      ~params:[
        mk_param "self" (ty_ident "Allocator");
        mk_param "ptr" (ty_ident "anytype");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Destroy single allocated element")
      ();

    mk_binding
      ~hapl_name:"heap_realloc"
      ~zig_path:"std.mem.Allocator.realloc"
      ~params:[
        mk_param "self" (ty_ident "Allocator");
        mk_param "old_mem" (ty_ident "anytype");
        mk_param "new_n" ty_uint;
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Reallocate to new size")
      ();

    mk_binding
      ~hapl_name:"heap_dupe"
      ~zig_path:"std.mem.Allocator.dupe"
      ~params:[
        mk_param "self" (ty_ident "Allocator");
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "slice" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Duplicate a slice")
      ();

    mk_binding
      ~hapl_name:"heap_dupe_z"
      ~zig_path:"std.mem.Allocator.dupeZ"
      ~params:[
        mk_param "self" (ty_ident "Allocator");
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "slice" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Duplicate slice with null terminator")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
