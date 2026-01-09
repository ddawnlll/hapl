```markdown
# Directory: conditionals

## Purpose
HAPL provides if-else expressions and pattern matching for conditional logic. All conditionals are expressions (not statements) that return values. Pattern matching must be exhaustive.

## If-Else

**Syntax:** `if condition then expression1 else expression2`  
**Nested:** `if c1 then e1 else if c2 then e2 else e3`  
**Rules:** Both branches must return compatible types, condition must be Bool, only matching branch evaluated, type inference unifies branch types

## Pattern Matching

**Syntax:** `match expression: | pattern (if guard)? -> expr | _ -> default`  
**Patterns:** Literals, variables, wildcard (`_`), constructors (`Some(x)`), tuples `(x, y)`, lists `[head, ...tail]`  
**Guards:** `pattern if condition -> expr` (guard evaluated after pattern matches)  
**Exhaustiveness:** All possible inputs must be covered (compiler enforced), wildcard `_` for default case, guards don't count toward exhaustiveness

## Error Handling

**Result type:** `Result[T, E]` with `@Ok(value)` and `@Err(error)`  
**Pattern matching:** `match result: | @Ok(x) -> handle_success(x) | @Err(e) -> handle_error(e)`  
**If-else:** `if condition then @Ok(value) else @Err("message")`  
**Rules:** Exhaustive matching required, error propagation through `?` operator (if supported), type-safe error handling

## Rules

- All conditionals are expressions returning values
- Pattern matching must be exhaustive (compiler error if not)
- Match expression evaluated once, patterns checked top-to-bottom
- First matching pattern wins (first-match semantics)
- Guards evaluated only after pattern matches
- Pattern bindings scoped to their arm
- All match arms must return compatible types
- Wildcard `_` matches anything and provides default case

## Examples

```hapl
# If-else
abstraction max of lambda a of Int, b of Int -> Int:
    if a > b then a else b

# Pattern matching
match option:
    Some(x) -> x
    None -> 0

# With guards
match number:
    n if n > 0 -> "positive"
    n if n < 0 -> "negative"
    _ -> "zero"

# Error handling
match result:
    @Ok(value) -> value
    @Err(msg) -> handle_error(msg)
```

## AI Usage
Use for: if-else syntax, pattern matching syntax, exhaustiveness requirements, guard syntax, error handling patterns, Result type usage, conditional expression evaluation.
```
