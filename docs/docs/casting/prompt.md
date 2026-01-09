```markdown
# Directory: casting

## Purpose
Casting in HAPL is explicit semantic transformation between abstractions. All casts require explicit syntax; invalid casts are compile-time errors unless transformation functions are provided.

## Basic Casting

**Syntax:** `value as Abstraction`  
**With transformation:** `value |> transformation_function as TargetAbstraction`  
**Rules:** Explicit only, type-safe, semantic validation, constraint checking, no implicit casts

## Bidirectional Casting

**Syntax:** `bind abstraction "name": A <-> B which | ->: lambda x: forward | <-: lambda y: backward`  
**Compact form:** `bind abstraction "name": A <-> B = { -> = fwd | <- = bwd }`  
**Usage:** `value |>> TargetType` (uses forward/backward automatically based on type)

## Round-Trip Properties

**GetPut law:** `backward(forward(a)) == a`  
**PutGet law:** `forward(backward(b)) == b`  
**Syntax:** `ensures forall a: backward(forward(a)) == a`  
**Lossy:** `allows precision_loss` with tolerance bounds

## Rules

- All casts are explicit (no implicit conversions)
- Type safety verified at compile-time
- Constraints validated when casting to abstractions with `ensures`
- Bidirectional requires both `->` and `<-` transformations
- Round-trip properties verified at compile-time when possible
- Semantic meaning preserved or explicitly transformed
- Information loss requires explicit declaration
- Compatible abstractions (same semantic domain) allow direct casts

## Examples

```hapl
# Basic cast
abstraction temp of Celsius which value as Celsius

# Bidirectional
bind abstraction "cel_fah": Celsius <-> Fahrenheit which
    | ->: lambda c: (c * 9.0/5.0 + 32.0)
    | <-: lambda f: (f - 32.0) * 5.0/9.0

# Usage
temp_c |>> Fahrenheit  # Forward
temp_f |>> Celsius     # Backward
```

## AI Usage
Use for: cast syntax (`as` operator), bidirectional transformation syntax (`<->`), round-trip property verification, explicit casting requirements, type-safe transformation patterns.
```
