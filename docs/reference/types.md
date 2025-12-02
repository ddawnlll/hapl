# Type Definitions Reference

## Atomic Types

Atomic types are defined using regular expressions that specify their literal syntax.

### Syntax
```hapl
@define @atomic("TypeName") : @regExpr("pattern")
```

### Built-in Atomic Type Definitions
```hapl
# Integer numbers
@define @atomic("Int") : @regExpr("^-?\d+$")

# Boolean values
@define @atomic("Bool") : @regExpr("^(true|false)$")

# Single characters
@define @atomic("Char") : @regExpr("^('\\.'|'.')$")

# Floating-point numbers
@define @atomic("Float") : @regExpr("^-?\d+(\.\d+)?([eE][+-]?\d+)?$")

# String literals
@define @atomic("String") : @regExpr("^\"([^\"\\]|\\.)*\"$")
```

### Validation Rules
```hapl
ensures forall value: String, type: @atomic.
    matches(value, type.pattern) implies valid(value, type)
```

## MetaType Definition

### Complete Structure
```hapl
abstraction MetaType of Type which 
    | kind: Kind
    | properties: Set[Property]
    | constraints: Set[Constraint]
    
    ensures kind is valid_kind
    ensures forall c in constraints. satisfiable(c)
```

**Fields**:
- `kind`: The type's kind in the kind hierarchy
- `properties`: Set of properties the type possesses (e.g., Numeric, Ordered, Equatable)
- `constraints`: Set of constraints that values of this type must satisfy

### MetaType Operations
```hapl
# Query type properties
typeof : forall T. T -> MetaType
    abstracts "Type Reflection"

kind_of : MetaType -> Kind
    abstracts "Kind Extraction"

constraints_of : MetaType -> Set[Constraint]
    abstracts "Constraint Extraction"

satisfies : forall T. (T, Constraint) -> Bool
    abstracts "Constraint Satisfaction Check"
```

## Kind Hierarchy

### Complete Definition
```hapl
abstraction Kind of MetaType which 
    | Star: Type                    # * - types of values
    | Arrow: (Kind, Kind) -> Kind   # * -> * - type constructors
    
    ensures proper_kind
```

### Kind Rules
```hapl
# Star kinds
ensures forall T: Type. 
    (has_values(T)) implies kind(T) == Star

# Arrow kinds
ensures forall F: TypeConstructor, arity: Int.
    kind(F) == fold_arrow(Star, arity)

# Kind application
ensures forall F: (* -> *), T: *.
    kind(F[T]) == Star
```

### Kind Inference
```hapl
infer_kind : Type -> Kind
    ensures forall T: @atomic. infer_kind(T) == Star
    ensures forall F: Container, T: *.
        infer_kind(F[T]) == Star
    ensures forall F: Container.
        infer_kind(F) == Arrow(Star, Star)
```

## Numeric Abstraction

### Complete Definition
```hapl
abstraction Numeric of MetaType which 
    | base_types: Set[@atomic] = {@atomic("Int"), @atomic("Float")}
    | operations: Set[ArithmeticOperator] = {+, -, *, /, %, **}
    | properties: Set[Property] = {Ordered, Equatable, Additive, Multiplicative}
    
    ensures closed_under_operations
    ensures preserves_abstractions
```

**Properties**:
- `base_types`: The atomic types that form the numeric foundation
- `operations`: Set of arithmetic operators defined for numeric types
- `properties`: Mathematical properties (ordering, equality, etc.)

### Numeric Type Constraints
```hapl
ensures forall T <: Numeric, op in operations.
    typeof(T op T) == T

ensures forall T <: Numeric.
    has_zero_element(T) && has_one_element(T)

ensures forall T <: Numeric, a: T, b: T, c: T.
    associative(+, T) && commutative(+, T) &&
    associative(*, T) && commutative(*, T)
```

## Operator Type Definitions

### BinaryOperator
```hapl
abstraction BinaryOperator of MetaType which 
    | arity: Int = 2
    | signature: forall T. (T, T) -> T
    | associativity: Associativity
    | commutativity: Bool
    | identity: Option[T]
    
    ensures arity == 2
```

