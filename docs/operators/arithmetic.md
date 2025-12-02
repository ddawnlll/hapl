# Arithmetic Operators

## Overview

Arithmetic operators in HAPL perform mathematical operations on numeric abstractions. These operators work on compatible numeric types and preserve abstraction semantics during computation.

All arithmetic operations are **abstraction-aware**, meaning the compiler ensures operations maintain semantic consistency and type safety.

```hapl
abstraction ArithmeticOperator of BinaryOperator which
| domain: Numeric
| preserves_type: Bool = true
| properties: Set[Property]
    ensures forall A <: Numeric. preserves_abstraction(A)

abstraction BinaryOperator of MetaType which
| arity: 2
| signature: forall T. (T, T) -> T
| associativity: Associativity
| commutativity: Bool

bind abstraction @Op("+") of ArithmeticOperator : forall A <: Numeric. (A, A) -> A
    ensures preserves_abstraction(A)
    ensures commutative

```

## Operators

### Addition (`+`)
Adds two values of the same numeric abstraction.

**Syntax**:
```hapl
a + b
```

**Examples**:
```hapl
# Basic addition
5 + 3  # Result: 8

# With abstractions
abstraction Price of Float which val
    ensures val >= 0.0

const item_price of Price which 19.99 |>> Price
const tax of Price which 2.00 |>> Price
const total of Price which item_price + tax  # Result: Price(21.99)

# Function using addition
abstraction sum of lambda a of Int, b of Int -> Int: a + b
```

---

### Subtraction (`-`)
Subtracts the second value from the first.

**Syntax**:
```hapl
a - b
```

**Examples**:
```hapl
# Basic subtraction
10 - 4  # Result: 6

# With abstractions
abstraction Balance of Float which val
    ensures val >= 0.0

const account_balance of Balance which 100.0 |>> Balance
const withdrawal of Balance which 25.0 |>> Balance
const remaining of Balance which account_balance - withdrawal  # Result: Balance(75.0)

# Temperature difference
abstraction Temperature of Float which val

const temp1 of Temperature which 100.0 |>> Temperature
const temp2 of Temperature which 25.0 |>> Temperature
const delta of Temperature which temp1 - temp2  # Result: Temperature(75.0)
```

---

### Multiplication (`*`)
Multiplies two values.

**Syntax**:
```hapl
a * b
```

**Examples**:
```hapl
# Basic multiplication
6 * 7  # Result: 42

# With abstractions
abstraction Quantity of Int which val
    ensures val >= 0

abstraction Price of Float which val
    ensures val >= 0.0

const quantity of Quantity which 5 |>> Quantity
const unit_price of Float which 12.99
const total of Float which quantity * unit_price  # Result: 64.95

# Area calculation
abstraction Distance of Float which val

const length of Distance which 10.0 |>> Distance
const width of Distance which 5.0 |>> Distance
const area of Float which length * width  # Result: 50.0
```

---

### Division (`/`)
Divides the first value by the second.

**Syntax**:
```hapl
a / b
```

**Examples**:
```hapl
# Basic division
20 / 4  # Result: 5

# With abstractions
abstraction Distance of Float which val
abstraction Time of Float which val
    ensures val > 0.0

const distance of Distance which 100.0 |>> Distance
const time of Time which 2.0 |>> Time
const speed of Float which distance / time  # Result: 50.0

# Average calculation
abstraction sum of lambda values of List<Float> -> Float:
    values |> fold_left (lambda acc of Float, v of Float -> Float: acc + v) 0.0

abstraction average of lambda values of List<Float> -> Float:
    sum(values) / (values |> length |> to_float)
```

---

### Modulo (`%`)
Returns the remainder of division.

**Syntax**:
```hapl
a % b
```

**Examples**:
```hapl
# Basic modulo
10 % 3  # Result: 1

# Check if even
abstraction is_even of lambda n of Int -> Bool: (n % 2) == 0

# Circular buffer index
abstraction wrap_index of lambda idx of Int, size of Int -> Int: idx % size

# Clock arithmetic
abstraction Hour of Int which val
    ensures val >= 0 && val < 24

abstraction add_hours of lambda current of Hour, hours of Int -> Hour:
    (current + hours) % 24 |>> Hour
```

---

### Exponentiation (`**`)
Raises the first value to the power of the second.

**Syntax**:
```hapl
a ** b
```

**Examples**:
```hapl
# Basic exponentiation
2 ** 8  # Result: 256

# With abstractions
abstraction Area of Float which val
abstraction Length of Float which val

abstraction square of lambda side of Length -> Area:
    (side ** 2) |>> Area

# Compound interest
abstraction Principal of Float which val
abstraction Rate of Float which val
abstraction Years of Int which val

abstraction compound_interest of lambda p of Principal, r of Rate, t of Years -> Float:
    p * ((1.0 + r) ** t)
```

---

### Unary Negation (`-`)
Negates a numeric value.

**Syntax**:
```hapl
-a
```

**Examples**:
```hapl
# Basic negation
-5  # Result: -5

# With abstractions
abstraction Temperature of Float which val

const celsius of Temperature which 25.0 |>> Temperature
const opposite of Temperature which -celsius  # Result: Temperature(-25.0)

# Vector inversion
abstraction Vector of type which {
    x: Float
    y: Float
}

abstraction invert of lambda v of Vector -> Vector:
| v.x = -v.x
| v.y = -v.y
```

---

## Operator Precedence

Arithmetic operators follow standard mathematical precedence:

1. **Unary negation** (`-`)
2. **Exponentiation** (`**`) - Right associative
3. **Multiplication, Division, Modulo** (`*`, `/`, `%`) - Left associative
4. **Addition, Subtraction** (`+`, `-`) - Left associative

**Examples**:
```hapl
2 + 3 * 4      # Result: 14 (not 20)
2 ** 3 ** 2    # Result: 512 (right associative: 2^(3^2))
10 - 5 - 2     # Result: 3 (left associative: (10-5)-2)
-3 ** 2        # Result: -9 (unary negation has lower precedence than **)
(-3) ** 2      # Result: 9 (parentheses override precedence)
```

---

## Compound Assignment Operators

HAPL supports compound assignment for mutable values:

```hapl
a += b   # a = a + b
a -= b   # a = a - b
a *= b   # a = a * b
a /= b   # a = a / b
a %= b   # a = a % b
a **= b  # a = a ** b
```

**Example**:
```hapl
abstraction Counter of type which {
    value: Int
}

abstraction increment of function counter of Counter, amount of Int -> Counter:
| counter.value += amount
| return counter
```

---

## Compiler Guarantees

The compiler enforces the following guarantees for all arithmetic operations:

### 1. Type Compatibility
```hapl
ensures forall a: A, b: A. (a op b) : A
```
Both operands must be of the same numeric abstraction.

### 2. Abstraction Preservation
```hapl
ensures typeof(a + b) == typeof(a) == typeof(b)
```
The result maintains the same abstraction as the operands.

### 3. Overflow Checking
```hapl
ensures no_silent_overflow
```
Integer overflow is detected at runtime (or compile-time when possible).

### 4. Division by Zero Protection
```hapl
ensures forall a / b. b != 0
```
Division by zero causes a runtime error with clear diagnostics.

### 5. Constraint Propagation
```hapl
ensures forall constraint C on