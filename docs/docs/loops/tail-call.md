# Tail Call Optimization

## Overview

Tail call optimization (TCO) in HAPL transforms recursive function calls that occur in tail position into iterative loops, eliminating stack growth and preventing stack overflow. A function call is in tail position when it is the last operation before returning, with no pending computations. HAPL's compiler automatically detects and optimizes tail calls, enabling efficient recursive algorithms that would otherwise exhaust stack space.

## Reference

For recursive functions that benefit from tail call optimization, see [Recursion](/loops/recursion.md). For function definitions, see [Function Declarations](/functions/definition.md).

## Examples

### Non-Tail vs Tail Recursive

```hapl
# Non-tail recursive (not optimized)
abstraction factorial_non_tail of lambda n of Int -> Int:
    if n <= 1 
    then 1 
    else n |> multiply <| factorial_non_tail(n - 1)
# Stack grows with each call because multiplication happens AFTER recursion

# Tail recursive (optimized)
abstraction factorial_tail of lambda n of Int -> Int:
    abstraction helper of lambda acc of Int, n of Int -> Int:
        if n <= 1 
        then acc 
        else helper(acc |> multiply <| n, n - 1)
    helper(1, n)
# Last operation is the recursive call - no pending work
```

### Tail Recursive List Sum

```hapl
# Non-tail recursive
abstraction sum_non_tail of lambda lst of List[Int] -> Int:
    match lst:
    [] -> 0
    head :: tail -> head + (tail |> sum_non_tail)
# Addition happens AFTER recursion returns

# Tail recursive with accumulator
abstraction sum_tail of lambda lst of List[Int] -> Int:
    abstraction helper of lambda acc of Int, lst of List[Int] -> Int:
        match lst:
        [] -> acc
        head :: tail -> helper(acc + head, tail)
    helper(0, lst)
# Recursive call is in tail position

# Usage
abstraction result of Int which [1, 2, 3, 4, 5] |> sum_tail
# result = 15, computed with constant stack space
```

### Tail Recursive List Reversal

```hapl
# Non-tail recursive (inefficient)
abstraction reverse_non_tail of lambda lst of List[T] -> List[T]:
    match lst:
    [] -> []
    head :: tail -> (tail |> reverse_non_tail) ++ [head]
# List concatenation happens AFTER recursion

# Tail recursive (efficient)
abstraction reverse_tail of lambda lst of List[T] -> List[T]:
    abstraction helper of lambda acc of List[T], lst of List[T] -> List[T]:
        match lst:
        [] -> acc
        head :: tail -> helper(head :: acc, tail)
    helper([], lst)
# Recursive call is the final operation

# Usage
abstraction reversed of List[Int] which [1, 2, 3, 4, 5] |> reverse_tail
# reversed = [5, 4, 3, 2, 1]
```

### Tail Recursive Fibonacci

```hapl
# Non-tail recursive (exponential time, not optimized)
abstraction fib_non_tail of lambda n of Int -> Int:
    if n <= 1 
    then n 
    else fib_non_tail(n - 1) + fib_non_tail(n - 2)
# Multiple recursive calls, addition after recursion

# Tail recursive with two accumulators (linear time, optimized)
abstraction fib_tail of lambda n of Int -> Int:
    abstraction helper of lambda a of Int, b of Int, n of Int -> Int:
        if n == 0 
        then a 
        else helper(b, a + b, n - 1)
    helper(0, 1, n)
# Single recursive call in tail position

# Usage
abstraction result of Int which 10 |> fib_tail
# result = 55, computed efficiently
```

### Tail Recursive Search

```hapl
# Find element in list (tail recursive)
abstraction find of lambda pred of (T -> Bool), lst of List[T] -> Option[T]:
    match lst:
    [] -> @None
    head :: tail ->
        if head |> pred 
        then head |>> @Some
        else tail |> find <| pred
# Recursive call is in tail position in else branch

# Usage
abstraction numbers of List[Int] which [1, 2, 3, 4, 5]
abstraction found of Option[Int] which 
    numbers |> find <| (lambda x of Int -> Bool: x > 3)
# found = @Some(4)
```

### Tail Recursive Tree Traversal

```hapl
# Define tree structure
abstraction Tree of type which T
    | Leaf of T
    | Node of Tree[T], T, Tree[T]

# Non-tail recursive in-order traversal
abstraction traverse_non_tail of lambda tree of Tree[T] -> List[T]:
    match tree:
    Leaf(value) -> [value]
    Node(left, value, right) ->
        (left |> traverse_non_tail) ++ [value] ++ (right |> traverse_non_tail)
# List concatenations happen AFTER recursive calls

# Tail recursive in-order traversal with continuation
abstraction traverse_tail of lambda tree of Tree[T] -> List[T]:
    abstraction helper of lambda tree of Tree[T], cont of List[T] -> List[T]:
        match tree:
        Leaf(value) -> value :: cont
        Node(left, value, right) ->
            left |> helper <| (value :: (right |> helper <| cont))
    tree |> helper <| []
# All recursive calls are in tail position
```

### Mutual Tail Recursion

```hapl
# Mutually tail recursive functions
abstraction is_even of lambda n of Int -> Bool:
    if n == 0 then true
    else if n < 0 then ((-n) |> is_even)
    else (n - 1) |> is_odd

abstraction is_odd of lambda n of Int -> Bool:
    if n == 0 then false
    else if n < 0 then ((-n) |> is_odd)
    else (n - 1) |> is_even

# Both functions call each other in tail position
# Compiler optimizes into a single loop

# Usage
abstraction result1 of Bool which 1000000 |> is_even  # false, no stack overflow
abstraction result2 of Bool which 999999 |> is_odd    # true, no stack overflow
```

### Converting to Tail Recursive Form

```hapl
# Original: compute N^M (non-tail recursive)
abstraction power_non_tail of lambda n of Int, m of Int -> Int:
    if m == 0 
    then 1 
    else n |> multiply <| power_non_tail(n, m - 1)

# Converted: tail recursive with accumulator
abstraction power_tail of lambda n of Int, m of Int -> Int:
    abstraction helper of lambda acc of Int, n of Int, m of Int -> Int:
        if m == 0 
        then acc 
        else helper(acc |> multiply <| n, n, m - 1)
    helper(1, n, m)

# Usage
abstraction result of Int which 2 |> power_tail <| 10
# result = 1024, computed with constant stack space
```

## Compiler Guarantees

### Tail Call Detection
The compiler automatically detects when a function call is in tail position (the last operation before return) and marks it for optimization.

### Automatic Optimization
Tail recursive calls are transformed into iterative loops at compile time, eliminating recursive stack frames and using constant stack space regardless of recursion depth.

### Mutual Recursion Support
The compiler optimizes mutually tail recursive functions (functions calling each other in tail position) by transforming them into a single iterative loop with state transitions.

### Stack Space Guarantee
For tail recursive functions, the compiler guarantees constant stack space usage (O(1) memory), enabling arbitrarily deep recursion without stack overflow.

### No Performance Penalty
Tail call optimized functions have the same performance characteristics as hand-written iterative loops, with no overhead from recursion.

### Preservation of Semantics
Tail call optimization preserves the semantic meaning and behavior of the original recursive function while improving space efficiency.

### Warning for Non-Tail Recursion
The compiler warns when recursive functions are not tail recursive, alerting developers to potential stack overflow issues for large inputs.

### Verification at Compile Time
The compiler verifies that tail recursive functions cannot cause stack overflow, providing compile-time guarantees about runtime safety.


