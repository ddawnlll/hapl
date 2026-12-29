# Semantic integrity

Semantic integrity is HAPL's name for the invariant that a value's
meaning cannot be silently rewritten by the machinery around it
(spec §1, §3):

- Nominal identity is rigid: inference, arithmetic, generics, module
  boundaries, and lowering never strip an opaque type down to its
  representation.
- Construction is validated (`make`-style constructors, checked
  operators); leaving the reservation requires `.raw` inside the
  defining module or an explicit conversion function.
- Contracts keep their epistemic state: proven, disproven, unknown,
  or malformed — an unverified obligation is never presented as a
  guarantee.

When integrity cannot be maintained (FFI `unsafe`, allocator traps),
the spec says so explicitly (§5.5, §6.4) rather than letting the
guarantee silently leak.
