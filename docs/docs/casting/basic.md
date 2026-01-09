# Basic Casting

## Overview

Casting in HAPL is a semantic transformation from one abstraction to another. Every value has an abstraction, and casting allows you to reinterpret a value within a different semantic context. Casting is **not implicit**; it requires explicit syntax and semantic validation. Invalid casts are **compile-time errors** unless explicitly allowed via a transformation function.

## Syntax

### Basic Cast
```hapl
value as Abstraction
```

### Cast with Transformation
```hapl
value |> transformation_function as TargetAbstraction
```

## Examples

### Basic Usage

```hapl
# Simple value cast
abstraction temp of Float which 25.0
abstraction temp_celsius of Celsius which temp as Celsius

# Direct cast
abstraction value of Float which 25.0
abstraction temperature of Celsius which value as Celsius

# 25.0 is a Float
# Celsius is an abstraction of Float
# 'as' ensures the compiler knows the value now represents a Temperature
```

### Semantic Casts Between Abstractions

```hapl
# Define abstractions with constraints
abstraction Celsius of Float which val
    ensures val >= -273.15

abstraction Fahrenheit of Float which val
    ensures val >= -459.67

abstraction Energy of Float which val
    ensures val >= 0.0

# Temperature to Energy requires explicit transformation
abstraction heat of lambda temp of Celsius -> Energy:
    temp |> to_float |> calculate_energy |> Energy

# Usage: explicit transformation required
abstraction temperature of Celsius which 100.0 |>> Celsius
abstraction energy of Energy which temperature |> heat as Energy
```

### Full Semantic Pipeline with Casting

```hapl
# Define static constants
static const abstraction MIN_CEL of Float which -273.15
static const abstraction MIN_FAH of Float which -459.67

# Define abstractions with constraints
abstraction Celsius of Float which val
    ensures val >= MIN_CEL

abstraction Fahrenheit of Float which val
    ensures val >= MIN_FAH

# Define casting function as an abstraction
abstraction cel_to_fahrenheit of lambda c of Celsius -> Fahrenheit:
    c |> to_float |> multiply <| 9.0 |> divide <| 5.0 |> add <| 32.0 |>> Fahrenheit

# Define print function
abstraction print_fah of lambda f of Fahrenheit -> Unit:
    f |> to_float |> printf <| "Fahrenheit: %f\n"

# Usage example
abstraction temp_c of Celsius which 100.0 |>> Celsius
abstraction temp_f of Fahrenheit which temp_c |> cel_to_fahrenheit
temp_f |> print_fah
```

### Implicit Casting for Compatible Abstractions

```hapl
# Celsius and Kelvin are compatible (both temperature scales)
abstraction Celsius of Float which val
    ensures val >= -273.15

abstraction Kelvin of Float which val
    ensures val >= 0.0

# Implicit cast allowed between compatible abstractions
abstraction temp_c of Celsius which 25.0 |>> Celsius
abstraction temp_k of Kelvin which temp_c as Kelvin

# Explicit transformation for semantic changes
abstraction Energy of Float which val
    ensures val >= 0.0

# Temperature to Energy requires explicit function
abstraction temp_to_energy of lambda temp of Celsius -> Energy:
    temp |> to_float |> multiply <| 4184.0 |>> Energy

abstraction temp of Celsius which 100.0 |>> Celsius
abstraction energy of Energy which temp |> temp_to_energy
```

## Compiler Guarantees

### Explicit Casting Requirement
```hapl
ensures forall value V, abstraction A.
    V as A implies
    explicit_cast_required(V, A) || compatible_abstraction(V, A)
```
Casting is never implicit. All casts must be explicitly written or allowed through compatible abstractions.

### Type Safety
```hapl
ensures forall value V of Type T, abstraction A of Type U.
    V as A implies
    (T == U || exists_transformation(T, U))
```
Casts are type-safe. The compiler verifies that the cast is valid based on type compatibility or explicit transformation.

### Semantic Validation
```hapl
ensures forall value V, abstraction A with constraint C.
    V as A implies
    satisfies(V, C) verified_at_compile_time
```
When casting to an abstraction with constraints, the compiler verifies that the value satisfies those constraints.

### Transformation Function Requirement
```hapl
ensures forall value V of Abstraction A, target Abstraction B.
    (semantic_change(A, B) && not compatible(A, B)) implies
    requires_transformation_function(V, A, B)
```
Casts that change semantic meaning require an explicit transformation function.

### Compile-Time Error Detection
```hapl
ensures forall invalid_cast C.
    detects(C) at_compile_time &&
    reports_error(C) unless explicitly_allowed
```
Invalid casts are detected at compile time and reported as errors, unless explicitly allowed through transformation functions.

### Abstraction Preservation
```hapl
ensures forall cast V as A.
    preserves_semantic_meaning(V, A) ||
    explicit_semantic_transformation(V, A)
```
Casting either preserves semantic meaning (compatible abstractions) or requires explicit semantic transformation.

### No Information Loss
```hapl
ensures forall cast V of Type T as A of Type T.
    not loses_information(V, A) ||
    explicit_loss_declaration_required
```
Casts between compatible types preserve all information, or require explicit declaration of information loss.

### Referential Integrity
```hapl
ensures forall value V, abstraction A.
    V as A implies
    creates_new_abstraction_instance(V, A) &&
    original_value_unchanged(V)
```
Casting creates a new abstraction instance while leaving the original value unchanged.

