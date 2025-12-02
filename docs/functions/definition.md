# Function declarations
Functions are the reusable mathematical operations in an abstraction which can take inputs give outputs.
In HAPL there are two types of Functions; Lambda and Turing 

## Lambda

Lambda functions are comes from [Lambda Calculus](https://en.wikipedia.org/wiki/Lambda_calculus) and functional programming. All lambda functions are just one expression which can evaluate into a value. So they're good for comptime evaluation optimizations.

### Syntax
```hapl
abstraction LambdaFunc of lambda arg1 of T, arg2 of T -> ReturnType : expression 
```

### Example:
```
abstraction add of lambda a of UInt, b of Uint -> Uint: a+b  
abstraction user_create of lambda u of User:
| u.name = "John"
| u.age = 20 
```

## Turing (C like)

Classic Turing function are comes from [Turing State Machine](https://en.wikipedia.org/wiki/Turing_machine) which every entity is an instruction for manipulating the current state of machine. If you're coming from the C, Javascript, Rust and all kind of popular languages you would be familiar with that already. 

### Syntax

```hapl
abstraction MyFunc of function arg1 of T, arg2 of T -> ReturnType : 
| Statements
```
### Example

```

abstraction add of function arg1 of UInt, arg2 of UInt -> UInt : 
| const total of Uint which a + b 
| return total
```
