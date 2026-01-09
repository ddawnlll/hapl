# The Bidirectional Operator (<->)

The bidirectional operator provides a declarative way to define reversible transformations between two abstractions, enabling data to flow seamlessly in both directions while maintaining semantic integrity.

## Overview

Bidirectional programming addresses the "view update problem" - when you transform data from format A to format B, how do you propagate changes made to B back to A? The <-> operator formalizes this pattern by requiring both forward and backward transformations that satisfy round-trip properties.

## Core semantics
```hapl
abstraction_operator (<->) : forall A, B. 
    (name: String, A ↔ B) -> Bijection<A, B>
    
    ensures forall a: backward(forward(a)) == a  # Get-Put law
    ensures forall b: forward(backward(b)) == b  # Put-Get law
```

## Syntax: 

### Verbose Form (Full Specification)

```hapl
abstraction "Bijection" between A and B {
    forward : A -> B
        abstracts "EncodingTransformation"
    
    backward : B -> A
        abstracts "DecodingTransformation"
    
    ensures forall a: backward(forward(a)) == a
    ensures forall b: forward(backward(b)) == b
}

```

### Compact Arrow Syntax

```hapl
bind abstraction "name": A <-> B = {
    -> = lambda x: forward_expression    # Forward transformation
    <- = lambda y: backward_expression   # Backward transformation
    ensures constraint1                   # Optional constraints
    ensures constraint2
}
```

### Directional Arrows

The <-> operator uses two internal arrow operators to specify transformation directions:

| Arrow | Direction | Purpose                 | Example              |
| ----- | --------- | ----------------------- | -------------------- |
| ->    | Forward   | Transform A into B      | Celsius → Fahrenheit |
| <-    | Backward  | Transform B back into A | Fahrenheit → Celsius |


### Examples

#### Temperature Conversion

```hapl 
bind abstraction "celsius_fahrenheit": Celsius <-> Fahrenheit = {
    -> = lambda c: (c * 9/5 + 32)      # Celsius to Fahrenheit
    <- = lambda f: (f - 32) * 5/9      # Fahrenheit to Celsius
}

# Usage with type-directed inference
let temp_c : Celsius = 100.0 |>> Celsius
let temp_f : Fahrenheit = temp_c |>> Fahrenheit  # Uses forward (->)
let back_c : Celsius = temp_f |>> Celsius        # Uses backward (<-)

```

#### JSON Serialization

```hapl
bind abstraction json_serde: Json <-> AnyAbs = {
    -> = lambda obj: obj |>> Json |-> stringify   # Object to JSON string
    <- = lambda str: str |>> Json |-> parse       # JSON string to Object
    
    ensures preserves_structure    # Data structure survives round-trip
    ensures type_safe             # Types match after deserialization
}

# Usage
user_obj |>> Json          # Serializes using forward (->)
json_string |>> UserObject # Deserializes using backward (<-)
```

#### Database-API Mapping

```hapl
bind abstraction "user_mapping": UserDB <-> UserAPI = {
    → "to_external" : {
        name: db.full_name,
        email: db.email_address,
        created: db.creation_timestamp |>> ISO8601
    }
    
    ← "from_external" : {
        full_name: api.name,
        email_address: api.email,
        creation_timestamp: api.created |>> Timestamp
    }
}

# Automatic bidirectional synchronization
db_user |>> UserAPI           # Forward: DB → API
api_user |>> UserDB           # Backward: API → DB

```

### Semantic Laws

The compiler enforces three fundamental laws for all bidirectional operators:

​
#### 1. GetPut Law (Forward-Backward Consistency)
```hapl
ensures forall a: A. backward(forward(a)) == a
```

#### 2. PutGet Law (Backward-Forward Consistency)

```hapl
ensures forall b: B. forward(backward(b)) == b
```

#### 3. PutPut Law (Sequential Updates)
```hapl
ensures forall a: A, b1: B, b2: B.
    backward(b2) == backward(b1) |> update_with(b2)
```

## Advanced Pattern: Nested Bijections

```hapl
# Compose multiple bidirectional transformations
bind abstraction "full_conversion": CelsiusDB <-> FahrenheitAPI = {
    -> = lambda db: 
        db |>> Celsius 
           |>> Fahrenheit 
           |-> format_api
    
    <- = lambda api: 
        api |-> parse_api 
            |>> Celsius 
            |-> store_db
    
    ensures preserves_precision(0.01)  # Within 0.01 degree
}
```

## Error handling


When round-trip laws cannot be satisfied (e.g., lossy conversions), the compiler requires explicit acknowledgment:
```hapl
bind abstraction "lossy_conversion": Float64 <-> Float32 = {
    -> = lambda f64: f64 |> truncate_precision
    <- = lambda f32: f32 |> extend_precision
    
    allows precision_loss    # Explicit loss declaration
    ensures best_effort      # Minimizes loss
}
```


## Compiler Guarantees

For all <-> operators, the compiler ensures:

- Round-trip preservation: Data survives forward-backward cycles unchanged

- Type safety: Both directions maintain type correctness

- Semantic coherence: Abstraction integrity is preserved across transformations

- Totality checking: Both forward and backward functions are defined for all valid inputs

- Law verification: GetPut and PutGet laws are satisfied

| Operator | Direction  | Reversible?     | Use Case           |
|----------|------------|-----------------|--------------------|
| \|->     | Unidirect  | No              | One-way transform  |
| \|>>     | Unidirect  | No              | Type lifting       |
| \|=>     | Unidirect  | No              | Auto-conversion    |
| <->      | Bidirect   | Yes (required)  | Reversible data    |
