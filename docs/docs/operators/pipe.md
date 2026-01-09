# Application Operators

> **Application** is the act of applying a function to an argument.

## Overview

Application operators provide a clean way to compose functions and transform data. Instead of nested parentheses, HAPL uses intuitive pipe-style operators that make data flow visible and readable.

**Before:**
```hapl
print(square(add(1, 2)))
```

**After:**
```hapl
1 |> add 2 |> square |> print
```

## Core Operators

All application operators come in **symmetrical pairs** - one flowing left-to-right, one right-to-left. Choose based on readability.

### Basic Application: `|>` and `<|`

Apply a function to a value, passing it as the **first argument**.

```hapl
# Left-to-right (natural reading order)
5 |> add 3           # add 5 3 → 8
"hello" |> print     # print "hello"

# Right-to-left (function-first style)
add 3 <| 5           # add 3 5 → 8
print <| "hello"     # print "hello"
```

**Use for:** Simple function application without abstraction concerns.

---

### Context-Preserving Application: `|>>` and `<<|`

Apply a function **inside a container or context** (Option, Result, List, etc.), preserving the abstraction.

```hapl
# Left-to-right
Some 5 |>> square              # Some 25
[1; 2; 3] |>> square           # [1; 4; 9]

# Right-to-left  
square <<| Some 5              # Some 25
square <<| [1; 2; 3]           # [1; 4; 9]
```

**Use for:** Transforming wrapped values without unwrapping them.

**Key difference from basic pipes:**
```hapl
Some 5 |> square    # Error: square expects Int, got Option<Int>
Some 5 |>> square   # Ok: applies square inside the Option → Some 25
```

---

### Abstraction Transformation: `|->` and `<-|`

Transform a value while **keeping it in the same semantic domain**.

```hapl
# Left-to-right
celsius_temp |-> to_fahrenheit     # Temperature → Temperature
user_data |-> validate             # UserData → UserData

# Right-to-left
to_fahrenheit <-| celsius_temp     # Temperature → Temperature
validate <-| user_data             # UserData → UserData
```

**Use for:** Domain-preserving transformations where input and output represent the same concept.

---

### Auto-Converting Application: `|=>` and `<=|`

Automatically convert data to the type needed by the target function.

```hapl
# Left-to-right
temperature |=> print              # Auto-converts Temperature → String → IO
user_object |=> json               # Auto-converts User → JSON

# Right-to-left
print <=| temperature              # Auto-converts Temperature → String → IO
json <=| user_object               # Auto-converts User → JSON
```

**Use for:** When you want the compiler to figure out the conversion chain automatically.

---

### Mutation: `|>=` and `=<|`

Mutate the value in place rather than creating a new one.

```hapl
# Left-to-right
cache |>= insert "key" value       # Mutates cache
state |>= update 10                # Mutates state

# Right-to-left
insert "key" value =<| cache       # Mutates cache
update 10 =<| state                # Mutates state
```

**Use for:** Stateful operations where you need to modify existing data.

---

## Operator Reference Table

```
+----------------+----------------------+---------------------------+
|   Operators    |       Purpose        |     Semantic Effect       |
+----------------+----------------------+---------------------------+
| |>  and  <|    | Apply as first arg   | Raw application           |
| |>> and <<|    | Apply in context     | Preserve functor/monad    |
| |-> and <-|    | Transform domain     | Preserve abstraction      |
| |=> and <=|    | Auto-convert         | Enhance with inference    |
| |>= and =<|    | Mutate in place      | Mutate abstraction        |
+----------------+----------------------+---------------------------+
```

## Complete Example

```hapl
# Multi-step data pipeline
25.0 
  |>> Temperature        # Wrap in Temperature type
  |-> normalize          # Transform (still Temperature)
  |-> apply_heat 100     # Transform (still Temperature)
  |>> Joules             # Convert to energy units
  |=> print              # Auto-convert to string and print
```

## Pipeline Patterns

**Filtering and mapping:**
```hapl
numbers 
  |>> filter <<| is_even 
  |>> map <<| square 
  |>> fold <<| add <<| 0
```

**Error handling:**
```hapl
parse_input "42"
  |>> validate_range 0 100
  |>> convert_celsius
  |>> format_output
# If any step fails, entire pipeline short-circuits
```

**Mixed operators:**
```hapl
data 
  |> preprocess           # Basic application
  |>> validate            # Context-preserving
  |-> transform           # Domain-preserving
  |=> store               # Auto-converting
```

## Summary

- **Symmetry:** Every operator has a left-to-right and right-to-left version
- **Type safety:** Compiler enforces correct usage at each step
- **Readability:** Choose direction based on what reads more naturally
- **Composability:** Mix operators freely to express complex data flows clearly

The key is matching the operator to your semantic intent: basic application, context preservation, domain transformation, auto-conversion, or mutation.