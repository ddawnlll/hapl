# Comments and Literals

## Comments 

HAPL supports 3 types of comments. Normal comments are ignored, but doc comments and top-level doc comments are used by the compiler to generate the package documentation. 

```hapl
# This is a oneline comment 
### 
This is a 
multiline
comment
###

#d#
add(x: Int, y: Int)

This is a documentation comment which is going to be used in compiler doc generation!
Adds two numbers.

Parameters:
    x (Int): first number
    y (Int): second number

Returns:
    Int: the sum.
#d#
```

## Literals

```hapl
# String
abstraction my_str of String which "This is a string!"

# Char
abstraction my_char of Char which 'A'

# Multiline String
abstraction multiline of String `this is a
multiline
raw
string`

# Bool
abstraction is_true of Bool which true
abstraction is_false of Bool which false

# Int
abstraction my_int of Int which 42

# Float 
abstraction my_float of Float which 3.14
```