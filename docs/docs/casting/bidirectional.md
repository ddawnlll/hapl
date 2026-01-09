# Bidirectional Casting

## Overview

Bidirectional casting in HAPL implements the lens/prism pattern, enabling reversible transformations between abstractions. A bidirectional abstraction (bijection) defines both forward and backward transformations that satisfy round-trip properties, ensuring data can be converted between formats without information loss. This pattern is fundamental for maintaining semantic integrity when transforming data between different abstraction domains.

## Syntax

### Full Bijection Definition
```hapl
abstraction "Bijection" between A and B which
    | forward: A -> B
        abstracts "EncodingTransformation"
    | backward: B -> A
        abstracts "DecodingTransformation"
    ensures forall a: backward(forward(a)) == a
    ensures forall b: forward(backward(b)) == b
```

### Compact Arrow Syntax
```hapl
bind abstraction "name": A <-> B which
    | ->: lambda x: forward_expression    # Forward arrow (A to B)
    | <-: lambda y: backward_expression   # Backward arrow (B to A)
    ensures constraint1
```

### Single-Function Bidirectional Definition
```hapl
bind abstraction <->: forall A, B.
    (name: String, A ↔ B) -> Bijection<A, B>
```

## Examples

### Basic Temperature Conversion

```hapl
# Define temperature abstractions
abstraction Celsius of Float which val
    ensures val >= -273.15

abstraction Fahrenheit of Float which val
    ensures val >= -459.67

# Define bidirectional conversion with compact arrow syntax
bind abstraction "cel_to_fah": Celsius <-> Fahrenheit which
    | ->: lambda c: (c * 9.0 / 5.0 + 32.0)   # Forward: Celsius to Fahrenheit
    | <-: lambda f: (f - 32.0) * 5.0 / 9.0   # Backward: Fahrenheit to Celsius

# Usage with syntactic sugar
let temp_c: Celsius = 100.0 |>> Celsius
let temp_f: Fahrenheit = temp_c |>> Fahrenheit  # Uses forward transformation
let back_c: Celsius = temp_f |>> Celsius        # Uses backward transformation
```

### JSON Serialization/Deserialization

```hapl
# Define JSON abstraction
abstraction Json of String which val

# Define bidirectional JSON transformation
bind abstraction "json_serde": Json <-> AnyAbs which
    | ->: lambda obj: obj |>> Json |-> stringify   # Serialize: Object → JSON string
    | <-: lambda str: str |>> Json |-> parse       # Deserialize: JSON string → Object
    ensures preserves_structure                     # Structure must survive round-trip
    ensures type_safe                               # Deserialized type matches original

# Usage example
abstraction user_obj of User which
    | name: "Alice"
    | age: 30

let json_str: Json = user_obj |>> Json
let restored_user: User = json_str |>> User
```

### Nested Bidirectional Transformations

```hapl
# Define database layer abstraction
abstraction UserDB of type which
    | full_name: String
    | email_address: String
    | creation_timestamp: Timestamp

# Define API layer abstraction
abstraction UserAPI of type which
    | name: String
    | email: String
    | created: ISO8601

# Define supporting abstractions
abstraction ISO8601 of String which val
abstraction Timestamp of Int which val

# Define nested bidirectional mapping with compact syntax
bind abstraction "user_mapping": UserDB <-> UserAPI which
    | -> "to_external": which
        | name: db.full_name
        | email: db.email_address
        | created: db.creation_timestamp |>> ISO8601
    | <- "from_external": which
        | full_name: api.name
        | email_address: api.email
        | creation_timestamp: api.created |>> Timestamp

# Automatic bidirectional synchronization
abstraction db_user of UserDB which
    | full_name: "Alice Smith"
    | email_address: "alice@example.com"
    | creation_timestamp: 1609459200 |>> Timestamp

let api_user: UserAPI = db_user |>> UserAPI
let restored_db: UserDB = api_user |>> UserDB
```

