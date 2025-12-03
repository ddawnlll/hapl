# Type Inference

## Overview

HAPL features automatic type inference that deduces types from context, eliminating the need for verbose type annotations while maintaining complete type safety. The compiler analyzes your code and figures out the types of variables, functions, and expressions automatically.

You can write concise code without type annotations, and the compiler will infer the most general type possible. When needed, you can provide partial or complete type hints to guide inference or document intent.

## Reference
The `abstraction` keyword is a compiler built-in keyword defined in the type system. See [Type Definitions Reference](/reference/types.md) for complete type system documentation.

## Syntax

### Basic Inference
```hapl
# Infer everything
abstraction name which expression

# Provide a type hint
abstraction name of Type which expression

# Use type holes for partial inference
abstraction name of Container[_] which expression
```

### Generic Functions
```hapl
# Infer generic parameters
abstraction func of lambda x of T, y of T -> T: expression

# Constrain type parameters
abstraction func of lambda x of T, y of T -> T: expression
# When used, compiler infers: forall T <: Constraint. ...
```

## Examples

### Simple Values

The compiler infers types from literal values:
```hapl
abstraction count which 42
# Inferred type: Int

abstraction temperature which 98.6
# Inferred type: Float

abstraction message which "Hello, World!"
# Inferred type: String

abstraction is_valid which true
# Inferred type: Bool
```

### Functions

Function types are inferred from usage:
```hapl
# Simple function
abstraction double of lambda x of T -> T: x * 2
# Inferred type: forall T <: Numeric. (T -> T)

# Multiple parameters
abstraction add of lambda a of T, b of T -> T: a + b
# Inferred type: forall T <: Numeric. (T, T) -> T

# With conditional logic
abstraction max of lambda a of T, b of T -> T:
    if a > b then a else b
# Inferred type: forall T <: Ordered. (T, T) -> T
```

### Collections

Container types are inferred from elements:
```hapl
# List of integers
abstraction numbers which [1, 2, 3, 4, 5]
# Inferred type: List[Int]

# List of strings
abstraction names which ["Alice", "Bob", "Charlie"]
# Inferred type: List[String]

# Empty list needs a hint
abstraction empty of List[_] which []
# Inferred type: List[T] forall T
```

### Records

Record types are inferred from fields:
```hapl
abstraction point which
    | x: 10.0
    | y: 20.0
# Inferred type: { x: Float, y: Float }

abstraction person which
    | name: "Alice"
    | age: 30
    | email: "alice@example.com"
# Inferred type: { name: String, age: Int, email: String }
```

### Function Composition

Higher-order functions infer complex types:
```hapl
abstraction compose of lambda f of (U -> V), g of (T -> U), x of T -> V: x |> g |> f
# Inferred type: forall T, U, V. ((U -> V), (T -> U), T) -> V

abstraction add_one of lambda x of T -> T: x + 1
abstraction double of lambda x of T -> T: x * 2

abstraction add_then_double which double |> compose <| add_one
# Inferred type: forall T <: Numeric. (T -> T)

abstraction result which 5 |> add_then_double
# result = 12, type: Int
```

### List Operations

Generic list functions with inferred types:
```hapl
abstraction map of lambda f of (T -> U), lst of List[T] -> List[U]:
    match lst with
    | [] -> []
    | head :: tail -> head |> f :: (tail |> map <| f)
# Inferred type: forall T, U. ((T -> U), List[T]) -> List[U]

abstraction filter of lambda pred of (T -> Bool), lst of List[T] -> List[T]:
    match lst with
    | [] -> []
    | head :: tail ->
        if head |> pred 
        then head :: (tail |> filter <| pred)
        else tail |> filter <| pred
# Inferred type: forall T. ((T -> Bool), List[T]) -> List[T]

abstraction squares which [1, 2, 3, 4] |> map <| (lambda x of Int -> Int: x * x)
# Inferred type: List[Int]
# Value: [1, 4, 9, 16]

abstraction evens which [1, 2, 3, 4, 5, 6] |> filter <| (lambda x of Int -> Bool: x % 2 == 0)
# Inferred type: List[Int]
# Value: [2, 4, 6]
```

### Custom Types with Inference

