(* lib/bindings/zig_builtins.ml *)
(** Zig builtin functions (@-prefixed) as HAPL module bindings
    
    All Zig builtins are exposed through the `builtin` module namespace.
    For example: @addWithOverflow becomes builtin.add_with_overflow
*)

module Core = Haplc_core.Core
module Parsed = Haplc_parser.Ast

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Helpers                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let dummy_loc = Parsed.dummy_loc
let mk_ty value : Core.type_expr = { Parsed.loc = dummy_loc; value }

let ty_int = mk_ty Core.TyInt
let ty_uint = mk_ty Core.TyUInt
let ty_float = mk_ty Core.TyFloat
let ty_bool = mk_ty Core.TyBool
let ty_string = mk_ty Core.TyString
let ty_unit = mk_ty Core.TyUnit
let ty_ident name = mk_ty (Core.TyIdent name)

(* Common type shortcuts *)
let ty_anytype = ty_ident "anytype"
let ty_type = ty_ident "type"
let ty_usize = ty_ident "usize"
let ty_u1 = ty_ident "u1"
let ty_u8 = ty_ident "u8"
let ty_u32 = ty_ident "u32"
let ty_i32 = ty_ident "i32"
let ty_comptime_int = ty_ident "comptime_int"
let ty_noreturn = ty_ident "noreturn"
let ty_ptr = ty_ident "pointer"

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Arithmetic Builtins                                                          *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let arithmetic_bindings =
  let open Binding in
  [
    (* @addWithOverflow *)
    mk_binding
      ~hapl_name:"add_with_overflow"
      ~zig_path:"@addWithOverflow"
      ~params:[mk_param "a" ty_anytype; mk_param "b" ty_anytype]
      ~return_type:(ty_ident "OverflowResult")
      ~doc:(Some "Performs a + b, returns result and overflow bit")
      ();

    (* @subWithOverflow *)
    mk_binding
      ~hapl_name:"sub_with_overflow"
      ~zig_path:"@subWithOverflow"
      ~params:[mk_param "a" ty_anytype; mk_param "b" ty_anytype]
      ~return_type:(ty_ident "OverflowResult")
      ~doc:(Some "Performs a - b, returns result and overflow bit")
      ();

    (* @mulWithOverflow *)
    mk_binding
      ~hapl_name:"mul_with_overflow"
      ~zig_path:"@mulWithOverflow"
      ~params:[mk_param "a" ty_anytype; mk_param "b" ty_anytype]
      ~return_type:(ty_ident "OverflowResult")
      ~doc:(Some "Performs a * b, returns result and overflow bit")
      ();

    (* @shlWithOverflow *)
    mk_binding
      ~hapl_name:"shl_with_overflow"
      ~zig_path:"@shlWithOverflow"
      ~params:[mk_param "a" ty_anytype; mk_param "shift_amt" ty_anytype]
      ~return_type:(ty_ident "OverflowResult")
      ~doc:(Some "Performs left shift, returns result and overflow bit")
      ();

    (* @divExact *)
    mk_binding
      ~hapl_name:"div_exact"
      ~zig_path:"@divExact"
      ~params:[mk_param "numerator" ty_anytype; mk_param "denominator" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Exact division, panics if remainder != 0")
      ();

    (* @divFloor *)
    mk_binding
      ~hapl_name:"div_floor"
      ~zig_path:"@divFloor"
      ~params:[mk_param "numerator" ty_anytype; mk_param "denominator" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Floored division, rounds toward negative infinity")
      ();

    (* @divTrunc *)
    mk_binding
      ~hapl_name:"div_trunc"
      ~zig_path:"@divTrunc"
      ~params:[mk_param "numerator" ty_anytype; mk_param "denominator" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Truncated division, rounds toward zero")
      ();

    (* @mod *)
    mk_binding
      ~hapl_name:"mod"
      ~zig_path:"@mod"
      ~params:[mk_param "numerator" ty_anytype; mk_param "denominator" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Modulus division")
      ();

    (* @rem *)
    mk_binding
      ~hapl_name:"rem"
      ~zig_path:"@rem"
      ~params:[mk_param "numerator" ty_anytype; mk_param "denominator" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Remainder division")
      ();

    (* @mulAdd *)
    mk_binding
      ~hapl_name:"mul_add"
      ~zig_path:"@mulAdd"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param "a" ty_anytype;
        mk_param "b" ty_anytype;
        mk_param "c" ty_anytype;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Fused multiply-add: (a * b) + c with single rounding")
      ();

    (* @min *)
    mk_binding
      ~hapl_name:"min"
      ~zig_path:"@min"
      ~params:[mk_param "a" ty_anytype; mk_param "b" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Returns the minimum of two values")
      ();

    (* @max *)
    mk_binding
      ~hapl_name:"max"
      ~zig_path:"@max"
      ~params:[mk_param "a" ty_anytype; mk_param "b" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Returns the maximum of two values")
      ();

    (* @abs *)
    mk_binding
      ~hapl_name:"abs"
      ~zig_path:"@abs"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Returns absolute value")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Math/Trig Builtins                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let math_bindings =
  let open Binding in
  [
    (* @sqrt *)
    mk_binding
      ~hapl_name:"sqrt"
      ~zig_path:"@sqrt"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Square root using hardware instruction")
      ();

    (* @sin *)
    mk_binding
      ~hapl_name:"sin"
      ~zig_path:"@sin"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Sine function (radians)")
      ();

    (* @cos *)
    mk_binding
      ~hapl_name:"cos"
      ~zig_path:"@cos"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Cosine function (radians)")
      ();

    (* @tan *)
    mk_binding
      ~hapl_name:"tan"
      ~zig_path:"@tan"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Tangent function (radians)")
      ();

    (* @exp *)
    mk_binding
      ~hapl_name:"exp"
      ~zig_path:"@exp"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Base-e exponential")
      ();

    (* @exp2 *)
    mk_binding
      ~hapl_name:"exp2"
      ~zig_path:"@exp2"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Base-2 exponential")
      ();

    (* @log *)
    mk_binding
      ~hapl_name:"log"
      ~zig_path:"@log"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Natural logarithm")
      ();

    (* @log2 *)
    mk_binding
      ~hapl_name:"log2"
      ~zig_path:"@log2"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Base-2 logarithm")
      ();

    (* @log10 *)
    mk_binding
      ~hapl_name:"log10"
      ~zig_path:"@log10"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Base-10 logarithm")
      ();

    (* @floor *)
    mk_binding
      ~hapl_name:"floor"
      ~zig_path:"@floor"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Round down to nearest integer")
      ();

    (* @ceil *)
    mk_binding
      ~hapl_name:"ceil"
      ~zig_path:"@ceil"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Round up to nearest integer")
      ();

    (* @trunc *)
    mk_binding
      ~hapl_name:"trunc"
      ~zig_path:"@trunc"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Round toward zero")
      ();

    (* @round *)
    mk_binding
      ~hapl_name:"round"
      ~zig_path:"@round"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Round to nearest integer, away from zero")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Bit Manipulation Builtins                                                    *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let bit_bindings =
  let open Binding in
  [
    (* @clz - count leading zeros *)
    mk_binding
      ~hapl_name:"clz"
      ~zig_path:"@clz"
      ~params:[mk_param "operand" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Count leading zeros")
      ();

    (* @ctz - count trailing zeros *)
    mk_binding
      ~hapl_name:"ctz"
      ~zig_path:"@ctz"
      ~params:[mk_param "operand" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Count trailing zeros")
      ();

    (* @popCount *)
    mk_binding
      ~hapl_name:"pop_count"
      ~zig_path:"@popCount"
      ~params:[mk_param "operand" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Population count - number of 1 bits")
      ();

    (* @byteSwap *)
    mk_binding
      ~hapl_name:"byte_swap"
      ~zig_path:"@byteSwap"
      ~params:[mk_param "operand" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Swap byte order (endianness conversion)")
      ();

    (* @bitReverse *)
    mk_binding
      ~hapl_name:"bit_reverse"
      ~zig_path:"@bitReverse"
      ~params:[mk_param "integer" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Reverse bit pattern")
      ();

    (* @shlExact *)
    mk_binding
      ~hapl_name:"shl_exact"
      ~zig_path:"@shlExact"
      ~params:[mk_param "value" ty_anytype; mk_param "shift_amt" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Left shift, undefined if bits shifted out")
      ();

    (* @shrExact *)
    mk_binding
      ~hapl_name:"shr_exact"
      ~zig_path:"@shrExact"
      ~params:[mk_param "value" ty_anytype; mk_param "shift_amt" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Right shift, undefined if bits shifted out")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Casting Builtins                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let cast_bindings =
  let open Binding in
  [
    (* @as *)
    mk_binding
      ~hapl_name:"as"
      ~zig_path:"@as"
      ~params:[mk_param ~is_comptime:true "T" ty_type; mk_param "expression" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Type coercion when conversion is safe")
      ();

    (* @bitCast *)
    mk_binding
      ~hapl_name:"bit_cast"
      ~zig_path:"@bitCast"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Reinterpret bits as different type")
      ();

    (* @intCast *)
    mk_binding
      ~hapl_name:"int_cast"
      ~zig_path:"@intCast"
      ~params:[mk_param "int" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert between integer types")
      ();

    (* @floatCast *)
    mk_binding
      ~hapl_name:"float_cast"
      ~zig_path:"@floatCast"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert between float types")
      ();

    (* @intFromFloat *)
    mk_binding
      ~hapl_name:"int_from_float"
      ~zig_path:"@intFromFloat"
      ~params:[mk_param "float" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert float to integer")
      ();

    (* @floatFromInt *)
    mk_binding
      ~hapl_name:"float_from_int"
      ~zig_path:"@floatFromInt"
      ~params:[mk_param "int" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert integer to float")
      ();

    (* @truncate *)
    mk_binding
      ~hapl_name:"truncate"
      ~zig_path:"@truncate"
      ~params:[mk_param "integer" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Truncate integer to smaller type")
      ();

    (* @intFromBool *)
    mk_binding
      ~hapl_name:"int_from_bool"
      ~zig_path:"@intFromBool"
      ~params:[mk_param "value" ty_bool]
      ~return_type:ty_u1
      ~doc:(Some "Convert bool to u1")
      ();

    (* @intFromEnum *)
    mk_binding
      ~hapl_name:"int_from_enum"
      ~zig_path:"@intFromEnum"
      ~params:[mk_param "enum_or_tagged_union" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert enum to integer tag type")
      ();

    (* @enumFromInt *)
    mk_binding
      ~hapl_name:"enum_from_int"
      ~zig_path:"@enumFromInt"
      ~params:[mk_param "integer" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert integer to enum value")
      ();

    (* @intFromError *)
    mk_binding
      ~hapl_name:"int_from_error"
      ~zig_path:"@intFromError"
      ~params:[mk_param "err" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert error to integer")
      ();

    (* @errorFromInt *)
    mk_binding
      ~hapl_name:"error_from_int"
      ~zig_path:"@errorFromInt"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert integer to error")
      ();

    (* @errorCast *)
    mk_binding
      ~hapl_name:"error_cast"
      ~zig_path:"@errorCast"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert between error set types")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Pointer Builtins                                                             *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let pointer_bindings =
  let open Binding in
  [
    (* @ptrCast *)
    mk_binding
      ~hapl_name:"ptr_cast"
      ~zig_path:"@ptrCast"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert pointer to different pointer type")
      ();

    (* @ptrFromInt *)
    mk_binding
      ~hapl_name:"ptr_from_int"
      ~zig_path:"@ptrFromInt"
      ~params:[mk_param "address" ty_usize]
      ~return_type:ty_anytype
      ~doc:(Some "Convert integer to pointer")
      ();

    (* @intFromPtr *)
    mk_binding
      ~hapl_name:"int_from_ptr"
      ~zig_path:"@intFromPtr"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_usize
      ~doc:(Some "Convert pointer to integer address")
      ();

    (* @alignCast *)
    mk_binding
      ~hapl_name:"align_cast"
      ~zig_path:"@alignCast"
      ~params:[mk_param "ptr" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Change pointer alignment")
      ();

    (* @constCast *)
    mk_binding
      ~hapl_name:"const_cast"
      ~zig_path:"@constCast"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Remove const qualifier from pointer")
      ();

    (* @volatileCast *)
    mk_binding
      ~hapl_name:"volatile_cast"
      ~zig_path:"@volatileCast"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Remove volatile qualifier from pointer")
      ();

    (* @addrSpaceCast *)
    mk_binding
      ~hapl_name:"addr_space_cast"
      ~zig_path:"@addrSpaceCast"
      ~params:[mk_param "ptr" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Convert pointer between address spaces")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Memory Builtins                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let memory_bindings =
  let open Binding in
  [
    (* @memcpy *)
    mk_binding
      ~hapl_name:"memcpy"
      ~zig_path:"@memcpy"
      ~params:[mk_param "dest" ty_anytype; mk_param "source" ty_anytype]
      ~return_type:ty_unit
      ~doc:(Some "Copy bytes from source to dest (non-overlapping)")
      ();

    (* @memset *)
    mk_binding
      ~hapl_name:"memset"
      ~zig_path:"@memset"
      ~params:[mk_param "dest" ty_anytype; mk_param "elem" ty_anytype]
      ~return_type:ty_unit
      ~doc:(Some "Set all elements to a value")
      ();

    (* @memmove *)
    mk_binding
      ~hapl_name:"memmove"
      ~zig_path:"@memmove"
      ~params:[mk_param "dest" ty_anytype; mk_param "source" ty_anytype]
      ~return_type:ty_unit
      ~doc:(Some "Copy bytes from source to dest (may overlap)")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Atomic Builtins                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let atomic_bindings =
  let open Binding in
  [
    (* @atomicLoad *)
    mk_binding
      ~hapl_name:"atomic_load"
      ~zig_path:"@atomicLoad"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param "ptr" ty_anytype;
        mk_param ~is_comptime:true "ordering" (ty_ident "AtomicOrder");
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Atomically load a value")
      ();

    (* @atomicStore *)
    mk_binding
      ~hapl_name:"atomic_store"
      ~zig_path:"@atomicStore"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param "ptr" ty_anytype;
        mk_param "value" ty_anytype;
        mk_param ~is_comptime:true "ordering" (ty_ident "AtomicOrder");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Atomically store a value")
      ();

    (* @atomicRmw *)
    mk_binding
      ~hapl_name:"atomic_rmw"
      ~zig_path:"@atomicRmw"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param "ptr" ty_anytype;
        mk_param ~is_comptime:true "op" (ty_ident "AtomicRmwOp");
        mk_param "operand" ty_anytype;
        mk_param ~is_comptime:true "ordering" (ty_ident "AtomicOrder");
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Atomic read-modify-write operation")
      ();

    (* @cmpxchgStrong *)
    mk_binding
      ~hapl_name:"cmpxchg_strong"
      ~zig_path:"@cmpxchgStrong"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param "ptr" ty_anytype;
        mk_param "expected_value" ty_anytype;
        mk_param "new_value" ty_anytype;
        mk_param ~is_comptime:true "success_order" (ty_ident "AtomicOrder");
        mk_param ~is_comptime:true "fail_order" (ty_ident "AtomicOrder");
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Strong compare-and-exchange")
      ();

    (* @cmpxchgWeak *)
    mk_binding
      ~hapl_name:"cmpxchg_weak"
      ~zig_path:"@cmpxchgWeak"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param "ptr" ty_anytype;
        mk_param "expected_value" ty_anytype;
        mk_param "new_value" ty_anytype;
        mk_param ~is_comptime:true "success_order" (ty_ident "AtomicOrder");
        mk_param ~is_comptime:true "fail_order" (ty_ident "AtomicOrder");
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Weak compare-and-exchange (may fail spuriously)")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Introspection Builtins                                                  *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let type_info_bindings =
  let open Binding in
  [
    (* @typeInfo *)
    mk_binding
      ~hapl_name:"type_info"
      ~zig_path:"@typeInfo"
      ~params:[mk_param ~is_comptime:true "T" ty_type]
      ~return_type:(ty_ident "TypeInfo")
      ~is_comptime:true
      ~doc:(Some "Get type reflection information")
      ();

    (* @typeName *)
    mk_binding
      ~hapl_name:"type_name"
      ~zig_path:"@typeName"
      ~params:[mk_param "T" ty_type]
      ~return_type:ty_string
      ~is_comptime:true
      ~doc:(Some "Get string representation of type name")
      ();

    (* @TypeOf *)
    mk_binding
      ~hapl_name:"type_of"
      ~zig_path:"@TypeOf"
      ~params:[mk_param "expr" ty_anytype]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Get type of expression")
      ();

    (* @sizeOf *)
    mk_binding
      ~hapl_name:"size_of"
      ~zig_path:"@sizeOf"
      ~params:[mk_param ~is_comptime:true "T" ty_type]
      ~return_type:ty_comptime_int
      ~is_comptime:true
      ~doc:(Some "Get size of type in bytes")
      ();

    (* @bitSizeOf *)
    mk_binding
      ~hapl_name:"bit_size_of"
      ~zig_path:"@bitSizeOf"
      ~params:[mk_param ~is_comptime:true "T" ty_type]
      ~return_type:ty_comptime_int
      ~is_comptime:true
      ~doc:(Some "Get size of type in bits")
      ();

    (* @alignOf *)
    mk_binding
      ~hapl_name:"align_of"
      ~zig_path:"@alignOf"
      ~params:[mk_param ~is_comptime:true "T" ty_type]
      ~return_type:ty_comptime_int
      ~is_comptime:true
      ~doc:(Some "Get alignment of type in bytes")
      ();

    (* @offsetOf *)
    mk_binding
      ~hapl_name:"offset_of"
      ~zig_path:"@offsetOf"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param ~is_comptime:true "field_name" ty_string;
      ]
      ~return_type:ty_comptime_int
      ~is_comptime:true
      ~doc:(Some "Get byte offset of struct field")
      ();

    (* @bitOffsetOf *)
    mk_binding
      ~hapl_name:"bit_offset_of"
      ~zig_path:"@bitOffsetOf"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param ~is_comptime:true "field_name" ty_string;
      ]
      ~return_type:ty_comptime_int
      ~is_comptime:true
      ~doc:(Some "Get bit offset of field in packed struct")
      ();

    (* @hasField *)
    mk_binding
      ~hapl_name:"has_field"
      ~zig_path:"@hasField"
      ~params:[
        mk_param ~is_comptime:true "Container" ty_type;
        mk_param ~is_comptime:true "name" ty_string;
      ]
      ~return_type:ty_bool
      ~is_comptime:true
      ~doc:(Some "Check if type has a field")
      ();

    (* @hasDecl *)
    mk_binding
      ~hapl_name:"has_decl"
      ~zig_path:"@hasDecl"
      ~params:[
        mk_param ~is_comptime:true "Container" ty_type;
        mk_param ~is_comptime:true "name" ty_string;
      ]
      ~return_type:ty_bool
      ~is_comptime:true
      ~doc:(Some "Check if type has a declaration")
      ();

    (* @Type *)
    mk_binding
      ~hapl_name:"type"
      ~zig_path:"@Type"
      ~params:[mk_param ~is_comptime:true "info" (ty_ident "TypeInfo")]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Reify type from TypeInfo")
      ();

    (* @field *)
    mk_binding
      ~hapl_name:"field"
      ~zig_path:"@field"
      ~params:[
        mk_param "lhs" ty_anytype;
        mk_param ~is_comptime:true "field_name" ty_string;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Access field by comptime string name")
      ();

    (* @fieldParentPtr *)
    mk_binding
      ~hapl_name:"field_parent_ptr"
      ~zig_path:"@fieldParentPtr"
      ~params:[
        mk_param ~is_comptime:true "field_name" ty_string;
        mk_param "field_ptr" ty_anytype;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Get pointer to parent struct from field pointer")
      ();

    (* @FieldType *)
    mk_binding
      ~hapl_name:"field_type"
      ~zig_path:"@FieldType"
      ~params:[
        mk_param ~is_comptime:true "Type" ty_type;
        mk_param ~is_comptime:true "field_name" ty_string;
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Get type of a struct field")
      ();

    (* @This *)
    mk_binding
      ~hapl_name:"this"
      ~zig_path:"@This"
      ~params:[]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Get innermost struct/enum/union type")
      ();

    (* @EnumLiteral *)
    mk_binding
      ~hapl_name:"enum_literal"
      ~zig_path:"@EnumLiteral"
      ~params:[]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Get enum literal type")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Type Construction Builtins                                                   *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let type_construct_bindings =
  let open Binding in
  [
    (* @Int *)
    mk_binding
      ~hapl_name:"int"
      ~zig_path:"@Int"
      ~params:[
        mk_param ~is_comptime:true "signedness" (ty_ident "Signedness");
        mk_param ~is_comptime:true "bits" (ty_ident "u16");
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create integer type with given signedness and bits")
      ();

    (* @Vector *)
    mk_binding
      ~hapl_name:"vector"
      ~zig_path:"@Vector"
      ~params:[
        mk_param ~is_comptime:true "len" ty_comptime_int;
        mk_param ~is_comptime:true "Element" ty_type;
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create SIMD vector type")
      ();

    (* @Tuple *)
    mk_binding
      ~hapl_name:"tuple"
      ~zig_path:"@Tuple"
      ~params:[mk_param ~is_comptime:true "field_types" ty_anytype]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create tuple type")
      ();

    (* @Pointer *)
    mk_binding
      ~hapl_name:"pointer"
      ~zig_path:"@Pointer"
      ~params:[
        mk_param ~is_comptime:true "size" ty_anytype;
        mk_param ~is_comptime:true "attrs" ty_anytype;
        mk_param ~is_comptime:true "Element" ty_type;
        mk_param ~is_comptime:true "sentinel" ty_anytype;
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create pointer type")
      ();

    (* @Struct *)
    mk_binding
      ~hapl_name:"struct"
      ~zig_path:"@Struct"
      ~params:[
        mk_param ~is_comptime:true "layout" ty_anytype;
        mk_param ~is_comptime:true "BackingInt" ty_anytype;
        mk_param ~is_comptime:true "field_names" ty_anytype;
        mk_param ~is_comptime:true "field_types" ty_anytype;
        mk_param ~is_comptime:true "field_attrs" ty_anytype;
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create struct type")
      ();

    (* @Union *)
    mk_binding
      ~hapl_name:"union"
      ~zig_path:"@Union"
      ~params:[
        mk_param ~is_comptime:true "layout" ty_anytype;
        mk_param ~is_comptime:true "ArgType" ty_anytype;
        mk_param ~is_comptime:true "field_names" ty_anytype;
        mk_param ~is_comptime:true "field_types" ty_anytype;
        mk_param ~is_comptime:true "field_attrs" ty_anytype;
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create union type")
      ();

    (* @Enum *)
    mk_binding
      ~hapl_name:"enum"
      ~zig_path:"@Enum"
      ~params:[
        mk_param ~is_comptime:true "TagInt" ty_type;
        mk_param ~is_comptime:true "mode" ty_anytype;
        mk_param ~is_comptime:true "field_names" ty_anytype;
        mk_param ~is_comptime:true "field_values" ty_anytype;
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create enum type")
      ();

    (* @Fn *)
    mk_binding
      ~hapl_name:"fn"
      ~zig_path:"@Fn"
      ~params:[
        mk_param ~is_comptime:true "param_types" ty_anytype;
        mk_param ~is_comptime:true "param_attrs" ty_anytype;
        mk_param ~is_comptime:true "ReturnType" ty_type;
        mk_param ~is_comptime:true "attrs" ty_anytype;
      ]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Create function type")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Compile-Time Builtins                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let comptime_bindings =
  let open Binding in
  [
    (* @compileError *)
    mk_binding
      ~hapl_name:"compile_error"
      ~zig_path:"@compileError"
      ~params:[mk_param ~is_comptime:true "msg" ty_string]
      ~return_type:ty_noreturn
      ~is_comptime:true
      ~doc:(Some "Emit compile-time error")
      ();

    (* @compileLog *)
    mk_binding
      ~hapl_name:"compile_log"
      ~zig_path:"@compileLog"
      ~params:[mk_param "args" ty_anytype]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Print at compile-time for debugging")
      ();

    (* @inComptime *)
    mk_binding
      ~hapl_name:"in_comptime"
      ~zig_path:"@inComptime"
      ~params:[]
      ~return_type:ty_bool
      ~doc:(Some "Check if currently in comptime context")
      ();

    (* @setEvalBranchQuota *)
    mk_binding
      ~hapl_name:"set_eval_branch_quota"
      ~zig_path:"@setEvalBranchQuota"
      ~params:[mk_param ~is_comptime:true "new_quota" ty_u32]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Set max comptime loop iterations")
      ();

    (* @embedFile *)
    mk_binding
      ~hapl_name:"embed_file"
      ~zig_path:"@embedFile"
      ~params:[mk_param ~is_comptime:true "path" ty_string]
      ~return_type:ty_string
      ~is_comptime:true
      ~doc:(Some "Embed file contents at compile time")
      ();

    (* @import *)
    mk_binding
      ~hapl_name:"import"
      ~zig_path:"@import"
      ~params:[mk_param ~is_comptime:true "target" ty_string]
      ~return_type:ty_anytype
      ~is_comptime:true
      ~doc:(Some "Import a module")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Debug/Runtime Builtins                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let debug_bindings =
  let open Binding in
  [
    (* @panic *)
    mk_binding
      ~hapl_name:"panic"
      ~zig_path:"@panic"
      ~params:[mk_param "message" ty_string]
      ~return_type:ty_noreturn
      ~doc:(Some "Invoke panic handler")
      ();

    (* @breakpoint *)
    mk_binding
      ~hapl_name:"breakpoint"
      ~zig_path:"@breakpoint"
      ~params:[]
      ~return_type:ty_unit
      ~doc:(Some "Insert debugger breakpoint")
      ();

    (* @trap *)
    mk_binding
      ~hapl_name:"trap"
      ~zig_path:"@trap"
      ~params:[]
      ~return_type:ty_noreturn
      ~doc:(Some "Insert trap/jam instruction, terminates program")
      ();

    (* @errorName *)
    mk_binding
      ~hapl_name:"error_name"
      ~zig_path:"@errorName"
      ~params:[mk_param "err" ty_anytype]
      ~return_type:ty_string
      ~doc:(Some "Get string representation of error")
      ();

    (* @errorReturnTrace *)
    mk_binding
      ~hapl_name:"error_return_trace"
      ~zig_path:"@errorReturnTrace"
      ~params:[]
      ~return_type:(ty_ident "StackTrace")
      ~doc:(Some "Get error return trace if enabled")
      ();

    (* @tagName *)
    mk_binding
      ~hapl_name:"tag_name"
      ~zig_path:"@tagName"
      ~params:[mk_param "value" ty_anytype]
      ~return_type:ty_string
      ~doc:(Some "Get string representation of enum/union tag")
      ();

    (* @src *)
    mk_binding
      ~hapl_name:"src"
      ~zig_path:"@src"
      ~params:[]
      ~return_type:(ty_ident "SourceLocation")
      ~doc:(Some "Get current source location")
      ();

    (* @returnAddress *)
    mk_binding
      ~hapl_name:"return_address"
      ~zig_path:"@returnAddress"
      ~params:[]
      ~return_type:ty_usize
      ~doc:(Some "Get return address")
      ();

    (* @frameAddress *)
    mk_binding
      ~hapl_name:"frame_address"
      ~zig_path:"@frameAddress"
      ~params:[]
      ~return_type:ty_usize
      ~doc:(Some "Get base pointer of current stack frame")
      ();

    (* @setRuntimeSafety *)
    mk_binding
      ~hapl_name:"set_runtime_safety"
      ~zig_path:"@setRuntimeSafety"
      ~params:[mk_param ~is_comptime:true "safety_on" ty_bool]
      ~return_type:ty_unit
      ~doc:(Some "Enable/disable runtime safety checks for scope")
      ();

    (* @setFloatMode *)
    mk_binding
      ~hapl_name:"set_float_mode"
      ~zig_path:"@setFloatMode"
      ~params:[mk_param ~is_comptime:true "mode" (ty_ident "FloatMode")]
      ~return_type:ty_unit
      ~doc:(Some "Set float mode (strict or optimized)")
      ();

    (* @branchHint *)
    mk_binding
      ~hapl_name:"branch_hint"
      ~zig_path:"@branchHint"
      ~params:[mk_param "hint" (ty_ident "BranchHint")]
      ~return_type:ty_unit
      ~doc:(Some "Provide branch prediction hint")
      ();

    (* @prefetch *)
    mk_binding
      ~hapl_name:"prefetch"
      ~zig_path:"@prefetch"
      ~params:[
        mk_param "ptr" ty_anytype;
        mk_param ~is_comptime:true "options" (ty_ident "PrefetchOptions");
      ]
      ~return_type:ty_unit
      ~doc:(Some "Prefetch memory for cache")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Vector Builtins                                                              *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let vector_bindings =
  let open Binding in
  [
    (* @splat *)
    mk_binding
      ~hapl_name:"splat"
      ~zig_path:"@splat"
      ~params:[mk_param "scalar" ty_anytype]
      ~return_type:ty_anytype
      ~doc:(Some "Create vector/array with all elements set to scalar")
      ();

    (* @shuffle *)
    mk_binding
      ~hapl_name:"shuffle"
      ~zig_path:"@shuffle"
      ~params:[
        mk_param ~is_comptime:true "E" ty_type;
        mk_param "a" ty_anytype;
        mk_param "b" ty_anytype;
        mk_param ~is_comptime:true "mask" ty_anytype;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Shuffle vector elements based on mask")
      ();

    (* @select *)
    mk_binding
      ~hapl_name:"select"
      ~zig_path:"@select"
      ~params:[
        mk_param ~is_comptime:true "T" ty_type;
        mk_param "pred" ty_anytype;
        mk_param "a" ty_anytype;
        mk_param "b" ty_anytype;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Select elements from a or b based on predicate")
      ();

    (* @reduce *)
    mk_binding
      ~hapl_name:"reduce"
      ~zig_path:"@reduce"
      ~params:[
        mk_param ~is_comptime:true "op" (ty_ident "ReduceOp");
        mk_param "value" ty_anytype;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Horizontal reduction of vector")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Function Call Builtins                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let call_bindings =
  let open Binding in
  [
    (* @call *)
    mk_binding
      ~hapl_name:"call"
      ~zig_path:"@call"
      ~params:[
        mk_param "modifier" (ty_ident "CallModifier");
        mk_param "function" ty_anytype;
        mk_param "args" ty_anytype;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Call function with modifier (inline, never_tail, etc)")
      ();

    (* @unionInit *)
    mk_binding
      ~hapl_name:"union_init"
      ~zig_path:"@unionInit"
      ~params:[
        mk_param ~is_comptime:true "Union" ty_type;
        mk_param ~is_comptime:true "active_field_name" ty_string;
        mk_param "init_expr" ty_anytype;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Initialize union with comptime known field")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* C Interop Builtins                                                           *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let c_interop_bindings =
  let open Binding in
  [
    (* @cImport *)
    mk_binding
      ~hapl_name:"c_import"
      ~zig_path:"@cImport"
      ~params:[mk_param "expression" ty_anytype]
      ~return_type:ty_type
      ~is_comptime:true
      ~doc:(Some "Import C headers")
      ();

    (* @cInclude *)
    mk_binding
      ~hapl_name:"c_include"
      ~zig_path:"@cInclude"
      ~params:[mk_param ~is_comptime:true "path" ty_string]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Include C header (inside @cImport)")
      ();

    (* @cDefine *)
    mk_binding
      ~hapl_name:"c_define"
      ~zig_path:"@cDefine"
      ~params:[
        mk_param ~is_comptime:true "name" ty_string;
        mk_param "value" ty_anytype;
      ]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Define C preprocessor macro")
      ();

    (* @cUndef *)
    mk_binding
      ~hapl_name:"c_undef"
      ~zig_path:"@cUndef"
      ~params:[mk_param ~is_comptime:true "name" ty_string]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Undefine C preprocessor macro")
      ();

    (* @cVaArg *)
    mk_binding
      ~hapl_name:"c_va_arg"
      ~zig_path:"@cVaArg"
      ~params:[
        mk_param "operand" ty_anytype;
        mk_param ~is_comptime:true "T" ty_type;
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Get next variadic argument (C va_arg)")
      ();

    (* @cVaCopy *)
    mk_binding
      ~hapl_name:"c_va_copy"
      ~zig_path:"@cVaCopy"
      ~params:[mk_param "src" ty_anytype]
      ~return_type:(ty_ident "VaList")
      ~doc:(Some "Copy variadic argument list (C va_copy)")
      ();

    (* @cVaEnd *)
    mk_binding
      ~hapl_name:"c_va_end"
      ~zig_path:"@cVaEnd"
      ~params:[mk_param "src" ty_anytype]
      ~return_type:ty_unit
      ~doc:(Some "End variadic argument processing (C va_end)")
      ();

    (* @cVaStart *)
    mk_binding
      ~hapl_name:"c_va_start"
      ~zig_path:"@cVaStart"
      ~params:[]
      ~return_type:(ty_ident "VaList")
      ~doc:(Some "Start variadic argument processing (C va_start)")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Export/Extern Builtins                                                       *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let extern_bindings =
  let open Binding in
  [
    (* @export *)
    mk_binding
      ~hapl_name:"export"
      ~zig_path:"@export"
      ~params:[
        mk_param ~is_comptime:true "ptr" ty_anytype;
        mk_param ~is_comptime:true "options" (ty_ident "ExportOptions");
      ]
      ~return_type:ty_unit
      ~is_comptime:true
      ~doc:(Some "Export symbol to output object file")
      ();

    (* @extern *)
    mk_binding
      ~hapl_name:"extern"
      ~zig_path:"@extern"
      ~params:[
        mk_param "T" ty_type;
        mk_param ~is_comptime:true "options" (ty_ident "ExternOptions");
      ]
      ~return_type:ty_anytype
      ~doc:(Some "Reference external symbol")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* WebAssembly Builtins                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let wasm_bindings =
  let open Binding in
  [
    (* @wasmMemorySize *)
    mk_binding
      ~hapl_name:"wasm_memory_size"
      ~zig_path:"@wasmMemorySize"
      ~params:[mk_param "index" ty_u32]
      ~return_type:ty_usize
      ~doc:(Some "Get Wasm memory size in pages")
      ();

    (* @wasmMemoryGrow *)
    mk_binding
      ~hapl_name:"wasm_memory_grow"
      ~zig_path:"@wasmMemoryGrow"
      ~params:[mk_param "index" ty_u32; mk_param "delta" ty_usize]
      ~return_type:(ty_ident "isize")
      ~doc:(Some "Grow Wasm memory")
      ();

    (* Work group builtins for GPU/compute *)
    mk_binding
      ~hapl_name:"work_group_id"
      ~zig_path:"@workGroupId"
      ~params:[mk_param ~is_comptime:true "dimension" ty_u32]
      ~return_type:ty_u32
      ~doc:(Some "Get work group ID in dimension")
      ();

    mk_binding
      ~hapl_name:"work_group_size"
      ~zig_path:"@workGroupSize"
      ~params:[mk_param ~is_comptime:true "dimension" ty_u32]
      ~return_type:ty_u32
      ~doc:(Some "Get work group size in dimension")
      ();

    mk_binding
      ~hapl_name:"work_item_id"
      ~zig_path:"@workItemId"
      ~params:[mk_param ~is_comptime:true "dimension" ty_u32]
      ~return_type:ty_u32
      ~doc:(Some "Get work item ID in dimension")
      ();
  ]

(* ─────────────────────────────────────────────────────────────────────────── *)
(* All Bindings Combined                                                        *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let all_bindings =
  arithmetic_bindings @
  math_bindings @
  bit_bindings @
  cast_bindings @
  pointer_bindings @
  memory_bindings @
  atomic_bindings @
  type_info_bindings @
  type_construct_bindings @
  comptime_bindings @
  debug_bindings @
  vector_bindings @
  call_bindings @
  c_interop_bindings @
  extern_bindings @
  wasm_bindings

let bindings = all_bindings

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registration                                                                 *)
(* ─────────────────────────────────────────────────────────────────────────── *)

let register registry =
  List.iter (Binding.register_binding registry) bindings

let count () = List.length bindings

(* Category counts for diagnostics *)
let category_counts () = [
  ("arithmetic", List.length arithmetic_bindings);
  ("math", List.length math_bindings);
  ("bit", List.length bit_bindings);
  ("cast", List.length cast_bindings);
  ("pointer", List.length pointer_bindings);
  ("memory", List.length memory_bindings);
  ("atomic", List.length atomic_bindings);
  ("type_info", List.length type_info_bindings);
  ("type_construct", List.length type_construct_bindings);
  ("comptime", List.length comptime_bindings);
  ("debug", List.length debug_bindings);
  ("vector", List.length vector_bindings);
  ("call", List.length call_bindings);
  ("c_interop", List.length c_interop_bindings);
  ("extern", List.length extern_bindings);
  ("wasm", List.length wasm_bindings);
]
