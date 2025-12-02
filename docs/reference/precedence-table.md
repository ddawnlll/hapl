# Operator Precedence

## Overview

Operator precedence determines the order in which operators are evaluated in expressions. HAPL follows a carefully designed precedence hierarchy that balances mathematical conventions, semantic clarity, and developer intuition.

Understanding precedence helps you write clear expressions and know when parentheses are needed for the desired evaluation order.

## Syntax

### Precedence Levels (Highest to Lowest)
```hapl
# Level 1 - Highest (evaluated first)
!a                    # Logical NOT
-a                    # Unary negation

# Level 2
a ** b                # Exponentiation

# Level 3
a * b                 # Multiplication
a / b                 # Division
a % b                 # Modulo

# Level 4
a + b                 # Addition
a - b                 # Subtraction

# Level 5
a < b                 # Less than
a <= b                # Less than or equal
a > b                 # Greater than
a >= b                # Greater than or equal

# Level 6
a == b                # Equality
a != b                # Inequality

# Level 7
a && b                # Logical AND

# Level 8
a || b                # Logical OR

# Level 9
a |> b                # Pipe right
a <| b                # Pipe left
a |-> b               # Transform
a |>> b               # Enhance
a |=> b               # Auto-convert
a |>= b               # Mutate

# Level 10 - Lowest (evaluated last)
a <-> b               # Bidirectional
```

### Associativity

- **Left-associative**: `a op b op c` evaluates as `(a op b) op c`
- **Right-associative**: `a op b op c` evaluates as `a op (b op c)`
- **Non-associative**: Cannot chain without explicit parentheses

## Examples

### Basic Arithmetic
```hapl
abstraction result1 of Int which 2 + 3 * 4
# Evaluates as: 2 + (3 * 4) = 14

abstraction result2 of Int which (2 + 3) * 4
# Explicit grouping: 5 * 4 = 20

abstraction result3 of Int which 10 - 5 - 2
# Left associative: (10 - 5) - 2 = 3
```

### Exponentiation
```hapl
abstraction power of Int which 2 ** 3 ** 2
# Right associative: 2 ** (3 ** 2) = 2 ** 9 = 512

abstraction calc of Int which 2 * 3 ** 2
# Evaluates as: 2 * (3 ** 2) = 2 * 9 = 18
```

### Comparisons and Logic
```hapl
abstraction check1 of Bool which 5 > 3 && 10 < 20
# Evaluates as: (5 > 3) && (10 < 20) = true && true = true

abstraction check2 of Bool which x + 5 > y * 2
# Evaluates as: (x + 5) > (y * 2)

abstraction check3 of Bool which !flag && value > 0
# Evaluates as: (!flag) && (value > 0)
```

### Mixed Operators
```hapl
abstraction complex of Bool which 
    a + b * c > d - e && flag || other
# Evaluates as:
# ((a + (b * c)) > (d - e)) && flag) || other
```

### Pipe Operators
```hapl
abstraction result of Int which 
    5 |> add 3 |> multiply 2
# Left associative: ((5 |> add 3) |> multiply 2)
# = (add 3 5) |> multiply 2
# = 8 |> multiply 2
# = multiply 2 8
# = 16

abstraction value of Int which 
    x + 1 |> square |> add 10
# Evaluates as: ((x + 1) |> square) |> add 10
# Addition happens before pipe
```

### When Parentheses Are Needed
```hapl
# Without parentheses - incorrect
abstraction wrong of Bool which !x && y
# Evaluates as: (!x) && y

# With parentheses - correct
abstraction right of Bool which !(x && y)
# Evaluates as: !(x && y)

# Comparison precedence
abstraction calc of Bool which a == b + c
# Evaluates as: a == (b + c)

abstraction calc2 of Bool which (a == b) + c
# Explicit: compare first, then add
```

### Chained Comparisons
```hapl
abstraction range_check of Bool which 0 < x < 10
# Special case: evaluates as (0 < x) && (x < 10)

abstraction multi_compare of Bool which a < b <= c < d
# Evaluates as: (a < b) && (b <= c) && (c < d)
```

### Temperature Conversion Pipeline
```hapl
abstraction final_temp of Fahrenheit which
    25.0 |>> Celsius |-> normalize |>> Fahrenheit
# Pipe operators have lower precedence than arithmetic
# But higher than assignment
```

## Compiler Guarantees

### Deterministic Evaluation
The compiler guarantees that expressions always evaluate in a predictable, well-defined order based on precedence and associativity rules.

### Type Safety Across Precedence
Type checking occurs after precedence resolution, ensuring that the final expression structure is type-safe.

### Short-Circuit Preservation
Logical operators maintain short-circuit behavior regardless of surrounding operators:
```hapl
abstraction safe of Bool which x != 0 && 10 / x > 2
# The division only happens if x != 0
```

### Semantic Clarity Warnings
The compiler may warn about potentially confusing precedence cases and suggest parentheses for clarity.

## Best Practices

### Use Parentheses for Clarity
```hapl
# Less clear
abstraction result which a + b * c - d / e

# More clear
abstraction result which (a + (b * c)) - (d / e)
```

### Break Complex Expressions
```hapl
# Hard to read
abstraction complex which a + b * c > d - e && flag || other && x < y

# Better - break into steps
abstraction left_side which a + b * c
abstraction right_side which d - e
abstraction first_check which left_side > right_side && flag
abstraction result which first_check || (other && x < y)
```

### Pipe for Readability
```hapl
# Nested - harder to read
abstraction result which multiply 2 (square (add 3 5))

# Piped - easier to follow
abstraction result which 
    5 |> add 3 |> square |> multiply 2
```