**Fields**:
- `arity`: Number of operands (always 2)
- `signature`: Type signature of the operator
- `associativity`: `Left`, `Right`, or `None`
- `commutativity`: Whether `a op b == b op a`
- `identity`: Optional identity element (e.g., 0 for +, 1 for *)

### Associativity
```hapl
abstraction Associativity of type which
    | Left      # (a op b) op c
    | Right     # a op (b op c)
    | None      # Cannot chain without parentheses
```

### ArithmeticOperator
```hapl
abstraction ArithmeticOperator of BinaryOperator which 
    | domain: Numeric
    | codomain: Numeric
    | preserves_type: Bool = true
    
    ensures forall A <: Numeric. 
        preserves_abstraction(A)
    
    ensures forall a: A, b: A.
        typeof(a op b) == A
```

## Operator Binding Specifications

### Addition
```hapl
bind @Op("+") : forall A <: Numeric. (A, A) -> A
    of ArithmeticOperator which
        | associativity: Left
        | commutativity: true
        | identity: Some(zero(A))
        
    ensures preserves_abstraction(A)
    ensures commutative
    ensures associative
    ensures forall a: A. a + zero(A) == a
```

### Subtraction
```hapl
bind @Op("-") : forall A <: Numeric. (A, A) -> A
    of ArithmeticOperator which
        | associativity: Left
        | commutativity: false
        
    ensures preserves_abstraction(A)
    ensures forall a: A. a - zero(A) == a
```

### Multiplication
```hapl
bind @Op("*") : forall A <: Numeric. (A, A) -> A
    of ArithmeticOperator which
        | associativity: Left
        | commutativity: true
        | identity: Some(one(A))
        
    ensures preserves_abstraction(A)
    ensures commutative
    ensures associative
    ensures forall a: A. a * one(A) == a
```

### Division
```hapl
bind @Op("/") : forall A <: Numeric. (A, A) -> A
    of ArithmeticOperator which
        | associativity: Left
        | commutativity: false
        
    requires second_operand != zero(A)
    ensures preserves_abstraction(A)
    ensures forall a: A. a / one(A) == a
```

### Modulo
```hapl
bind @Op("%") : forall A <: Numeric. (A, A) -> A
    of ArithmeticOperator which
        | associativity: None
        | commutativity: false
        
    requires second_operand != zero(A)
    ensures preserves_abstraction(A)
    ensures forall a: A, b: A. (a % b) < b
```

### Exponentiation
```hapl
bind @Op("**") : forall A <: Numeric. (A, A) -> A
    of ArithmeticOperator which
        | associativity: Right
        | commutativity: false
        | identity: Some(one(A))
        
    ensures preserves_abstraction(A)
    ensures forall a: A. a ** zero(A) == one(A)
    ensures forall a: A. a ** one(A) == a
```

## Custom Operator Bindings

### Complex Number Addition
```hapl
bind @Op("+") : (Complex, Complex) -> Complex
    of lambda a, b:
        Complex which
            | real: a.real + b.real
            | imag: a.imag + b.imag
    
    ensures commutative
    ensures associative
    ensures identity == Complex | real: 0.0 | imag: 0.0
```

### Complex Number Multiplication
```hapl
bind @Op("*") : (Complex, Complex) -> Complex
    of lambda a, b:
        Complex which
            | real: (a.real * b.real) - (a.imag * b.imag)
            | imag: (a.real * b.imag) + (a.imag * b.real)
    
    ensures commutative
    ensures associative
    ensures identity == Complex | real: 1.0 | imag: 0.0
```

### Vector Addition
```hapl
bind @Op("+") : (Vector, Vector) -> Vector
    of lambda a, b:
        Vector which
            | x: a.x + b.x
            | y: a.y + b.y
            | z: a.z + b.z
    
    ensures commutative
    ensures associative
    ensures identity == Vector | x: 0.0 | y: 0.0 | z: 0.0
```

