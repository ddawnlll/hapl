# Function declarations

## Overview 
Functions are reusable operations that perform actions based on inputs.
In HAPL there are two types of Functions; Lambda and Turing.

> [!IMPORTANT]
> **Void-Only Semantics**: HAPL functions strictly do **not** return values. All functions are effect-only. Any expression evaluated inside a function is for its side effects (e.g., I/O, mutation, system calls). The return type of all functions is implicitly `Void`.

## Lambda

Lambda functions come from [Lambda Calculus](https://en.wikipedia.org/wiki/Lambda_calculus). In HAPL, they are concise effectful expressions.

### Syntax
```hapl
abstraction LambdaFunc of lambda arg1 of T, arg2 of T: expression
```

### Examples:
#### Basic Argument Passing:
```hapl
# Single argument
abstraction log_square of lambda x of Int: 
    (x * x) |> print

# Usage with pipe
5 |> log_square  # Prints: 25

# Multiple arguments
abstraction print_product of lambda a of Int, b of Int: 
    (a * b) |> print

# Usage with pipes
3 |> print_product <| 4  # Prints: 12

# No arguments (constant action)
abstraction say_pi of lambda: 
    3.14159 |> print

# Usage
say_pi()
```

#### Higher-Order Functions
```hapl
# Function taking another function as argument
abstraction apply_and_log of lambda f of (Int -> Void), x of Int:
    x |> f

# Usage
abstraction log_inc of lambda n of Int: (n + 1) |> print
5 |> apply_and_log <| log_inc  # Prints: 6
```

#### Composition and Chaining
Since functions do not return values, chaining is used for sequencing effects.

```hapl
abstraction log_start of lambda x of Int: "Start: " |> print_str; x |> print
abstraction log_end of lambda x of Int: "End" |> println
```

## Turing (C like)

Classic Turing functions allow multi-statement blocks for complex effects.

### Syntax

```hapl
abstraction MyFunc of function arg1 of T, arg2 of T: 
| Statements
```

### Examples
#### Basic Multi-Statement Functions
```hapl
abstraction add_and_print of function a of UInt, b of UInt: 
| const total of UInt which a + b 
| total |> print

# Usage
10 |> add_and_print <| 5  # Prints: 15

abstraction countdown of function n of UInt:
| var i of UInt which n
| while i > 0:
    | i |> print
    | i = i - 1
| "Liftoff!" |> println
```

#### Control Flow (Return)
`return` is used solely for control flow to exit a function early. It cannot return a value.

```hapl
abstraction check_positive of function n of Int:
| if n < 0:
    | "Negative!" |> println
    | return
| "Positive or zero" |> println
```

#### Mutation and State Management
Functions can mutate state via explicitly mutable structures or globals.

```hapl
abstraction print_sort_status of function arr of MutableList[Int]:
| arr |> sort  # Mutates in place
| "Sorted array: " |> print_str
| arr |> print
```