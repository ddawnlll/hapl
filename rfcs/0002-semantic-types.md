# ADR-0002: Opaque nominal semantic types with closed operator table

Status: implemented (2026-12-29) — checker rigid nominal types + operator tables in compiler/src/check.rs; conformance: tests/typecheck.rs semantic suite.

## Decision (proposed)

One mechanism unifies HAPL's founding idea: **opaque nominal wrapper + validated
construction + explicit operator table + explicit conversion**.

- `abstraction UserId of U64 opaque` — distinct type, transparent layout (zero runtime
  cost), name preserved in generated C headers.
- Values are created only via `make` constructors in the defining module; `make` runs
  the type's `ensures` predicate and returns `Result`. No bare-literal elaboration to a
  nominal type; suffixed literals desugar to `make` with compile-time checks when constant.
- Operators are a closed per-type table (`Seconds + Seconds -> Seconds`, re-validated;
  `Absolute - Absolute -> Delta`; `absolute + absolute` is an error). Nothing is inherited
  from the representation. Generic `+` exists only where the table declares it.
- Conversions are named functions (`celsius_to_fahrenheit`, `ms_to_s`). No implicit
  scaling, no implicit coercion between nominal types or from the representation.
  `.raw()` is module-private.
- Identity stripping is a single compiler-internal operation used only inside the
  defining module's operations/constructors — the direct fix for audit §4.1, where
  `typecheck.ml`'s `underlying()` made Celsius ≡ Fahrenheit.
- Canonical storage per concept (cents, basis points; one temperature scale; integer
  minor units for money — no float money).

## Rejected

F# measure inference + erasure (vanishes at FFI/serialization, no affine points);
Ada subtypes (interchangeable — prevents nothing) and inherited operators on derived
types (Meters*Meters:Meters trap); automatic unit conversion; full dimension algebra
and proof-carrying signatures as the default surface.

## Consequences / accepted failure modes

Forged FFI/JSON/file values must pass through `make` at boundaries (generated codecs
call `make` and reject on failure). Same-dimension/different-kind confusion (USD/EUR,
Hz/Bq) is prevented only if distinct types are declared — documented, not hidden.
