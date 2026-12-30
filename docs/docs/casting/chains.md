# Conversion chains

HAPL never converts implicitly: every conversion is a named,
checkable step, and a "chain" is just those steps composed in code.

- **Numeric:** the `to_i64` / `to_u64` / `to_i32` / … intrinsics
  (wrapping C-cast semantics, documented in spec §3). Text parsing
  goes through `std/io` (`parse_i64`, `parse_f64`) returning
  `Optional`/`Result`, never a trap on bad input.
- **Semantic types:** conversions between opaque types are named
  functions owned by the defining module (for example a
  `celsius_to_fahrenheit` conversion next to the types), using
  `.raw` only inside that module. There is no implicit widening
  from a semantic type to its representation anywhere else.
- **Pointer casts:** `ptr_cast` (unsafe blocks only) reinterprets
  between raw pointer types, e.g. `*mut [Int64; 3]` to `*mut UInt8`
  for `qsort`. See the Kernel Development page.
- **Validation:** untrusted input becomes a semantic type through
  validating constructors returning `Result`/`Optional` — the
  chain step where range/format checks live (spec §3).

Each step's output type is the next step's input type, and the
checker verifies the whole chain. For lossless there-and-back
conversions, see [Round-trip conversions](./round-trip.md).
