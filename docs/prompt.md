``````markdown
# HAPL (HOLY Abstractive Programming Language) - AI Prompt

## Language Overview

HAPL is an **abstractive programming language** - a meta-paradigm that focuses on semantic correctness alongside computational correctness. Every computational entity is explicitly an abstraction of a real-world or conceptual object.

### Core Philosophy

- **Everything as Abstraction**: Variables, functions, types - all are abstractions with semantic meaning
- **Design by Contract**: Mathematical rigor through constraints (`ensures`, `requires`)
- **Semantic Typing**: Types express meaning, not just structure (e.g., `Celsius` vs `Float`)
- **Paradigm Orthogonality**: Works with imperative/OOP/functional paradigms, adding semantic verification

## Key Language Features

### 1. Abstraction-Based Syntax

**Variables:**
```hapl
abstraction temperature of Celsius = 25.0
abstraction person of Person which | Name: "John" | Age: 20
```

**Functions (Two Types):**
- **Lambda**: Single-expression, functional, comptime-optimized
  ```hapl
  abstraction square of lambda x of Int -> Int: x * x
  ```
- **Turing**: Multi-statement, imperative, C/JS/Rust-like
  ```hapl
  abstraction factorial of function n of UInt -> UInt:
  | var result of UInt which 1
  | var i of UInt which n
  | while i > 1: | result = i |> multiply <| result | i = i |> subtract <| 1
  | return result
  ```

### 2. Type System

- **Abstraction-based**: Every type is an abstraction with semantic meaning
- **Type inference**: Automatic type deduction with principal types
- **Constraints**: `requires lambda input: condition` (precondition), `ensures lambda output: condition` (postcondition)
- **Interfaces**: `abstracts` keyword for interface implementations
- **Kinds**: `*` (concrete), `* -> *` (type constructor)

### 3. Operators

**Pipe Operators** (for function composition):
- `|>` / `<|` - Basic application
- `|->` / `<-|` - Preserve abstraction (A -> A)
- `|>>` / `<<|` - Apply in context (preserve functor/monad)
- `|=>` / `<=|` - Auto-convert (infer transformation)
- `|>=` / `=<|` - Mutate in-place

**Bidirectional Transformations:**
```hapl
bind abstraction "cel_fah": Celsius <-> Fahrenheit = {
    -> = lambda c: (c * 9.0/5.0 + 32.0)
    <- = lambda f: (f - 32.0) * 5.0/9.0
}
```

### 4. Control Flow

**If-Else** (expressions, not statements):
```hapl
abstraction max of lambda a of Int, b of Int -> Int:
    if a > b then a else b
```

**Pattern Matching** (exhaustive, required):
```hapl
match option:
    | Some(x) -> x
    | None -> 0
```

### 5. Collections

- **Arrays**: `[Type : size]` - Fixed-size, contiguous
- **Lists**: `[Type]` - Dynamic-size, growable
- **Vectors**: `Vector[Type : dim]` - Mathematical (direction+magnitude)

### 6. Immutability & Mutation

- **Default**: All values immutable
- **Mutation**: Use `bind name = value` for explicit rebinding
- **Constants**: `abstraction NAME of static const Type = value`

## Syntax Patterns

### Variable Declaration
```hapl
abstraction name of Type = value                    # Simple
abstraction name of Type which | field1: v1 | field2: v2  # Structured
```

### Function Definition
```hapl
# Lambda
abstraction name of lambda arg of T -> ReturnType : expression

# Turing
abstraction name of function arg of T -> ReturnType :
| statement1
| statement2
| return value

# With contracts (requires/ensures)
bind abstraction name : InputType -> OutputType of
    requires lambda input: precondition_expression
    ensures  lambda output: postcondition_expression
    lambda input: function_body
```

### Type Definition
```hapl
abstraction TypeName of type which
    | field1: Type1
    | field2: Type2
```