### Vector Scalar Multiplication
```hapl
bind @Op("*") : (Vector, Float) -> Vector
    of lambda v, s:
        Vector which
            | x: v.x * s
            | y: v.y * s
            | z: v.z * s
    
    ensures forall v: Vector. v * 1.0 == v
    ensures forall v: Vector. v * 0.0 == zero_vector
```

### Vector Dot Product
```hapl
bind @Op("*") : (Vector, Vector) -> Float
    of lambda a, b:
        (a.x * b.x) + (a.y * b.y) + (a.z * b.z)
    
    ensures commutative
    ensures forall v: Vector. v * v >= 0.0
```

## Compiler Guarantees

### Type Safety
```hapl
ensures forall op: BinaryOperator, a: A, b: B.
    typeof(a op b) is well_defined implies A == B
```

### Abstraction Preservation
```hapl
ensures forall op: ArithmeticOperator, a: A <: Numeric, b: A.
    typeof(a op b) == A
```

### Constraint Propagation
```hapl
ensures forall constraint C on A, op: (A, A) -> A, a: A, b: A.
    satisfies(a, C) && satisfies(b, C) && 
    preserves_constraint(op, C) implies 
    satisfies(a op b, C)
```

### Kind Correctness
```hapl
ensures forall T: MetaType.
    kind(T) in {Star} ∪ {Arrow(K1, K2) | K1, K2 are valid kinds}
```

### Operator Consistency
```hapl
ensures forall op: @Op(symbol).
    declared(commutativity(op)) implies 
        forall a, b. (a op b) == (b op a) verified_or_warning

ensures forall op: @Op(symbol).
    declared(associativity(op)) implies 
        forall a, b, c. ((a op b) op c) == (a op (b op c)) verified_or_warning
```

### Identity Element Verification
```hapl
ensures forall op: BinaryOperator, id: identity(op).
    forall a: domain(op). (a op id) == a && (id op a) == a
```

## Type System Properties

### Soundness
```hapl
ensures forall program P.
    well_typed(P) implies not_stuck(P)
```

A well-typed program never gets stuck during evaluation.

### Progress
```hapl
ensures forall expr E: well_typed.
    is_value(E) || exists E'. can_step(E, E')
```

A well-typed expression is either a value or can take a step.

### Preservation
```hapl
ensures forall expr E, E': Type.
    (typeof(E) == T) && step(E, E') implies typeof(E') == T
```

Type is preserved through evaluation steps.

## Summary Table

| Concept | Definition | Properties |
|---------|------------|------------|
| `@atomic` | Primitive type defined by regex | Validated at parse time |
| `MetaType` | Type descriptor | Has kind, properties, constraints |
| `Kind` | Type of types | Star or Arrow |
| `Numeric` | Numeric type class | Closed under arithmetic |
| `BinaryOperator` | Two-argument operator | Has associativity, commutativity |
| `ArithmeticOperator` | Numeric operation | Preserves abstractions |


# Type Inference

## Overview

HAPL features a powerful type inference system that automatically deduces types from context, reducing the need for explicit type annotations while maintaining complete type safety. The inference engine uses bidirectional type checking, constraint solving, and unification to reconstruct types for expressions, functions, and abstractions.

Type inference works seamlessly with HAPL's abstraction system, preserving semantic meaning while minimizing syntactic overhead. The compiler guarantees that inferred types are always the most general (principal) types possible.

## Syntax

### Implicit Type Inference
```hapl
# Let the compiler infer the type
abstraction name which expression

# Partially specified types
abstraction name of PartialType which expression

# Explicit type annotation (no inference needed)
abstraction name of CompleteType which expression
```

### Type Variables
```hapl
# Generic type variables
forall T. signature

# Constrained type variables
forall T <: Constraint. signature

# Multiple type variables
forall T, U, V. signature
```

### Type Holes
```hapl
# Use _ to request inference for specific positions
abstraction name of _[Int] which expression
abstraction name of Result[_, DbError] which expression
```

## Inference Rules

