(* lib/bindings/std_json.ml *)
(** Zig std.json module bindings for HAPL
    
    Provides JSON parsing and serialization.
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
(* std.json Bindings                                                            *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bindings =
  let open Binding in
  [
    (* parseFromSlice: parse JSON from string *)
    mk_binding
      ~hapl_name:"json_parse"
      ~zig_path:"std.json.parseFromSlice"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "allocator" (ty_ident "Allocator");
        mk_param "input" ty_string;
        mk_param "options" (ty_ident "ParseOptions");
      ]
      ~return_type:(ty_ident "anytype")  (* T or error *)
      ~doc:(Some "Parse JSON string into type T")
      ();

    (* parseFromSliceLeaky: parse without tracking allocations *)
    mk_binding
      ~hapl_name:"json_parse_leaky"
      ~zig_path:"std.json.parseFromSliceLeaky"
      ~params:[
        mk_param ~is_comptime:true "T" (ty_ident "type");
        mk_param "allocator" (ty_ident "Allocator");
        mk_param "input" ty_string;
        mk_param "options" (ty_ident "ParseOptions");
      ]
      ~return_type:(ty_ident "anytype")
      ~doc:(Some "Parse JSON without freeing intermediate allocations")
      ();

    (* stringify: serialize to JSON string *)
    mk_binding
      ~hapl_name:"json_stringify"
      ~zig_path:"std.json.stringify"
      ~params:[
        mk_param "value" (ty_ident "anytype");
        mk_param "options" (ty_ident "StringifyOptions");
      ]
      ~return_type:ty_string
      ~doc:(Some "Serialize value to JSON string")
      ();

    (* stringifyAlloc: stringify with allocator *)
    mk_binding
      ~hapl_name:"json_stringify_alloc"
      ~zig_path:"std.json.stringifyAlloc"
      ~params:[
        mk_param "allocator" (ty_ident "Allocator");
        mk_param "value" (ty_ident "anytype");
        mk_param "options" (ty_ident "StringifyOptions");
      ]
      ~return_type:ty_string
      ~doc:(Some "Serialize value to allocated JSON string")
      ();

    (* Value: dynamic JSON value *)
    (* Value.get: get nested value by key *)
    mk_binding
      ~hapl_name:"json_value_get"
      ~zig_path:"std.json.Value.get"
      ~params:[
        mk_param "self" (ty_ident "Value");
        mk_param "key" ty_string;
      ]
      ~return_type:(ty_ident "Option")  (* ?Value *)
      ~doc:(Some "Get nested JSON value by key")
      ();

    (* Value.array: get as array *)
    mk_binding
      ~hapl_name:"json_value_array"
      ~zig_path:"std.json.Value.array"
      ~params:[mk_param "self" (ty_ident "Value")]
      ~return_type:(ty_ident "Option")  (* ?Array *)
      ~doc:(Some "Get JSON value as array")
      ();

    (* Value.object: get as object *)
    mk_binding
      ~hapl_name:"json_value_object"
      ~zig_path:"std.json.Value.object"
      ~params:[mk_param "self" (ty_ident "Value")]
      ~return_type:(ty_ident "Option")  (* ?ObjectMap *)
      ~doc:(Some "Get JSON value as object")
      ();

    (* Value.string: get as string *)
    mk_binding
      ~hapl_name:"json_value_string"
      ~zig_path:"std.json.Value.string"
      ~params:[mk_param "self" (ty_ident "Value")]
      ~return_type:(ty_ident "Option")  (* ?[]const u8 *)
      ~doc:(Some "Get JSON value as string")
      ();

    (* Value.integer: get as integer *)
    mk_binding
      ~hapl_name:"json_value_integer"
      ~zig_path:"std.json.Value.integer"
      ~params:[mk_param "self" (ty_ident "Value")]
      ~return_type:(ty_ident "Option")  (* ?i64 *)
      ~doc:(Some "Get JSON value as integer")
      ();

    (* Value.float: get as float *)
    mk_binding
      ~hapl_name:"json_value_float"
      ~zig_path:"std.json.Value.float"
      ~params:[mk_param "self" (ty_ident "Value")]
      ~return_type:(ty_ident "Option")  (* ?f64 *)
      ~doc:(Some "Get JSON value as float")
      ();

    (* Value.bool: get as bool *)
    mk_binding
      ~hapl_name:"json_value_bool"
      ~zig_path:"std.json.Value.bool"
      ~params:[mk_param "self" (ty_ident "Value")]
      ~return_type:(ty_ident "Option")  (* ?bool *)
      ~doc:(Some "Get JSON value as boolean")
      ();

    (* Value.isNull: check if null *)
    mk_binding
      ~hapl_name:"json_value_is_null"
      ~zig_path:"std.json.Value.isNull"
      ~params:[mk_param "self" (ty_ident "Value")]
      ~return_type:ty_bool
      ~doc:(Some "Check if JSON value is null")
      ();

    (* Validator: JSON validation *)
    mk_binding
      ~hapl_name:"json_validate"
      ~zig_path:"std.json.validate"
      ~params:[
        mk_param "allocator" (ty_ident "Allocator");
        mk_param "input" ty_string;
      ]
      ~return_type:ty_bool
      ~doc:(Some "Validate JSON string syntax")
      ();

    (* Scanner: low-level JSON scanner *)
    mk_binding
      ~hapl_name:"json_scanner_init"
      ~zig_path:"std.json.Scanner.init"
      ~params:[
        mk_param "allocator" (ty_ident "Allocator");
        mk_param "input" ty_string;
      ]
      ~return_type:(ty_ident "Scanner")
      ~doc:(Some "Initialize JSON scanner for token-by-token parsing")
      ();

    mk_binding
      ~hapl_name:"json_scanner_next"
      ~zig_path:"std.json.Scanner.next"
      ~params:[mk_param "self" (ty_ident "Scanner")]
      ~return_type:(ty_ident "Token")
      ~doc:(Some "Get next JSON token")
      ();

    mk_binding
      ~hapl_name:"json_scanner_deinit"
      ~zig_path:"std.json.Scanner.deinit"
      ~params:[mk_param "self" (ty_ident "Scanner")]
      ~return_type:ty_unit
      ~doc:(Some "Deinitialize JSON scanner")
      ();

    (* Parsed: fully parsed JSON document *)
    mk_binding
      ~hapl_name:"json_parsed_deinit"
      ~zig_path:"std.json.Parsed.deinit"
      ~params:[mk_param "self" (ty_ident "Parsed")]
      ~return_type:ty_unit
      ~doc:(Some "Free all memory from parsed JSON")
      ();

    mk_binding
      ~hapl_name:"json_parsed_value"
      ~zig_path:"std.json.Parsed.value"
      ~params:[mk_param "self" (ty_ident "Parsed")]
      ~return_type:(ty_ident "Value")
      ~doc:(Some "Get root value from parsed JSON")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings
