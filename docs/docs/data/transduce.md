# Transducers (not implemented)

Transducers are not part of HAPL v1, and this page documents the gap
rather than describing a feature:

- Element-wise transforms: `std/iter` (`map_slice`, `filter_slice`,
  `fold_slice`) over slices, and the `Iterator[It, Item]` protocol
  (`VecIter[T]`, `count_iter`) for stateful traversal.
- Stateful accumulation: an explicit `while` loop with `bind mut`
  accumulators, which the contract/memory analyses understand.

A transducer RFC would need to specify fusion behaviour against the
ownership model (spec §5) before it can be added; until then, prefer
the explicit loops — they compose with contracts and regions.
