(* lib/bindings/zig_meta.ml *)
(** Zig stdlib metadata and binding aggregation for HAPL
    
    This module aggregates all Zig stdlib bindings from individual modules
    and provides the unified registry for the compiler.
*)

(* ─────────────────────────────────────────────────────────────────────────── *)
(* Registry Population                                                         *)
(* ─────────────────────────────────────────────────────────────────────────── *)

(** Create a registry with all stdlib bindings *)
let create_stdlib_registry () =
  let registry = Binding.create_registry () in
  (* Register stdlib module bindings *)
  Std_debug.register registry;
  Std_math.register registry;
  Std_mem.register registry;
  Std_time.register registry;
  Std_sort.register registry;
  Std_testing.register registry;
  Std_fmt.register registry;
  Std_io.register registry;
  Std_fs.register registry;
  Std_heap.register registry;
  Std_rand.register registry;
  Std_json.register registry;
  (* Register Zig builtin bindings *)
  Zig_builtins.register registry;
  registry

(** Get binding count for diagnostics *)
let stdlib_binding_count () =
  Std_debug.count () + 
  Std_math.count () + 
  Std_mem.count () + 
  Std_time.count () +
  Std_sort.count () +
  Std_testing.count () +
  Std_fmt.count () +
  Std_io.count () +
  Std_fs.count () +
  Std_heap.count () +
  Std_rand.count () +
  Std_json.count () +
  Zig_builtins.count ()

(** List all registered modules *)
let registered_modules = [
  ("std.debug", Std_debug.count ());
  ("std.math", Std_math.count ());
  ("std.mem", Std_mem.count ());
  ("std.time", Std_time.count ());
  ("std.sort", Std_sort.count ());
  ("std.testing", Std_testing.count ());
  ("std.fmt", Std_fmt.count ());
  ("std.io", Std_io.count ());
  ("std.fs", Std_fs.count ());
  ("std.heap", Std_heap.count ());
  ("std.rand", Std_rand.count ());
  ("std.json", Std_json.count ());
  ("@builtins", Zig_builtins.count ());
]

(** Print binding summary *)
let print_binding_summary () =
  Printf.printf "Zig stdlib bindings:\n";
  List.iter (fun (name, count) ->
    Printf.printf "  %s: %d bindings\n" name count
  ) registered_modules;
  Printf.printf "Total: %d bindings\n" (stdlib_binding_count ());
  Printf.printf "\nBuiltin categories:\n";
  List.iter (fun (name, count) ->
    Printf.printf "  @%s: %d\n" name count
  ) (Zig_builtins.category_counts ())
