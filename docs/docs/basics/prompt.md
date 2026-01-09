```markdown
# Directory: basics

## Purpose
Onboard core HAPL concepts: expressions vs values, literals, identifiers, definitions, and first program (hello world).

## Syntax
- Definition: `abstraction name of Type of expression`
- Expressions: literals (`42`, `"hi"`), binary ops (`2 + 2`), logical (`true && false`)
- Print: `"Hello %s\n" |> printf <| "World!"`

## Rules
- Identifiers name stored values; literals are atomic expressions

## Examples
```hapl
abstraction x of Int which 42
2 + 2        # 4
true && false  # false
"Hello %s\n" |> printf <| "World!"
```

## AI Usage
Use for: core terminology, minimal syntax for definitions/literals/printing, first program walkthrough.
```
