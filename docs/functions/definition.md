# Function declarations
## Overview 
Functions are the reusable mathematical operations in an abstraction which can take inputs give outputs.
In HAPL there are two types of Functions; Lambda and Turing 

## Lambda

Lambda functions are comes from [Lambda Calculus](https://en.wikipedia.org/wiki/Lambda_calculus) and functional programming. All lambda functions are just one expression which can evaluate into a value. So they're good for comptime evaluation optimizations.

### Syntax
```hapl
abstraction LambdaFunc of lambda arg1 of T, arg2 of T -> ReturnType : expression 
```

### Examples:
#### Basic Argument Passing:
```hapl
# Single argument
abstraction square of lambda x of Int -> Int: x * x

# Usage with pipe
5 |> square  # Result: 25

# Multiple arguments
abstraction multiply of lambda a of Int, b of Int -> Int: a * b

# Usage with pipes
3 |> multiply <| 4  # Result: 12

# No arguments (constant function)
abstraction pi of lambda -> Float: 3.14159

# Usage
pi |> print  # No input needed
```
#### Higher-Order Functions
```hapl
# Function taking another function as argument
abstraction apply_twice of lambda f of (Int -> Int), x of Int -> Int:
    x |> f |> f

# Usage
abstraction increment of lambda n of Int -> Int: n + 1
5 |> increment |> apply_twice <| increment  # Result: 7

# Function returning another function (currying)
abstraction make_adder of lambda x of Int -> (Int -> Int):
    lambda y of Int -> Int: x + y

# Usage
abstraction add5 of (Int -> Int) which 5 |> make_adder
3 |> add5  # Result: 8
```

#### Working with Custom Types
```hapl
# Lambda with custom type arguments
abstraction distance of lambda p1 of Point, p2 of Point -> Float:
    ((p1.x - p2.x) |> pow <| 2) + ((p1.y - p2.y) |> pow <| 2) |> sqrt

# Usage
point1 |> distance <| point2

# Lambda with Result type
abstraction divide of lambda a of Int, b of Int -> @Result[Int, String]:
    if b == 0 then "division by zero" |>> @Err else (a / b) |>> @Ok

# Usage
10 |> divide <| 2   # Result: @Ok(5)
10 |> divide <| 0   # Result: @Err("division by zero")

# Lambda with Option type
abstraction safe_head of lambda arr of List[Int] -> @Option[Int]:
    if arr |> is_empty then @None else arr.head |>> @Some

# Usage
[1, 2, 3] |> safe_head  # Result: @Some(1)
[] |> safe_head          # Result: @None
```
#### Composition and Chaining
```hapl
# Chaining multiple lambda operations
abstraction process of lambda x of Int -> Int:
    x |> square |> increment |> double

# Usage
5 |> process  # Result: (5^2 + 1) * 2 = 52

# Using abstraction operators
abstraction convert_temp of lambda celsius of Float -> String:
    celsius 
    |>> Temperature           # Enhance: Float -> Temperature
    |-> normalize             # Preserve: Temperature -> Temperature
    |-> to_fahrenheit         # Preserve: Temperature -> Temperature
    |=> format                # Auto-convert: Temperature -> String

# Usage
25.0 |> convert_temp
```

#### Functions with Contracts (requires/ensures)
```hapl
# Function with input and output constraints
bind abstraction celsius_to_kelvin : Celsius -> Kelvin of
    requires lambda c: c >= MIN_CEL
    ensures  lambda k: k >= 0.0
    lambda c: c + 273.15

# Usage
abstraction temp_c of Celsius = 25.0
abstraction temp_k of Kelvin = temp_c |> celsius_to_kelvin  # Valid: 25.0 >= MIN_CEL

# Division with precondition
bind abstraction safe_divide : (Float, Float) -> Float of
    requires lambda (a, b): b != 0.0
    ensures  lambda result: result == a / b
    lambda (a, b): a / b

# Usage
10.0 |> safe_divide <| 2.0   # Valid: 2.0 != 0.0
10.0 |> safe_divide <| 0.0   # Compile error: violates requires constraint
```

## Turing (C like)

Classic Turing function are comes from [Turing State Machine](https://en.wikipedia.org/wiki/Turing_machine) which every entity is an instruction for manipulating the current state of machine. If you're coming from the C, Javascript, Rust and all kind of popular languages you would be familiar with that already. 

### Syntax

```hapl
abstraction MyFunc of function arg1 of T, arg2 of T -> ReturnType : 
| Statements
```
### Examples
#### Basic Multi-Statement Functions
```hapl
abstraction add of function a of UInt, b of UInt -> UInt : 
| const total of UInt which a + b 
| return total

# Usage
10 |> add <| 5  # Result: 15

abstraction factorial of function n of UInt -> UInt:
| var result of UInt which 1
| var i of UInt which n
| while i > 1:
    | result = i |> multiply <| result
    | i = i |> subtract <| 1
| return result

# Usage
5 |> factorial  # Result: 120
```
#### Functions with Early Returns
```hapl
abstraction find_index of function arr of List[Int], target of Int -> @Option[Int]:
| var i of UInt which 0
| while i < arr.length:
    | if arr[i] == target:
        | return i |>> @Some
    | i = i |> increment
| return @None

# Usage
[10, 20, 30] |> find_index <| 20  # Result: @Some(1)
```
#### Multiple Parameters and Local Variables
```hapl
abstraction calculate_area of function width of Float, height of Float, shape of String -> @Result[Float, String]:
| if width <= 0 or height <= 0:
    | return "Dimensions must be positive" |>> @Err
| const area of Float which match shape:
    "rectangle" -> width |> multiply <| height
    "triangle" -> (width |> multiply <| height) |> divide <| 2.0
    _ -> return "Unknown shape" |>> @Err
| return area |>> @Ok

# Usage
10.0 |> calculate_area <| 5.0 <| "rectangle"  # Result: @Ok(50.0)
```
#### Mutation and State Management

```hapl
abstraction bubble_sort of function arr of MutableList[Int] -> MutableList[Int]:
| const n of UInt which arr |> length
| var swapped of Bool which true
| while swapped:
    | bind swapped = false
    | var i of UInt which 0
    | while i < (n |> subtract <| 1):
        | if arr[i] > arr[i |> add <| 1]:
            | const temp of Int which arr[i]
            | bind arr[i] = arr[i |> add <| 1]
            | bind arr[i |> add <| 1] = temp
            | bind swapped = true
        | bind i = i |> increment
| return arr

# Usage
[64, 34, 25, 12] |> bubble_sort  # Result: [12, 25, 34, 64]
```