### Literal Inference
The type of a literal is determined by its syntactic form:
```hapl
# Integer literals
abstraction x which 42
# Inferred: x of Int

# Float literals
abstraction y which 3.14
# Inferred: y of Float

# Boolean literals
abstraction flag which true
# Inferred: flag of Bool

# String literals
abstraction message which "hello"
# Inferred: message of String

# Character literals
abstraction initial which 'A'
# Inferred: initial of Char
```

### Function Inference
Function types are inferred from parameter usage and return expressions:
```hapl
# Simple function
abstraction double which lambda x: x * 2
# Inferred: double of forall T <: Numeric. (T -> T)

# Multiple parameters
abstraction add which lambda a, b: a + b
# Inferred: add of forall T <: Numeric. (T, T) -> T

# With return type hint
abstraction divide which lambda a, b -> Float: a / b
# Inferred: divide of (Float, Float) -> Float
```

### Record Inference
Record types are inferred from field definitions:
```hapl
# Simple record
abstraction point which
    | x: 1.0
    | y: 2.0
# Inferred: point of { x: Float, y: Float }

# Nested records
abstraction person which
    | name: "Alice"
    | age: 30
    | address: 
        | street: "Main St"
        | city: "NYC"
# Inferred: person of { 
#     name: String, 
#     age: Int, 
#     address: { street: String, city: String } 
# }
```

### Container Inference
Container types are inferred from element types:
```hapl
# List inference
abstraction numbers which [1, 2, 3, 4, 5]
# Inferred: numbers of List[Int]

# Empty list requires hint
abstraction empty of List[_] which []
# Inferred: empty of List[T] forall T

# Option inference
abstraction maybe_value which Some(42)
# Inferred: maybe_value of Option[Int]

# Result inference
abstraction result which Ok("success")
# Inferred: result of Result[String, _]
```

### Operation Inference
Types are inferred through operator constraints:
```hapl
# Arithmetic operations
abstraction compute which lambda x: (x + 10) * 2
# Inferred: compute of forall T <: Numeric. (T -> T)

# Comparison operations
abstraction is_adult which lambda age: age >= 18
# Inferred: is_adult of (Int -> Bool)

# Mixed operations
abstraction process which lambda x, y: 
    if x > y then x * 2 else y + 1
# Inferred: process of forall T <: Numeric & Ordered. (T, T) -> T
```

## Bidirectional Type Checking

### Inference Mode
The compiler infers types bottom-up from expressions:
```hapl
abstraction result which 
    let x = 5 in
    let y = 10 in
    x + y
# Inference: x: Int, y: Int, result: Int
```

### Checking Mode
The compiler checks expressions against expected types top-down:
```hapl
abstraction process of (Int -> String) which
    lambda x: 
        if x > 0 
        then "positive"
        else "non-positive"
# Checking: return type must be String
```

### Mode Switching
The system switches between modes at annotations:
```hapl
abstraction complex_calc which
    let x of Float = 3.14 in  # Switch to checking mode
    let y = x * 2 in          # Resume inference mode
    y + 1.0
# x: Float (checked), y: Float (inferred), result: Float (inferred)
```

## Constraint Solving

### Unification
The inference engine solves type equations through unification:
```hapl
# Unifying function application
abstraction apply which lambda f, x: f(x)
# Generate constraints:
#   f: T1 -> T2
#   x: T1
#   result: T2
# Inferred: apply of forall T1, T2. ((T1 -> T2), T1) -> T2
```

### Constraint Propagation
Constraints propagate through expressions:
```hapl
abstraction Temperature of Float which val
    ensures val >= -273.15

abstraction average which lambda temps:
    (temps[0] + temps[1]) / 2.0
# Constraint: temps must be a container of addable, divisible elements
# If called with List[Temperature], result is Temperature
```

### Subtyping Constraints
Inference respects subtype relationships:
```hapl
abstraction Celsius of Float which val
    ensures val >= -273.15

abstraction Fahrenheit of Float which val
    ensures val >= -459.67

abstraction process which lambda temp:
    temp + 10.0
# Inferred: forall T <: Float. (T -> T)
# Works with Celsius, Fahrenheit, or plain Float
```

