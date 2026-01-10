# Loops

## Overview

Loops in HAPL provide iterative control flow through the `loop` keyword. A loop executes a block of code repeatedly while a condition remains true. HAPL supports two styles of loops: functional loops using lambda expressions and imperative loops using function blocks. The loop condition is evaluated before each iteration.

## Reference

For function definitions used in loops, see [Function Declarations](/functions/definition.md). For conditional expressions in loop conditions, see [If-Else Expressions](/conditionals/if-else.md).

## Syntax

### Loop with Lambda
```hapl
loop <condition> (lambda <params>: <expression>)
```

### Loop with Function Block
```hapl
loop <condition> function ():
| <statement>
| <statement>
```

**Note**: The `function ():` syntax with parentheses is the recommended format. The older `function` syntax without parentheses is also supported for backward compatibility.

## Examples

### Basic Loop with Lambda

```hapl
# Simple counter loop
abstraction n of Int which 0

loop n < 5 (lambda n of Int -> Int:
    n |> print
    n + 1
)
```

### Loop with Function Block

```hapl
# Counter loop using function style
bind n: Int = 0

loop n < 5 function ():
| n |> print
| bind n = n + 1
```

### Loop with Formatted Output

```hapl
# Loop with string formatting
abstraction n of Int which 0

loop n < 5 (lambda n of Int -> Int:
    "step %d" |> sprintf <| n |> print
    n + 1
)
```

### Accumulation Loop

```hapl
# Calculate sum using loop
bind sum: Int = 0
bind i: Int = 1

loop i <= 10 function ():
| bind sum = sum + i
| bind i = i + 1

# sum = 55
```

### Loop with Multiple Variables

```hapl
# Fibonacci sequence
bind a: Int = 0
bind b: Int = 1
bind count: Int = 0

loop count < 10 function ():
| a |> print
| bind temp: Int = a
| bind a = b
| bind b = temp + b
| bind count = count + 1
```

### Nested Loops

```hapl
# Multiplication table
bind i: Int = 1

loop i <= 5 function ():
| bind j: Int = 1
| loop j <= 5 function ():
    | (i |> multiply <| j) |> printf <| "%d\t"
    | bind j = j + 1
| "\n" |> print
| bind i = i + 1
```

### Loop with Conditional Logic

```hapl
# Print only even numbers
bind n: Int = 0

loop n < 10 function ():
| if n % 2 == 0 then n |> print else ()
| bind n = n + 1
```

### Loop with Result Collection

```hapl
# Build list using loop
bind numbers: MutableList[Int] = []
bind i: Int = 0

loop i < 5 function ():
| i |> multiply <| 2 |> numbers.append
| bind i = i + 1

# numbers = [0, 2, 4, 6, 8]
```

## Compiler Guarantees

### Condition Evaluation
The loop condition is evaluated before each iteration. If the condition is false initially, the loop body never executes.

### Type Safety
Loop variables and expressions maintain type safety throughout iterations. The compiler verifies that all operations within the loop preserve type correctness.

### Variable Scope
Variables declared inside a loop body are scoped to that iteration. Variables from outer scopes can be accessed and modified using the `bind` keyword.

### Termination Detection
The compiler warns about loops with conditions that may never become false, helping prevent infinite loops.

### Mutation Safety
When modifying variables in loops, the `bind` keyword must be used for reassignment, making mutation explicit and trackable.

### Expression Consistency
For lambda-style loops, the lambda must return a value that can be used to continue the loop iteration, ensuring functional consistency.

### No Implicit Side Effects
All side effects within loops must be explicit. The compiler tracks state changes and ensures they are properly declared.

