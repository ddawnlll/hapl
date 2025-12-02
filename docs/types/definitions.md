# Type Definitions

## Overview

HAPL's type system is built on a foundation of **atomic types** and **metatypes** that describe the structure and behavior of all types in the language. Every type is an abstraction, and types themselves can be reasoned about as first-class entities.

---

## Atomic Types

Atomic types are the primitive building blocks of the type system. They are defined using regular expressions that specify their literal syntax.

### Syntax

```hapl
@define @atomic("TypeName") : @regExpr("pattern")
```

### Built-in Atomic Types

```hapl
# Integer numbers
@define @atomic("Int") : @regExpr("^-?\d+$")

# Boolean values
@define @atomic("Bool") : @regExpr("^(true|false)$")

# Single characters
@define @atomic("Char") : @regExpr("^('\\.'|'.')$")

# Floating-point numbers
@define @atomic("Float") : @regExpr("^-?\d+(\.\d+)?([eE][+-]?\d+)?$")

# String literals
@define @atomic("String") : @regExpr("^\"([^\"\\]|\\.)*\"$")
```
Check more in [built in abstractions](/reference/built-ins.html)

### Examples

```hapl
# Valid atomic values
42          # Int
true        # Bool
'a'         # Char
3.14159     # Float
"hello"     # String

# Invalid (compile-time errors)
1.5         # Not an Int
"true"      # Not a Bool (it's a String)
42.0.1      # Invalid Float
```

---

## MetaType

`MetaType` is an abstraction that describes types themselves. It allows types to be treated as first-class values and reasoned about formally.

### Definition

```hapl
abstraction MetaType of Type which 
    | kind: Kind
    | properties: Set[Property]
    | constraints: Set[Constraint]
```

**Fields**:
- `kind`: The type's kind (see Kind Hierarchy below)
- `properties`: Set of properties the type possesses
- `constraints`: Set of constraints the type must satisfy

### Example

```hapl
# Temperature is a MetaType
abstraction Temperature of Float which val
     ensures val >= -273.15

# We can query its metatype properties
Temperature.kind          # Star (it's a concrete type)
Temperature.constraints   # {val >= -273.15}
```

---

## Kind Hierarchy

Kinds describe the "type of types". They form a hierarchy that classifies types by their arity and structure.

### Definition

```hapl
abstraction Kind of MetaType which 
    | Star: Type                    # * - types of values
    | Arrow: (Kind, Kind) -> Kind   # * -> * - type constructors

```

### Kind Categories

**`Star` (★)** - Concrete types that classify values
```hapl
Int        # Kind: *
Bool       # Kind: *
String     # Kind: *
Temperature # Kind: *
```

**`Arrow` (★ → ★)** - Type constructors that take types and produce types
```hapl
List       # Kind: * -> *
Option     # Kind: * -> *
Result     # Kind: * -> * -> *

List[Int]        # Kind: * (List applied to Int)
Option[String]   # Kind: * (Option applied to String)
Result[Int, String] # Kind: * (Result applied to Int and String)
```

### Example

```hapl
# Define a generic container
abstraction Container of MetaType which 
    kind: Arrow(Star, Star)  # Takes one type, produces one type

abstraction List of Container which T
abstraction Option of Container which T

# Usage
const numbers of List[Int] which [1, 2, 3]
const maybe_name of Option[String] which Some("Alice")
```

---

## Numeric Abstraction

The `Numeric` abstraction groups all numeric types and defines their common operations.

### Definition

```hapl
abstraction Numeric of MetaType which 
    | base_types: Set[@atomic] = {@atomic("Int"), @atomic("Float")}
    | operations: Set[ArithmeticOperator]

    ensures closed_under_operations
```

**Properties**:
- `base_types`: The atomic types that form the numeric foundation
- `operations`: Set of arithmetic operators defined for numeric types
- `closed_under_operations`: Ensures operations on numeric types produce numeric results

### Example

```hapl
# All numeric types inherit from Numeric
abstraction Temperature of Float which val
    ensures val >= -273.15

abstraction Age of Int which val
    ensures val >= 0

# Both support arithmetic operations
const temp1 of Temperature which 25.0 |>> Temperature
const temp2 of Temperature which 15.0 |>> Temperature
const temp_sum of Temperature which temp1 + temp2  # Valid: Temperature + Temperature -> Temperature
```

---

## Operator Types

### BinaryOperator

Base abstraction for all binary operators (operators taking two arguments).

```hapl
abstraction BinaryOperator of MetaType which 
    | arity: Int = 2
    | signature: forall T. (T, T) -> T
    | associativity: Associativity
    | commutativity: Bool

```

**Fields**:
- `arity`: Number of operands (always 2 for binary)
- `signature`: Type signature of the operator
- `associativity`: Left, Right, or None
- `commutativity`: Whether `a op b == b op a`

### ArithmeticOperator

Specialized binary operator for arithmetic operations.

```hapl
abstraction ArithmeticOperator of BinaryOperator which 
    | domain: Numeric
    | preserves_type: Bool = true

    ensures forall A <: Numeric. preserves_abstraction(A)
```

**Properties**:
- `domain`: Restricted to `Numeric` types
- `preserves_type`: Result has same type as operands
- **Guarantee**: Operations preserve the abstraction of their operands

---

## Operator Bindings

