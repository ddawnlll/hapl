# HAPL Keyword Reference

## Overview
This document provides a comprehensive reference for all keywords in the Holy Abstractive Programming Language (HAPL). Keywords are reserved words that have special meaning in the language syntax.

## All Keywords

```
abstraction, abstracts, lambda, function, of, which, with, bind, static, const, 
ensures, requires, loop, match, if, then, else, return, 
```

---

## Keyword Details

### abstraction
**Category**: Declaration  
**Purpose**: Declares an abstraction - the primary construct for variables, functions, types, and constants  
**Syntax**: 
```hapl
abstraction <name> of <type> = <value>
abstraction <name> of <type> which <structure>
abstraction <name> of lambda <args> -> <type> : <expr>
abstraction <name> of function <args> -> <type> : <body>
abstraction <name> of type which <fields>
```
**Usage Examples**:
```hapl
abstraction temperature of Celsius = 25.0
abstraction person of Person which | Name: "John" | Age: 20
abstraction square of lambda x of Int -> Int : x * x
```
**Notes**: Every named value in HAPL is an abstraction - this is the core philosophy of the language.

---

### abstracts
**Category**: Type System  
**Purpose**: Declares interface implementation or protocol conformance  
**Syntax**:
```hapl
abstraction <name> of <type> abstracts <interface> which
    | method1 = <impl>
    | method2 = <impl>
```
**Usage Examples**:
```hapl
abstraction my_container abstracts Iterable which
    | next = lambda -> Optional[T]
    | has_next = lambda -> Bool
```
**Notes**: Used to make types implement interfaces or protocols. Enables polymorphic behavior through interface contracts.

---

### lambda
**Category**: Function Definition  
**Purpose**: Defines single-expression, functional-style functions optimized at compile-time  
**Syntax**:
```hapl
lambda <params> of <param_types> -> <return_type> : <expression>
abstraction <name> of lambda <params> of <types> -> <return_type> : <expr>
```
**Usage Examples**:
```hapl
lambda x of Int -> Int : x * 2
lambda a of Int, b of Int -> Int : if a > b then a else b
abstraction double of lambda x of Int -> Int : x * 2
```
**Notes**: 
- Single expression only
- Functional paradigm
- Compile-time optimization possible
- Cannot contain statements or multiple expressions

---

### function
**Category**: Function Definition  
**Purpose**: Defines multi-statement, imperative-style functions (Turing-complete)  
**Syntax**:
```hapl
function <params> of <param_types> -> <return_type> :
| <statement1>
| <statement2>
| return <value>
abstraction <name> of function <params> of <types> -> <return_type> : <body>
```
**Usage Examples**:
```hapl
abstraction factorial of function n of UInt -> UInt:
| var result of UInt which 1
| var i of UInt which n
| loop i > 1: | result = i |> multiply <| result | i = i |> subtract <| 1
| return result
```
**Notes**:
- Multi-statement support
- Imperative paradigm
- Can use loops, mutations, and control flow
- Must explicitly return a value

---

### of
**Category**: Syntax/Grammar  
**Purpose**: Connector indicating type or abstraction relationship 
**Syntax**: Used in declaration chains: `<name> of <type>`  
**Usage Examples**:
```hapl
abstraction temperature of Celsius = 25.0
lambda x of Int -> Int : x * 2
var count of UInt which 0
```
**Notes**: 
- Essential syntax connector
- Often chained: `name of type of ...`
- Improves readability by explicit type association

---

### which
**Category**: Syntax/Grammar  
**Purpose**: Introduces structured data, type definitions, or constraints  
**Syntax**: `<declaration> which <structure>`  
**Usage Examples**:
```hapl
abstraction person of Person which | Name: "John" | Age: 20
abstraction TypeName of type which
    | field1: Type1
    | field2: Type2
```
**Notes**:
- Used for record/struct initialization
- Used for type field definitions
- Can be paired with pipe `|` for multiple fields

---

### with
**Category**: Syntax/Grammar  
**Purpose**: Indicates association or accompaniment (reserved for future use or context)  
**Syntax**: May be used for context passing or constraint association  
**Usage Examples**:
```hapl
# Reserved for language extensions
```
**Notes**: Currently reserved; intended for future language features or context passing.

---

### bind
**Category**: Mutation/Assignment  
**Purpose**: Explicitly rebinds a name to a new value (breaks immutability contract)  
**Syntax**: `bind <name> = <new_value>`  
**Usage Examples**:
```hapl
bind x = 10
bind result = process(x)
```
**Notes**:
- Explicitly marks mutation
- Default immutability requires this for reassignment
- Makes code intent clear: mutation is intentional and explicit

