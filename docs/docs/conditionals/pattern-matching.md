# Pattern Matching

## Overview
Pattern matching in HAPL evaluates an expression against multiple patterns, selecting the first matching arm and returning its result. Each arm can optionally include a guard that refines the match with an additional Boolean condition. Matches must be exhaustive; a wildcard arm (`_`) should be provided when no other pattern covers all cases.

## Syntax
```hapl
match <expression>:
    | <pattern> (<guard>)? -> <expression>
    | <pattern> (<guard>)? -> <expression>
    ...
    | _ -> <expression>
```

- The value after `match` is evaluated once.
- Patterns are checked top-to-bottom until the first match succeeds.
- Guards are logical expressions (no `if` keyword) and must evaluate to `Bool`.
- The `_` pattern matches any value and should be used as the default case.

## Pattern Types

### Literal Patterns
Match exact values:
```hapl
match status:
    | 200 -> "OK"
    | 404 -> "Not Found"
    | 500 -> "Server Error"
    | _ -> "Unknown"
```

### Variable Patterns
Bind the matched value to an identifier:
```hapl
match input:
    | x -> process(x)  # binds entire value to x
```

### Wildcard Pattern
Matches anything without binding:
```hapl
match result:
    | Success(value) -> value
    | _ -> default_value  # catches all other cases
```

### Constructor Patterns
Destructure algebraic data types:
```hapl
match option:
    | Some(x) -> x
    | None -> 0
```

Nested destructuring:
```hapl
match result:
    | Ok(Some(value)) -> value
    | Ok(None) -> 0
    | Error(msg) -> handle_error(msg)
```

### Tuple Patterns
Destructure tuple values:
```hapl
match coordinate:
    | (0, 0) -> "origin"
    | (x, 0) -> "on x-axis"
    | (0, y) -> "on y-axis"
    | (x, y) -> "general point"
```

### List Patterns
Match list structure:
```hapl
match items:
    | [] -> "empty"
    | [x] -> "single item"
    | [first, second, ...rest] -> "multiple items"
```

## Guards

Guards allow additional Boolean conditions to refine pattern matches. They are evaluated only after the pattern successfully matches and are written as plain logical expressions (no `if` keyword).

### Basic Guards
```hapl
match number:
    | n (n > 0) -> "positive"
    | n (n < 0) -> "negative"
    | _ -> "zero"
```

### Guards with Destructuring
```hapl
match point:
    | Point(x, y) (x == y) -> "diagonal"
    | Point(x, y) (x > y) -> "above diagonal"
    | Point(x, y) (x < y) -> "below diagonal"
    | _ -> "invalid point"
```

### Complex Guard Conditions
```hapl
match user:
    | User(name, age) (age >= 18 && name != "") -> "valid adult"
    | User(name, age) (age < 18 && name != "") -> "valid minor"
    | _ -> "invalid user"
```

### Guards with Multiple Bindings
```hapl
match event:
    | Move(x, y) (x > 0 && y > 0) -> "northeast"
    | Move(x, y) (x < 0 && y > 0) -> "northwest"
    | Move(x, y) (x > 0 && y < 0) -> "southeast"
    | Move(x, y) (x < 0 && y < 0) -> "southwest"
    | _ -> "no movement"
```

## Exhaustiveness

HAPL requires all match expressions to be exhaustive, meaning every possible input value must be handled by at least one pattern arm.

### Compiler Enforcement
The compiler analyzes all patterns to ensure complete coverage:
```hapl
// ✓ Exhaustive - covers all Bool values
match flag:
    | true -> "yes"
    | false -> "no"

// ✗ Non-exhaustive - missing false case
match flag:
    | true -> "yes"

// ✓ Exhaustive with wildcard
match flag:
    | true -> "yes"
    | _ -> "no"
```

### Exhaustiveness with ADTs
For algebraic data types, all constructors must be covered:
```hapl
type Option<T> = Some(T) | None

// ✓ Exhaustive - all constructors handled
match maybe_value:
    | Some(x) -> x
    | None -> default

// ✗ Non-exhaustive - None case missing
match maybe_value:
    | Some(x) -> x
```

