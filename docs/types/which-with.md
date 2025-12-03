# Which and With Keywords

## Overview

HAPL provides two keywords for abstraction manipulation: `which` and `with`. The `which` keyword performs complete abstraction definition or redefinition, requiring all fields to be specified. The `with` keyword enables partial updates by modifying specific fields while preserving all others. This distinction provides precise control over abstraction modification semantics.

## Syntax

### Initial Definition with `which`
```hapl
abstraction name of Type which
    | field1: value1
    | field2: value2
```

### Partial Update with `with`
```hapl
abstraction_name = Type with
    | field1: new_value1
```

### Complete Redefinition with `which`
```hapl
abstraction_name = Type which
    | field1: new_value1
    | field2: new_value2
```

## Examples

### Basic Usage

```hapl
# Define a Person type
abstraction Person of type which
    | name: String
    | age: Int

# Create an instance using 'which'
abstraction John of Person which
    | name: "John"
    | age: 20

# Partial update using 'with' (name remains "John")
John = Person with
    | age: 30

# Complete redefinition using 'which' (all fields required)
John = Person which
    | name: "John Doe"
    | age: 25
```

### Advanced Usage with Complex Types

```hapl
# Define a structured User type
abstraction User of type which
    | id: Int
    | name: String
    | email: String
    | age: Int
    | is_active: Bool

# Initialize user instance
abstraction alice of User which
    | id: 1
    | name: "Alice"
    | email: "alice@example.com"
    | age: 25
    | is_active: true

# Update single field while preserving others
alice = User with
    | email: "alice.new@example.com"

# Update multiple fields simultaneously
alice = User with
    | age: 26
    | is_active: false

# Complete redefinition requires all fields
alice = User which
    | id: 1
    | name: "Alice Smith"
    | email: "alice.smith@example.com"
    | age: 27
    | is_active: true
```

### Nested Abstractions

```hapl
# Define nested type structure
abstraction Address of type which
    | street: String
    | city: String
    | zip: String

abstraction Employee of type which
    | name: String
    | address: Address
    | salary: Float

# Create employee with nested address
abstraction bob of Employee which
    | name: "Bob"
    | address: Address which
        | street: "123 Main St"
        | city: "New York"
        | zip: "10001"
    | salary: 50000.0

# Update only salary field
bob = Employee with
    | salary: 55000.0

# Update nested address structure
bob = Employee with
    | address: Address which
        | street: "456 Oak Ave"
        | city: "Boston"
        | zip: "02101"

# Complete employee redefinition
bob = Employee which
    | name: "Robert"
    | address: Address which
        | street: "789 Pine Rd"
        | city: "Seattle"
        | zip: "98101"
    | salary: 60000.0
```

## Compiler Guarantees

### Field Preservation with `with`
```hapl
ensures forall abstraction A of Type T, update U with fields F.
    A = T with U implies
    forall field f in T. (f not in F) implies A.f == old(A).f
```
The `with` operator guarantees that all fields not explicitly specified in the update retain their original values.

### Complete Redefinition with `which`
```hapl
ensures forall abstraction A of Type T, redefinition R.
    A = T which R implies
    forall field f in T. exists value in R for f
```
The `which` operator requires explicit specification of all fields, ensuring complete and unambiguous redefinition.

### Type Consistency
```hapl
ensures forall abstraction A, type T.
    (A = T with U || A = T which R) implies
    typeof(A) == T
```
Both operators preserve type identity. The resulting abstraction maintains the same type as the original.

### Immutability Preservation
```hapl
ensures forall abstraction A, update U.
    A = T with U implies
    creates_new_abstraction(A) && old(A) unchanged
```
Abstraction updates are non-destructive. Both operators create new abstraction instances while leaving original values unchanged.

### Field Type Safety
```hapl
ensures forall abstraction A of Type T, field f, value v.
    A = T with | f: v implies
    typeof(v) compatible_with typeof(T.f)
```
The compiler enforces type compatibility for all field assignments. Values must match or be compatible with declared field types.

### Exhaustiveness Requirement
```hapl
ensures forall abstraction A of Type T, redefinition R.
    A = T which R implies
    forall required_field f in T. exists assignment in R
```
The `which` operator enforces exhaustiveness. All required fields must receive explicit values during redefinition.

### Partial Update Validation
```hapl
ensures forall abstraction A of Type T, partial_update U.
    A = T with U implies
    forall field f in U. f in T.fields
```
The `with` operator validates field membership. Only fields defined in the type schema can be updated.

### Field Schema Immutability
```hapl
ensures forall abstraction A of Type T, update U.
    (A = T with U || A = T which R) implies
    forall field f in (U union R). f in T.fields
```
Neither operator permits schema modification. Field additions or removals require type-level changes, not instance-level updates.