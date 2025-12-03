# Round-Trip Casting

## Overview

Round-trip casting in HAPL ensures that data transformed from one abstraction to another and back preserves its original value and semantic meaning. This property is fundamental for bidirectional transformations, guaranteeing that conversions are lossless and reversible. The compiler verifies round-trip properties at compile time when possible, ensuring data integrity throughout transformation cycles.

## Syntax

### Round-Trip Property Declaration
```hapl
abstraction Transformation of A <-> B which
    | ->: lambda a of A -> B: forward_expression
    | <-: lambda b of B -> A: backward_expression
    ensures forall a: backward(forward(a)) == a
    ensures forall b: forward(backward(b)) == b
```

### Round-Trip Verification
```hapl
value 
    |> forward_transform
    |> backward_transform
    # Result should equal original value
```

## Examples

### Basic Round-Trip

```hapl
# Define temperature abstractions
abstraction Celsius of Float which val
    ensures val >= -273.15

abstraction Fahrenheit of Float which val
    ensures val >= -459.67

# Define bidirectional transformation with round-trip guarantee
bind abstraction "cel_fah": Celsius <-> Fahrenheit which
    | ->: lambda c: (c * 9.0 / 5.0 + 32.0)
    | <-: lambda f: (f - 32.0) * 5.0 / 9.0
    ensures forall c: c |> -> |> <- == c
    ensures forall f: f |> <- |> -> == f

# Verify round-trip property
abstraction temp_c of Celsius which 100.0 |>> Celsius
abstraction temp_f of Fahrenheit which temp_c |>> Fahrenheit
abstraction restored_c of Celsius which temp_f |>> Celsius
# restored_c == temp_c (round-trip preserved)
```

### Complex Round-Trip with Nested Structures

```hapl
# Define domain abstractions
abstraction User of type which
    | id: Int
    | name: String
    | email: String
    | age: Int

abstraction Json of String which val

# Define round-trip safe serialization
bind abstraction "user_json": User <-> Json which
    | ->: lambda user:
        user 
        |>> Json 
        |-> stringify
    | <-: lambda json:
        json 
        |>> Json 
        |-> parse 
        |>> User
    ensures forall u: u |> -> |> <- == u
    ensures forall j: j |> <- |> -> == j
    ensures preserves_structure

# Usage with round-trip verification
abstraction original_user of User which
    | id: 1
    | name: "Alice"
    | email: "alice@example.com"
    | age: 30

abstraction json_str of Json which original_user |>> Json
abstraction restored_user of User which json_str |>> User
# restored_user == original_user (round-trip preserved)
```

### Round-Trip Through Multiple Abstractions

```hapl
# Define abstraction chain
abstraction RawData of String which val
abstraction ValidatedData of String which val
abstraction ParsedData of type which
    | value: Int
    | metadata: String
abstraction ProcessedData of type which
    | result: Int
    | status: String

# Forward transformations
abstraction validate of lambda raw of RawData -> ValidatedData:
    raw |> validate_format |>> ValidatedData

abstraction parse of lambda validated of ValidatedData -> ParsedData:
    validated |> parse_json |>> ParsedData

abstraction process of lambda parsed of ParsedData -> ProcessedData:
    ProcessedData which
        | result: parsed.value
        | status: parsed.metadata

# Backward transformations
abstraction unprocess of lambda processed of ProcessedData -> ParsedData:
    ParsedData which
        | value: processed.result
        | metadata: processed.status

abstraction unparse of lambda parsed of ParsedData -> ValidatedData:
    parsed |>> Json |-> stringify |>> ValidatedData

abstraction unvalidate of lambda validated of ValidatedData -> RawData:
    validated |>> RawData

# Round-trip through chain
abstraction raw of RawData which '{"value": 42, "metadata": "test"}'
abstraction processed of ProcessedData which
    raw |> validate |> parse |> process

abstraction restored of RawData which
    processed |> unprocess |> unparse |> unvalidate
# restored == raw (round-trip preserved through chain)
```

### Round-Trip with Lossy Conversions

```hapl
# Define abstractions with different precision
abstraction Float64 of Float which val
abstraction Float32 of Float which val

# Lossy conversion with explicit round-trip tolerance
bind abstraction "float_precision": Float64 <-> Float32 which
    | ->: lambda f64: f64 |> truncate_precision
    | <-: lambda f32: f32 |> extend_precision
    allows precision_loss
    ensures forall f64: 
        abs((f64 |> -> |> <-) - f64) < 0.0001
    ensures best_effort

# Usage with lossy round-trip
abstraction precise of Float64 which 3.141592653589793
abstraction approximate of Float32 which precise |>> Float32
abstraction restored of Float64 which approximate |>> Float64
# restored ≈ precise (within tolerance)
```

## Compiler Guarantees

### GetPut Law (Forward-Backward Round-Trip)
```hapl
ensures forall transformation T of A <-> B, value a of A.
    a |> T.forward |> T.backward == a
```
Forward transformation followed by backward transformation returns the original value.

### PutGet Law (Backward-Forward Round-Trip)
```hapl
ensures forall transformation T of A <-> B, value b of B.
    b |> T.backward |> T.forward == b
```
Backward transformation followed by forward transformation returns the original value.

### Round-Trip Identity
```hapl
ensures forall transformation T of A <-> B, value v.
    (v |> T.forward |> T.backward == v) &&
    (v |> T.backward |> T.forward == v)
```
Round-trip transformations preserve identity in both directions.

### Compile-Time Verification
```hapl
ensures forall transformation T with round_trip_property.
    verifies_round_trip(T) at_compile_time ||
    requires_runtime_verification(T)
```
Round-trip properties are verified at compile time when possible, or require runtime verification.

### Lossless Round-Trip
```hapl
ensures forall transformation T of A <-> B.
    lossless(T) ||
    explicit_loss_declaration_required(T)
```
Round-trip transformations preserve all information, or require explicit loss declarations.

### Semantic Preservation
```hapl
ensures forall transformation T of A <-> B, value a of A.
    preserves_semantic_meaning(a, T.forward(a)) &&
    preserves_semantic_meaning(T.forward(a), T.backward(T.forward(a)))
```
Round-trip transformations preserve semantic meaning throughout the cycle.

### Chain Round-Trip
```hapl
ensures forall chain C: A -> B -> C -> ... -> A.
    forall a of A: a |> C == a
```
Chains that form a cycle preserve values through the complete round-trip.

### Tolerance for Lossy Conversions
```hapl
ensures forall lossy_transformation T with tolerance E.
    forall a of A: 
        distance(a, a |> T.forward |> T.backward) < E
```
Lossy transformations must declare tolerance bounds for round-trip accuracy.

