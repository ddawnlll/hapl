# Meta-abstractions

In current HAPL, "meta" level abstraction means generics and
interfaces, not metaprogramming (see the Metaprogramming page):

- Generic abstractions `Foo[T]` / `f[T](x: T)` with bounds
  `T: Interface[...]` enforced at instantiation (spec §3.2, §6.2).
- Interface conformance via `conforms` + `methods { ... }`, used by
  `Comparable[T]` in `std/core` and `Iterator[It, Item]` in `std/iter`.
- Monomorphisation: generic code exists per concrete instantiation in
  the generated C; there are no trait objects or vtables in v1.

Compile-time evaluation is limited to `comptime` folding (spec §4).
