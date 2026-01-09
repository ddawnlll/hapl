# Iteration

## Overview

Iteration in HAPL provides functional ways to process collections using higher-order functions. Unlike imperative loops, iteration operations are declarative and composable, transforming collections through operations like mapping, filtering, and folding. HAPL's iteration uses the transduce operator (`|>>`) for efficient collection processing, enabling pipeline-style data transformations while maintaining immutability and type safety.

## Reference

For collection types, see [Collections](/variables/collections.md). For function definitions used in iteration, see [Function Declarations](/functions/definition.md). For pipe operators, see [Application Operators](/operators/pipe.md).

## Examples

### Map - Transform Each Element

```hapl
# Square all numbers in a list
abstraction numbers of List[Int] which [1, 2, 3, 4, 5]
abstraction squares of List[Int] which 
    numbers |>> map <| (lambda x of Int -> Int: x * x)
# squares = [1, 4, 9, 16, 25]

# Convert temperatures to strings
abstraction temps of List[Float] which [20.0, 25.5, 30.0]
abstraction temp_strings of List[String] which
    temps |>> map <| (lambda t of Float -> String: 
        "%.1f°C" |> sprintf <| t)
# temp_strings = ["20.0°C", "25.5°C", "30.0°C"]
```

### Filter - Select Elements

```hapl
# Filter even numbers
abstraction numbers of List[Int] which [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
abstraction evens of List[Int] which
    numbers |>> filter <| (lambda x of Int -> Bool: x % 2 == 0)
# evens = [2, 4, 6, 8, 10]

# Filter by condition
abstraction ages of List[Int] which [15, 20, 17, 25, 30, 16]
abstraction adults of List[Int] which
    ages |>> filter <| (lambda age of Int -> Bool: age >= 18)
# adults = [20, 25, 30]
```

### Fold - Reduce to Single Value

```hapl
# Sum all numbers
abstraction numbers of List[Int] which [1, 2, 3, 4, 5]
abstraction sum of Int which
    numbers |>> fold <| (lambda acc of Int, x of Int -> Int: acc + x) <| 0
# sum = 15

# Find maximum
abstraction values of List[Int] which [3, 7, 2, 9, 4, 1]
abstraction max of Int which
    values |>> fold <| (lambda acc of Int, x of Int -> Int:
        if x > acc then x else acc
    ) <| 0
# max = 9

# Concatenate strings
abstraction words of List[String] which ["Hello", " ", "World", "!"]
abstraction sentence of String which
    words |>> fold <| (lambda acc of String, w of String -> String: 
        acc + w
    ) <| ""
# sentence = "Hello World!"
```

### Chain Operations

```hapl
# Multiple transformations in sequence
abstraction numbers of List[Int] which [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]

abstraction result of Int which
    numbers
    |>> filter <| (lambda x of Int -> Bool: x % 2 == 0)
    |>> map <| (lambda x of Int -> Int: x * x)
    |>> fold <| (lambda acc of Int, x of Int -> Int: acc + x) <| 0
# Filter evens: [2, 4, 6, 8, 10]
# Square them: [4, 16, 36, 64, 100]
# Sum: 220
```

### For-Each Style Iteration

```hapl
# Process each element with side effects
abstraction names of List[String] which ["Alice", "Bob", "Charlie"]

names |>> map <| (lambda name of String -> Unit:
    name |> printf <| "Hello, %s!\n"
)
# Prints:
# Hello, Alice!
# Hello, Bob!
# Hello, Charlie!
```

### Indexed Iteration

```hapl
# Iterate with index
abstraction items of List[String] which ["apple", "banana", "cherry"]

items 
|> enumerate
|>> map <| (lambda pair of (Int, String) -> Unit:
    match pair:
    (idx, item) -> "%d: %s\n" |> printf <| idx <| item
)
# Prints:
# 0: apple
# 1: banana
# 2: cherry
```

