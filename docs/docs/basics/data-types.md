# Data types 

All data types are just an abstraction(s) of Atomic values.
Atomic values are does not abstracts something else 

## Atomic value definition
Syntax: `@define @atomic("Name") : @regExpr("regex")`
```hapl
# Represent all possible integer values
@define @atomic("Int")   : @regExpr("^-?\d+$")

# Boolean values
@define @atomic("Bool")  : @regExpr("^(true|false)$")

# Single characters
@define @atomic("Char")  : @regExpr("^('\\.'|'.')$")

# Floating point numbers
@define @atomic("Float") : @regExpr("^-?\d+(\.\d+)?([eE][+-]?\d+)?$")

# Text strings
@define @atomic("String") : @regExpr("^\"([^\"\\]|\\.)*\"$")
```


## Abstraction definition
**Syntax:** `@abstraction "Name" of @Type(T) which (value abstracts T)`
```hapl
abstraction Person of Type which | Name of String | Age of PositiveInt32
```

Now We've been defined our first type.