# Semantic/Nominal Types, Units of Measure, Refinements

## Question
What minimal mechanism prevents `UserId`/`OrderId`, °C/°F, s/ms, absolute-vs-Δ temperature, and money/tax-rate mixups at zero runtime cost (Rust compiler → C11/C17 HAPL)?

## Observations (primary sources)

| Family | Mechanism and guarantee | Where it fails / leaks |
|---|---|---|
| F# units [1][2] | Measures type-check like types (`float<m/s>`, `float<'U>`), compose under ×/÷, and are **erased** — "not exposed in the metadata that the runtime interprets" [2]; Kennedy fits them to HM inference as an abelian-group sort [3][4]. | Casting/overload/reflection see bare numerics, so units vanish at FFI/serialization [2]. A group has no origin: no affine absolute-vs-Δ° — *inference from [2]*. |
| Rust newtype [5][6][7] | `Miles(f64)`≠`Kilometers(f64)`; a `Miles` parameter rejects `Kilometers` [5][6]. `#[repr(transparent)]` guarantees the field's layout/ABI [7]. | Every conversion/operator hand-written; a public `.0` leaks the representation; no inferred algebra. |
| Ada/SPARK [8][9][10] | **Subtype** = same type, narrower constraint, implicit assignment subject to check. **Derived type** = new incompatible type, explicit conversion both ways, inherits primitive ops [9][10]. SPARK adds predicates/invariants proved by GNATprove [8]. | `subtype UserId is Integer` prevents nothing (interchangeable) [9]. Inherited `*` makes `Meters*Meters : Meters` unless hidden [10]. Proof burden heavy beyond ranges. |
| Haskell `newtype` [11] | One constructor/field; new type, zero representation cost. | `GeneralizedNewtypeDeriving` re-imports underlying instances [11] — deriving `Num` for `Seconds` restores untyped arithmetic. |
| Gleam opaque [12] | `pub opaque type Percent`: others may name/pass it, never construct, destructure, or access fields; only owner smart constructors create values [12]. | Module-scoped only — Erlang interop can forge; every op must be owner-exported. |
| Roc nominal [13][14] | `UserId := U64`: same storage, not interchangeable [13]. `::` = opaque: no outside field access/literal/destructure; construction via module functions (bounded `Account.new`) [14]. | Boundary is the module — FFI/deserialization must re-enter via constructor or invariant is fiction. |
| Idris 2 [15][16] | Value + **erased proof**: `record Ascii where value; 0 prf : isAsciiString value === True` — unconstructible without validation, zero cost; custom `fromString` checks literals [15]. Dependent types generalize (types indexed by values) [16]. | Proofs colonize signatures; inference fails on non-normalizing types; predicate changes break dependents. Poor default for agent code. |
| mp-units [17][18][19] | Checked conversions; **kind** safety beyond dimension (Hz/Bq/baud share T⁻¹, must not mix [18]); affine model: `quantity` (delta) vs `quantity_point`+`PointOrigin` (°C/°F) [17][19]. | Kind/dimension algebra + implicit compatible-unit conversions + template inference = cryptic errors, hard generics — unpredictable for agents. |
| Liquid Haskell [20] | `{v:Int \| 0<=v<100}` refinements, SMT-discharged [20]. | Solver latency/fragments + proof maintenance per refactor; unusable as sole defence in a C-backend compiler. |

Motivating failure: Mars Climate Orbiter — pound-force-seconds emitted where metric newton-seconds were required at an interface [21]. The failure was at a boundary, not inside a typed call.

## Ergonomics costs (cross-cutting)

1. **Arithmetic**: nominal types give no operators by default (Rust/Gleam/Roc); every op must be declared — boilerplate multiplies (Money×TaxRate, Seconds×Rate…).
2. **Literals**: bare `42` has no unit. F# uses suffix syntax [1]; Gleam/Idris use validated constructors [12][15]. Otherwise every quantity needs `make(42)`.
3. **Inference leaking**: F# measure variables (`float<'U>`) infect principal types with abstract units [2][3]. Nominal identity never leaks: `UserId` is `UserId`.
4. **Generics**: `sum`/`mean`/`clamp` must be redeclared per nominal type or go dimension-generic — mp-units pays this [18][19].
5. **FFI/serialization**: erasure [2] or module opacity [12][14] kill the invariant exactly where MCO died [21]; boundaries must re-validate.

