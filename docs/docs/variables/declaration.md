# Declaring variables
Since everything is an abstraction, we could define variables as abstractions

## Syntax: 
```hapl
abstraction variable_name of AbstractionType which
| field1: value1 | field2: value2 | ...


For simple abstractions:
abstraction variable_name of AbstractionType = value
```
## Examples

### Primitive Abstractions
```hapl
abstraction temperature of Celsius = 25.0
abstraction count of Int = 0
abstraction name of String = "Alice"
```

### Structured Abstractions
```hapl
abstraction my_person of Person which
| Name: "John" | Age: 20

abstraction coordinates of Point which
| X: 10.0 | Y: 20.0

```

```hapl
abstraction my_person of Person which
| Name: "John" | Age : 20

bind my_person.age = lambda a: a + 10
bind my_person.age += 10
bind my_person.age = my_person.age + 10

```