## Polymorphic Inference

### Let-Polymorphism
Functions bound with `abstraction` are generalized:
```hapl
abstraction identity which lambda x: x
# Inferred: identity of forall T. (T -> T)

abstraction num_id which identity(42)
# Uses: identity[Int]

abstraction str_id which identity("hello")
# Uses: identity[String]
```

### Rank-1 Polymorphism
Type variables cannot be instantiated with polymorphic types:
```hapl
# Valid: monomorphic instantiation
abstraction apply_twice which lambda f, x: f(f(x))
# Inferred: forall T. ((T -> T), T) -> T

# Invalid: would require rank-2 types
# abstraction apply_to_both which lambda f: (f(42), f("hello"))
# Error: Cannot unify Int and String for f's parameter
```

### Type Variable Scope
Type variables are scoped to their binding:
```hapl
abstraction outer which lambda x:
    let inner = lambda y: (x, y) in
    inner(10)
# Inferred: outer of forall T. (T -> (T, Int))
# x: T (outer scope)
# y: Int (inner scope, monomorphic)
```

## Interface Inference

### Structural Typing
Interfaces are inferred from usage:
```hapl
abstraction process_db which lambda db:
    db.write_log(log_entry) |> 
    db.get_unique_ips()

# Inferred: process_db of forall DB. (DB -> Result[List[String], DbError])
# where DB must have:
#   - write_log: (Log -> Result[Unit, DbError])
#   - get_unique_ips: (Unit -> Result[List[String], DbError])
```

### Existential Types
Existential types hide implementation details:
```hapl
abstraction create_db which lambda kind, path:
    match kind with
    | "sqlite" -> pack(SqliteDB |> init(path))
    | "mongodb" -> pack(MongoDB |> init(path))

# Inferred: create_db of (String, String) -> exists DB. DB
# where DB abstracts { write_log, get_unique_ips, ... }
```

### Abstract Type Members
Abstract types are inferred from interfaces:
```hapl
abstraction Collection of interface which
    | Elem: type
    | add: (Elem -> Unit)
    | get: (Int -> Option[Elem])

abstraction process which lambda coll, item:
    coll.add(item)

# Inferred: process of forall C <: Collection. (C, C.Elem) -> Unit
```

## Examples

### Basic Inference
```hapl
# Simple arithmetic
abstraction calculate which
    let a = 5 in
    let b = 10 in
    let sum = a + b in
    let product = a * b in
    (sum, product)
# Inferred: calculate of (Int, Int)
```

### Function Composition
```hapl
abstraction compose which lambda f, g, x: f(g(x))
# Inferred: compose of forall T, U, V. ((U -> V), (T -> U), T) -> V

abstraction add_one which lambda x: x + 1
abstraction double which lambda x: x * 2

abstraction add_then_double which compose(double, add_one)
# Inferred: add_then_double of forall T <: Numeric. (T -> T)
```

### List Processing
```hapl
abstraction map which lambda f, lst:
    match lst with
    | [] -> []
    | head :: tail -> f(head) :: map(f, tail)
# Inferred: map of forall T, U. ((T -> U), List[T]) -> List[U]

abstraction lengths which map(lambda s: len(s), ["a", "bb", "ccc"])
# Inferred: lengths of List[Int]
```

### Database Operations
```hapl
abstraction DB of interface which
    | write_log: (Log -> Result[Unit, DbError])
    | get_unique_ips: (Unit -> Result[List[String], DbError])

abstraction SqliteDB of type which
    | connection: SqliteConnection
    | write_log: function(log) which 
        sqlite_insert(connection, log)
    | get_unique_ips: function(unit) which
        sqlite_query(connection, "SELECT DISTINCT ip FROM logs")

# Type inference verifies SqliteDB implements DB interface
abstraction db which SqliteDB |> init("blog.db")
# Inferred: db of SqliteDB
# Verified: SqliteDB <: DB
```

