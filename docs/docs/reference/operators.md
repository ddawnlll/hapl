# Logical Operators

## Overview

Logical operators in HAPL perform boolean operations on abstractions that evaluate to truth values. These operators allow you to combine conditions, negate boolean values, and build complex logical expressions while maintaining semantic clarity and type safety.

HAPL's logical operators work with any abstraction that can be evaluated as a boolean value, and the compiler ensures that logical operations preserve the semantic meaning of the abstractions involved.

## Syntax

### Basic Logical Operators
```hapl
!a          # Logical NOT (negation)
a && b      # Logical AND (conjunction)
a || b      # Logical OR (disjunction)
```

### Short-Circuit Evaluation

All logical operators use short-circuit evaluation:
- `&&` stops evaluating if the left side is `false`
- `||` stops evaluating if the left side is `true`

## Examples

### Basic Boolean Logic
```hapl
abstraction is_adult of Bool = true
abstraction has_license of Bool = true
abstraction is_available of Bool = false

# Logical AND
is_adult && has_license  # true

# Logical OR
is_available || has_license  # true

# Logical NOT
!is_available  # true
```

### Combining Comparisons
```hapl
abstraction age of Int = 25
abstraction income of USD = 50000.0

# Complex condition
abstraction eligible of Bool which 
    age >= 18 && income > (30000.0 |>> USD)

# Multiple conditions
abstraction can_proceed of Bool which
    (age >= 18 && age <= 65) || has_special_permission
```

### Temperature Range Check
```hapl
abstraction temp of Celsius = 22.0
abstraction min_temp of Celsius = 18.0
abstraction max_temp of Celsius = 26.0

# Check if temperature is in range
abstraction in_range of Bool which
    temp >= min_temp && temp <= max_temp
```

### Pattern Matching with Logic
```hapl
bind abstraction "check_access" : User -> Bool which
    lambda user:
        match user which
        | u when u.is_admin || u.is_moderator => true
        | u when u.is_verified && !u.is_banned => true
        | _ => false
```

### Nested Logic
```hapl
abstraction has_permission of Bool which
    (is_owner || is_admin) && 
    !is_suspended && 
    (email_verified || phone_verified)
```

### Truthiness with Custom Types
```hapl
abstraction status of Status = Active

# Custom types can define boolean conversion
abstraction is_active of Bool which
    status == Active || status == Pending

abstraction can_edit of Bool which
    is_active && !is_locked
```

### Short-Circuit Behavior
```hapl
# The second condition is not evaluated if first is false
abstraction safe_check of Bool which
    user != null && user.has_permission()

# The second condition is not evaluated if first is true
abstraction skip_check of Bool which
    is_admin || expensive_validation()
```

## Compiler Guarantees

### Type Safety
Logical operators only work with boolean values or abstractions that can be evaluated as booleans.

### Short-Circuit Evaluation
The compiler guarantees left-to-right evaluation with short-circuiting:
- `false && x` never evaluates `x`
- `true || x` never evaluates `x`

### Mathematical Laws

**For NOT (`!`):**
- **Double Negation**: `!!a == a`
- **Contradiction**: `a && !a == false`
- **Excluded Middle**: `a || !a == true`

**For AND (`&&`):**
- **Commutative**: `a && b == b && a`
- **Associative**: `(a && b) && c == a && (b && c)`
- **Identity**: `a && true == a`
- **Annihilation**: `a && false == false`
- **Idempotent**: `a && a == a`

**For OR (`||`):**
- **Commutative**: `a || b == b || a`
- **Associative**: `(a || b) || c == a || (b || c)`
- **Identity**: `a || false == a`
- **Annihilation**: `a || true == true`
- **Idempotent**: `a || a == a`

**De Morgan's Laws:**
- `!(a && b) == !a || !b`
- `!(a || b) == !a && !b`

### Semantic Preservation
Logical operations preserve the semantic meaning of boolean abstractions throughout evaluation.


# Comparison Operators Reference

## Operator Bindings

Comparison operators are bound using the `@Op` decorator with formal properties and semantic constraints.

### Equality
```hapl
bind @Op("==") : forall A <: Equatable. (A, A) -> Bool
    ensures semantic_equality(A)
    ensures reflexive     # a == a is always true
    ensures symmetric     # if a == b then b == a
    ensures transitive    # if a == b and b == c then a == c
```

**Properties**: Reflexive, Symmetric, Transitive

### Inequality
```hapl
bind @Op("!=") : forall A <: Equatable. (A, A) -> Bool
    ensures semantic_inequality(A)
    ensures negation_of_equality  # (a != b) == !(a == b)
```

**Properties**: Negation of equality operator

### Less Than
```hapl
bind @Op("<") : forall A <: Ordered. (A, A) -> Bool
    ensures preserves_ordering(A)
    ensures transitive     # if a < b and b < c then a < c
    ensures antisymmetric  # if a < b then !(b < a)
    ensures irreflexive    # !(a < a)
```

**Properties**: Transitive, Antisymmetric, Irreflexive

### Less Than or Equal
```hapl
bind @Op("<=") : forall A <: Ordered. (A, A) -> Bool
    ensures preserves_ordering(A)
    ensures transitive     # if a <= b and b <= c then a <= c
    ensures reflexive      # a <= a is always true
    ensures antisymmetric  # if a <= b and b <= a then a == b
```

**Properties**: Transitive, Reflexive, Antisymmetric

### Greater Than
```hapl
bind @Op(">") : forall A <: Ordered. (A, A) -> Bool
    ensures preserves_ordering(A)
    ensures transitive     # if a > b and b > c then a > c
    ensures antisymmetric  # if a > b then !(b > a)
    ensures irreflexive    # !(a > a)
```