### Exhaustiveness with Guards
Guards do not contribute to exhaustiveness checking. A wildcard or overlapping pattern without a guard is required:
```hapl
// ✗ Non-exhaustive - guards don't guarantee coverage
match number:
    | n (n > 0) -> "positive"
    | n (n < 0) -> "negative"
    # Missing: what if n == 0?

// ✓ Exhaustive - wildcard catches remaining cases
match number:
    | n (n > 0) -> "positive"
    | n (n < 0) -> "negative"
    | _ -> "zero"
```

### Nested Pattern Exhaustiveness
Nested patterns must also be exhaustive:
```hapl
type Result<T, E> = Ok(T) | Err(E)
type Option<T> = Some(T) | None

// ✓ Exhaustive - all combinations covered
match nested:
    | Ok(Some(x)) -> x
    | Ok(None) -> 0
    | Err(e) -> handle_error(e)

// ✗ Non-exhaustive - missing Ok(None)
match nested:
    | Ok(Some(x)) -> x
    | Err(e) -> handle_error(e)
```

## Evaluation Order

### Single Expression Evaluation
The match subject is evaluated exactly once before pattern checking:
```hapl
match expensive_computation():
    | pattern1 -> result1
    | pattern2 -> result2
    | _ -> default
# expensive_computation() is called only once
```

### First-Match Semantics
Patterns are checked sequentially, and the first successful match determines the result:
```hapl
match value:
    | x (x > 10) -> "large"      # checked first
    | x (x > 5) -> "medium"      # checked second
    | _ -> "small"               # checked last

# value = 15 returns "large", never reaches "medium"
```

### Guard Evaluation Order
Guards are evaluated only after their pattern matches:
```hapl
match pair:
    | (x, y) (x > 0) -> "first"   # guard evaluated only if pattern matches
    | (x, y) (y > 0) -> "second"  # guard evaluated only if pattern matches
    | _ -> "default"
```

## Scoping Rules

Identifiers bound in patterns are scoped to their specific arm:
```hapl
match value:
    | Some(x) -> x + 1        # x is scoped to this arm
    | None -> 0               # x is not accessible here

# x is not accessible outside the match expression
```

Multiple arms can use the same identifier name:
```hapl
match result:
    | Ok(x) -> x              # x bound here
    | Err(x) -> log(x)        # different x bound here
```

## Complete Examples

### HTTP Response Handling
```hapl
match response:
    | Response(200, body) -> parse_success(body)
    | Response(404, _) -> "Not found"
    | Response(code, body) (code >= 400 && code < 500) -> 
        "Client error: " + body
    | Response(code, body) (code >= 500) -> 
        "Server error: " + body
    | _ -> "Unknown response"
```

### Tree Traversal
```hapl
match tree:
    | Leaf(value) -> [value]
    | Node(left, value, right) -> 
        traverse(left) + [value] + traverse(right)
    | Empty -> []
```

### State Machine
```hapl
match (current_state, event):
    | (Idle, Start) -> Running
    | (Running, Pause) -> Paused
    | (Paused, Resume) -> Running
    | (Running, Stop) -> Idle
    | (state, _) -> state  # ignore invalid transitions
```

## Compiler Guarantees

- **Exhaustiveness**: Every match expression must cover all possible inputs. If no arm matches and no wildcard arm is present, compilation fails.
- **Single evaluation**: The match expression's subject is evaluated exactly once before pattern checking begins.
- **First-match semantics**: Arms are evaluated in order, and the first successful pattern determines the result.
- **Guard requirements**: Guards must produce Boolean results; non-Boolean guards are rejected at compile time.
- **Pattern binding safety**: Identifier bindings introduced in a pattern are scoped to that arm and always initialized before use.
- **Type consistency**: All arms must return values of the same type or a compatible supertype.