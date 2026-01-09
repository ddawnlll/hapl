Abstractions in HAPL are immutable by default. To modify values after declaration, use the `bind` keyword which creates **semantic bindings** that preserve abstraction integrity.

## Syntax
```hapl
bind abstraction_name.field = expression
```

The `bind` keyword explicitly states that you're **rebinding** the abstraction to a new value while maintaining its semantic type.

## Simple Rebinding
### Direct Assignment
```hapl
abstraction counter of Int = 0

bind counter = 10 # Rebind entire abstraction
bind counter = counter + 5 # Increment using expression
```

### Field Rebinding
```hapl
abstraction my_person of Person which
| Name: "John" | Age: 20

bind my_person.Age = 30 # Direct field rebinding
bind my_person.Age = my_person.Age + 10 # 
```
## Lambda-Based Rebinding
```hapl
abstraction my_person of Person which
| Name: "John" | Age: 20

bind my_person.Age = lambda a: a + 10
```
Equivalent to: bind my_person.Age = my_person.Age + 10

This allows functional composition:
```hapl
bind my_person.Age = lambda a: (a + 10) |> validate_age
```
## Compound Assignment Operators

### Shorthand Syntax
```hapl
bind counter += 10 # Equivalent to: bind counter = counter + 10
bind counter -= 5 # Equivalent to: bind counter = counter - 5
bind counter *= 2 # Equivalent to: bind counter = counter * 2
bind counter /= 2 # Equivalent to: bind counter = counter / 2
```

### Field Operations
```hapl
bind my_person.Age += 1
bind coordinates.X *= 2.0
```


## Semantic Constraints

All rebindings must respect abstraction constraints:

```hapl
abstraction balance of Money = 100.0
ensures balance >= 0.0, "Balance cannot be negative"

bind balance = -50.0 # COMPILE ERROR: Violates constraint
bind balance = 50.0 # OK
```

## Transactional Rebinding

For atomic multi-field updates, use `@mutate` blocks:
