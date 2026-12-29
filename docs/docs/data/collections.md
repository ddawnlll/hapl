# Collections

The v1 collection surface is intentionally small and slice-based:

- Arrays `[T; n]` literals, slices `[T]` parameters, slice ranges
  `xs[lo..hi]`, and `Vec[T]` (growable, `vec![...]` literals,
  `push`/`pop`, indexing, `.length`).
- `std/collections`: slice algorithms (search, max, sort helpers).
- `std/iter`: `map_slice`, `filter_slice`, `fold_slice`, `sum_i64s`,
  and the `Iterator[It, Item]` protocol with `VecIter[T]`.

There are no hash maps or sets in the v1 standard library; domain
programs model keyed data with structs/enums or sort-and-search over
slices. See spec §3 (types) and §5.6 (strings, slices, arrays).
