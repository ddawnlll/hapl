(* lib/bindings/std_testing.ml *)
(** Zig std.testing module bindings for HAPL
    
    Provides testing utilities and assertions.
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_bool = mk_ty Core.TyBool
let ty_unit = mk_ty Core.TyUnit
let ty_string = mk_ty Core.TyString
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.testing Bindings                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* expect: (ok: bool) -> !void
       Expects `ok` to be true. Returns error if false. *)
    mk_binding
      ~hapl_name:"testing_expect"
      ~zig_path:"std.testing.expect"
      ~params:[mk_param "ok" ty_bool]
      ~return_type:ty_bool  (* Actually !void, returns error on failure *)
      ~doc:(Some "Expect condition to be true, fail test if false")
      ();

    (* expectEqual: (expected: T, actual: T) -> !void
       Expects `actual` to equal `expected`. *)
    mk_binding
      ~hapl_name:"testing_expect_equal"
      ~zig_path:"std.testing.expectEqual"
      ~params:[
        mk_param "expected" (ty_ident "anytype");
        mk_param "actual" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect actual to equal expected")
      ();

    (* expectEqualDeep: deep equality check *)
    mk_binding
      ~hapl_name:"testing_expect_equal_deep"
      ~zig_path:"std.testing.expectEqualDeep"
      ~params:[
        mk_param "expected" (ty_ident "anytype");
        mk_param "actual" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect deep equality between values")
      ();

    (* expectApproxEqAbs: approximate equality for floats *)
    mk_binding
      ~hapl_name:"testing_expect_approx_eq"
      ~zig_path:"std.testing.expectApproxEqAbs"
      ~params:[
        mk_param "expected" (ty_ident "anytype");
        mk_param "actual" (ty_ident "anytype");
        mk_param "tolerance" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect approximate equality within tolerance")
      ();

    (* expectApproxEqRel: relative approximate equality *)
    mk_binding
      ~hapl_name:"testing_expect_approx_eq_rel"
      ~zig_path:"std.testing.expectApproxEqRel"
      ~params:[
        mk_param "expected" (ty_ident "anytype");
        mk_param "actual" (ty_ident "anytype");
        mk_param "tolerance" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect relative approximate equality")
      ();

    (* expectError: expect an error value *)
    mk_binding
      ~hapl_name:"testing_expect_error"
      ~zig_path:"std.testing.expectError"
      ~params:[
        mk_param "expected_error" (ty_ident "anytype");
        mk_param "actual" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect a specific error value")
      ();

    (* expectEqualStrings: string equality *)
    mk_binding
      ~hapl_name:"testing_expect_equal_strings"
      ~zig_path:"std.testing.expectEqualStrings"
      ~params:[
        mk_param "expected" ty_string;
        mk_param "actual" ty_string;
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect string equality with diff output on failure")
      ();

    (* expectEqualSlices: slice equality *)
    mk_binding
      ~hapl_name:"testing_expect_equal_slices"
      ~zig_path:"std.testing.expectEqualSlices"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "expected" (ty_ident "anytype");
        mk_param "actual" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect slice equality")
      ();

    (* expectFmt: expect formatted output *)
    mk_binding
      ~hapl_name:"testing_expect_fmt"
      ~zig_path:"std.testing.expectFmt"
      ~params:[
        mk_param "expected" ty_string;
        mk_param "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_bool
      ~doc:(Some "Expect formatted string matches expected")
      ();

    (* allocator: testing allocator that detects leaks *)
    mk_binding
      ~hapl_name:"testing_allocator"
      ~zig_path:"std.testing.allocator"
      ~params:[]
      ~return_type:(ty_ident "Allocator")
      ~doc:(Some "Get the testing allocator (detects memory leaks)")
      ();

    (* failing_allocator: allocator that always fails *)
    mk_binding
      ~hapl_name:"testing_failing_allocator"
      ~zig_path:"std.testing.failing_allocator"
      ~params:[]
      ~return_type:(ty_ident "Allocator")
      ~doc:(Some "Get allocator that always fails (for error testing)")
      ();

    (* refAllDecls: reference all declarations (for test coverage) *)
    mk_binding
      ~hapl_name:"testing_ref_all_decls"
      ~zig_path:"std.testing.refAllDecls"
      ~params:[mk_param ~is_comptime:true "T" (ty_ident "type")]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Reference all declarations to prevent test elision")
      ();

    (* refAllDeclsRecursive: recursive version *)
    mk_binding
      ~hapl_name:"testing_ref_all_decls_recursive"
      ~zig_path:"std.testing.refAllDeclsRecursive"
      ~params:[mk_param ~is_comptime:true "T" (ty_ident "type")]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Recursively reference all declarations")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
