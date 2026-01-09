## Core Concepts

- Atomic: Cannot be broken down further. Smallest indivisible unit in a given context.
    
- Value / Data: The result of evaluating an expression; a concrete piece of data the program can use.
    
- Identifier: Names that refer to a value stored somewhere (variables, constants, functions)
    
- Literal: An atomic representation of a value written directly in code (e.g., 42, 'A', "hi").
    
- Expression: Anything in code that can be evaluated to produce a value.
    
- Compound Expression: An expression that is composed of multiple sub-expressions combined with operators or function calls.

    Note: All the Values are Expressions but Not all of Expressions are Values.
    
    ## Visualization
    

```
Expression
├── Literal (atomic) → already a Value
├── Identifier       → refers to a Value
├── Compound Expression → evaluates to a Value


```

<img src="/core-concepts-expresions.png" alt="core-concepts-expresions.png" width="712" height="421">

## Examples:

```c
true      // literal (bool)
310       // literal (int)
"String!" // literal (string)
2 + 2     // (Expression/Binary, Accumilation) (int, int)
int a = 42;
a        // identifier
    
2 + 2       // expression (binary) → evaluates to 4
a * 3       // expression (binary, uses identifier) → evaluates to 126 if a=42
true && false // expression (logical) → evaluates to false
```

- Definition: Giving a meaninful representation (or name) to an Expression.
```c
define x: int = 42;
```
In this example, we are defining a variable named x, whose value is the expression representing the literal 42 of type int.
Table: 

Component	Role / Description
define	Keyword – used to introduce a new definition.
x	Identifier – the name of the variable being defined.
:	Type annotation separator – associates the identifier with its type.
int	Type – specifies the type of the variable.
=	Assignment operator – assigns the value of the expression to the variable.
42	Expression → Literal – a literal value of type int.
;	Statement terminator – marks the end of the definition.