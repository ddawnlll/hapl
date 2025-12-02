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