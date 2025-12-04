# Recursion

## Overview

Recursion in HAPL allows functions to call themselves, enabling elegant solutions to problems that can be broken down into smaller subproblems. Recursive functions are particularly powerful when working with recursive data structures like lists and trees. HAPL supports both direct recursion (a function calling itself) and mutual recursion (functions calling each other). The compiler can optimize tail-recursive calls to prevent stack overflow.

## Reference

Recursion is a fundamental control flow mechanism in HAPL. For function definitions, see [Function Declarations](/functions/definition.md). For pattern matching used in recursive functions, see [Pattern Matching](/conditionals/pattern-matching.md).

## Examples

### Basic Recursion

```hapl
# Factorial using recursion
abstraction factorial of lambda n of Int -> Int:
    if n <= 1 then 1 else n |> multiply <| factorial(n - 1)

# Usage
abstraction result of Int which 5 |> factorial
# result = 120
```

### Recursion with Pattern Matching

```hapl
# Sum of list elements
abstraction sum_list of lambda lst of List[Int] -> Int:
    match lst:
    [] -> 0
    head :: tail -> head + (tail |> sum_list)

# Usage
abstraction total of Int which [1, 2, 3, 4, 5] |> sum_list
# total = 15
```

### Tail Recursion

```hapl
# Tail-recursive factorial with accumulator
abstraction factorial_tail of lambda n of Int -> Int:
    abstraction helper of lambda acc of Int, n of Int -> Int:
        if n <= 1 
        then acc 
        else helper(acc |> multiply <| n, n - 1)
    helper(1, n)

# Usage
abstraction result of Int which 5 |> factorial_tail
# result = 120
```

### Recursive List Operations

```hapl
# Map function using recursion
abstraction map of lambda f of (T -> U), lst of List[T] -> List[U]:
    match lst:
    [] -> []
    head :: tail -> 
        head |> f :: (tail |> map <| f)

# Filter function using recursion
abstraction filter of lambda pred of (T -> Bool), lst of List[T] -> List[T]:
    match lst:
    [] -> []
    head :: tail ->
        if head |> pred 
        then head :: (tail |> filter <| pred)
        else tail |> filter <| pred

# Usage
abstraction squares of List[Int] which 
    [1, 2, 3, 4] |> map <| (lambda x of Int -> Int: x * x)
# squares = [1, 4, 9, 16]

abstraction evens of List[Int] which 
    [1, 2, 3, 4, 5, 6] |> filter <| (lambda x of Int -> Bool: x % 2 == 0)
# evens = [2, 4, 6]
```

### Tree Traversal

```hapl
# Define tree structure
abstraction Tree of type which T
    | Leaf of T
    | Node of Tree[T], T, Tree[T]

# Recursive tree traversal
abstraction tree_sum of lambda tree of Tree[Int] -> Int:
    match tree:
    Leaf(value) -> value
    Node(left, value, right) -> 
        (left |> tree_sum) + value + (right |> tree_sum)

# Usage
abstraction tree of Tree[Int] which
    Node(
        Node(Leaf(1), 2, Leaf(3)),
        4,
        Leaf(5)
    )
abstraction total of Int which tree |> tree_sum
# total = 15
```

### Mutual Recursion

```hapl
# Even and odd using mutual recursion
abstraction is_even of lambda n of Int -> Bool:
    if n == 0 then true
    else n - 1 |> is_odd

abstraction is_odd of lambda n of Int -> Bool:
    if n == 0 then false
    else n - 1 |> is_even

# Usage
abstraction result1 of Bool which 4 |> is_even  # true
abstraction result2 of Bool which 5 |> is_odd   # true
```

### Recursive Data Processing

```hapl
# Reverse a list recursively
abstraction reverse of lambda lst of List[T] -> List[T]:
    abstraction helper of lambda acc of List[T], lst of List[T] -> List[T]:
        match lst:
        [] -> acc
        head :: tail -> helper(head :: acc, tail)
    helper([], lst)

# Usage
abstraction reversed of List[Int] which [1, 2, 3, 4, 5] |> reverse
# reversed = [5, 4, 3, 2, 1]

# Count elements recursively
abstraction length of lambda lst of List[T] -> Int:
    match lst:
    [] -> 0
    _ :: tail -> 1 + (tail |> length)

# Usage
abstraction count of Int which [1, 2, 3, 4, 5] |> length
# count = 5
```

## Compiler Guarantees

### Termination Analysis
The compiler analyzes recursive functions to detect potential infinite recursion. While it cannot guarantee termination for all cases, it warns about obviously non-terminating recursive patterns.

### Tail Call Optimization
Functions that are tail-recursive (where the recursive call is the last operation) are optimized to use constant stack space, preventing stack overflow for large inputs.

### Type Safety
Recursive function calls maintain type safety. The compiler verifies that recursive calls use compatible argument types and return compatible result types.

### Stack Safety
For tail-recursive functions, the compiler guarantees stack safety by converting recursion to iteration, ensuring constant memory usage regardless of recursion depth.

### Mutual Recursion Support
The compiler handles mutual recursion correctly, allowing functions to call each other in a cycle while maintaining type safety and proper scoping.

### Pattern Matching Exhaustiveness
When using pattern matching in recursive functions, the compiler ensures all cases are handled, preventing runtime errors from unhandled patterns.

### Recursive Type Inference
The compiler can infer types for recursive functions, including those with generic type parameters, ensuring type correctness throughout the recursion.

### Base Case Verification
The compiler verifies that recursive functions have proper base cases that terminate the recursion, warning when base cases may be unreachable or missing.

