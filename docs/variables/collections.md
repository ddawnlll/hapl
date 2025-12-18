# Collections 

### Arrays
Arrays are stacked values which have the same type.

## Syntax: 
```
abstraction name of [Type : size] which value
```

## Examples:
```
# Simple fixed-size array
abstraction arr of [Int : 4] which [1, 2, 3, 4]

# 2D array (matrix) - 2 rows of 3 floats each
abstraction matrix of [[Float : 3] : 2] which [[1.0, 2.0, 3.0], [4.0, 5.0, 6.0]]

# Array of abstracted types
abstraction readings of [Temperature : 3] which [20.0, 21.5, 23.0]

# Nested array with size constraints at each level
abstraction sensors of [[Temperature : 4] : 3] which [
  [20.0, 21.0, 22.0, 23.0],
  [19.5, 20.5, 21.5, 22.5],
  [21.0, 22.0, 23.0, 24.0]
]

# Usage
arr->len, (arr |>> String) |> printf <| "Our array: %s has length of %i"

# Array Access with Index Operator
abstraction MyArr of [Int : 4] which [1, 2, 3, 4]

# Access element at index 0
(@0 MyArr) |> print  # Prints: 1

# Modify element at index 0
(@0 MyArr) = 10

# Array is now [10, 2, 3, 4]
MyArr |> print <| (MyArr |>> String)  # Prints: 10, 2, 3, 4

```

## Array Index Operator

**Syntax:** `@n arr` where `n` is the index and `arr` is the array

The `@` operator provides indexed access to array elements. The index must be a compile-time constant or runtime integer within the array bounds.

**Examples:**
```hapl
abstraction MyArr of [Int : 4] which [1, 2, 3, 4]

# Read access
(@0 MyArr) |> print  # 1
(@2 MyArr) |> print  # 3

# Write access
(@0 MyArr) = 10
(@1 MyArr) = 20

# Result: [10, 20, 3, 4]
```

**Key Properties:**

- Size is part of the type contract (`: size`)
- Memory layout is contiguous and predetermined
- Semantic correctness: guarantees exactly N elements
- Index operator `@n` provides direct element access
- Bounds checking enforced at compile-time (for constant indices) or runtime

### Lists
Lists are basically dynamically-sized collections of the same type.

Syntax:
```
abstraction name of [Type] which value
```
Examples:

```
# Simple dynamic list
abstraction list of [Int] which [1, 2, 3, 4]

# Can grow or shrink at runtime
abstraction numbers of [Int] which [1, 2, 3, 4, 5, 6]

# Nested dynamic lists (ragged arrays possible)
abstraction grid of [[Temperature]] which [
  [20.0, 21.5],
  [22.0, 23.5, 24.0]  # Different lengths allowed
]

# Map-like structures with dynamic collections
abstraction config of {String : [Int]} which {
  "ports": [80, 443, 8080],
  "timeouts": [30, 60]
}

# Usage
list->len, (list |>> String) |> printf <| "Our list: %s has length of %i"
```

### Vectors
Vectors are mathematical abstractions representing direction and magnitude in N-dimensional space. Sounds complex right? Don't worry it's not so different from Vectors, just with extra math.

Syntax:
```
abstraction name of Vector[Type : dimensions] which value

# or for dynamic dimension vectors:

abstraction name of Vector[Type] which value
```
Examples:
```
# 3D vector (fixed dimensions)
abstraction velocity of Vector[Float : 3] which [1.5, 2.0, -0.5]

# 2D position vector
abstraction position of Vector[Int : 2] which [10, 20]

# 4D spacetime vector
abstraction spacetime of Vector[Float : 4] which [100.0, 10.0, 20.0, 30.0]

# Dynamic-dimension vector (e.g., feature vector in ML)
abstraction features of Vector[Float] which [0.1, 0.5, 0.3, 0.9, 0.2]

# Vector of abstracted types
abstraction forces of Vector[Force : 3] which [10.0, -5.0, 3.5]

# Usage with vector operations
velocity->magnitude |> printf <| "Speed: %f units/s"
position + velocity |> move_object
```

Key Properties:

- Supports mathematical operations (dot product, cross product, magnitude, normalization)
- Dimensions typically fixed for geometric/physics vectors
- Semantic meaning: represents direction + magnitude, not just a collection
- Type enforces mathematical correctness (e.g., can't add 2D and 3D vectors)


| Feature     | Array                        | List                         | Vector (Math)                       | Rust Equivalent            | C++ Equivalent               |
|-------------|------------------------------|------------------------------|-------------------------------------|-----------------------------|------------------------------|
| Size        | Fixed (`: n`)                | Dynamic                      | Usually fixed (`: n`)               | `[T; N]`, `Vec<T>` (list)   | `std::array<T, N>`, `std::vector<T>` (list) |
| Syntax      | `[Type : size]`              | `[Type]`                     | `Vector[Type : dim]`                | `[T; N]`, `Vec<T>`          | `std::array<T, N>`, `std::vector<T>` |
| Semantic    | Contiguous storage           | Growable collection          | Mathematical entity                 | Arrays: contiguous, Vec: growable | Contiguous storage for both array & vector |
| Operations  | `@n` index, slice            | `@n` index, append, remove   | Dot, cross, norm                    | `Index`, `push`, `pop`      | `[]`, `push_back`, `pop_back` |
| Nesting     | Rectangular grids            | Ragged allowed               | Typically flat                      | `[[T; N]; M]`, `Vec<Vec<T>>` | `std::array<std::array<T>>`, `std::vector<std::vector<T>>` |
| Use Case    | Fixed buffers, matrices      | Dynamic data, sequences      | Physics, graphics, ML               | `glam::Vec3`, `nalgebra` vectors | `glm::vec3`, `Eigen::Vector3f` |
