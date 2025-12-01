# Application Operators in OCaml

> **Application** is the act of applying a function to an argument.

## Overview

Application operators provide a clean, semantic way to compose functions while maintaining abstraction integrity. Each operator serves a specific purpose in transforming data through abstraction-preserving or abstraction-enhancing operations.

---

## Core Concept

Instead of nested parentheses:
```ocaml
print (square (1 + 2))
```

Use pipe operators:
```ocaml
(1 + 2) |> square |> print_int;;
```

---

## The Abstraction Operator

```
abstraction_operator (|>) : forall A, B. (A, (A -> B)) -> B
    ensures preserves_semantics(A, B)
```

**Meaning**: *Apply abstraction f to the abstraction a, preserving abstraction integrity.*

Each application is a **semantic morphism**:
```
1 + 2  : Number
square : Number -> Number    (* abstracts "Spatial Magnitude Transformation" *)
print  : Number -> IO         (* abstracts "Representation in Human Space" *)
```

The compiler ensures:
- The output abstraction from `square` matches `print`'s input abstraction
- Each transformation step maintains semantic consistency

---

## Operator Reference

### `|>` — Sequential Functional Transformation (Right)
**Always pipes to the first parameter**

```ocaml
(* Takes the left value and applies it as the first argument to the right function *)
5 |> add 3;;
(* Equivalent to: add 3 5 *)
(* Result: 8 *)

"hello" |> String.uppercase_ascii |> print_endline;;
(* Equivalent to: print_endline (String.uppercase_ascii "hello") *)
(* Result: Prints "HELLO" *)
```

**What it does**: Forwards the value on the left as the **first argument** to the function on the right. Creates a left-to-right data flow pipeline.

---

### `<|` — Sequential Functional Transformation (Left)
**Always pipes to the last parameter**

```ocaml
(* Takes the right value and applies it as the last argument to the left function *)
add 3 <| 5;;
(* Equivalent to: add 3 5 *)
(* Result: 8 *)

print_endline <| String.uppercase_ascii <| "hello";;
(* Equivalent to: print_endline (String.uppercase_ascii "hello") *)
(* Result: Prints "HELLO" *)
```

**What it does**: Forwards the value on the right as the **last argument** to the function on the left. Useful for avoiding parentheses when you want right-to-left application.

---

### Why Two Sequential Operators?

They remove ambiguity in multi-argument functions:

**Ambiguous:**
```ocaml
arg1 |> (func arg2)  (* Is arg1 first or second? *)
```

**Clear:**
```ocaml
arg1 |> func <| arg2
(* Equivalent to: func arg1 arg2 *)
(* arg1 is first parameter, arg2 is last parameter *)

divide 10 <| 2;;
(* Equivalent to: divide 10 2 *)
(* Result: 5 *)
```

---

### `|->` — Abstraction-Preserving Transformation

```ocaml
(* Transforms value while maintaining its semantic abstraction *)
celsius_temp |-> to_fahrenheit;;
(* Input: Temperature (Celsius) *)
(* Output: Temperature (Fahrenheit) *)
(* Abstraction preserved: Still a Temperature *)

user_data |-> validate |-> sanitize;;
(* Input: UserData *)
(* Output: UserData (validated and sanitized) *)
(* Abstraction preserved: Still UserData *)
```

**What it does**: Applies a transformation that **preserves the semantic type**. The output remains in the same conceptual domain as the input, just modified.

---

### `|>>` — Abstraction-Enhancing Transformation

**Lifts value into a richer semantic context**

```ocaml
(* Enriches the semantic meaning by lifting into a new abstraction *)
42 |>> Temperature;;
(* Input: Number *)
(* Output: Temperature *)
(* Semantic enhancement: Raw number becomes Temperature concept *)

25.0 |>> Temperature |-> normalize |-> heat |>> Joule;;
(* 25.0 (Number) 
   -> Temperature (enhanced)
   -> normalized Temperature (preserved)
   -> heated Temperature (preserved)
   -> Joule (enhanced) *)
```

**What it does**: **Lifts** a value into a **richer, more specific semantic abstraction**. Adds meaning and context to the data. This is a meta-operator that says "interpret this value in a new, more meaningful way."

---

### `|=>` — Abstraction-Enhancing Auto Transformation

**Automatically converts data into the desired type**

```ocaml
(* Automatically transforms to the target abstraction *)
temperature |=> print;;
(* Input: Temperature *)
(* Auto-converts to: String, then prints *)
(* Compiler figures out: Temperature -> String -> IO *)

user_object |=> json;;
(* Input: User *)
(* Auto-converts to: JSON *)
(* Compiler automatically serializes User to JSON format *)

25.0 |>> Temperature |-> normalize |-> heat |>> Joule |=> print;;
(* Final step: Joule automatically converts to String for printing *)
```

**What it does**: **Intelligently converts** the input into whatever type is needed by the target function. The compiler automatically determines and applies the necessary transformation chain.

---

### `|>=` — Abstraction Mutation

```ocaml
(* Mutates the abstraction itself, changing its fundamental nature *)
mutable_state |>= update_value 10;;
(* Input: State<T> *)
(* Output: State<T> (mutated in place) *)
(* The abstraction is modified, not transformed into a new one *)

cache |>= insert "key" value;;
(* Input: Cache *)
(* Output: Cache (modified) *)
(* Mutates the cache rather than creating a new one *)
```

**What it does**: **Mutates** the abstraction in place rather than creating a new transformed version. Used for stateful operations where the semantic identity remains but the internal state changes.

---

## Complete Example

```ocaml
25.0 
  |>> Temperature        (* Enhance: Number -> Temperature *)
  |-> normalize          (* Preserve: Temperature -> Temperature *)
  |-> heat               (* Preserve: Temperature -> Temperature *)
  |>> Joule              (* Enhance: Temperature -> Joule *)
  |=> print              (* Auto-convert: Joule -> String, then print *)
```

**Step-by-step semantic flow:**
1. `25.0` — Raw number
2. `|>> Temperature` — Lift into Temperature abstraction
3. `|-> normalize` — Transform Temperature (keep as Temperature)
4. `|-> heat` — Transform Temperature (keep as Temperature)
5. `|>> Joule` — Lift into energy unit abstraction
6. `|=> print` — Auto-convert Joule to String and output to IO

---

## Summary Table

```
+-----------+----------------+----------------------+---------------------------+
| Operator  |   Direction    |       Purpose        |     Semantic Effect       |
+-----------+----------------+----------------------+---------------------------+
| |>        | Left → Right   | Apply as first arg   | Preserve                  |
| <|        | Right → Left   | Apply as last arg    | Preserve                  |
| |->       | Forward        | Transform            | Preserve abstraction      |
| |>>       | Forward        | Lift                 | Enhance abstraction       |
| |=>       | Forward        | Auto-convert         | Enhance with inference    |
| |>=       | In-place       | Mutate               | Mutate abstraction        |
+-----------+----------------+----------------------+---------------------------+

```
---

## Compiler Guarantees

For all operators, the compiler ensures:
- Type safety across abstraction boundaries
- Semantic consistency at each transformation step
- Proper abstraction matching between input and output types
- Prevention of semantic mismatches that would break abstraction integrity
