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
Bindings can include preconditions and postconditions

```hapl
bind abstraction "divide" : (Float, Float) -> Float =
lambda (a, b): a / b
requires b != 0.0, "Division by zero"
ensures result == a / b, "Result must equal quotient"
```

## Binding Scope

- Bindings are immutable once declared
- Function bindings are lexically scoped
- Operator bindings affect the current module only