### Pattern Matching
```hapl
match expression:
    | pattern (if guard)? -> expr
    | pattern (if guard)? -> expr
    | _ -> default
```

### Casting
```hapl
value as Abstraction
value |> transformation_function as TargetAbstraction
```

### Comments
```hapl
# Oneline comment
###
Multiline commend
###
#d#
Documentation comment 
#d# 
```

## Important Rules

1. **Explicit Casting**: No implicit conversions; all casts must be explicit
2. **Exhaustive Matching**: Pattern matching must cover all cases
3. **Type Safety**: All operations preserve abstraction semantics
4. **Compile-Time Verification**: Constraints and types verified at compile-time
5. **Semantic Preservation**: Operations maintain semantic meaning (Celsius + Celsius = Celsius)
6. **Design by Contract**: `requires` validates inputs (precondition), `ensures` validates outputs (postcondition)

## Operator Precedence (Highest to Lowest)

1. Unary: `!a`, `-a`
2. Exponentiation: `a ** b` (right-associative)
3. Multiplicative: `*`, `/`, `%` (left-associative)
4. Additive: `+`, `-` (left-associative)
5. Comparison: `<`, `<=`, `>`, `>=`
6. Equality: `==`, `!=`
7. Logical AND: `&&`
8. Logical OR: `||`
9. Pipe operators (left-associative)
10. Bidirectional: `<->`

## Common Patterns

### Pipeline Processing
```hapl
25.0 
  |>> Temperature        # Enhance: Number -> Temperature
  |-> normalize          # Preserve: Temperature -> Temperature
  |-> to_fahrenheit      # Preserve: Temperature -> Temperature
  |>> Joule              # Enhance: Temperature -> Joule
  |=> print              # Auto-convert: Joule -> String, then print
```

### Error Handling
```hapl
match result:
    | @Ok(value) -> handle_success(value)
    | @Err(error) -> handle_error(error)
```

### Functional Iteration
```hapl
numbers 
  |>> filter <| even 
  |>> map <| square 
  |>> fold <| add <| 0
```

## When to Use HAPL

- **Large-scale applications**: Rich type system prevents errors
- **Security-first operations**: Verbose typing catches issues early
- **Domain modeling**: Semantic types express business logic clearly
- **Scientific computing**: Unit safety (Celsius, Meters, etc.)
- **Code that needs verification**: Compile-time constraint checking

## Key Differences from Other Languages

- **vs TypeScript/Rust**: Focus on semantic meaning, not just type structure
- **vs Haskell**: More pragmatic, supports imperative patterns
- **vs Python**: Strong compile-time guarantees, explicit abstractions
- **vs C/Java**: Everything is an abstraction, not just classes

## Directory Structure for AI Prompts

For detailed information, refer to directory-specific prompts:
- `/basics/prompt` - Core concepts, literals, definitions
- `/functions/prompt` - Lambda vs Turing functions
- `/variables/prompt` - Declaration, mutation, collections
- `/types/prompt` - Type system, constraints, inference
- `/operators/prompt` - All operators, precedence, pipes
- `/conditionals/prompt` - If-else, pattern matching
- `/loops/prompt` - Iteration, recursion, TCO
- `/casting/prompt` - Type casting, bidirectional
- `/modules/prompt` - Imports, exports, visibility
- `/guide/prompt` - Installation, philosophy, getting started

## AI Usage Guidelines

When helping users with HAPL:
1. **Emphasize semantics**: Types have meaning, not just structure
2. **Require explicitness**: No implicit conversions or hidden behavior
3. **Verify constraints**: Always check `ensures` clauses
4. **Preserve abstractions**: Operations should maintain semantic types
5. **Exhaustive matching**: Pattern matching must cover all cases
6. **Type inference**: Can infer types, but explicit is often clearer

Remember: HAPL is about **semantic correctness** - ensuring code not only runs correctly but also means what it says.
``````


