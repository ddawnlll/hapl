(* lib/bindings/std_fmt.ml *)
(** Zig std.fmt module bindings for HAPL
    
    Provides string formatting utilities.
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_uint = mk_ty Core.TyUInt
let ty_string = mk_ty Core.TyString
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.fmt Bindings                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* allocPrint: format with allocator *)
    mk_binding
      ~hapl_name:"fmt_alloc_print"
      ~zig_path:"std.fmt.allocPrint"
      ~params:[
        mk_param "allocator" (ty_ident "Allocator");
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_string  (* Actually []u8 or error *)
      ~doc:(Some "Format string using allocator")
      ();

    (* allocPrintZ: format with null terminator *)
    mk_binding
      ~hapl_name:"fmt_alloc_print_z"
      ~zig_path:"std.fmt.allocPrintZ"
      ~params:[
        mk_param "allocator" (ty_ident "Allocator");
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_string  (* [:0]u8 *)
      ~doc:(Some "Format string with null terminator using allocator")
      ();

    (* bufPrint: format into fixed buffer *)
    mk_binding
      ~hapl_name:"fmt_buf_print"
      ~zig_path:"std.fmt.bufPrint"
      ~params:[
        mk_param "buf" (ty_ident "anytype");
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_string  (* []u8 or error *)
      ~doc:(Some "Format string into fixed buffer")
      ();

    (* bufPrintZ: format into buffer with null terminator *)
    mk_binding
      ~hapl_name:"fmt_buf_print_z"
      ~zig_path:"std.fmt.bufPrintZ"
      ~params:[
        mk_param "buf" (ty_ident "anytype");
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_string
      ~doc:(Some "Format string into buffer with null terminator")
      ();

    (* comptimePrint: comptime string formatting *)
    mk_binding
      ~hapl_name:"fmt_comptime_print"
      ~zig_path:"std.fmt.comptimePrint"
      ~params:[
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param ~is_comptime:true "args" (ty_ident "anytype");
      ]
      ~return_type:ty_string
      ~is_comptime:true
      ~doc:(Some "Comptime string formatting")
      ();

    (* count: count bytes that would be written *)
    mk_binding
      ~hapl_name:"fmt_count"
      ~zig_path:"std.fmt.count"
      ~params:[
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_uint
      ~doc:(Some "Count bytes that formatting would produce")
      ();

    (* parseInt: parse integer from string *)
    mk_binding
      ~hapl_name:"fmt_parse_int"
      ~zig_path:"std.fmt.parseInt"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "buf" ty_string;
        mk_param "base" (ty_ident "u8");
      ]
      ~return_type:(ty_ident "anytype")  (* T or error *)
      ~doc:(Some "Parse integer from string with given base")
      ();

    (* parseUnsigned: parse unsigned integer *)
    mk_binding
      ~hapl_name:"fmt_parse_unsigned"
      ~zig_path:"std.fmt.parseUnsigned"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "buf" ty_string;
        mk_param "base" (ty_ident "u8");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Parse unsigned integer from string")
      ();

    (* parseFloat: parse float from string *)
    mk_binding
      ~hapl_name:"fmt_parse_float"
      ~zig_path:"std.fmt.parseFloat"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "buf" ty_string;
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Parse float from string")
      ();

    (* fmtIntSizeDec: format integer with size suffix *)
    mk_binding
      ~hapl_name:"fmt_int_size_dec"
      ~zig_path:"std.fmt.fmtIntSizeDec"
      ~params:[mk_param "value" ty_uint]
      ~return_type:(ty_ident "Formatter")
      ~doc:(Some "Format integer with SI size suffix (K, M, G, etc.)")
      ();

    (* fmtIntSizeBin: format with binary size suffix *)
    mk_binding
      ~hapl_name:"fmt_int_size_bin"
      ~zig_path:"std.fmt.fmtIntSizeBin"
      ~params:[mk_param "value" ty_uint]
      ~return_type:(ty_ident "Formatter")
      ~doc:(Some "Format integer with binary size suffix (Ki, Mi, Gi, etc.)")
      ();

    (* fmtSliceHexLower: format as lowercase hex *)
    mk_binding
      ~hapl_name:"fmt_hex_lower"
      ~zig_path:"std.fmt.fmtSliceHexLower"
      ~params:[mk_param "bytes" ty_string]
      ~return_type:(ty_ident "Formatter")
      ~doc:(Some "Format bytes as lowercase hexadecimal")
      ();

    (* fmtSliceHexUpper: format as uppercase hex *)
    mk_binding
      ~hapl_name:"fmt_hex_upper"
      ~zig_path:"std.fmt.fmtSliceHexUpper"
      ~params:[mk_param "bytes" ty_string]
      ~return_type:(ty_ident "Formatter")
      ~doc:(Some "Format bytes as uppercase hexadecimal")
      ();

    (* fmtSliceEscapeUpper: escape non-printable chars *)
    mk_binding
      ~hapl_name:"fmt_escape"
      ~zig_path:"std.fmt.fmtSliceEscapeUpper"
      ~params:[mk_param "bytes" ty_string]
      ~return_type:(ty_ident "Formatter")
      ~doc:(Some "Format with escaped non-printable characters")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
