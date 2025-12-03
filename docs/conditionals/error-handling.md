# Error handling

## Overview

Error handling in HAPL is built on the compiler built-in Result type, which represents computations that can succeed (@Ok) or fail (@Err).

All recoverable errors are explicit, typed, and checked at compile time. Hidden exceptions are not allowed.

This guarantees type safety, exhaustive handling, and refined flow types in pipelines and pattern matches.

## Reference

The `Result` type is a compiler built-in type defined in the type system. See [Type Definitions Reference](/reference/types.md) for complete type system documentation.

## Syntax
```hapl
# Compiler built-in
Result of type which T, E
    | @Ok  of T
    | @Err of E
```
## Examples
### Value creation:
```hapl
abstraction success of Result[Int, String] which @Ok(42)
abstraction failure of Result[Int, String] which @Err("db error")

```

### Pattern matching:
```hapl
write_log(log)
|> match
    | @Ok lambda _: "Log has been written" |> print
    | @Err lambda e: ("Error: %s" |> sprintf <| e |>> String) |> failwith
```

### Returning Result from a function:
```hapl
abstraction divide of
lambda a of Int, b of Int
-> Result[Int, String] :
    if b == 0 then @Err("division by zero") else @Ok(a / b)

```


## Compiler Guarantees

### Exhaustiveness Checking
Every match on a Result must cover both @Ok and @Err:
```hapl
value |> match
    | @Ok x  -> x
    | @Err e -> e
```


### Variant Type Safety
The compiler ensures that @Ok and @Err values carry the correct type parameters:
```hapl
@Ok(12)      # type: Result[Int, ?]
@Err("bad")  # type: Result[?, String]

```


### Typed Propagation
Functions returning ``Result[T, E]`` must return:

`@Ok(T)` on success

`@Err(E)` on failure

### Flow Awareness
Within a match branch, the type of the payload is refined:
```hapl
value |> match
    | @Ok lambda x: process_success(x)   # x: T
    | @Err lambda e: handle_error(e)     # e: E
```

### No Implicit Exceptions
All recoverable failure states must use Result, Option, or explicit system errors.

### Guaranteed Non-Nullability
Neither `@Ok` nor `@Err` payloads can be null.