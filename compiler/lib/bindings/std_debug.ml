(* lib/bindings/std_debug.ml *)
(** Zig std.debug module bindings for HAPL
    
    Provides debug printing and assertion functions.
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
(* std.debug Bindings                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* print: (comptime fmt, args) -> void
       Debug print to stderr, silently returning on failure.
       Use for "printf debugging". *)
    mk_binding
      ~hapl_name:"debug_print"
      ~zig_path:"std.debug.print"
      ~params:[
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Print to stderr for debugging. Silently ignores errors.")
      ();

    (* assert: (ok: bool) -> void
       Invokes detectable illegal behavior when ok is false. *)
    mk_binding
      ~hapl_name:"debug_assert"
      ~zig_path:"std.debug.assert"
      ~params:[mk_param "ok" ty_bool]
      ~return_type:ty_unit
      ~doc:(Some "Runtime assertion. Panics if condition is false.")
      ();

    (* panic: (comptime format, args) -> noreturn
       Equivalent to @panic but with a formatted message. *)
    mk_binding
      ~hapl_name:"debug_panic"
      ~zig_path:"std.debug.panic"
      ~params:[
        mk_param ~is_comptime:true "format" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_unit  (* Actually noreturn, but we use unit for simplicity *)
      ~doc:(Some "Panic with formatted message. Does not return.")
      ();

    (* dumpHex: (bytes: []const u8) -> void
       Prints a hexadecimal view of the bytes. *)
    mk_binding
      ~hapl_name:"debug_dump_hex"
      ~zig_path:"std.debug.dumpHex"
      ~params:[mk_param "bytes" ty_string]
      ~return_type:ty_unit
      ~doc:(Some "Print hexadecimal view of bytes to stderr.")
      ();

    (* dumpStackTrace: (st: *const StackTrace) -> void *)
    mk_binding
      ~hapl_name:"debug_dump_stack_trace"
      ~zig_path:"std.debug.dumpStackTrace"
      ~params:[mk_param "st" (ty_ident "StackTrace")]
      ~return_type:ty_unit
      ~doc:(Some "Dump a stack trace to stderr.")
      ();

    (* dumpCurrentStackTrace: (options: StackUnwindOptions) -> void *)
    mk_binding
      ~hapl_name:"debug_dump_current_stack_trace"
      ~zig_path:"std.debug.dumpCurrentStackTrace"
      ~params:[mk_param "options" (ty_ident "StackUnwindOptions")]
      ~return_type:ty_unit
      ~doc:(Some "Dump the current stack trace to stderr.")
      ();

    (* lockStdErr: () -> void *)
    mk_binding
      ~hapl_name:"debug_lock_stderr"
      ~zig_path:"std.debug.lockStdErr"
      ~params:[]
      ~return_type:ty_unit
      ~doc:(Some "Lock stderr for exclusive writing.")
      ();

    (* unlockStdErr: () -> void *)
    mk_binding
      ~hapl_name:"debug_unlock_stderr"
      ~zig_path:"std.debug.unlockStdErr"
      ~params:[]
      ~return_type:ty_unit
      ~doc:(Some "Unlock stderr after exclusive writing.")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