Type inference works with custom abstractions:
```hapl
abstraction Celsius of Float which val
    ensures val >= -273.15

abstraction Fahrenheit of Float which val
    ensures val >= -459.67

# Function works with any numeric type
abstraction add_ten of lambda temp of T -> T: temp + 10.0

abstraction temp1 of Celsius = 20.0 |>> Celsius
abstraction result1 which temp1 |> add_ten
# Inferred type: Celsius (preserves abstraction)

abstraction temp2 of Fahrenheit = 68.0 |>> Fahrenheit
abstraction result2 which temp2 |> add_ten
# Inferred type: Fahrenheit (preserves abstraction)
```

### Working with Options

Option types infer from context:
```hapl
abstraction find of lambda pred of (T -> Bool), lst of List[T] -> Option[T]:
    match lst with
    | [] -> None
    | head :: tail ->
        if head |> pred 
        then Some(head)
        else tail |> find <| pred
# Inferred type: forall T. ((T -> Bool), List[T]) -> Option[T]

abstraction found which [5, 15, 8, 20] |> find <| (lambda x of Int -> Bool: x > 10)
# Inferred type: Option[Int]
# Value: Some(15)

abstraction not_found which [1, 2, 3] |> find <| (lambda x of Int -> Bool: x > 100)
# Inferred type: Option[Int]
# Value: None
```

### Database Example

Inference with interfaces:
```hapl
abstraction DB of interface which
    | write_log: (Log -> Result[Unit, DbError])
    | get_unique_ips: (Unit -> Result[List[String], DbError])

abstraction process_db of lambda db of DB -> Result[Int, DbError]:
    match unit |> db.get_unique_ips with
    | Ok(ips) -> ips |> len |> Ok
    | Err(e) -> Err(e)
# Inferred type: forall DB. (DB -> Result[Int, DbError])
# where DB must have get_unique_ips method

abstraction SqliteDB of type which
    | connection: SqliteConnection
    | write_log: function(log) which sqlite_insert(connection, log)
    | get_unique_ips: function(unit) which 
        sqlite_query(connection, "SELECT DISTINCT ip FROM logs")

abstraction my_db which "blog.db" |> init |> SqliteDB
# Inferred type: SqliteDB
# Verified: SqliteDB satisfies DB interface

abstraction ip_count which my_db |> process_db
# Inferred type: Result[Int, DbError]
```

### Partial Type Hints

Guide inference with partial information:
```hapl
# Infer element type, specify container
abstraction values of List[_] which [1, 2, 3]
# Inferred type: List[Int]

# Infer error type, specify success type
abstraction result of Result[String, _] which Ok("success")
# Inferred type: Result[String, T] forall T

# Infer inner types, specify structure
abstraction data of { x: _, y: _ } which
    | x: 10
    | y: 20
# Inferred type: { x: Int, y: Int }
```

### Complex Inference

Combining multiple features:
```hapl
abstraction process of lambda items of List[T] -> T:
    items
    |> filter <| (lambda x of T -> Bool: x > 0)
    |> map <| (lambda x of T -> T: x * 2)
    |> (fold <| (lambda acc of T, x of T -> T: acc + x) <| 0)
# Inferred type: forall T <: Numeric & Ordered. (List[T] -> T)

abstraction numbers which [1, -2, 3, -4, 5]
abstraction result which numbers |> process
# result = 18, type: Int
# Process: [1, 3, 5] -> [2, 6, 10] -> 18

abstraction Kelvin of Float which val
    ensures val >= 0.0

abstraction temps which [273.15, 300.0, 250.0] |>> List[Kelvin]
abstraction total which temps |> process
# total = 1646.3, type: Kelvin (abstraction preserved!)
```

## Compiler Guarantees

The type inference system provides these guarantees:

**Most General Types**: Every expression receives the most general (principal) type possible. All other valid types are specializations of this type.

**Type Safety**: If inference succeeds, your program is guaranteed to be type-safe. No runtime type errors will occur.

**Termination**: Type inference always completes in finite time, either producing a type or reporting an error.

**Completeness**: If your code has a valid type, inference will find it. You'll never need to add annotations to make valid code compile.

**Abstraction Preservation**: Custom types and their semantic meaning are preserved through inference. Operations on `Celsius` produce `Celsius`, not raw `Float`.

**No Ambiguity**: Inference produces a unique type. You won't encounter situations where multiple equally valid types exist.

**Constraint Verification**: All type constraints (like `val >= -273.15`) are verified at compile time when types are inferred.