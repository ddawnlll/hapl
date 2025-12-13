```markdown
# Directory: loops

## Purpose
HAPL provides multiple iteration mechanisms: imperative loops (`loop`), functional iteration (map/filter/fold), recursion, and tail call optimization. All support type-safe, composable iteration patterns.

## Loops (Imperative)

**Lambda syntax:** `loop condition (lambda params: expression)`  
**Function syntax:** `loop condition function | statement | bind var = value`  
**Rules:** Condition evaluated before each iteration, `bind` for mutation, variables scoped to iteration, compiler warns about potential infinite loops

## Iteration (Functional)

**Map:** `collection |>> map <| (lambda x: transform(x))`  
**Filter:** `collection |>> filter <| (lambda x: predicate(x))`  
**Fold:** `collection |>> fold <| (lambda acc, x: combine(acc, x)) <| initial`  
**Chaining:** `collection |>> filter <| pred |>> map <| f |>> fold <| op <| init`  
**Rules:** Immutable (returns new collections), type-safe, composable, optimized via transduce operator

## Recursion

**Direct:** Function calls itself  
**Mutual:** Functions call each other  
**Syntax:** `abstraction f of lambda x -> T: if base then value else f(recurse(x))`  
**Pattern matching:** `match lst: | [] -> base | head :: tail -> f(head, tail |> f)`  
**Rules:** Base case required, compiler detects potential infinite recursion, type-safe recursive calls

## Tail Call Optimization

**Tail position:** Recursive call is last operation before return  
**Syntax:** Use accumulator pattern: `helper(acc, n)` where helper's recursive call is final operation  
**Rules:** Automatically optimized to iteration, constant stack space O(1), compiler detects and optimizes, mutual tail recursion supported  
**Non-tail:** Operations after recursive call prevent optimization (e.g., `n * factorial(n-1)`)

## Rules

- Loops: Condition evaluated before each iteration, `bind` required for mutation
- Iteration: Immutable operations, composable chains, lazy evaluation possible
- Recursion: Base cases required, pattern matching for recursive data structures
- TCO: Last operation must be recursive call, accumulator pattern enables optimization
- All forms maintain type safety and semantic correctness

## Examples

```hapl
# Loop
loop n < 5 function | bind n = n + 1

# Iteration
numbers |>> filter <| even |>> map <| square |>> fold <| add <| 0

# Recursion
abstraction factorial of lambda n -> Int:
    if n <= 1 then 1 else n * factorial(n - 1)

# Tail recursive
abstraction factorial_tail of lambda n -> Int:
    abstraction helper of lambda acc, n -> Int:
        if n <= 1 then acc else helper(acc * n, n - 1)
    helper(1, n)
```

## AI Usage
Use for: loop syntax, functional iteration patterns (map/filter/fold), recursion patterns, tail call optimization requirements, iteration chaining, pattern matching in recursion.
```
