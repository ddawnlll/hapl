# Contracts (requires/ensures)

## Overview

HAPL implements **Design by Contract** through the `requires` and `ensures` keywords. These keywords specify preconditions and postconditions that validate input and output values, ensuring semantic correctness at both compile-time and runtime.

## Core Concepts

- **`requires`**: Validates **input values** (precondition) - must be true before function execution
- **`ensures`**: Validates **output values** (postcondition) - must be true after function execution

Both keywords use lambda expressions that receive the value (input or output) and return a boolean indicating whether the constraint is satisfied.

## Syntax

### Function Contracts

```hapl
bind abstraction function_name : InputType -> OutputType of
    requires lambda input: precondition_expression
    ensures  lambda output: postcondition_expression
    lambda input: function_body
```

### Type Constraints

```hapl
abstraction TypeName of type which
    | field1: Type1
    | field2: Type2
    ensures lambda self: constraint_expression
```

## Examples

### Temperature Conversion

```hapl
# Define constants
abstraction MIN_CEL of Float = -273.15

# Function with input and output validation
bind abstraction celsius_to_kelvin : Celsius -> Kelvin of
    requires lambda c: c >= MIN_CEL
    ensures  lambda k: k >= 0.0
    lambda c: c + 273.15

# Usage
abstraction temp_c of Celsius = 25.0
abstraction temp_k of Kelvin = temp_c |> celsius_to_kelvin  # Valid: 25.0 >= MIN_CEL
```

### Safe Division

```hapl
bind abstraction safe_divide : (Float, Float) -> Float of
    requires lambda (a, b): b != 0.0
    ensures  lambda result: result == a / b
    lambda (a, b): a / b

# Usage
10.0 |> safe_divide <| 2.0   # Valid: 2.0 != 0.0, result: 5.0
10.0 |> safe_divide <| 0.0   # Compile error: violates requires constraint
```

### Array Access with Bounds Checking

```hapl
bind abstraction safe_get : ([T], Int) -> Option[T] of
    requires lambda (arr, idx): idx >= 0 && idx < arr.length
    ensures  lambda result: match result | Some(_) -> true | None -> false
    lambda (arr, idx): 
        if idx >= 0 && idx < arr.length 
        then Some(arr[idx]) 
        else None
```

### Type-Level Constraints

```hapl
# Type with constraint
abstraction Temperature of Float which val
    ensures lambda t: t >= -273.15

abstraction Age of Int which val
    requires lambda a: a >= 0
    ensures lambda a: a <= 150

# Usage
abstraction temp of Temperature = 25.0  # Valid: 25.0 >= -273.15
abstraction age of Age = 30              # Valid: 30 >= 0 && 30 <= 150
```

### Complex Constraints

```hapl
# Multiple constraints
bind abstraction process_payment : (Account, Amount) -> Result[Transaction, Error] of
    requires lambda (account, amount): 
        account.balance >= amount && account.is_active
    ensures lambda result: 
        match result
        | @Ok(txn) -> txn.amount == amount
        | @Err(e) -> true
    lambda (account, amount):
        if account.balance >= amount && account.is_active
        then @Ok(create_transaction(account, amount))
        else @Err("Insufficient funds or inactive account")
```

## Compiler Guarantees

### Precondition Verification

```hapl
ensures forall function F with requires R, input I.
    F(I) implies satisfies(I, R)
```

The compiler verifies that `requires` conditions are satisfied before function execution. Violations result in compile-time errors when possible, or runtime checks otherwise.

### Postcondition Verification

```hapl
ensures forall function F with ensures E, input I, output O.
    O = F(I) implies satisfies(O, E)
```

The compiler verifies that `ensures` conditions are satisfied after function execution. The output must meet the postcondition.

### Compile-Time vs Runtime

- **Compile-time**: Constraints with constant values or provable conditions are verified at compile-time
- **Runtime**: Dynamic constraints are checked at runtime with clear error messages
- **Optimization**: Compile-time verified constraints enable optimizations

### Type Safety

```hapl
ensures forall constraint C on type T.
    preserves_type_safety(C) &&
    preserves_abstraction_semantics(C)
```

Constraints maintain type safety and preserve the semantic meaning of abstractions.

## Best Practices

### When to Use `requires`

- Input validation (bounds checking, null checks)
- Preconditions that must be true for function to work correctly
- Domain constraints (e.g., temperature >= absolute zero)
- Resource availability (e.g., array index in bounds)

### When to Use `ensures`

- Output validation (result within expected range)
- Postconditions that guarantee function behavior
- Invariant preservation (e.g., result is non-negative)
- Return value constraints (e.g., result matches computation)

### Combining Both

Always use both `requires` and `ensures` for complete contracts:

```hapl
bind abstraction sqrt : Float -> Float of
    requires lambda x: x >= 0.0
    ensures  lambda result: result >= 0.0 && (result * result) == x
    lambda x: compute_square_root(x)
```

## Common Patterns

### Range Validation

```hapl
bind abstraction clamp : (Float, Float, Float) -> Float of
    requires lambda (value, min, max): min <= max
    ensures  lambda result: result >= min && result <= max
    lambda (value, min, max):
        if value < min then min
        else if value > max then max
        else value
```

### Non-Null Guarantees

```hapl
bind abstraction safe_head : [T] -> Option[T] of
    requires lambda list: list.length > 0
    ensures  lambda result: match result | Some(_) -> true | None -> false
    lambda list: Some(list[0])
```

### State Transitions

```hapl
bind abstraction withdraw : (Account, Amount) -> Account of
    requires lambda (account, amount): 
        account.balance >= amount && account.status == Active
    ensures lambda result: 
        result.balance == account.balance - amount &&
        result.status == account.status
    lambda (account, amount):
        account with | balance: account.balance - amount
```

## Summary

| Keyword | Purpose | Validates | Timing |
|---------|---------|-----------|--------|
| `requires` | Precondition | Input values | Before execution |
| `ensures` | Postcondition | Output values | After execution |

**Key Points:**
- Both use lambda expressions: `lambda value: boolean_expression`
- `requires` = input validation (precondition)
- `ensures` = output validation (postcondition)
- Compiler verifies at compile-time when possible
- Runtime checks for dynamic constraints
- Part of Design by Contract pattern