---

### static
**Category**: Storage Duration  
**Purpose**: Declares a compile-time constant or static binding  
**Syntax**: `abstraction <name> of static const <type> = <value>`  
**Usage Examples**:
```hapl
abstraction PI of static const Float = 3.14159
abstraction MAX_SIZE of static const UInt = 1000
```
**Notes**:
- Always paired with `const`
- Value computed/determined at compile-time
- Available for compile-time optimization and verification

---

### const
**Category**: Storage Duration  
**Purpose**: Declares an immutable constant (read-only)  
**Syntax**: 
```hapl
abstraction <name> of const <type> = <value>
abstraction <name> of static const <type> = <value>
```
**Usage Examples**:
```hapl
abstraction GRAVITY of const Float = 9.81
abstraction ERROR_MSG of const String = "Invalid input"
```
**Notes**:
- Declares immutable binding
- Cannot be rebound with `bind`
- Often used with `static` for compile-time constants

---

### ensures
**Category**: Contract/Verification  
**Purpose**: Specifies post-condition constraint that validates the output value  
**Syntax**: 
```hapl
ensures lambda output: condition_expression
```
**Usage Examples**:
```hapl
# In function bindings
bind abstraction celsius_to_kelvin : Celsius -> Kelvin of
    requires lambda c: c >= MIN_CEL
    ensures  lambda k: k >= 0.0
    lambda c: c + 273.15

# In type definitions
abstraction Temperature of Float which val
    ensures val >= -273.15
```
**Notes**:
- **Post-condition**: Validates the output value after function execution
- The lambda receives the output value and must return a boolean
- Verified at compile-time when possible, runtime otherwise
- Ensures semantic correctness of function results
- Part of Design by Contract pattern

---

### requires
**Category**: Contract/Verification  
**Purpose**: Specifies pre-condition constraint that validates the input value  
**Syntax**: 
```hapl
requires lambda input: condition_expression
```
**Usage Examples**:
```hapl
# In function bindings
bind abstraction celsius_to_kelvin : Celsius -> Kelvin of
    requires lambda c: c >= MIN_CEL
    ensures  lambda k: k >= 0.0
    lambda c: c + 273.15

# Division with input validation
bind abstraction safe_divide : (Float, Float) -> Float of
    requires lambda (a, b): b != 0.0
    ensures  lambda result: result == a / b
    lambda (a, b): a / b
```
**Notes**:
- **Pre-condition**: Validates the input value before function execution
- The lambda receives the input parameter(s) and must return a boolean
- Must be satisfied before function can execute
- Enables compile-time verification and optimization
- Constrains the input domain to valid values

---

### loop
**Category**: Control Flow  
**Purpose**: General iteration keyword for loops
**Syntax**: Used in conjunction with other keywords  
**Usage Examples**:
**Notes**: Reserved keyword for iteration; specific implementation through loop syntax.

---

### while
**Category**: Control Flow  
**Purpose**: Conditional loop - executes body while condition is true  
**Syntax**:
```hapl
loop <condition> : <body>
loop <condition> : | <statement1> | <statement2>
```
**Usage Examples**:
```hapl
loop i > 0:
| x = x |> add <| i
| i = i |> subtract <| 1

loop !done:
| process_item()
| check_completion()
```
**Notes**:
- Condition checked before each iteration
- Body can contain multiple statements (pipe-separated)
- Typically used within `function` bodies, not lambdas

---

### match
**Category**: Control Flow  
**Purpose**: Pattern matching - exhaustive case analysis (not a statement, but an expression)  
**Syntax**:
```hapl
match <expression> :
| <pattern> -> <expr>
| <pattern> (if <guard>)? -> <expr>
| _ -> <default_expr>
```
**Usage Examples**:
```hapl
match option :
| Some(x) -> x + 1
| None -> 0

match result :
| @Ok(value) -> handle_success(value)
| @Err(error) -> handle_error(error)
| _ -> panic("Unexpected case")
```
**Notes**:
- Exhaustive: must cover all cases (use `_` for default)
- Expression-based: returns a value
- Supports guards with `if` conditions
- Enables type-safe case analysis

---

