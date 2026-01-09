# Abstraction Binding

Binding attaches names to functions, types, and operators while declaring their semantic meaning.

## Function Binding

### Syntax
```hapl
bind abstraction function_name : InputAbstraction -> OutputAbstraction which
lambda input: expression
```

### Example:
```hapl
bind abstraction "celsius_to_kelvin" : Celsius -> Kelvin =
lambda c: (c + 273.15) |>> Kelvin
```

## Bidirectional Binding

For invertible transformations, use the `<->` operator:
```hapl
bind abstraction "cel_fah" : Celsius <-> Fahrenheit which 
| -> = lambda c: (c * 9.0/5.0 + 32.0) # Forward
| <- = lambda f: (f - 32.0) * 5.0/9.0 # Backward
```

## Operator Binding
Bind custom operators to abstractions:
```hapl
bind abstraction "Window"|->@Op("=") of
function lambda minimized: (!minimized)
```

## Method Binding to Types

```hapl
abstraction "Person" of type
| Name of String
| Age of Int

bind abstraction "say_hi" of
lambda p: Hi, my name is %s and i'm %i years old.\n
|> (printf p.Name, p.Age)
```

## Constraints on Bindings
Bindings can include preconditions (`requires`) and postconditions (`ensures`).

### Syntax
```hapl
bind abstraction name : InputType -> OutputType of
    requires lambda input: precondition_expression
    ensures  lambda output: postcondition_expression
    lambda input: function_body
```

### Keywords
- **`requires`**: Validates input values (precondition). The lambda receives the input parameter and must return a boolean.
- **`ensures`**: Validates output values (postcondition). The lambda receives the output value and must return a boolean.

### Examples

```hapl
# Temperature conversion with constraints
bind abstraction Celsius -> Kelvin of
    requires lambda c: c >= MIN_CEL
    ensures  lambda k: k >= 0.0
    lambda c: c + 273.15

# Division with input validation
bind abstraction "divide" : (Float, Float) -> Float of
    requires lambda (a, b): b != 0.0
    ensures  lambda result: result == a / b
    lambda (a, b): a / b

# Safe array access
bind abstraction "safe_get" : ([T], Int) -> Option[T] of
    requires lambda (arr, idx): idx >= 0 && idx < arr.length
    ensures  lambda result: match result | Some(_) -> true | None -> false
    lambda (arr, idx): if idx >= 0 && idx < arr.length then Some(arr[idx]) else None
```

## Binding Scope

- Bindings are immutable once declared
- Function bindings are lexically scoped
- Operator bindings affect the current module only