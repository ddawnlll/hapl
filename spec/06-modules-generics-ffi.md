# 6. Modules, Generics & Foreign Function Interface

Status: implemented (2026-12-29) — cross-module pub/import privacy enforced; same-named top-level declarations in different modules are qualified per module; per-module C files under a common header.

## 6.1 Modules

- One module = one `.hapl` file. Module path is derived from the project tree
  (project manifest §7), not from the file's internal declarations.
  Modules are loaded by `src/loader.rs` (one interner, internal
  per-file spans) and checked as one merged program, but cross-module
  visibility is enforced: referencing another module's declaration
  requires it to be `pub` **and** imported into the referencing file
  (`HAPL_RESOLVE_MODULE_PRIVATE`), imports of non-pub or missing names
  are errors, and `.raw` access is limited to the defining module.
  C output is per-module `.h`/`.c` files under one common header.
  If two modules define the same top-level name, the loader qualifies
  each definition and its in-file references per module (`stem::name`),
  so same-named helpers in different modules coexist; importing the
  same bound name from two modules is ambiguous and remains an error.
- Imports: `from "<path>" use name1, name2 as alias` binds those names locally.
  No glob imports and no transitive re-export in v1: a name must be
  imported from its defining module (re-export syntax is a future RFC).
- Visibility: `pub` declarations are importable; non-`pub` are module-private,
  *including* the representations and `make` of opaque types and struct fields of
  non-`pub` types. There is no package-private or internal tier in v1.
- Circular imports between modules are allowed for *types* (mutual recursion via
  nominal types) but a value-cycle (initialisation loop) is a compile error.
  Initialisation order: module-level `abstraction … of T = expr` values initialise
  in dependency order; cycles are rejected, never silently zero-initialised.

## 6.2 Generics

- Type parameters are declared on abstractions: `abstraction Vec[T] of …`,
  `abstraction min_of[T: Comparable[T]] of lambda(…) …`.
- Bounds are interfaces (03 §3.2). A bound may reference the parameter itself
  (F-bound) and earlier parameters. Bounds are checked at declaration and use.
- Instantiation is monomorphised: one C type/function per concrete instantiation,
  shared when identical. Generic functions preserve nominal identity of their
  type arguments (a generic `identity[UserId]` returns `UserId`, never `UInt64`).
- Higher-kinded types, associated types, and trait objects are out of v1 scope
  (recorded as future RFC candidates, with the monomorphisation cost noted).

## 6.3 Compilation-wide rules

- No general `Any`/top type in v1. Heterogeneous collections use enums (sum types)
  or explicit interfaces with monomorphised wrappers. (Legacy `Any`/Zig `anytype`
  is removed precisely because it erased semantic identity.)
- `comptime` evaluates a pure sub-language at compile time in Rust: literal folding
  over integers, booleans, strings, tuples/arrays thereof, and calls to `comptime`-pure
  functions. Effects, allocation, and I/O are malformed in `comptime`. Results are
  compile-time constants; the C backend sees only constants and static asserts (08).
- `static_assert cond, "message"` is a compile-time check with a diagnostic carrying
  the message — the sanctioned way to state compile-time invariants (array sizes,
  interface conformance facts, layout requirements).

## 6.4 C interoperability (FFI)

- An `extern` abstraction binds a C symbol:
  `pub abstraction c_strlen of extern "strlen" lambda(s: CString) -> UIntSize`
- `CString` is an unsafe-boundary type: an owned, null-terminated byte buffer.
  Creating one from `String` copies and must be inside the caller's explicit
  conversion (`String.to_cstring()` returning `Result` on interior NUL).
- Calling an `extern` function requires an enclosing `unsafe` block. The compiler
  generates the call with HAPL's defined argument evaluation order (§3.4) via C
  temporaries; C's own unspecified order never leaks into HAPL semantics.
- Cross-FFI struct layouts require an explicit opt-in:
  `abstraction Point of struct repr(C) { x: Float64, y: Float64 }`
  (field order = declaration order, C layout guarantees per 08). Without `repr(C)`,
  HAPL struct layout is compiler-chosen and must not be assumed across FFI.
- Ownership across FFI is by convention stated in the extern declaration's contracts:
  `requires`/`ensures` on extern lambdas are *assumed* by the caller side and
  documented as unchecked obligations (they are UNKNOWN by construction — the
  diagnostics say so). Library ownership transfers (adopt/release) are by named
  functions, never by raw pointer casts in safe code.
- Primitive mapping (HAPL→C): `Int8→int8_t` … `UInt64→uint64_t`, `ISize→intptr_t`,
  `UIntSize→uintptr_t`, `Float32→float`, `Float64→double`, `Bool→bool`,
  `Char→uint32_t` (scalar), `String→` fat struct (never `char*`),
  opaque `T→ typedef struct { repl v; } T;`, enum→ tagged struct (08).
  `long`/`int` widths are never relied upon.

**Layout intrinsics (normative).** `sizeof(value)`, `alignof(value)`,
and `offsetof(value, value.field)` yield `UIntSize` layout facts about
the value's type under the documented LP64 C17 model (spec §8.2):
8-byte pointers, `String`/`Vec` fat structs (24 bytes), slices (16),
closures (16), enums as `{uint32 tag; union payloads}` mirroring
codegen. They require concrete types (no type parameters,
`HAPL_LAYOUT_UNKNOWN_TYPE`). Inside `static_assert`, the backend emits
real C `_Static_assert(sizeof(T) == …)` expressions so the C compiler
independently verifies layout against the target ABI, and the checker
constant-evaluates the same facts (`HAPL_STATIC_ASSERT_FAILED` when
false). Runtime (non-static-assert) uses fold to the layout model's
constants. `repr(C)` structs lay out fields in declaration order with
C padding/alignment; without `repr(C)` layout is compiler-chosen (the
model above describes the shipped compiler's choice, not a portable
guarantee across FFI).

**Exported ABI and visibility (normative).** Linkage in generated C
follows HAPL visibility: `pub` non-generic functions (and `extern`
declarations) have external linkage with stable `hapl__<name>`
symbols declared in the emitted common header — these are the stable
C ABI surface of the v1 compiler. Non-`pub` plain functions, generic
instantiations, and call-site adapters are `static` (internal
linkage). Methods, lambdas, operator implementations, comparison
helpers, and env adapters are emitted with external linkage for
cross-module linking but are compiler machinery, not stable ABI
(their symbols may change); calling them from C is unsupported. Private static prototypes appear only in the defining module's header.
Symbol names for pub functions are stable across recompilation of
unchanged declarations in v1; signatures are the C-mapped types of
§6.4/§8.2 (`String` remains a fat struct, never `char*`).