### if
**Category**: Control Flow  
**Purpose**: Conditional expression - evaluates one of two expressions based on condition  
**Syntax**:
```hapl
if <condition> then <expr1> else <expr2>
if <condition> then <expr1> (else if <condition> then <expr2>)* else <expr3>
```
**Usage Examples**:
```hapl
if x > 0 then "positive" else "non-positive"
if age >= 18 then can_vote else cannot_vote
abstraction max of lambda a of Int, b of Int -> Int :
    if a > b then a else b
```
**Notes**:
- Expression-based (not a statement)
- Both branches must return same type
- `then` and `else` are required
- Can be chained with `else if`

---

### then
**Category**: Control Flow  
**Purpose**: Keyword introducing the "true" branch of an if expression  
**Syntax**: `if <condition> then <expr> ...`  
**Usage Examples**:
```hapl
if score > 90 then "A" else "B"
if valid then proceed() else skip()
```
**Notes**:
- Must follow condition in if expression
- Always paired with `if`
- Can be followed by another `else if then` chain

---

### else
**Category**: Control Flow  
**Purpose**: Keyword introducing the alternative branch (default case)  
**Syntax**: 
```hapl
if <condition> then <expr1> else <expr2>
if <condition> then <expr1> else if <condition> then <expr2> else <expr3>
```
**Usage Examples**:
```hapl
if x > 0 then x else -x
if condition1 then value1 else if condition2 then value2 else default
```
**Notes**:
- Required in if expressions
- Can be chained with `else if`
- Must provide expression matching `then` branch type

---

### var
**Category**: Variable Declaration  
**Purpose**: Declares a local mutable variable (typically within function bodies)  
**Syntax**: `var <name> of <type> which <initial_value>`  
**Usage Examples**:
```hapl
var count of Int which 0
var sum of Float which 0.0
var result of UInt which 1
```
**Notes**:
- Local scope (within function/block)
- Mutable - can be rebound with subsequent assignments
- Alternative to `abstraction` for local variables
- Type must be explicitly specified

---

### return
**Category**: Control Flow  
**Purpose**: Returns a value from a function  
**Syntax**: `return <expression>`  
**Usage Examples**:
```hapl
return result
return 0
return @Ok(value)
```
**Notes**:
- Only valid in `function` bodies (not lambdas)
- Terminates function execution
- Must match declared return type
- Every code path must return a value

---


---

## Keyword Categories Summary

| Category | Keywords |
|----------|----------|
| **Declaration** | `abstraction`, `var` |
| **Type System** | `abstracts`, `of`, `which` |
| **Functions** | `lambda`, `function` |
| **Mutation** | `bind` |
| **Storage** | `static`, `const` |
| **Contracts** | `ensures`, `requires` |
| **Control Flow** | `if`, `then`, `else`, `match`, `loop`, `return` |
| **Syntax/Grammar** | `of`, `which`, `with` |

---

## Usage Patterns by Scenario

### Declaring a Simple Value
```hapl
abstraction name of Type = value
```
Keywords: `abstraction`, `of`

### Declaring a Function
**Lambda** (single expression):
```hapl
abstraction square of lambda x of Int -> Int : x * x
```
Keywords: `abstraction`, `of`, `lambda`, `of`

**Turing** (multiple statements):
```hapl
abstraction factorial of function n of UInt -> UInt :
| var result of UInt which 1
| var i of UInt which n
| loop i > 1: | result = i |> multiply <| result | i = i |> subtract <| 1
| return result
```
Keywords: `abstraction`, `of`, `function`, `of`, `var`, `of`, `which`, `while`, `return`

### Type Definition
```hapl
abstraction Person of type which
    | Name: String
    | Age: UInt
```
Keywords: `abstraction`, `of`, `type`, `which`

### Conditional Logic
```hapl
if condition then value1 else value2
match expression : | pattern -> value | _ -> default
```
Keywords: `if`, `then`, `else`, `match`

### Constraints
```hapl
abstraction age of UInt = 25, ensures age >= 0 && age <= 150, "Valid age"
```
Keywords: `abstraction`, `of`, `ensures`

---

## Important Notes

1. **Keywords are case-sensitive**: `abstraction` is different from `Abstraction`
3. **Explicit is better than implicit**: Keywords like `bind` and `ensures` make intent clear
4. **Semantic meaning**: Keywords like `abstraction` reflect HAPL's philosophy of semantic correctness
5. **Reserved words**: Words like `with` are reserved for future use and should not be used as identifiers

---

## Reserved Keywords (Future Use)

The following keywords are reserved for potential future language extensions:
- `with` - Context passing or constraint association
- `loop` - May be extended for different loop types

These should not be used as identifiers even if they're not currently part of active syntax.
