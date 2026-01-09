# If-Else Expressions

## Overview

If-else expressions in HAPL provide conditional evaluation based on boolean conditions. They are expressions that evaluate to a value, not statements, enabling functional composition and type-safe conditional logic. Both branches must return compatible types, and the compiler ensures type consistency across conditional paths.

## Syntax

### Basic If-Else
```hapl
if condition then expression1 else expression2
```

### Nested If-Else
```hapl
if condition1 then expression1
else if condition2 then expression2
else expression3
```

## Examples

### Basic Usage

```hapl
# Simple conditional value
abstraction max of lambda a of Int, b of Int -> Int:
    if a > b then a else b

# Conditional with boolean
abstraction is_even of lambda n of Int -> Bool:
    if n % 2 == 0 then true else false

# Conditional abstraction assignment
abstraction status of String which
    if user.is_active then "active" else "inactive"

# Conditional with Result type
abstraction divide of lambda a of Int, b of Int -> Result[Int, String]:
    if b == 0 then @Err("division by zero") else @Ok(a / b)
```

### Advanced Usage with Complex Types

```hapl
# Conditional with custom abstractions
abstraction Celsius of Float which val
    ensures val >= -273.15

abstraction get_status of lambda temp of Celsius -> String:
    if temp < 0.0 then "freezing"
    else if temp < 20.0 then "cold"
    else if temp < 30.0 then "warm"
    else "hot"

# Conditional with type casting
abstraction process_temp of lambda temp of Float -> Celsius:
    if temp >= -273.15 then temp |>> Celsius
    else error("Temperature below absolute zero")

# Conditional with function calls
abstraction calculate_discount of lambda price of Float, is_member of Bool -> Float:
    if is_member then price |> multiply <| 0.9
    else price

# Conditional with pipeline
abstraction format_message of lambda user of User -> String:
    if user.is_verified then
        user.name |> string_concat <| " (verified)"
    else
        user.name
```

### Nested Conditionals

```hapl
# Multiple conditions
abstraction classify_age of lambda age of Int -> String:
    if age < 13 then "child"
    else if age < 18 then "teen"
    else if age < 65 then "adult"
    else "senior"

# Complex nested logic
abstraction determine_access of lambda user of User -> AccessLevel:
    if user.is_admin then Admin
    else if user.is_moderator && user.is_verified then Moderator
    else if user.is_verified then Member
    else Guest

# Conditional with logical operators
abstraction can_vote of lambda person of Person -> Bool:
    if person.age >= 18 && person.is_citizen then true
    else false
```

### Conditional with Collections

```hapl
# Conditional list operations
abstraction filter_positive of lambda numbers of List[Int] -> List[Int]:
    numbers
    |> filter <| (lambda x of Int -> Bool: if x > 0 then true else false)

# Conditional mapping
abstraction categorize of lambda numbers of List[Int] -> List[String]:
    numbers
    |>> map <| (lambda x of Int -> String:
        if x > 0 then "positive"
        else if x < 0 then "negative"
        else "zero")
```

### Conditional with Pattern Matching

```hapl
# Combining if-else with pattern matching
abstraction process_result of lambda result of Result[Int, String] -> String:
    match result:
    @Ok value -> if value > 100 then "large" else "small"
    @Err error -> if error == "timeout" then "retry" else "fail"
```

## Compiler Guarantees

### Type Consistency
Both branches of an if-else expression must return compatible types, and the result type is their common type.

### Expression Evaluation
The condition is evaluated first, and only the matching branch is evaluated.

### Boolean Condition Requirement
The condition must evaluate to a boolean value or be convertible to boolean.

### No Side Effects in Condition
Condition evaluation should be pure, or side effects must be explicitly declared.

### Short-Circuit Evaluation
Nested if-else expressions evaluate conditions sequentially and stop at the first true condition.

### Type Inference
The compiler infers the result type from both branches and unifies them when possible.

### Semantic Preservation
The semantic meaning of the selected branch is preserved in the result.

