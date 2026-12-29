# 3. Types, Semantic Types & Evaluation Semantics

Status: implemented (2026-12-29) — ADR-0002 ratified; conformance: compiler/tests/typecheck.rs. `conforms` declarations are implemented (`conforms` + `methods`); see §3.2 note.

## 3.1 The type universe

Primitive types: `Bool`, `Char` (Unicode scalar), `String` (owned UTF-8, see §5),
fixed integers `Int8…Int64`, `UInt8…UInt64`, `ISize`, `UIntSize` (pointer-sized),
`Float32`, `Float64`, `Void` (no value, statement-like), `Nothing` (uninhabited,
the error/empty type). Legacy Zig-isms `u0/u1/i0/comptime_int`, `Any`, `Vector[T,N]`,
and `@`-prefixed magic types are **removed**; bit-level needs go through `UInt8` masks.

Composite built-ins (generic nominal types, mostly stdlib):
`Optional[T]` (`Some`/`None`), `Result[T,E]` (`Ok`/`Err`), `[T]` slice view,
`[T; N]` fixed array, `(T1, …, Tn)` tuples, `Vec[T]` growable vector (stdlib, region-allocating),
`String` methods via traits. There is no implicit `null`: absence is `Optional`.

Subtyping: essentially none. The only relations are (a) `Nothing` <: every type
(bottom, for `Err`/`panic` arms unification), (b) literal integer/float expressions
elaborate to a numeric type from context (§3.4). Nominal types are invariant and
never unify with their representation (ADR-0002).

## 3.2 Semantic (nominal opaque) types

```hapl
pub abstraction Seconds of Int64 opaque
    operators {
        + : (Seconds, Seconds) -> Seconds,
        - : (Seconds, Seconds) -> Seconds,
    }

pub abstraction AbsoluteCelsius of Float64 opaque
    ensures self >= -273.15
```

Rules (the heart of the language):
1. An opaque type's representation is visible **only inside its defining module**.
   Outside, values can be created only by `Type.make(raw)` (in-module), operators in
   its table, literals? (none in v1 — no suffixed literals yet), and functions that
   return it. `.raw` member access is module-private; using it elsewhere is an error.
2. `make` semantics: if the type declares `ensures`/`invariant` clauses, `make`
   returns `Result[Type, ValidationError]` and checks them; otherwise `make` returns
   `Type` directly. Operator implementations re-run `make` on their result.
3. The operator table is closed: an operator not listed does not exist for this type.
   Bare entries (`+ : (A, A) -> A`) are compiler-generated: checked underlying op
   (ADR-0005) followed by revalidation. `=` lambda entries are custom implementations
   (e.g. money rounding) written in the defining module.
4. No operator, comparison, or equality is inherited from the representation.
   `==` on an opaque type exists only if the table declares it (generated as
   representation equality) — identity types like `UserId` get `==` by declaring it.
5. Conversions between nominal types are ordinary named functions. There is no
   implicit conversion of any kind between distinct nominal types, nor from a
   nominal type to its representation, in either direction.
6. Representation transparency for codegen: storage is exactly the underlying type
   (C: `typedef struct { <repl> v; } <Type>;`), but the *type system* never forgets
   the wrapper — including through inference, generics, modules, and lowering.
   Stripping is a single compiler-internal operation, invoked only by generated
   operator/`make` implementations (audit §4.1 fix).

Structs (`struct` RHS) are transparent nominal product types: fields are public iff
the type is `pub` fields are `pub` by default within `pub struct`? — rule: **field
visibility follows the type's visibility** in v1 (no per-field `pub` until corpus need).
Construction is exhaustive `Type which { … }`; update is `value with { … }` (new value,
original unchanged). Both are checked for field names/types, exhaustiveness for `which`.

Enums (`enum` RHS) are sum types with `Variant(payload…)` patterns. Recursive enums
are allowed; the compiler stores recursive payloads indirectly (region allocation, §5).
Variant construction is `Type.Variant(args)` or bare `Variant(args)` when expected
type is known. Exhaustiveness is checked for every `match` (03 §3.6).

