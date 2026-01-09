# Abstraction-Preserving Transformation (`|->`)

## Overview

The `|->` operator applies a transformation that **preserves the semantic abstraction** of the input value. Unlike `|>` which simply pipes values through functions, `|->` ensures the output remains in the same conceptual domain as the input—just modified.

**Key principle**: The abstraction's *identity* stays the same; only its *state* changes.

```hapl
abstraction_operator (|->) : forall A. (A, (A -> A)) -> A
    ensures preserves_abstraction(A)
    ensures semantic_domain(input) == semantic_domain(output)
```

## Syntax

```hapl
value |-> transformation_function
```

**Where**:
- `value` is data with abstraction `A`
- `transformation_function` has type `A -> A`
- The result maintains abstraction `A`

## Examples

### Temperature Normalization
```hapl
abstraction Temperature of Float which val
    ensures val >= -273.15  # Absolute zero

bind abstraction normalize : Temperature -> Temperature =
    lambda t of Temperature -> Temperature: if t < 0.0 then 0.0 else t

# Usage
celsius_temp |-> normalize  
# Input:  Temperature(-50.0)
# Output: Temperature(0.0)
# Abstraction preserved: Still a Temperature
```

### User Data Sanitization
```hapl
abstraction UserData of type which {
    name: String
    email: String
    age: Int
}

bind abstraction validate : UserData -> UserData =
    lambda u of UserData -> UserData:
    | u.name = u.name |> trim |> capitalize
    | u.email = u.email |> lowercase
    | u.age = max(0, u.age)

bind abstraction sanitize : UserData -> UserData =
    lambda u of UserData -> UserData:
    | u.name = u.name |> strip_html
    | u.email = u.email
    | u.age = u.age

# Chain transformations
user_data |-> validate |-> sanitize
# Input:  UserData (raw, possibly malformed)
# Output: UserData (validated and sanitized)
# Abstraction preserved: Still UserData throughout
```

### Financial Account Operations
```hapl
abstraction BankAccount of type which {
    balance: Money
    transactions: List<Transaction>
}

bind abstraction apply_interest : BankAccount -> BankAccount =
    lambda acc of BankAccount -> BankAccount:
    | acc.balance = acc.balance * 1.02

bind abstraction apply_fees : BankAccount -> BankAccount =
    lambda acc of BankAccount -> BankAccount:
    | acc.balance = acc.balance - 5.0

# Monthly processing pipeline
account |-> apply_interest |-> apply_fees
# Abstraction: BankAccount → BankAccount → BankAccount
```

### Configuration Refinement
```hapl
abstraction Config of type which {
    timeout: Int
    retries: Int
    cache_enabled: Bool
}

bind abstraction optimize_for_speed : Config -> Config =
    lambda cfg of Config -> Config:
    | cfg.timeout = cfg.timeout / 2
    | cfg.retries = 1
    | cfg.cache_enabled = true

bind abstraction optimize_for_reliability : Config -> Config =
    lambda cfg of Config -> Config:
    | cfg.timeout = cfg.timeout * 2
    | cfg.retries = 5
    | cfg.cache_enabled = true

# Choose optimization strategy
config |-> optimize_for_speed
# OR
config |-> optimize_for_reliability
# Both preserve Config abstraction
```

## Compiler Guarantees

The compiler enforces the following guarantees for all `|->` operations:

### 1. Abstraction Preservation
```hapl
ensures forall x: A. typeof(x |-> f) == A
```
The output abstraction must **exactly match** the input abstraction.

### 2. Semantic Domain Consistency
```hapl
ensures semantic_domain(input) == semantic_domain(output)
```
The conceptual meaning of the data remains unchanged. A `Temperature` stays a `Temperature`, never becomes a `Distance`.

### 3. Type Safety
```hapl
ensures forall f: (A -> A). (x |-> f) is well-typed
```
The transformation function must explicitly return the same type as its input.

### 4. Constraint Preservation
```hapl
ensures forall constraint C on A. 
    satisfies(input, C) implies satisfies(output, C)
```
If the input satisfied abstraction constraints, the output must also satisfy them (or the compiler raises a verification warning).

### 5. Composability
```hapl
ensures (x |-> f |-> g) == (x |-> (lambda y: f(y) |> g))
```
Multiple `|->` transformations compose into a single semantic pipeline.

### 6. Identity Preservation
```hapl
ensures (x |-> identity) == x
```
Applying the identity transformation leaves the value unchanged.

---

## Common Patterns

**Pure transformation chain**:
```hapl
data |-> validate |-> sanitize |-> normalize
```

**Conditional transformation**:
```hapl
data |-> (lambda d of Data -> Data: if condition then transform_a(d) else transform_b(d))
```

**Partial application**:
```hapl
users |> map (|-> sanitize)  # Apply sanitize to each user
```

---

## When to Use `|->` vs Other Operators

| Use `|->` when... | Use `|>` when... | Use `|>>` when... |
|-------------------|------------------|-------------------|
| Transforming data within same abstraction | Piping through arbitrary functions | Lifting into a richer abstraction |
| Refining/modifying state | Simple function application | Type casting with semantics |
| Applying domain-specific operations | Working with standard library functions | Enhancing meaning |

**Example comparison**:
```hapl
temp |-> normalize     # Stays Temperature
temp |> to_string      # Becomes String (different type)
num |>> Temperature    # Becomes Temperature (adds meaning)
```