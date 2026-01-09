``````
# HAPL (HOLY Abstractive Programming Language) - AI Copilot Prompt

## Language Overview

HAPL is an **abstractive programming language** that prioritizes semantic correctness alongside computational correctness. It enforces a strict separation between abstraction and implementation.

### Core Philosophy
- **Everything is an Abstraction**: Variables, functions, and modules are explicitly abstractions.
- **Explicit Semantics**: No implicit casting or hidden behavior.
- **Type Safety**: Strong static typing with semantic meaning. interop with Zig is first-class.

## Syntax & Features

### 1. Bindings & Variables
**Immutable by default.** Use `bind` for local bindings in Turing functions.
```hapl
# Global / Top-level
abstraction pi of Float = 3.14159
abstraction greeting of String = "Hello, World"

# Structured Data
abstraction person of Person which | Name: "Alice" | Age: 30
```

### 2. Functions

**Lambda (Pure, Expression-based)**
```hapl
abstraction square of lambda x of Int -> Int: x * x
```

**Turing (Imperative, Statement-based)**
- Uses `|` pattern for block indentation.
- Explicit `return`.
```hapl
abstraction factorial of function n of UInt -> UInt:
    | abstraction result of UInt = 1
    | abstraction i of UInt = n
    | loop i > 1 function:
        | result = result * i
        | i = i - 1
    | return result
```

**Void Functions**
```hapl
abstraction log_message of function msg of String -> Void:
    | Std.debug.print("{s}\n", [msg])
```

### 3. Application & Pipes
HAPL uses pipe operators for data flow.
- `|>` : Forward pipe (application). `x |> f` is `f(x)`.

```hapl
# Normal call
bind x = my_function(10)

# Pipe style
bind y = 10 |> my_function
```

### 4. Modules & Interop (Zig)
HAPL has first-class support for Zig modules.

**Importing Zig Standard Library**
```hapl
abstraction Std of module Zig from "std"
```

**Importing Local Zig Files**
```hapl
abstraction MyLib of module Zig from "./mylib.zig"
```

**External Bindings (FFI)**
Use `pub external` to bind to native Zig functions.
```hapl
pub external "std.math.sqrt" abstraction sqrt of function x of Float -> Float
pub external "std.time.ns_per_s" abstraction ns_per_s of static const UInt
```

### 5. Control Flow

**If-Else (Expression)**
```hapl
bind max_val = if a > b then a else b
```

**Pattern Matching**
```hapl
match result:
    | Some(val) -> val
    | None -> 0
```

### 6. Testing & Assertions
HAPL uses standard library assertions for testing.
```hapl
abstraction test_math of function() -> Void:
    | bind result = MyLib.add(2, 2)
    | std.debug.assert(result == 4)
```

## Common Patterns

### Loop with Mutation
```hapl
abstraction sum_array of function arr of [Int] -> Int:
    | abstraction sum of Int = 0
    | for x in arr:
        | sum = sum + x
    | return sum
```

### Chained Operations
```hapl
data 
  |>> filter_valid 
  |>> transform 
  |=> print_result
```

### Using Zig Structs
When importing from Zig, structs are accessed naturally.
```hapl
bind p = MyLib.createPoint(10, 20)
std.debug.assert(p.x == 10)
```

## Important Rules for AI
1. **Prefer `abstraction` keyword** for all declarations.
2. **Use `|` for block indentation** in Turing functions.
3. **Explicitly type everything** when in doubt, though inference exists.
4. **Use `pub external`** for mapping Zig stdlib functions.
5. **Respect Immutability**: Use `abstraction` for mutable variables only when strictly necessary.

## Example: Time Manipulation
```hapl
abstraction Std of module Zig from "std"

abstraction sleep_seconds of function sec of UInt -> Void:
    | bind ns = sec * Std.time.ns_per_s
    | ns |> Std.time.sleep
```
``````