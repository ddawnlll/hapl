(* lib/bindings/std_io.ml *)
(** Zig std.io module bindings for HAPL
    
    Provides input/output operations and streams.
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
let ty_uint = mk_ty Core.TyUInt
let ty_string = mk_ty Core.TyString
let ty_ident name = mk_ty (Core.TyIdent name)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* std.io Bindings                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* getStdIn: () -> File
       Get the standard input stream. *)
    mk_binding
      ~hapl_name:"io_stdin"
      ~zig_path:"std.io.getStdIn"
      ~params:[]
      ~return_type:(ty_ident "File")
      ~doc:(Some "Get standard input file descriptor")
      ();

    (* getStdOut: () -> File
       Get the standard output stream. *)
    mk_binding
      ~hapl_name:"io_stdout"
      ~zig_path:"std.io.getStdOut"
      ~params:[]
      ~return_type:(ty_ident "File")
      ~doc:(Some "Get standard output file descriptor")
      ();

    (* getStdErr: () -> File
       Get the standard error stream. *)
    mk_binding
      ~hapl_name:"io_stderr"
      ~zig_path:"std.io.getStdErr"
      ~params:[]
      ~return_type:(ty_ident "File")
      ~doc:(Some "Get standard error file descriptor")
      ();

    (* Reader interface methods *)
    (* read: (buffer: []u8) -> usize or error *)
    mk_binding
      ~hapl_name:"io_reader_read"
      ~zig_path:"std.io.Reader.read"
      ~params:[
        mk_param "self" (ty_ident "Reader");
        mk_param "buffer" (ty_ident "anytype");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Read bytes into buffer, returns bytes read or error")
      ();

    (* readAll: read until EOF *)
    mk_binding
      ~hapl_name:"io_reader_read_all"
      ~zig_path:"std.io.Reader.readAll"
      ~params:[
        mk_param "self" (ty_ident "Reader");
        mk_param "buffer" (ty_ident "anytype");
      ]
      ~return_type:ty_uint
      ~doc:(Some "Read until buffer full or EOF")
      ();

    (* readUntilDelimiter: read until delimiter *)
    mk_binding
      ~hapl_name:"io_reader_read_until"
      ~zig_path:"std.io.Reader.readUntilDelimiter"
      ~params:[
        mk_param "self" (ty_ident "Reader");
        mk_param "buffer" (ty_ident "anytype");
        mk_param "delimiter" (ty_ident "u8");
      ]
      ~return_type:ty_string
      ~doc:(Some "Read until delimiter or buffer full")
      ();

    (* readLine: read single line *)
    mk_binding
      ~hapl_name:"io_reader_read_line"
      ~zig_path:"std.io.Reader.readUntilDelimiterOrEof"
      ~params:[
        mk_param "self" (ty_ident "Reader");
        mk_param "buffer" (ty_ident "anytype");
        mk_param "delimiter" (ty_ident "u8");
      ]
      ~return_type:(ty_ident "Option")  (* ?[]u8 *)
      ~doc:(Some "Read line, returns null on EOF")
      ();

    (* Writer interface methods *)
    (* write: (bytes: []const u8) -> usize or error *)
    mk_binding
      ~hapl_name:"io_writer_write"
      ~zig_path:"std.io.Writer.write"
      ~params:[
        mk_param "self" (ty_ident "Writer");
        mk_param "bytes" ty_string;
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Write bytes, returns bytes written or error")
      ();

    (* writeAll: write all bytes *)
    mk_binding
      ~hapl_name:"io_writer_write_all"
      ~zig_path:"std.io.Writer.writeAll"
      ~params:[
        mk_param "self" (ty_ident "Writer");
        mk_param "bytes" ty_string;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Write all bytes or return error")
      ();

    (* writeByte: write single byte *)
    mk_binding
      ~hapl_name:"io_writer_write_byte"
      ~zig_path:"std.io.Writer.writeByte"
      ~params:[
        mk_param "self" (ty_ident "Writer");
        mk_param "byte" (ty_ident "u8");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Write single byte")
      ();

    (* writeByteNTimes: write byte N times *)
    mk_binding
      ~hapl_name:"io_writer_write_byte_n"
      ~zig_path:"std.io.Writer.writeByteNTimes"
      ~params:[
        mk_param "self" (ty_ident "Writer");
        mk_param "byte" (ty_ident "u8");
        mk_param "n" ty_uint;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Write byte N times")
      ();

    (* print: formatted print to writer *)
    mk_binding
      ~hapl_name:"io_writer_print"
      ~zig_path:"std.io.Writer.print"
      ~params:[
        mk_param "self" (ty_ident "Writer");
        mk_param ~is_comptime:true "fmt" ty_string;
        mk_param "args" (ty_ident "anytype");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Print formatted string to writer")
      ();

    (* BufferedReader: buffered reading *)
    mk_binding
      ~hapl_name:"io_buffered_reader"
      ~zig_path:"std.io.bufferedReader"
      ~params:[mk_param "unbuffered_reader" (ty_ident "Reader")]
      ~return_type:(ty_ident "BufferedReader")
      ~doc:(Some "Create buffered reader wrapper")
      ();

    (* BufferedWriter: buffered writing *)
    mk_binding
      ~hapl_name:"io_buffered_writer"
      ~zig_path:"std.io.bufferedWriter"
      ~params:[mk_param "unbuffered_writer" (ty_ident "Writer")]
      ~return_type:(ty_ident "BufferedWriter")
      ~doc:(Some "Create buffered writer wrapper")
      ();

    (* fixedBufferStream: stream from fixed buffer *)
    mk_binding
      ~hapl_name:"io_fixed_buffer_stream"
      ~zig_path:"std.io.fixedBufferStream"
      ~params:[mk_param "buffer" (ty_ident "anytype")]
      ~return_type:(ty_ident "FixedBufferStream")
      ~doc:(Some "Create stream backed by fixed buffer")
      ();

    (* countingWriter: writer that counts bytes *)
    mk_binding
      ~hapl_name:"io_counting_writer"
      ~zig_path:"std.io.countingWriter"
      ~params:[mk_param "child_writer" (ty_ident "Writer")]
      ~return_type:(ty_ident "CountingWriter")
      ~doc:(Some "Create writer that counts bytes written")
      ();

    (* null_writer: writer that discards output *)
    mk_binding
      ~hapl_name:"io_null_writer"
      ~zig_path:"std.io.null_writer"
      ~params:[]
      ~return_type:(ty_ident "Writer")
      ~doc:(Some "Get writer that discards all output")
      ();

    (* tee: writer that writes to two destinations *)
    mk_binding
      ~hapl_name:"io_tee"
      ~zig_path:"std.io.tee"
      ~params:[
        mk_param "writer1" (ty_ident "Writer");
        mk_param "writer2" (ty_ident "Writer");
      ]
      ~return_type:(ty_ident "Writer")
      ~doc:(Some "Create tee writer that writes to two destinations")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