Arithmetic operators are bound using the `@Op` decorator with formal properties.

### Addition

```hapl
bind abstraction @Op("+") of ArithmeticOperator : forall A <: Numeric. (A, A) -> A
    ensures preserves_abstraction(A)
    ensures commutative
    ensures associative
```

**Properties**: Commutative, Associative, Type-preserving

### Subtraction

```hapl
bind abstraction @Op("-") of ArithmeticOperator : forall A <: Numeric. (A, A) -> A
    ensures preserves_abstraction(A)
```

**Properties**: Type-preserving (not commutative or associative)

### Multiplication

```hapl
bind abstraction @Op("*") of ArithmeticOperator : forall A <: Numeric. (A, A) -> A
    ensures preserves_abstraction(A)
    ensures commutative
    ensures associative
```

**Properties**: Commutative, Associative, Type-preserving

### Division

```hapl
bind abstraction @Op("/") of ArithmeticOperator : forall A <: Numeric. (A, A) -> A
    ensures preserves_abstraction(A)
    requires second_operand != 0
```

**Properties**: Type-preserving
**Precondition**: Divisor cannot be zero

### Modulo

```hapl
bind abstraction @Op("%") of ArithmeticOperator : forall A <: Numeric. (A, A) -> A
    ensures preserves_abstraction(A)
    requires second_operand != 0
```

**Properties**: Type-preserving
**Precondition**: Divisor cannot be zero

### Exponentiation

```hapl
bind abstraction @Op("**") of ArithmeticOperator : forall A <: Numeric. (A, A) -> A
    ensures preserves_abstraction(A)
```

**Properties**: Type-preserving, Right-associative

---

## Custom Type Definitions

You can define custom types and bind operators to them.

### Example: Complex Numbers

```hapl
# Define Complex number type
abstraction Complex of type which 
    | real: Float
    | imag: Float


# Bind addition for Complex
bind abstraction @Op("+") forall Complex of lambda a of Complex, b of Complex -> Complex:
| Complex | real: a.real + b.real | imag: a.imag + b.imag

# Bind multiplication for Complex
bind abstraction @Op("*") forall Complex of lambda a of Complex, b of Complex -> Complex:
| Complex | 
  real: (a.real * b.real) - (a.imag * b.imag) |
  imag: (a.real * b.imag) + (a.imag * b.real)

# Usage
const z1 of Complex which Complex | real: 3.0 | imag: 4.0
const z2 of Complex which Complex | real: 1.0 | imag: 2.0
const z3 of Complex which z1 + z2  # Complex{real: 4.0, imag: 6.0}
```

### Example: Vector Operations

```hapl
# Define Vector type
abstraction Vector of type which |
    x: Float
    y: Float
    z: Float
|

# Bind addition (component-wise)
bind abstraction @Op("+") forall Vector of lambda a of Vector, b of Vector -> Vector:
| Vector | x: a.x + b.x | y: a.y + b.y | z: a.z + b.z

# Bind scalar multiplication
bind abstraction @Op("*") forall Vector, Float of lambda v of Vector, s of Float -> Vector:
| Vector | x: v.x * s | y: v.y * s | z: v.z * s

# Bind dot product (Vector * Vector -> Float)
bind abstraction @Op("*") forall Vector of lambda a of Vector, b of Vector -> Float:
    (a.x * b.x) + (a.y * b.y) + (a.z * b.z)

# Usage
const v1 of Vector which Vector | x: 1.0 | y: 2.0 | z: 3.0
const v2 of Vector which Vector | x: 4.0 | y: 5.0 | z: 6.0
const v3 of Vector which v1 + v2        # Vector addition
const v4 of Vector which v1 * 2.0       # Scalar multiplication
const dot of Float which v1 * v2        # Dot product: 32.0
```

---

## Compiler Guarantees

The type system provides the following compile-time guarantees:

### 1. Type Safety
```hapl
ensures forall op, a: A, b: A. typeof(a op b) is well-defined
```
All operations are type-checked at compile time.

### 2. Abstraction Preservation
```hapl
ensures forall op in ArithmeticOperator, a: A. 
    typeof(a op b) == A
```
Arithmetic operations preserve abstractions.

### 3. Constraint Propagation
```hapl
ensures forall constraint C on A, op: (A, A) -> A.
    satisfies(a, C) && satisfies(b, C) implies satisfies(a op b, C)
```
Type constraints are checked and propagated through operations.

### 4. Kind Correctness
```hapl
ensures forall T: MetaType. kind(T) is valid
```
All types have a valid kind in the kind hierarchy.

### 5. Operator Consistency
```hapl
ensures forall op: @Op(symbol). 
    properties(op) are verified
```
Operator properties (commutativity, associativity) are verified by the compiler when possible.

---

## Summary

| Concept | Purpose | Example |
|---------|---------|---------|
| `@atomic` | Define primitive types | `@atomic("Int")` |
| `MetaType` | Describe type structure | `Temperature: MetaType` |
| `Kind` | Classify type arities | `List: * -> *` |
| `Numeric` | Group numeric types | `Int, Float <: Numeric` |
| `@Op` | Bind operators | `@Op("+")` |
| `BinaryOperator` | Binary operation abstraction | `(A, A) -> A` |
| `ArithmeticOperator` | Numeric operations | `+, -, *, /, %` |