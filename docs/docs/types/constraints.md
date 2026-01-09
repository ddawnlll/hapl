# Constraints and Contracts

## Overview

HAPL supports Design by Contract through `requires` (preconditions) and `ensures` (postconditions) keywords. These constraints validate input and output values, ensuring semantic correctness at compile-time and runtime.

## Requires and Ensures Keywords

### `requires` - Input Validation (Precondition)

The `requires` keyword validates input values before function execution. It specifies what conditions the input must satisfy.

**Syntax:**
```hapl
requires lambda input: condition_expression
```

**Semantics:** The lambda receives the input parameter(s) and must return a boolean. If the condition is false, the function cannot execute.

### `ensures` - Output Validation (Postcondition)

The `ensures` keyword validates output values after function execution. It specifies what conditions the output must satisfy.

**Syntax:**
```hapl
ensures lambda output: condition_expression
```

**Semantics:** The lambda receives the output value and must return a boolean. If the condition is false, the function result is invalid.

### Function Contracts

**Syntax:**
```hapl
bind abstraction name : InputType -> OutputType of
    requires lambda input: precondition_expression
    ensures  lambda output: postcondition_expression
    lambda input: function_body
```

**Example:**
```hapl
# Temperature conversion with constraints
abstraction MIN_CEL of Float = -273.15

bind abstraction celsius_to_kelvin : Celsius -> Kelvin of
    requires lambda c: c >= MIN_CEL
    ensures  lambda k: k >= 0.0
    lambda c: c + 273.15

# Usage
abstraction temp_c of Celsius = 25.0
abstraction temp_k of Kelvin = temp_c |> celsius_to_kelvin  # Valid: 25.0 >= MIN_CEL
```

### Type Constraints

Constraints can also be applied to type definitions:

```hapl
abstraction Temperature of Float which val
    ensures val >= -273.15

abstraction Age of Int which val
    requires val >= 0
    ensures val <= 150
```

### Compiler Guarantees

- **Precondition Checking**: `requires` conditions are verified before function execution
- **Postcondition Checking**: `ensures` conditions are verified after function execution
- **Compile-Time Verification**: When possible, constraints are verified at compile-time
- **Runtime Verification**: Dynamic constraints are checked at runtime
- **Type Safety**: Constraints preserve type and semantic correctness

---

# Constants

## Overview

Constants in HAPL are compile-time immutable abstractions that represent fixed values. They provide a way to define values that cannot be modified after declaration, ensuring referential integrity and enabling compiler optimizations. Constants can be defined with explicit values or as type-only declarations, and can be either module-scoped (`const`) or globally accessible (`static const`).

## Syntax

### Const with Value
```hapl
const abstraction name of Type which value
```

### Static Const with Value
```hapl
static const abstraction name of Type which value
```

### Static Const Type Only
```hapl
static const abstraction name of Type
```

## Examples

### Basic Usage

```hapl
# Module-scoped constant with value
const abstraction MAX_RETRIES of Int which 3
const abstraction API_TIMEOUT of Float which 30.0
const abstraction DEFAULT_NAME of String which "Guest"

# Global constant with value
static const abstraction PI of Float which 3.14159265359
static const abstraction EULER_NUMBER of Float which 2.71828182846
static const abstraction GOLDEN_RATIO of Float which 1.618033988749

# Global constant type-only declaration
static const abstraction ABSOLUTE_ZERO of Kelvin
static const abstraction SPEED_OF_LIGHT of MetersPerSecond
```

### Advanced Usage with Complex Types

```hapl
# Define custom types
abstraction Temperature of Float which val
    ensures val >= -273.15

abstraction Config of type which
    | host: String
    | port: Int
    | timeout: Float

# Constants with custom types
const abstraction MIN_TEMP of Temperature which -273.15 |>> Temperature
const abstraction MAX_TEMP of Temperature which 1000.0 |>> Temperature

static const abstraction DEFAULT_CONFIG of Config which
    | host: "localhost"
    | port: 8080
    | timeout: 30.0

# Constants with semantic abstractions
abstraction Kelvin of Float which val
    ensures val >= 0.0

abstraction MetersPerSecond of Float which val
    ensures val >= 0.0

static const abstraction ABSOLUTE_ZERO of Kelvin which 0.0 |>> Kelvin
static const abstraction SPEED_OF_LIGHT of MetersPerSecond which 299792458.0 |>> MetersPerSecond
static const abstraction PLANCK_CONSTANT of JouleSeconds which 6.62607015e-34

# Type-only constants (must be provided at link time)
static const abstraction DATABASE_URL of String
static const abstraction API_KEY of String
static const abstraction MAX_CONNECTIONS of Int
```

### Constants in Function Contexts

```hapl
# Constants used in functions
const abstraction DEFAULT_TIMEOUT of Float which 5.0

abstraction make_request of lambda url of String -> Result[Response, Error]:
    url |> http_get <| DEFAULT_TIMEOUT

# Constants with computed values
const abstraction MAX_SIZE of Int which 1024 * 1024
const abstraction BUFFER_SIZE of Int which MAX_SIZE / 4

# Constants with type inference
const abstraction VERSION which "1.0.0"
const abstraction DEBUG_MODE which false
const abstraction PORT which 3000
```

## Compiler Guarantees

### Immutability
```hapl
ensures forall constant C, value V.
    C = V implies
    forall subsequent_access. C == V && cannot_reassign(C)
```
Constants cannot be reassigned after declaration. All accesses return the same value.

### Compile-Time Evaluation
```hapl
ensures forall constant C with value V.
    is_compile_time_constant(C) implies
    can_evaluate(C) at_compile_time
```
Constants with explicit values are evaluated at compile time, enabling optimizations.

### Type Safety
```hapl
ensures forall constant C of Type T, value V.
    C = V implies
    typeof(V) compatible_with T
```
Constant values must be compatible with their declared type.

### Scope Isolation
```hapl
ensures forall const C, static_const SC.
    scope(C) == module_scope &&
    scope(SC) == global_scope
```
`const` constants are module-scoped, while `static const` constants are globally accessible.

### Referential Integrity
```hapl
ensures forall constant C, references R.
    R references C implies
    forall access. R == C
```
All references to a constant resolve to the same immutable value.

### Type-Only Constant Requirements
```hapl
ensures forall static_const C of Type T without value.
    must_provide_value(C) at_link_time &&
    typeof(provided_value) == T
```
Type-only constants must receive values at link time, and the value must match the declared type.

### No Runtime Mutation
```hapl
ensures forall constant C.
    not can_mutate(C) at_runtime &&
    not can_rebind(C) at_runtime
```
Constants cannot be mutated or rebound at runtime under any circumstances.

### Constant Propagation
```hapl
ensures forall constant C, expression E using C.
    can_propagate(C) into E at_compile_time &&
    can_optimize(E) using C
```
The compiler can propagate constant values into expressions and optimize accordingly.

