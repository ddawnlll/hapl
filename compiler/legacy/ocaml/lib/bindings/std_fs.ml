(* lib/bindings/std_fs.ml *)
(** Zig std.fs module bindings for HAPL
    
    Provides file system operations.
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
(* std.fs Bindings                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* cwd: Get current working directory *)
    mk_binding
      ~hapl_name:"fs_cwd"
      ~zig_path:"std.fs.cwd"
      ~params:[]
      ~return_type:(ty_ident "Dir")
      ~doc:(Some "Get current working directory as Dir")
      ();

    (* openFile: open a file *)
    mk_binding
      ~hapl_name:"fs_open_file"
      ~zig_path:"std.fs.openFileAbsolute"
      ~params:[
        mk_param "path" ty_string;
        mk_param "flags" (ty_ident "OpenFlags");
      ]
      ~return_type:(ty_ident "File")
      ~doc:(Some "Open file at absolute path")
      ();

    (* createFile: create a file *)
    mk_binding
      ~hapl_name:"fs_create_file"
      ~zig_path:"std.fs.createFileAbsolute"
      ~params:[
        mk_param "path" ty_string;
        mk_param "flags" (ty_ident "CreateFlags");
      ]
      ~return_type:(ty_ident "File")
      ~doc:(Some "Create file at absolute path")
      ();

    (* deleteFile: delete a file *)
    mk_binding
      ~hapl_name:"fs_delete_file"
      ~zig_path:"std.fs.deleteFileAbsolute"
      ~params:[mk_param "path" ty_string]
      ~return_type:ty_unit
      ~doc:(Some "Delete file at absolute path")
      ();

    (* makeDir: create directory *)
    mk_binding
      ~hapl_name:"fs_make_dir"
      ~zig_path:"std.fs.makeDirAbsolute"
      ~params:[mk_param "path" ty_string]
      ~return_type:ty_unit
      ~doc:(Some "Create directory at absolute path")
      ();

    (* deleteDir: delete directory *)
    mk_binding
      ~hapl_name:"fs_delete_dir"
      ~zig_path:"std.fs.deleteDirAbsolute"
      ~params:[mk_param "path" ty_string]
      ~return_type:ty_unit
      ~doc:(Some "Delete directory at absolute path")
      ();

    (* Dir.openFile: open file relative to dir *)
    mk_binding
      ~hapl_name:"fs_dir_open_file"
      ~zig_path:"std.fs.Dir.openFile"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
        mk_param "flags" (ty_ident "OpenFlags");
      ]
      ~return_type:(ty_ident "File")
      ~doc:(Some "Open file relative to directory")
      ();

    (* Dir.createFile: create file relative to dir *)
    mk_binding
      ~hapl_name:"fs_dir_create_file"
      ~zig_path:"std.fs.Dir.createFile"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
        mk_param "flags" (ty_ident "CreateFlags");
      ]
      ~return_type:(ty_ident "File")
      ~doc:(Some "Create file relative to directory")
      ();

    (* Dir.readFile: read entire file contents *)
    mk_binding
      ~hapl_name:"fs_dir_read_file"
      ~zig_path:"std.fs.Dir.readFile"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
        mk_param "allocator" (ty_ident "Allocator");
      ]
      ~return_type:ty_string  (* []u8 *)
      ~doc:(Some "Read entire file contents into memory")
      ();

    (* Dir.readFileAlloc: read file with allocator *)
    mk_binding
      ~hapl_name:"fs_dir_read_file_alloc"
      ~zig_path:"std.fs.Dir.readFileAlloc"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "allocator" (ty_ident "Allocator");
        mk_param "path" ty_string;
        mk_param "max_size" (ty_ident "usize");
      ]
      ~return_type:ty_string
      ~doc:(Some "Read file contents with allocator and max size")
      ();

    (* Dir.writeFile: write contents to file *)
    mk_binding
      ~hapl_name:"fs_dir_write_file"
      ~zig_path:"std.fs.Dir.writeFile"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
        mk_param "data" ty_string;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Write data to file, creating or truncating it")
      ();

    (* Dir.deleteFile: delete file relative to dir *)
    mk_binding
      ~hapl_name:"fs_dir_delete_file"
      ~zig_path:"std.fs.Dir.deleteFile"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Delete file relative to directory")
      ();

    (* Dir.makeDir: create subdirectory *)
    mk_binding
      ~hapl_name:"fs_dir_make_dir"
      ~zig_path:"std.fs.Dir.makeDir"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Create subdirectory")
      ();

    (* Dir.makePath: create directory path (mkdir -p) *)
    mk_binding
      ~hapl_name:"fs_dir_make_path"
      ~zig_path:"std.fs.Dir.makePath"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Create directory path recursively")
      ();

    (* Dir.deleteDir: delete subdirectory *)
    mk_binding
      ~hapl_name:"fs_dir_delete_dir"
      ~zig_path:"std.fs.Dir.deleteDir"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Delete subdirectory")
      ();

    (* Dir.deleteDirTree: delete directory recursively *)
    mk_binding
      ~hapl_name:"fs_dir_delete_tree"
      ~zig_path:"std.fs.Dir.deleteTree"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
      ]
      ~return_type:ty_unit
      ~doc:(Some "Delete directory and all contents recursively")
      ();

    (* Dir.openDir: open subdirectory *)
    mk_binding
      ~hapl_name:"fs_dir_open_dir"
      ~zig_path:"std.fs.Dir.openDir"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "path" ty_string;
        mk_param "flags" (ty_ident "OpenDirOptions");
      ]
      ~return_type:(ty_ident "Dir")
      ~doc:(Some "Open subdirectory")
      ();

    (* Dir.iterate: iterate directory contents *)
    mk_binding
      ~hapl_name:"fs_dir_iterate"
      ~zig_path:"std.fs.Dir.iterate"
      ~params:[mk_param "self" (ty_ident "Dir")]
      ~return_type:(ty_ident "Iterator")
      ~doc:(Some "Get iterator over directory entries")
      ();

    (* Dir.walk: walk directory tree *)
    mk_binding
      ~hapl_name:"fs_dir_walk"
      ~zig_path:"std.fs.Dir.walk"
      ~params:[
        mk_param "self" (ty_ident "Dir");
        mk_param "allocator" (ty_ident "Allocator");
      ]
      ~return_type:(ty_ident "Walker")
      ~doc:(Some "Get walker for recursive directory traversal")
      ();

    (* File.close: close file *)
    mk_binding
      ~hapl_name:"fs_file_close"
      ~zig_path:"std.fs.File.close"
      ~params:[mk_param "self" (ty_ident "File")]
      ~return_type:ty_unit
      ~doc:(Some "Close file")
      ();

    (* File.reader: get reader from file *)
    mk_binding
      ~hapl_name:"fs_file_reader"
      ~zig_path:"std.fs.File.reader"
      ~params:[mk_param "self" (ty_ident "File")]
      ~return_type:(ty_ident "Reader")
      ~doc:(Some "Get reader interface for file")
      ();

    (* File.writer: get writer from file *)
    mk_binding
      ~hapl_name:"fs_file_writer"
      ~zig_path:"std.fs.File.writer"
      ~params:[mk_param "self" (ty_ident "File")]
      ~return_type:(ty_ident "Writer")
      ~doc:(Some "Get writer interface for file")
      ();

    (* File.seekTo: seek to position *)
    mk_binding
      ~hapl_name:"fs_file_seek_to"
      ~zig_path:"std.fs.File.seekTo"
      ~params:[
        mk_param "self" (ty_ident "File");
        mk_param "pos" (ty_ident "u64");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Seek to absolute position")
      ();

    (* File.getPos: get current position *)
    mk_binding
      ~hapl_name:"fs_file_get_pos"
      ~zig_path:"std.fs.File.getPos"
      ~params:[mk_param "self" (ty_ident "File")]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Get current file position")
      ();

    (* File.getEndPos: get file size *)
    mk_binding
      ~hapl_name:"fs_file_get_size"
      ~zig_path:"std.fs.File.getEndPos"
      ~params:[mk_param "self" (ty_ident "File")]
      ~return_type:(ty_ident "u64")
      ~doc:(Some "Get file size (end position)")
      ();

    (* File.stat: get file metadata *)
    mk_binding
      ~hapl_name:"fs_file_stat"
      ~zig_path:"std.fs.File.stat"
      ~params:[mk_param "self" (ty_ident "File")]
      ~return_type:(ty_ident "Stat")
      ~doc:(Some "Get file metadata")
      ();

    (* path.basename: get filename from path *)
    mk_binding
      ~hapl_name:"fs_path_basename"
      ~zig_path:"std.fs.path.basename"
      ~params:[mk_param "path" ty_string]
      ~return_type:ty_string
      ~doc:(Some "Get filename component from path")
      ();

    (* path.dirname: get directory from path *)
    mk_binding
      ~hapl_name:"fs_path_dirname"
      ~zig_path:"std.fs.path.dirname"
      ~params:[mk_param "path" ty_string]
      ~return_type:(ty_ident "Option")  (* ?[]const u8 *)
      ~doc:(Some "Get directory component from path")
      ();

    (* path.extension: get file extension *)
    mk_binding
      ~hapl_name:"fs_path_extension"
      ~zig_path:"std.fs.path.extension"
      ~params:[mk_param "path" ty_string]
      ~return_type:ty_string
      ~doc:(Some "Get file extension from path")
      ();

    (* path.join: join path components *)
    mk_binding
      ~hapl_name:"fs_path_join"
      ~zig_path:"std.fs.path.join"
      ~params:[
        mk_param "allocator" (ty_ident "Allocator");
        mk_param "paths" (ty_ident "anytype");
      ]
      ~return_type:ty_string
      ~doc:(Some "Join path components")
      ();

    (* path.isAbsolute: check if path is absolute *)
    mk_binding
      ~hapl_name:"fs_path_is_absolute"
      ~zig_path:"std.fs.path.isAbsolute"
      ~params:[mk_param "path" ty_string]
      ~return_type:ty_bool
      ~doc:(Some "Check if path is absolute")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