Interfaces (`interface` RHS) declare method lambda-types. A nominal type
declares conformance with `conforms <Interface>[<args>]` and implements
methods in a `methods { name: lambda... }` block on the same declaration
(`compiler/std/core.hapl`'s `OrderedInt` conforming to `Comparable[T]` is
the canonical example). The checker enforces bounds at generic call
sites (`HAPL_TYPE_CONFORMANCE_MISSING`); the backend dispatches concrete
method calls to the declared implementations and calls interface methods
on generic receivers through the bound (builtin primitive `compare`
included). Generic code is monomorphised, so conformance is a
compile-time table — no trait objects/vtables in v1; methods on generic
*types* are instantiated per concrete type in MLIR (ADR-0004/0005).

## 3.3 Functions, closures, inference

- A function declaration is an abstraction of a lambda type; functions are values.
  Closures capture by value (§5). Calling convention is direct; higher-order calls
  through function values are supported via fat closure structs in C (08).
- Inference: Hindley-Milner-style principal types for the expression core, with
  nominal types as rigid constants (never unification variables). Annotations are
  required at: opaque `make` boundaries? (no — returns are declared by the type),
  public function signatures (recommended; lint), and anywhere inference would
  otherwise produce `Nothing`/ambiguous numeric literals. Inference never invents a
  nominal type for an expression and never generalises a type variable into a
  nominal identity (audit §4.2 fix: unknown types are errors at module boundaries,
  not silent `TUnknown` that unifies with everything).
- Generics: explicit type parameters on declarations, bounds are interfaces.
  Monomorphisation per concrete instantiation (shared where the instantiation is
  identical). No default type-parameter values in v1.

## 3.4 Literals & numeric semantics

- Integer literals have arbitrary precision until elaborated; they elaborate to the
  expected integer type from context, or to `Int64` by default. Out-of-range ⇒ error.
  A literal never elaborates directly to an opaque type (must use `make`).
- Float literals default to `Float64`. No implicit int↔float promotion: mixed
  arithmetic requires explicit conversion (`Float64.from_int(x)`-style functions in
  core, or `make`). `1 + 2.0` is an error.
- Safe-code arithmetic is **checked**: signed overflow, division by zero,
  `INT_MIN / -1`, and out-of-range shifts trap via `hapl_fail` (ADR-0005) unless the
  operation is a declared operator returning `Result` or Tier-1 proof discharges it.
  Unsigned wrap does not exist silently; `wrapping_*` functions live in core and are
  visibly named. `%` follows truncated-division sign rules (state in conformance tests).
- Explicit numeric conversions are the intrinsics `to_i64`, `to_u64`,
  `to_i32`, `to_u32`, `to_i16`, `to_u16`, `to_i8`, `to_u8`, `to_isize`,
  `to_usize`, `to_f64`, `to_f32` (C-cast/wrapping semantics), plus the
  checked narrowing `i64_to_i32`-style functions in `std/math`.
- Evaluation order is defined: left-to-right for operands and call arguments
  (after the callee expression); short-circuit `&&`/`||`; `|>` desugars to a call
  with the left operand as first argument. The C backend enforces this with
  temporaries (08) — HAPL semantics never depend on C's unspecified order.

## 3.5 Equality, copying, moving

- `==` is structural value equality for structs/enums/tuples/arrays/slices/String;
  for opaque types it exists only if declared (representation equality).
  Float equality is IEEE equality (NaN ≠ NaN); no epsilon magic.
- Assignment/`with`/argument passing move a value if the source is dead afterwards
  (local liveness), otherwise copy (§5). Copying is always explicit in the C output
  (a visible struct copy/`memcpy`), never hidden aliasing of heap parts.

## 3.6 Pattern matching

Patterns: literals, wildcard, binders, variant constructors (incl. struct variants
with field patterns and `..` rest), tuples, arrays, integer/char ranges, or-patterns.
Guards (`if expr`) are allowed; guarded arms do not count toward exhaustiveness.
Non-exhaustive match is a compile error listing missing constructors.
Match must be exhaustive or end in a wildcard; unreachable arms are warnings.

## 3.7 Name resolution

Lexical scoping; top-level declarations are mutually recursive and order-independent
within a module. Shadowing is allowed (lint warning). Imports bind names into the
importing module's top-level scope (`from "…" use a, b as c`); no glob imports.
Visibility: `pub` declarations and the fields/methods of `pub` types are exported;
everything else is module-private. `main` is `pub abstraction main of lambda() -> Int32`
by convention (special-cased only as the entry point; exit code = returned Int32).
