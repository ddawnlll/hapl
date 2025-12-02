# Built in Types

## Atomic (Primivite) Types

```hapl
# Basic Integer Types
@define @atomic("Int") : @regExpr("^-?\d+$")

# Unsigned Integer Types
@define @atomic("UInt8")  : @regExpr("^(0|[1-9]\d{0,2})$") 
    ensures value >= 0 && value <= 255

@define @atomic("UInt16") : @regExpr("^(0|[1-9]\d{0,4})$")
    ensures value >= 0 && value <= 65535

@define @atomic("UInt32") : @regExpr("^(0|[1-9]\d{0,9})$")
    ensures value >= 0 && value <= 4294967295

@define @atomic("UInt64") : @regExpr("^(0|[1-9]\d{0,19})$")
    ensures value >= 0 && value <= 18446744073709551615

# Signed Integer Types
@define @atomic("Int8")  : @regExpr("^-?\d{1,3}$")
    ensures value >= -128 && value <= 127

@define @atomic("Int16") : @regExpr("^-?\d{1,5}$")
    ensures value >= -32768 && value <= 32767

@define @atomic("Int32") : @regExpr("^-?\d{1,10}$")
    ensures value >= -2147483648 && value <= 2147483647

@define @atomic("Int64") : @regExpr("^-?\d{1,19}$")
    ensures value >= -9223372036854775808 && value <= 9223372036854775807

# Floating-Point Types
@define @atomic("Float32") : @regExpr("^-?\d+(\.\d+)?([eE][+-]?\d+)?$")
    ensures IEEE754_single_precision

@define @atomic("Float64") : @regExpr("^-?\d+(\.\d+)?([eE][+-]?\d+)?$")
    ensures IEEE754_double_precision

@define @atomic("Float") : @atomic("Float64")  # Alias for Float64

# Boolean Type
@define @atomic("Bool") : @regExpr("^(true|false)$")

# Character Types
@define @atomic("Char") : @regExpr("^('\\.'|'.')$")

# String Type
@define @atomic("String") : @regExpr("^\"([^\"\\]|\\.)*\"$")

# Byte Type
@define @atomic("Byte") : @atomic("UInt8")

# Size Types (platform-dependent)
@define @atomic("USize") : @atomic("UInt64")  # Unsigned pointer-sized integer
@define @atomic("ISize") : @atomic("Int64")   # Signed pointer-sized integer
```