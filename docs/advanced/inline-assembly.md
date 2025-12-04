# Inline Assembly

## Overview

Inline assembly in HAPL allows embedding platform-specific assembly code directly within HAPL programs for performance-critical operations or low-level hardware access. The `Asm` keyword provides a structured way to write assembly instructions with explicit declarations of inputs, outputs, and clobbered registers. The `volatile` modifier prevents compiler optimizations from reordering or eliminating assembly blocks, ensuring predictable execution order for side effects.

## Reference

Inline assembly should be used sparingly and only when necessary for performance or hardware access. For general programming, prefer HAPL's high-level abstractions. See [Function Declarations](/functions/definition.md) for embedding assembly within functions.

## Syntax

### Basic Assembly Block
```hapl
Asm
| asm_template
| [output_name] constraint (-> Type)
| [input_name] constraint (value), [input_name] constraint (value)
| clobber_registers
```

### Volatile Assembly Block
```hapl
Asm volatile
| asm_template
| [output_name] constraint (-> Type)
| [input_name] constraint (value), [input_name] constraint (value)
| clobber_registers
```

### Syntax Components
- **asm_template**: Assembly instructions as a string (use `\\` for multiline)
- **output_list**: `[name] "constraint" (-> Type)` - register constraint for output
- **input_list**: `[name] "constraint" (value)` - register constraints for inputs
- **clobber_list**: Registers modified by assembly (e.g., `.{ .rcx = true, .r11 = true }`)

### Constraint Strings
- `"={rax}"` - Output in RAX register
- `"{rax}"` - Input must be in RAX register
- `"=r"` - Output in any general-purpose register
- `"r"` - Input in any general-purpose register
- `"m"` - Memory operand
- `"+r"` - Input/output in same register

## Examples

### Basic Inline Assembly

```hapl
# Simple assembly operation - add two numbers
abstraction add_asm of lambda a of Int, b of Int -> Int:
    Asm
    | "addl %[b], %[result]"
    | [result] "=r" (-> Int)
    | [a] "r" (a), [b] "r" (b)
    | 

# Usage
abstraction sum of Int which 5 |> add_asm <| 10
# sum = 15
```

### Volatile Assembly for Hardware Access

```hapl
# Read from hardware port
abstraction read_port of lambda port of Int -> Int:
    Asm volatile
    | "inl %[port], %[value]"
    | [value] "={eax}" (-> Int)
    | [port] "{dx}" (port)
    | 

# Write to hardware port
abstraction write_port of lambda port of Int, value of Int -> Unit:
    Asm volatile
    | "outl %[value], %[port]"
    | 
    | [value] "{eax}" (value), [port] "{dx}" (port)
    | 
```

### Assembly with Multiple Instructions

```hapl
# Swap two values using XOR trick
abstraction xor_swap of lambda a of Int, b of Int -> (Int, Int):
    abstraction x of Int which 
        Asm
        | \\xorl %[y], %[x]
        | \\xorl %[x], %[y]
        | \\xorl %[y], %[x]
        | [x] "=r" (-> Int)
        | [x_in] "0" (a), [y] "r" (b)
        | 
    
    abstraction y of Int which 
        Asm
        | "movl %[y_val], %[result]"
        | [result] "=r" (-> Int)
        | [y_val] "r" (b)
        | 
    
    (x, y)

# Usage
abstraction result of (Int, Int) which 5 |> xor_swap <| 10
# result = (10, 5)
```

### Assembly with Clobber List

```hapl
# Multiply using assembly with clobbered registers
abstraction multiply_asm of lambda a of Int, b of Int -> Int:
    Asm
    | "imull %[b], %[result]"
    | [result] "=r" (-> Int)
    | [a] "0" (a), [b] "r" (b)
    | .{ .cc = true }

# Usage
abstraction product of Int which 7 |> multiply_asm <| 6
# product = 42
```

### SIMD Operations

```hapl
# Vector addition using SSE instructions
abstraction add_vectors of lambda a of [Float : 4], b of [Float : 4] -> [Float : 4]:
    Asm
    | \\movaps %[a], %%xmm0
    | \\movaps %[b], %%xmm1
    | \\addps %%xmm1, %%xmm0
    | \\movaps %%xmm0, %[result]
    | [result] "=m" (-> [Float : 4])
    | [a] "m" (a), [b] "m" (b)
    | .{ .xmm0 = true, .xmm1 = true }

# Usage
abstraction vec1 of [Float : 4] which [1.0, 2.0, 3.0, 4.0]
abstraction vec2 of [Float : 4] which [5.0, 6.0, 7.0, 8.0]
abstraction sum of [Float : 4] which vec1 |> add_vectors <| vec2
# sum = [6.0, 8.0, 10.0, 12.0]
```

### CPU Feature Detection

```hapl
# Check if CPU supports specific feature using CPUID
abstraction has_sse2 of lambda -> Bool:
    abstraction edx of Int which 
        Asm
        | \\movl $1, %%eax
        | \\cpuid
        | [edx] "={edx}" (-> Int)
        | 
        | .{ .eax = true, .ebx = true, .ecx = true }
    
    (edx & (1 << 26)) != 0

# Usage
abstraction supports_sse2 of Bool which has_sse2()
```

