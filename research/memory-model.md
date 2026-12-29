# HAPL Memory Model — Minimal Safe Model for a Native C Target

**Question:** with no mandatory GC/VM, what is the cheapest model that makes *safe* HAPL memory-safe, fits abstractions/contracts/`with` (new-value) semantics, compiles to portable C11/C17, works freestanding, and gives agents a clear `unsafe` escape?

## Recommendation (inference)

**Value ownership + lexical regions + non-escaping mutable projections** — not a general borrow checker:

1. **Values own their contents.** A local abstraction is stack-resident; heap parts have exactly one owner. Assignment/`with` yields a new value (per `which-with.md` immutability preservation): move if the source is dead, copy otherwise. No implicit sharing, no refcounting in v1.
2. **Lexical regions (arenas) are the only heap lifetime in safe code.** Each function has a current region (a caller-supplied handle); regions free wholesale at lexical exit. References may only point into a lexically-outliving region — region identity is inferred from nesting, never annotated or flow-analysed.
3. **Mutable aliasing only as a projection (`inout`-style), never a stored pointer.** Parameters/subscripts project a mutable part of an owned value for one call; it cannot be stored, returned as a pointer, or captured by an escaping closure. Hylo: a projection owns the projected value, inaccessible elsewhere during the call [6][7].
4. **Returning references: return values or project back.** Return an owned value (moved into the caller's region) or a read-only projection of an argument. Returning a pointer to locals is rejected *by construction* — no lifetime solver.
5. **Closures capture by value.** Captures are copied/moved into the closure environment (region/allocator allocated, visibly). Mutable capture only for non-escaping lexical closures.
6. **Explicit allocator in the ABI.** Allocating functions take a region/allocator handle (small C vtable struct, threaded explicitly, Zig/Odin-style [3][14]). Allocation failure is a `Result` return — no exceptions, no abort-in-library. Default freestanding region: bump arena over a user buffer; no libc.
7. **`unsafe` blocks / raw pointers** exit all of the above; FFI lives there.

Deterministic destruction is glue: per-type `drop` functions emitted by the compiler, run at every scope exit (early return, match exit) in reverse order [3][13]. Region frees reclaim plain data wholesale; `drop` closes owned resources on the way out.

## Comparison (observation)

| Model | Safety basis | Cost | Verdict |
|---|---|---|---|
| Rust ownership/borrowck [1][2] | One owner; many `&` xor one `&mut`; lifetimes | Flow-sensitive loan analysis; Polonius still being landed for NLL limitations (lending iterators, conditional reborrows) [15]; viral annotations in generics | **Reject v1**: highest impl + ergonomics cost |
| Zig/Odin explicit allocators + `defer` [3][14] | None — discipline. "Zig performs no memory management on behalf of the programmer" [3] | Cheapest; transparent; freestanding. Dangling/double-free typecheck | **Reject as model; adopt allocator plumbing** |
| Vale regions + generational refs [4][5] | Runtime generation check per deref, elided by ownership/regions | Regions still "planned" [4]; fat pointers; self-reported ~11% overhead on one benchmark, regions off [5] | **Reject generational refs v1** (ABI + runtime cost); borrow lexical regions only. Possible later debug mode |
| Austral linear types [8] | Values used exactly once | Consume-and-return threading (`query(db) -> (db', result)`) fights pipelines/`with` [8] | **Reject globally**; suitable opt-in for true resources (handles) |
| Koka Perceus [9][10] | Compiler-guided precise refcounting + reuse (PLDI 2021, doi:10.1145/3453483.3454032) | Runtime counters per heap object; cycles leak; freestanding runtime burden | **Reject v1**; its `allocates` effect is a possible later contract |
| Hylo value semantics [6][7] | No overlapping access; `inout` projections instead of references; no lifetime annotations | Local, lexical exclusivity checking; CoW containers hide copies | **Adopt projections/value semantics; reject CoW in v1** — explicit move/copy audits better in C output |
| Arena alone | Wholesale region free; escaping refs dangle | Trivial, fast; leaks in loops | **Adopt only inside rules 2–5** — arena alone is not safety |
| Escape analysis (Go [11], C# [12]) | Prove non-escape → stack; Go still relies on GC | Go wiki: analysis "gives up" on indirections/calls/slicing, rules undocumentable [11] | **Optimization only**, never the safety argument. C# `ref struct` safe-context [12] ≈ our projection |
| C++ RAII / D `scope` [13][16] | Deterministic destruction; pointers unrestricted | RAII frees at scope exit [13] but permits dangling aliases | **Adopt mechanism, reject permissiveness** |

## Hard cases

- **Returning references:** owned value or read-only projection of an argument only; pointer-to-local is a compile error by construction. Large-return copies are mitigated by move-out of dead locals (NRVO-like, feasible since HAPL owns both sides).
- **Mutable aliasing:** one live projection per value; while an `inout` call runs the value is inaccessible elsewhere [6]. `f(&x.a, &x.b)` in one call requires disjoint projection paths, checked syntactically — no reborrowing puzzles.
- **Closures:** capture-by-value; escaping closure owns its environment and its allocator handle explicitly. Mutable capture only when the closure cannot escape (inlined/stack-allocated).
- **Generics/drop in C:** monomorphise (no trait objects). Per instantiation, emit `drop_<Type>` C functions plus a per-scope cleanup stack executed on all exit paths; `defer` lowers the same way [3][13]. Allocator/region params are inferred from call sites, not user-annotated lifetimes.
- **Allocation failure:** null from allocator → `Result[T, AllocError]` propagated; cleanup stack + region unwind run. No exceptions/unwinding in C. Freestanding code may install a panicking allocator inside `unsafe`.
- **Freestanding:** region = bump arena over a static/user buffer; allocator = two-function vtable struct; entry shim creates the root region. The only runtime artefact is that struct.

## Failure modes & what NOT to copy

- **Region leaks in loops (inference):** function-lived regions accumulate until return. Mitigate with inner `region` blocks and an agent-facing lint. Accepted consciously — Rust/Zig don't have this failure.
- **Copy explosions (inference):** value semantics can copy large abstractions through pipelines/`with`. Mitigate with move-if-dead (simple liveness, not borrowck) and explicit `move`. Do not hide this with CoW.
- **Do not copy:** Rust's annotation burden and Polonius-scale analysis [1][15]; Zig's safety-by-discipline [3]; Vale's fat generational refs [5]; Austral's consume-and-return for data [8]; Koka's refcount runtime [10]; Go escape analysis as correctness story [11]; C++ unrestricted pointers behind RAII [13].
- **Residual risk:** disjointness-of-projections and move-if-dead are the two non-trivial analyses; a bug there breaks safe-code safety. Both are *local, single-function* analyses — far smaller than a borrow checker. Keep `unsafe` small and auditable.

## Sources

1. Rust Book — What is Ownership? — https://doc.rust-lang.org/book/ch04-01-what-is-ownership.html
2. Rust Book — Validating References with Lifetimes — https://doc.rust-lang.org/book/ch10-03-lifetime-syntax.html
3. Zig Language Reference (Memory; defer; allocator parameter) — https://ziglang.org/documentation/master/
4. Vale Guide — Regions ("planned features") — https://vale.dev/guide/regions
5. Vale — Generational References and Regions (self-reported benchmark) — https://vale.dev/blog/generational-references
6. Hylo — Introduction — https://hylo-lang.org/introduction
7. Hylo — Bindings/Functions (`inout` projections) — https://hylo-lang.org/docs/user/language-tour/bindings
8. Austral — Introduction to Linear Types — https://austral-lang.org/linear-types
9. Koka Manual — https://koka-lang.github.io/koka/doc/manual.html
10. Reinking et al., Perceus, PLDI 2021 — https://doi.org/10.1145/3453483.3454032
11. Go Wiki — Compiler Optimizations (escape analysis) — https://go.dev/wiki/CompilerOptimizations
12. Microsoft Learn — `ref struct` safe context; `stackalloc` — https://learn.microsoft.com/en-us/dotnet/csharp/language-reference/builtin-types/ref-struct
13. cppreference — RAII — https://en.cppreference.com/w/cpp/language/raii
14. Odin Overview (manual memory, `context.allocator`) — https://odin-lang.org/docs/overview/
15. Rust Blog — NLL stable; Polonius next — https://blog.rust-lang.org/2022/08/05/nll-by-default.html
16. D Spec — Struct destructors at scope exit — https://dlang.org/spec/struct.html
