```markdown
# Directory: functions

## Purpose
Functions are reusable operations taking inputs and returning outputs. Two types: **Lambda** (single-expression, functional, comptime-optimized) and **Turing** (multi-statement, imperative, C/JS/Rust-like).

## Syntax
**Lambda:** `abstraction Name of lambda arg1 of T -> ReturnType : expression`  
**Turing:** `abstraction Name of function arg1 of T -> ReturnType : | statement1 | return value`

## Rules
**Lambda:** Single expression only, higher-order support, currying, pipe operators (`x |> f`, `x |> f <| y`), works with Result/Option.  
**Turing:** Multiple statements, early returns, mutable vars (`var`, `bind`), loops/conditionals, explicit `return`.  
**Contracts:** `requires lambda input: condition` (precondition), `ensures lambda output: condition` (postcondition)

## Examples
```hapl
# Lambda
abstraction square of lambda x of Int -> Int: x * x
5 |> square  # 25

# Turing
abstraction factorial of function n of UInt -> UInt:
| var result of UInt which 1
| var i of UInt which n
| while i > 1: | result = i |> multiply <| result | i = i |> subtract <| 1
| return result

# With contracts
bind abstraction celsius_to_kelvin : Celsius -> Kelvin of
    requires lambda c: c >= MIN_CEL
    ensures  lambda k: k >= 0.0
    lambda c: c + 273.15
```

## AI Usage
Use for: function syntax questions, Lambda vs Turing differences, pipe operators, higher-order functions, composition, requires/ensures contracts.
```
