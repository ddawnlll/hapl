# Type Definitions

## Overview

HAPL's type system is built on a foundation of **atomic types** and **metatypes** that describe the structure and behavior of all types in the language. Every type is an abstraction, and types themselves can be reasoned about as first-class entities.

## Atomic Types

Atomic types are the primitive building blocks of the type system. They represent the most basic values in HAPL.

### Syntax
```hapl
@define @atomic("TypeName") : @regExpr("pattern")
```

### Built-in Atomic Types
```hapl
# Integer numbers
@atomic("Int")      # Examples: 42, -17, 0

# Boolean values
@atomic("Bool")     # Examples: true, false

# Single characters
@atomic("Char")     # Examples: 'a', 'Z', '\n'

# Floating-point numbers
@atomic("Float")    # Examples: 3.14, -0.5, 2.5e10

# String literals
@atomic("String")   # Examples: "hello", "world"
```

### Examples
```hapl
abstraction count of Int = 42
abstraction is_valid of Bool = true
abstraction initial of Char = 'A'
abstraction temperature of Float = 98.6
abstraction name of String = "Alice"
```

## MetaType

`MetaType` is an abstraction that describes types themselves. It allows types to be treated as first-class values.

### Structure
```hapl
abstraction MetaType of Type which 
    | kind: Kind
    | properties: Set[Property]
    | constraints: Set[Constraint]
```

### Example
```hapl
# Define a custom type
abstraction Temperature of Float which val
     ensures val >= -273.15

# Temperature is itself a MetaType with:
# - kind: Star (concrete type)
# - constraints: {val >= -273.15}
```

## Kind Hierarchy

Kinds describe the "type of types". They classify types by their structure.

### Categories

**Concrete Types (`Star` or `★`)**
Types that directly classify values:
```hapl
Int            # Kind: *
Bool           # Kind: *
Temperature    # Kind: *
```

**Type Constructors (`Arrow` or `★ → ★`)**
Types that take other types as parameters:
```hapl
List           # Kind: * -> *
Option         # Kind: * -> *
Result         # Kind: * -> * -> *

# Applied to concrete types:
List[Int]                # Kind: *
Option[String]           # Kind: *
Result[Int, String]      # Kind: *
```

### Example
```hapl
# Define a generic container
abstraction Maybe of type which T
    | Some of T
    | None

# Usage
abstraction value of Maybe[Int] which Some(42)
abstraction empty of Maybe[String] which None
```

## Numeric Types

The `Numeric` abstraction groups all numeric types and defines their common operations.

### Examples
```hapl
# Temperature is a numeric type
abstraction Temperature of Float which val
    ensures val >= -273.15

# Age is a numeric type
abstraction Age of Int which val
    ensures val >= 0

# Both support arithmetic
abstraction temp1 of Temperature = 25.0 |>> Temperature
abstraction temp2 of Temperature = 15.0 |>> Temperature
abstraction total of Temperature which temp1 + temp2
```

## Custom Type Definitions

You can define custom types with their own operations.

### Complex Numbers
```hapl
abstraction Complex of type which 
    | real: Float
    | imag: Float

# Create complex numbers
abstraction z1 of Complex which 
    | real: 3.0 
    | imag: 4.0

abstraction z2 of Complex which 
    | real: 1.0 
    | imag: 2.0
```

### Vectors
```hapl
abstraction Vector of type which 
    | x: Float
    | y: Float
    | z: Float

# Create vectors
abstraction v1 of Vector which 
    | x: 1.0 
    | y: 2.0 
    | z: 3.0

abstraction v2 of Vector which 
    | x: 4.0 
    | y: 5.0 
    | z: 6.0
```

## Compiler Guarantees

### Type Safety
All operations are type-checked at compile time. Invalid type combinations are caught before runtime.

### Abstraction Preservation
Arithmetic operations on typed values preserve their semantic meaning.
```hapl
abstraction temp1 of Celsius = 20.0
abstraction temp2 of Celsius = 15.0
abstraction total of Celsius which temp1 + temp2  # Still Celsius
```

### Constraint Checking
Type constraints are verified at compile time.
```hapl
abstraction Age of Int which val
    ensures val >= 0

abstraction invalid of Age = -5  # ❌ Compile error: violates constraint
```

## Summary

| Concept | Purpose | Example |
|---------|---------|---------|
| Atomic Types | Primitive values | `Int`, `Bool`, `Float` |
| MetaType | Type descriptions | `Temperature: MetaType` |
| Kind | Type classification | `List: * -> *` |
| Numeric | Numeric operations | `Int`, `Float`, `Temperature` |
| Custom Types | User-defined types | `Complex`, `Vector` |