**Properties**: Transitive, Antisymmetric, Irreflexive

### Greater Than or Equal
```hapl
bind @Op(">=") : forall A <: Ordered. (A, A) -> Bool
    ensures preserves_ordering(A)
    ensures transitive     # if a >= b and b >= c then a >= c
    ensures reflexive      # a >= a is always true
    ensures antisymmetric  # if a >= b and b >= a then a == b
```

**Properties**: Transitive, Reflexive, Antisymmetric

## Type Constraints

### Equatable Trait

For equality comparisons (`==` and `!=`):
```hapl
trait Equatable which
    bind abstraction "equals" : (Self, Self) -> Bool
        abstracts "Semantic Identity Comparison"
```

### Ordered Trait

For ordering comparisons (`<`, `<=`, `>`, `>=`):
```hapl
trait Ordered : Equatable which
    bind abstraction "compare" : (Self, Self) -> Ordering
        abstracts "Semantic Ordering Relationship"
    
    ensures transitive    # If a < b and b < c, then a < c
    ensures antisymmetric # If a <= b and b <= a, then a == b
    ensures total         # For any a, b: either a < b, a == b, or a > b
```

## Custom Implementation Example
```hapl
abstraction Money of type which
| amount of Float64
| currency of Currency

bind Money|->@Op("==") of
    lambda self, other: 
        self.currency == other.currency 
            && self.amount == other.amount

bind Money|->@Op("<") of
    lambda self, other:
        requires self.currency == other.currency
            abstracts "Cannot compare different currencies without exchange rate"
        
        self.amount < other.amount
```

## Compiler Guarantees

### Type Safety
```hapl
ensures forall A, B. (A == B) requires (type(A) == type(B))
```

### Semantic Coherence
```hapl
ensures preserves_abstraction_semantics(A)
```

### Transitivity (for ordered comparisons)
```hapl
ensures forall a, b, c: A. (a < b && b < c) implies (a < c)
```

### Reflexivity (for equality)
```hapl
ensures forall a: A. (a == a) == true
```

### Symmetry (for equality)
```hapl
ensures forall a, b: A. (a == b) == (b == a)
```

### Antisymmetry (for ordering)
```hapl
ensures forall a, b: A. (a <= b && b <= a) implies (a == b)
```

### Totality (for ordered types)
```hapl
ensures forall a, b: A where Ordered(A).
    (a < b) || (a == b) || (a > b)
```

### Unit Consistency
```hapl
ensures forall temp1: Celsius, temp2: Fahrenheit.
    (temp1 == temp2) == (convert(temp1, Fahrenheit) == temp2)
```

## Summary Table

| Operator | Trait Required | Semantic Meaning              | Laws Enforced            |
|----------|----------------|-------------------------------|--------------------------|
| `==`     | Equatable      | Semantic identity             | Reflexive, Symmetric, Transitive |
| `!=`     | Equatable      | Semantic difference           | Negation of `==`         |
| `<`      | Ordered        | Semantic less-than            | Transitive, Antisymmetric, Irreflexive |
| `<=`     | Ordered        | Semantic less-or-equal        | Transitive, Reflexive, Antisymmetric |
| `>`      | Ordered        | Semantic greater-than         | Transitive, Antisymmetric, Irreflexive |
| `>=`     | Ordered        | Semantic greater-or-equal     | Transitive, Reflexive, Antisymmetric |


# Index Operator (@)

## Overview

The index operator `@` provides direct access to elements in arrays and lists. It allows both read and write access to collection elements by their position index.

## Syntax

```hapl
@n collection
```

Where:
- `n` is the index (integer literal or expression)
- `collection` is an array `[Type : size]` or list `[Type]`

## Examples

### Array Access

```hapl
abstraction MyArr of [Int : 4] which [1, 2, 3, 4]

# Read access
(@0 MyArr) |> print  # 1
(@2 MyArr) |> print  # 3

# Write access
(@0 MyArr) = 10
(@1 MyArr) = 20

# Array is now [10, 20, 3, 4]
MyArr |> print <| (MyArr |>> String)  # Prints: 10, 2, 3, 4
```

### List Access

```hapl
abstraction MyList of [Int] which [10, 20, 30, 40]

# Read access
(@0 MyList) |> print  # 10

# Write access
(@1 MyList) = 25
```

### Nested Array Access

```hapl
abstraction matrix of [[Float : 3] : 2] which [[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]]

# Access element in nested array
(@0 (@0 matrix)) |> print  # 1.0 (first row, first column)
(@1 (@0 matrix)) |> print  # 2.0 (first row, second column)
```

### Dynamic Index Access

```hapl
abstraction arr of [Int : 5] which [1, 2, 3, 4, 5]
abstraction idx of Int which 2

# Runtime index access
(@idx arr) |> print  # 3
```

## Compiler Guarantees

### Bounds Checking

```hapl
ensures forall arr: [T : n], idx: Int.
    (idx >= 0 && idx < n) || compile_error("Index out of bounds")
```

For constant indices, the compiler verifies bounds at compile-time. For dynamic indices, runtime bounds checking is performed.

### Type Safety

```hapl
ensures forall arr: [T : n], idx: Int.
    typeof(@idx arr) == T
```

The result type matches the element type of the collection.

### Semantic Preservation

```hapl
ensures forall arr: [Abstraction : n], idx: Int.
    preserves_abstraction_semantics(@idx arr)
```

Accessing elements preserves the semantic abstraction of the element type.

## Summary

| Operator | Operand Types | Result Type | Use Case |
|----------|---------------|-------------|----------|
| `@n`     | `[T : size]` or `[T]`, `Int` | `T` | Direct element access in arrays/lists |


