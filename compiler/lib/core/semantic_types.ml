(* lib/core/semantic_types.ml *)
(** Registry of built-in Semantic Types *)

(** Source code of the standard prelude *)
let prelude_source = {|
(* std/prelude.hapl - Built-in Semantic Types *)

(* Optional type - maps to Zig's ?T *)
type Optional[T] = @Optional[T]

(* Result type - maps to Zig's error union or tagged union *)
type Result[T, E] = @Result[T, E]

(* Pinned type - ensures value doesn't move in memory *)
type Pinned[T] = @Pinned[T]

(* Trusted type - indicates value comes from trusted source *)
type Trusted[T] = @Trusted[T]

(* Vector type - mathematical vector *)
type Vector[T, N] = @Vector[T, N]

(* Compile-time known value *)
type Comptime[T] = @Comptime[T]

(* Pointer types *)
type Ptr[T] = @Ptr[T]
type Slice[T] = @Slice[T]
|}

type semantic_def = {
  name : string;
  min_arity : int;
  max_arity : int;
  doc : string;
}

let registry = [
  { name = "Optional"; min_arity = 1; max_arity = 1; doc = "Nullable value (?T)" };
  { name = "Result"; min_arity = 2; max_arity = 2; doc = "Error union (T ! E)" };
  { name = "Pinned"; min_arity = 1; max_arity = 1; doc = "Pinned memory" };
  { name = "Trusted"; min_arity = 1; max_arity = 1; doc = "Trusted value" };
  { name = "Vector"; min_arity = 2; max_arity = 2; doc = "SIMD Vector" };
  { name = "Comptime"; min_arity = 1; max_arity = 1; doc = "Compile-time known value" };
  { name = "Ptr"; min_arity = 1; max_arity = 1; doc = "Pointer" };
  { name = "Slice"; min_arity = 1; max_arity = 1; doc = "Slice" };
]

let is_known name =
  List.exists (fun d -> d.name = name) registry

let get_def name =
  List.find_opt (fun d -> d.name = name) registry

let validate_arity name nargs =
  match get_def name with
  | Some def -> nargs >= def.min_arity && nargs <= def.max_arity
  | None -> false