### Polymorphic Data Structures
```hapl
abstraction Tree of type which T:
    | Leaf
    | Node of { value: T, left: Tree[T], right: Tree[T] }

abstraction tree_map which lambda f, tree:
    match tree with
    | Leaf -> Leaf
    | Node(v, l, r) -> Node(f(v), tree_map(f, l), tree_map(f, r))
# Inferred: tree_map of forall T, U. ((T -> U), Tree[T]) -> Tree[U]
```

### Type Class Constraints
```hapl
abstraction sum_list which lambda lst:
    match lst with
    | [] -> 0
    | head :: tail -> head + sum_list(tail)
# Inferred: sum_list of forall T <: Numeric. (List[T] -> T)
# Note: Result type is T, not Int, preserving abstraction

abstraction total_temp which sum_list([20.0, 25.0, 22.0] |>> List[Celsius])
# Inferred: total_temp of Celsius
```

### Complex Inference
```hapl
abstraction process_results which lambda results:
    results
    |> filter(lambda r: match r with | Ok(_) -> true | Err(_) -> false)
    |> map(lambda r: match r with | Ok(v) -> v | Err(_) -> unreachable)
    |> fold(lambda acc, x: acc + x, 0)

# Inferred: process_results of forall T <: Numeric. 
#   (List[Result[T, _]] -> T)
```

## Compiler Guarantees

### Principal Types
```hapl
ensures forall expression E.
    has_principal_type(E) implies
    forall valid_type T. infers(E, T) implies 
        T is_instance_of principal_type(E)
```

Every expression has a most general type from which all valid types can be derived.

### Type Soundness
```hapl
ensures forall expression E, type T.
    infers(E, T) implies
    (typeof(eval(E)) <: T || raises_error(eval(E)))
```

Inferred types are sound: evaluation produces a value of the inferred type or raises a type error.

### Decidability
```hapl
ensures forall expression E.
    terminates(type_inference(E)) &&
    (returns(type(E)) || returns(type_error(E)))
```

Type inference always terminates with either a type or a type error.

### Completeness
```hapl
ensures forall expression E.
    exists valid_type T for E implies
    infers(E, T) succeeds
```

If an expression has a valid type, inference will find it.

### Constraint Satisfaction
```hapl
ensures forall expression E, constraint C.
    infers(E, T) && has_constraint(T, C) implies
    satisfies(E, C) verified_at_compile_time
```

All constraints on inferred types are verified during compilation.

### Abstraction Preservation
```hapl
ensures forall abstraction A with type T, operation op.
    infers(op(A), U) implies
    preserves_semantic_meaning(T, U)
```

Type inference preserves the semantic abstractions of custom types.

### Unification Soundness
```hapl
ensures forall type_variables T1, T2.
    unify(T1, T2) succeeds implies
    exists substitution S such that
        apply(S, T1) == apply(S, T2)
```

Unification produces valid substitutions that make types equal.

### No Ambiguity
```hapl
ensures forall expression E.
    infers(E, T) implies
    unique_principal_type(E, T)
```

Type inference produces unambiguous results.

### Interface Compliance
```hapl
ensures forall implementation I, interface F.
    infers(I, T) && claims(I abstracts F) implies
    verify(T satisfies F) at_compile_time
```

Inferred types of implementations are checked against declared interfaces.

### Existential Soundness
```hapl
ensures forall existential type exists T. E.
    infers(E, U) implies
    forall usage of E. cannot_access(T) outside_scope
```

Existentially quantified types remain hidden outside their scope.

## Summary

| Concept | Purpose | Example |
|---------|---------|---------|
| Implicit Inference | Deduce types automatically | `abstraction x which 42` |
| Type Variables | Generic polymorphism | `forall T. (T -> T)` |
| Bidirectional Checking | Infer and check modes | Inference ↔ Checking at annotations |
| Unification | Solve type equations | `T1 -> T2` unifies with `Int -> Bool` |
| Let-Polymorphism | Generalize bindings | `identity: forall T. (T -> T)` |
| Constraint Solving | Handle type classes | `forall T <: Numeric. (T -> T)` |
| Structural Typing | Infer interfaces | Required methods from usage |
| Principal Types | Most general types | Unique best type for each expression |