## Recommendation: HAPL minimal position

One mechanism — **opaque nominal wrapper + validated construction + explicit operator table + explicit conversion** — combining Roc's opacity [13][14], Rust's transparent layout [7], Ada's derived-type incompatibility *without* inherited operations [9][10], and Idris's construction-time-only proof [15]:

```hapl
abstraction UserId   of U64 opaque            -- no ops, no coercion
abstraction OrderId  of U64 opaque
abstraction Seconds  of I64 opaque
abstraction Milliseconds of I64 opaque
abstraction AbsoluteCelsius of F64 opaque
    ensures lambda t: t >= -273.15            -- checked at construction only
abstraction DeltaCelsius of F64 opaque
abstraction MoneyUSD of I64 opaque            -- canonical minor units (cents)
abstraction TaxRate  of I64 opaque            -- basis points; no float money

constructors:                                  -- implementation module only
    Seconds.make(raw: I64) -> Result[Seconds, Error]
    AbsoluteCelsius.make(raw: F64) -> Result[AbsoluteCelsius, Error]  -- runs ensures

ops:                                           -- closed table, nothing inherited
    Seconds + Seconds -> Seconds               -- re-validated after op
    Point - Point -> DeltaCelsius              -- Absolute- Absolute
    AbsoluteCelsius + DeltaCelsius -> AbsoluteCelsius
    absolute + absolute  -- ERROR: not in table
    MoneyUSD * TaxRate -> MoneyUSD             -- rounding rule in impl, explicit
    Seconds * Seconds    -- ERROR

convert: explicit functions only               -- no implicit unit scaling
    ms_to_s(ms: Milliseconds) -> Seconds
    celsius_to_fahrenheit(c: AbsoluteCelsius) -> AbsoluteFahrenheit  -- affine, named fn
```

Rules:

- **No implicit conversion** between distinct nominal types, and none from the underlying representation (rejects Ada *subtype* interchangeability [9] and Haskell instance-deriving leaks [11]). `.raw()` accessor exists only inside the defining module (Gleam/Roc opacity [12][14]).
- **Validation at construction, trusted thereafter.** Range/`ensures` predicates run in `make`, in operator implementations, and at every deserialize/FFI entry — never per-assignment inside typed code (cheaper than SPARK predicates [8]; Idris-style erased proofs [15] reserved for a future opt-in).
- **Zero runtime cost**: codegen emits `typedef struct { <underlying> v; } UserId;` (`repr(transparent)` equivalent [7]); the C header keeps nominal names so FFI consumers at least see distinct types, and C-side callers must pass through `make`.
- **Canonical representation, named conversions**: store one unit per concept (ms or s; cents; kelvin-or-°C — pick per type) and convert only via named functions. Implicit scaling is how `Seconds`/`Milliseconds` mixups happen silently; mp-units-style automatic conversion [18] is rejected for v1.
- **Literals**: suffixed literals (`42s`, `90_00bp`) desugar to `make` and are checked at compile time when constant (Idris/F# precedent [1][15]); a bare unsuffixed literal never elaborates to a nominal type.
- **No generic quantity algebra in v1.** Generic `sum`/`mean` over nominal types only via the operator table (same-type `+` and integer scalar `*`), declared per type. No measure variables, no dimension inference.

## Explicitly rejected

- **F# measures as the core mechanism**: elegant inference [3], but erasure holes at reflection/FFI/serialization [2], no affine points, and measure-variable types leak into APIs.
- **Ada subtypes for semantics**: same-type interchangeability defeats the purpose [9]; derived types' inherited operators are actively dangerous [10].
- **Full dimensional algebra [18][19]**: correct physics, too inferential for agent-predictable code; naming point/delta and currency/tax as distinct nominals captures most benefit.
- **Dependent/refinement proofs in core signatures (Idris [15], Liquid Haskell [20], SPARK [8])**: keep as a possible opt-in layer; as the default they tax every function signature and every agent-generated refactor.

## Failure modes that remain (accepted, documented)

- Any public constructor/`.raw()` escape voids that type's guarantee — enforce module-local construction.
- Forged values arriving from C, JSON, or files bypass `make` unless the boundary calls it; serialization codecs must be generated to call `make` and reject on validation failure (the MCO lesson [21]).
- Same-dimension/different-kind confusion (Hz vs Bq [18]; MoneyUSD vs MoneyEUR) is prevented only if the programmer declares distinct types — the compiler cannot invent semantics. Currency additionally needs a conversion *rate source*, which is a function argument, never a constant baked into an implicit conversion.
- Op results can violate `ensures` (overflow, < absolute zero): ops re-validate; `Result`-vs-saturate must be visible in the table.

*Inference, not observation*: F# affine limitation, Ada inherited-operator danger for quantities, and the "most benefit" claim [2][10][17][19]. All else is directly stated.

## Coverage status

Checked: F# spec/Learn, Rust Book/reference, SPARK docs, Gleam tour, Roc langref, Idris tutorial, mp-units guide, NASA LLIS. No empirical agent-ergonomics data exists in primary sources.

## Sources

1. Microsoft Learn — Units of Measure (F#): https://learn.microsoft.com/en-us/dotnet/fsharp/language-reference/units-of-measure
2. F# Language Specification §9, Units of Measure (incl. §9.6 erasure): https://fsharp.github.io/fslang-spec/units-of-measure/
3. Kennedy, "Types for units-of-measure in F#", ML Workshop 2008 (ACM DL, doi:10.1145/1411304.1411305): https://dl.acm.org/doi/10.1145/1411304.1411305
4. Kennedy, "Types for Units-of-Measure: Theory and Practice", CEFP 2009/Springer: https://link.springer.com/chapter/10.1007/978-3-642-17685-2_8
5. Rust By Example — New Type Idiom: https://doc.rust-lang.org/stable/rust-by-example/generics/new_types.html
6. The Rust Programming Language — Advanced Types (newtype): https://doc.rust-lang.org/book/ch20-03-advanced-types.html
7. Rust Reference — Type layout / `repr(transparent)`: https://doc.rust-lang.org/reference/type-layout.html
8. SPARK User's Guide §5.4, Type Contracts: https://docs.adacore.com/spark2014-docs/html/ug/en/source/type_contracts.html
9. Adacore Learn Ada — Types (subtype vs derived, implicit conversions): http://learn-latest.adacore.com/courses/advanced-ada/parts/data_types/types.html
10. Ada Reference Manual — Derived Types (inheritance of primitives): https://www.ada-auth.org/standards/22rm/RM-Final.pdf
11. GHC User's Guide — Generalised derived instances for newtypes: https://downloads.haskell.org/ghc/latest/docs/users_guide/exts/newtype_deriving.html
12. Gleam Language Tour — Opaque types: https://tour.gleam.run/advanced-features/opaque-types
13. Roc langref — Nominal Types (`UserId := U64`): https://github.com/roc-lang/roc/blob/main/docs/langref/types.md
14. Roc langref — Records (opaque `::`, validated `Account.new`): https://github.com/roc-lang/roc/blob/main/docs/langref/records.md
15. Idris 2 Tutorial — Refined Primitives (erased proofs, literals): https://idris-community.github.io/idris2-tutorial/Tutorial/Prim/Refined.html
16. Idris 2 docs — Core Language Features (dependent types): https://docs.idris-lang.org/en/latest/reference/language-features.html
17. mp-units — The Affine Space (`quantity_point`, `PointOrigin`): https://mpusz.github.io/mp-units/latest/users_guide/framework_basics/the_affine_space/
18. mp-units — Systems of Quantities (kinds vs dimensions): https://mpusz.github.io/mp-units/latest/users_guide/framework_basics/systems_of_quantities/
19. mp-units — About / Quick Start: https://mpusz.github.io/mp-units/latest/getting_started/about
20. Liquid Haskell Tutorial — Refinement Types: https://liquid.kosmikus.org/01-intro.html
21. NASA LLIS Lesson 740 — Mars Climate Orbiter units failure: https://llis.nasa.gov/lesson/740