### Atomic Operations

```hapl
# Compare and swap (CAS) operation
abstraction compare_and_swap of lambda ptr of Ptr[Int], old of Int, new of Int -> Bool:
    abstraction prev of Int which 
        Asm volatile
        | \\lock
        | \\cmpxchgl %[new], %[mem]
        | [prev] "={eax}" (-> Int)
        | [mem] "+m" (*ptr), [new] "r" (new), [old] "{eax}" (old)
        | .{ .cc = true }
    
    prev == old

# Atomic increment
abstraction atomic_increment of lambda ptr of Ptr[Int] -> Unit:
    Asm volatile
    | \\lock
    | \\incl %[mem]
    | 
    | [mem] "+m" (*ptr)
    | .{ .cc = true, .memory = true }
```

### System Calls

```hapl
# Direct system call using assembly (similar to Zig's syscall1)
abstraction syscall1 of lambda number of USize, arg1 of USize -> USize:
    Asm volatile
    | \\syscall
    | [ret] "={rax}" (-> USize)
    | [number] "{rax}" (number), [arg1] "{rdi}" (arg1)
    | .{ .rcx = true, .r11 = true }

# System call for write
abstraction syscall_write of lambda fd of Int, buf of Ptr[Char], count of Int -> Int:
    Asm volatile
    | \\syscall
    | [ret] "={rax}" (-> Int)
    | [number] "{rax}" (1), [fd] "{rdi}" (fd), [buf] "{rsi}" (buf), [count] "{rdx}" (count)
    | .{ .rcx = true, .r11 = true, .memory = true }

# Usage
abstraction bytes_written of Int which 
    1 |> syscall_write <| "Hello\n" <| 6
```

### Memory Barriers

```hapl
# Memory fence for synchronization
abstraction memory_barrier of lambda -> Unit:
    Asm volatile
    | \\mfence
    | 
    | 
    | .{ .memory = true }

# Compiler barrier (prevents reordering)
abstraction compiler_barrier of lambda -> Unit:
    Asm volatile
    | 
    | 
    | 
    | .{ .memory = true }
```

### Performance Counter Access

```hapl
# Read CPU timestamp counter
abstraction read_tsc of lambda -> UInt64:
    abstraction result of UInt64 which 
        Asm volatile
        | \\rdtsc
        | [result] "={rax}" (-> UInt64)
        | 
        | .{ .rdx = true }

# More precise version returning both parts
abstraction read_tsc_full of lambda -> UInt64:
    abstraction lo of UInt32 which 
        Asm volatile
        | \\rdtsc
        | [lo] "={eax}" (-> UInt32)
        | 
        | .{ .edx = true }
    
    abstraction hi of UInt32 which 
        Asm volatile
        | \\rdtsc
        | [hi] "={edx}" (-> UInt32)
        | 
        | .{ .eax = true }
    
    ((hi |> to_uint64 |> shift_left <| 32) | (lo |> to_uint64))

# Usage for timing
abstraction measure_operation of lambda f of (Unit -> T) -> (T, UInt64):
    abstraction start of UInt64 which read_tsc()
    abstraction result of T which f()
    abstraction end of UInt64 which read_tsc()
    (result, end - start)
```

### Conditional Assembly

```hapl
# Platform-specific assembly
abstraction get_stack_pointer of lambda -> Ptr[Unit]:
    # x86-64 version
    when target_arch == "x86_64":
        Asm
        | \\movq %%rsp, %[sp]
        | [sp] "=r" (-> Ptr[Unit])
        | 
        | 
    
    # ARM64 version
    when target_arch == "aarch64":
        Asm
        | \\mov %[sp], sp
        | [sp] "=r" (-> Ptr[Unit])
        | 
        | 
```

## Compiler Guarantees

### Type Safety at Boundaries
Assembly blocks must respect the types of input and output variables. The compiler verifies that assembly inputs and outputs match declared HAPL types at block boundaries.

### Volatile Semantics
Assembly blocks marked with `volatile` are never optimized away or reordered by the compiler, ensuring side effects occur in the specified order.

### Register Allocation
The compiler manages register allocation around assembly blocks, ensuring that specified clobbers are respected and registers are properly saved and restored.

### Memory Constraints
The compiler enforces memory constraints declared in the clobber list, preventing invalid optimizations that would violate assembly assumptions.

### Platform Verification
The compiler verifies that assembly syntax and instructions are valid for the target platform, warning about platform-specific code that may not be portable.

### Optimization Boundaries
Non-volatile assembly blocks can be optimized (reordered, eliminated if outputs unused), while volatile blocks create optimization barriers.

### Debug Information
The compiler maintains debug information through assembly blocks, allowing debuggers to step through both HAPL and assembly code seamlessly.

### ABI Compliance
The compiler ensures that assembly blocks comply with the platform's application binary interface (ABI), particularly for function calls and stack management.