### Complex Multi-Level Transformations

```hapl
# Define domain model
abstraction DomainUser of type which
    | id: UUID
    | profile: UserProfile
    | settings: UserSettings

abstraction UserProfile of type which
    | first_name: String
    | last_name: String
    | bio: String

# Define database model
abstraction UserRecord of type which
    | user_id: String
    | first_name: String
    | last_name: String
    | bio: String
    | preferences_json: String

# Multi-level bidirectional transformation with compact syntax
bind abstraction "domain_to_db": DomainUser <-> UserRecord which
    | ->: lambda domain:
        UserRecord which
            | user_id: domain.id |>> String
            | first_name: domain.profile.first_name
            | last_name: domain.profile.last_name
            | bio: domain.profile.bio
            | preferences_json: domain.settings |>> Json |-> stringify
    | <-: lambda record:
        DomainUser which
            | id: record.user_id |>> UUID
            | profile: UserProfile which
                | first_name: record.first_name
                | last_name: record.last_name
                | bio: record.bio
            | settings: record.preferences_json |>> Json |-> parse |>> UserSettings
    ensures preserves_user_identity
    ensures settings_round_trip_safe
```

## Compiler Guarantees

### Round-Trip Property (GetPut Law)
```hapl
ensures forall bijection B of A <-> C, value a of A.
    a |> B.forward |> B.backward == a
```
Forward transformation followed by backward transformation preserves the original value, guaranteeing lossless round-trip conversion.

### Reverse Round-Trip Property (PutGet Law)
```hapl
ensures forall bijection B of A <-> C, value c of C.
    c |> B.backward |> B.forward == c
```
Backward transformation followed by forward transformation preserves the original value, ensuring bidirectional consistency.

### Type Safety
```hapl
ensures forall bijection B of A <-> C.
    typeof(B.forward) == (A -> C) &&
    typeof(B.backward) == (C -> A)
```
The compiler enforces type correctness for both transformation directions, preventing type mismatches at compile time.

### Semantic Preservation
```hapl
ensures forall bijection B of A <-> C, value a of A.
    preserves_semantic_meaning(a, B.forward(a)) &&
    preserves_semantic_meaning(B.forward(a), B.backward(B.forward(a)))
```
Transformations maintain semantic equivalence throughout the conversion process, ensuring conceptual integrity.

### Totality Requirement
```hapl
ensures forall bijection B of A <-> C.
    defined_for_all(B.forward, A) &&
    defined_for_all(B.backward, C)
```
Both transformations must be total functions, defined for all valid inputs of their respective domains.

### Information Preservation
```hapl
ensures forall bijection B of A <-> C.
    lossless(B) ||
    explicit_loss_declaration_required(B)
```
The compiler verifies information preservation or requires explicit documentation of any data loss.

### Composition Safety
```hapl
ensures forall bijections B1 of A <-> B, B2 of B <-> C.
    composable(B1, B2) implies
    exists bijection B3 of A <-> C such that
        B3.forward == B1.forward |> B2.forward &&
        B3.backward == B2.backward |> B1.backward
```
Bijections compose associatively when types align, enabling modular transformation pipelines.

### Compile-Time Verification
```hapl
ensures forall bijection B of A <-> C.
    verifies_round_trip_properties(B) at_compile_time ||
    requires_runtime_verification(B)
```
The compiler statically verifies round-trip properties when possible, falling back to runtime checks for dynamic cases.

### Constraint Propagation
```hapl
ensures forall bijection B of A <-> C, constraint P on A.
    B.forward preserves P implies
    exists constraint Q on C such that B.backward preserves Q
```
Type constraints and invariants propagate through transformations, maintaining domain-specific guarantees.

### Inverse Uniqueness
```hapl
ensures forall bijection B of A <-> C.
    unique_inverse(B.forward, B.backward) &&
    unique_inverse(B.backward, B.forward)
```
Each transformation has exactly one inverse, ensuring deterministic bidirectional conversion.