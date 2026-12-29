# 1. Identity & Design Principles

## 1.1 Why HAPL exists

Most languages check that a program *computes*; HAPL additionally checks that values
*mean* what the programmer says they mean. A `UserId` is not an `OrderId`. An absolute
temperature is not a temperature difference. Money is not a tax rate — and cannot be
multiplied into money by accident. HAPL's bet: **semantic correctness as a compiler-
enforced, orthogonal axis** on top of whatever execution model a program uses
(the founding "meta-paradigm" claim, recovered in `research/audit-current-state.md` §2).

## 1.2 Design principles (normative for future decisions)

1. **Meaning is declared, then checked.** Every type declaration states its
   representation, construction rules, permitted operations, and invariants.
   The compiler enforces all four; identity is never silently stripped.
2. **Explicit beats magical.** Conversions, validation, allocation, and unsafe
   operations are visible in source. No implicit coercions between distinct types,
   no hidden copies presented as moves, no token-rewriting preprocessing.
3. **Honest verification.** A condition is proven, disproven, unknown, or malformed.
   Unknown is a first-class, visible state with a stated runtime policy — never
   dressed up as proven (ADR-0003).
4. **One form per concept.** One declaration form, one pipe, one import form.
   Legacy multiplicity (five `main` idioms, ten pipes) is abolished (ADR-0001).
5. **Values, not locations.** Programs manipulate owned values; mutation happens
   through `mut` bindings and one-call `inout` projections. Sharing is explicit
   and region-scoped (ADR-0004).
6. **The compiler is a database.** Diagnostics and queries are structured data
   first, prose second — for AI agents and humans alike (ADR-0006).
7. **Small runtime, portable C.** Generated C is part of the product: readable,
   deterministic, UB-free for safe programs, compilable by stock toolchains (ADR-0005).

## 1.3 What HAPL is not

- Not a Rust clone: no borrow checker, no ownership annotations, no lifetimes in source.
- Not a Zig clone: memory safety is enforced, not disciplined; the backend is C, not Zig.
- Not a proof assistant: contracts are checked/prechecked, not proof terms in signatures.
- Not a GC language: no mandatory runtime services beyond a small freestanding C runtime.
- Not a scripting language with a VM: every HAPL program compiles to native code.

## 1.4 Guarantee summary (what the compiler enforces once implemented)

| Guarantee | Mechanism | Checked |
|---|---|---|
| Distinct semantic types never mix silently | opaque nominal types, closed operator tables | compile time |
| Type invariants hold for values created in safe code | `make` constructors + operator revalidation | construction / runtime at boundaries |
| Contract clauses | tiered proof (folding+intervals) or runtime traps | compile time or runtime, labelled |
| No use-after-free / double-free / dangling in safe code | value ownership + lexical regions + projections | compile time (by construction) |
| No UB emitted for safe programs | checked arithmetic helpers, defined evaluation order | construction of C output |
| Exhaustive pattern matching | exhaustiveness checker | compile time |

Everything else — including business-logic correctness, protocol compliance, and any
property not stated as a type invariant or contract — remains the programmer's
responsibility, and the spec must say so wherever it could be mistaken for a guarantee.