### Range Iteration

```hapl
# Iterate over a range
abstraction sum of Int which
    1 |> range <| 11  # Range from 1 to 10
    |>> fold <| (lambda acc of Int, x of Int -> Int: acc + x) <| 0
# sum = 55

# Generate sequence
abstraction multiples of List[Int] which
    1 |> range <| 11
    |>> map <| (lambda x of Int -> Int: x * 5)
# multiples = [5, 10, 15, 20, 25, 30, 35, 40, 45, 50]
```

### Nested Iteration

```hapl
# Flatten nested lists
abstraction matrix of List[List[Int]] which [[1, 2, 3], [4, 5, 6], [7, 8, 9]]

abstraction flattened of List[Int] which
    matrix |>> flat_map <| (lambda row of List[Int] -> List[Int]: row)
# flattened = [1, 2, 3, 4, 5, 6, 7, 8, 9]

# Cartesian product
abstraction colors of List[String] which ["red", "blue"]
abstraction sizes of List[String] which ["S", "M", "L"]

abstraction combinations of List[String] which
    colors |>> flat_map <| (lambda color of String -> List[String]:
        sizes |>> map <| (lambda size of String -> String:
            color + "-" + size
        )
    )
# combinations = ["red-S", "red-M", "red-L", "blue-S", "blue-M", "blue-L"]
```

### Custom Iteration Logic

```hapl
# Take first N elements
abstraction numbers of List[Int] which [1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
abstraction first_five of List[Int] which numbers |> take <| 5
# first_five = [1, 2, 3, 4, 5]

# Skip first N elements
abstraction rest of List[Int] which numbers |> skip <| 5
# rest = [6, 7, 8, 9, 10]

# Take while condition holds
abstraction below_six of List[Int] which
    numbers |> take_while <| (lambda x of Int -> Bool: x < 6)
# below_six = [1, 2, 3, 4, 5]

# Partition by predicate
abstraction result of (List[Int], List[Int]) which
    numbers |> partition <| (lambda x of Int -> Bool: x % 2 == 0)
# result = ([2, 4, 6, 8, 10], [1, 3, 5, 7, 9])
```

### Accumulation with State

```hapl
# Running sum
abstraction numbers of List[Int] which [1, 2, 3, 4, 5]

abstraction running_sums of List[Int] which
    numbers |>> scan <| (lambda acc of Int, x of Int -> Int: acc + x) <| 0
# running_sums = [0, 1, 3, 6, 10, 15]

# Group consecutive elements
abstraction values of List[Int] which [1, 1, 2, 2, 2, 3, 1, 1]

abstraction grouped of List[(Int, Int)] which
    values |> group_consecutive
# grouped = [(1, 2), (2, 3), (3, 1), (1, 2)]
```

## Compiler Guarantees

### Type Safety Through Iteration
All iteration operations maintain type safety. The compiler verifies that function arguments match collection element types and that return types are consistent.

### Lazy Evaluation
Iteration operations can be lazily evaluated when possible, computing values only when needed. The compiler optimizes iteration chains to minimize intermediate collection allocations.

### Immutability Preservation
Standard iteration operations do not mutate the original collection. Each operation returns a new collection, preserving functional purity.

### Pipeline Optimization
Chained iteration operations using the transduce operator (`|>>`) are optimized by the compiler into efficient single-pass operations when possible.

### Exhaustiveness in Patterns
When using pattern matching within iteration operations, the compiler ensures all cases are handled, preventing runtime errors.

### Memory Efficiency
The compiler can optimize iteration operations to avoid unnecessary intermediate allocations, especially when operations are chained together.

### Infinite Collection Support
The compiler supports lazy iteration over infinite or very large collections, ensuring that only required elements are computed.

### Parallel Execution Potential
Iteration operations that are pure and side-effect-free can be automatically parallelized by the compiler when beneficial, maintaining deterministic results.

