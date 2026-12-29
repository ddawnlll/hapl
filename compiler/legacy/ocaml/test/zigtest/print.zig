const std = @import("std");

pub fn main() !void {
    // ============================================
    // Basic Print Methods
    // ============================================
    
    // 1. Simple print (automatically adds newline)
    std.debug.print("Hello World\n", .{});
    
    // 2. Multiple prints
    std.debug.print("Line 1\n", .{});
    std.debug.print("Line 2\n", .{});
    
    // 3. Print without newline (next print continues on same line)
    std.debug.print("Hello ", .{});
    std.debug.print("there!\n", .{});

    // ============================================
    // Formatting Basics
    // ============================================
    
    // String interpolation
    const name = "Alice";
    const age: u32 = 25;
    std.debug.print("Name: {s}, Age: {d}\n", .{ name, age });
    
    // Multiple values
    std.debug.print("Values: {d}, {d}, {d}\n", .{ 1, 2, 3 });

    // ============================================
    // Number Formatting
    // ============================================
    
    const num: i32 = 42;
    const hex_num: u8 = 255;
    const float_num: f64 = 3.14159;
    
    // Decimal
    std.debug.print("Decimal: {d}\n", .{num});
    
    // Hexadecimal (lowercase)
    std.debug.print("Hex (lowercase): 0x{x}\n", .{hex_num});
    
    // Hexadecimal (uppercase)
    std.debug.print("Hex (uppercase): 0x{X}\n", .{hex_num});
    
    // Binary
    std.debug.print("Binary: 0b{b}\n", .{hex_num});
    
    // Octal
    std.debug.print("Octal: 0o{o}\n", .{hex_num});
    
    // Float (default precision)
    std.debug.print("Float: {d}\n", .{float_num});
    
    // Float with precision
    std.debug.print("Float (2 decimals): {d:.2}\n", .{float_num});
    
    // Scientific notation
    std.debug.print("Scientific: {e}\n", .{float_num});

    // ============================================
    // String Formatting
    // ============================================
    
    const str = "world";
    const bytes = [_]u8{ 'H', 'i' };
    
    // String
    std.debug.print("String: {s}\n", .{str});
    
    // Byte slice
    std.debug.print("Bytes: {s}\n", .{bytes});
    
    // Any type (uses default formatter)
    std.debug.print("Any: {any}\n", .{str});

    // ============================================
    // Width and Alignment
    // ============================================
    
    // Right-aligned (default) with width
    std.debug.print("Right: |{d:5}|\n", .{42});
    
    // Zero-padded numbers
    std.debug.print("Zero-padded: {d:0>5}\n", .{42});

    // ============================================
    // Boolean and Character
    // ============================================
    
    const is_true = true;
    const char: u8 = 'A';
    
    std.debug.print("Boolean: {}\n", .{is_true});
    std.debug.print("Char: {c}\n", .{char});

    // ============================================
    // Pointers and Addresses
    // ============================================
    
    const value: i32 = 100;
    const ptr = &value;
    
    std.debug.print("Pointer: {*}\n", .{ptr});
    std.debug.print("Value at pointer: {d}\n", .{ptr.*});

    // ============================================
    // Arrays and Slices
    // ============================================
    
    const arr = [_]i32{ 1, 2, 3, 4, 5 };
    const slice = arr[0..3];
    
    std.debug.print("Array: {any}\n", .{arr});
    std.debug.print("Slice: {any}\n", .{slice});
    
    // Print array elements individually
    std.debug.print("Array elements: ", .{});
    for (arr) |item| {
        std.debug.print("{d} ", .{item});
    }
    std.debug.print("\n", .{});

    // ============================================
    // Structs and Custom Types
    // ============================================
    
    const Person = struct {
        name: []const u8,
        age: u32,
    };
    
    const person = Person{ .name = "Bob", .age = 30 };
    std.debug.print("Struct: {any}\n", .{person});

    // ============================================
    // Optionals and Errors
    // ============================================
    
    const maybe_value: ?i32 = 42;
    const no_value: ?i32 = null;
    
    std.debug.print("Optional (some): {?}\n", .{maybe_value});
    std.debug.print("Optional (null): {?}\n", .{no_value});
    
    const err_value: anyerror!i32 = error.SomeError;
    std.debug.print("Error: {!}\n", .{err_value});

    // ============================================
    // Escaped Characters
    // ============================================
    
    std.debug.print("Tab:\tTabbed text\n", .{});
    std.debug.print("Newline:\nNew line\n", .{});
    std.debug.print("Quotes: \"quoted\"\n", .{});
    std.debug.print("Backslash: \\\n", .{});

    // ============================================
    // Format Strings in Variables
    // ============================================
    
    const fmt = "Formatted: {s} = {d}\n";
    std.debug.print(fmt, .{ "answer", 42 });

    // ============================================
    // Printing to Allocated Strings
    // ============================================
    
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    const allocator = gpa.allocator();
    
    const formatted = try std.fmt.allocPrint(allocator, "Name: {s}, Age: {d}", .{ "Charlie", 35 });
    defer allocator.free(formatted);
    std.debug.print("Allocated string: {s}\n", .{formatted});

    // ============================================
    // Integer Types Examples
    // ============================================
    
    const u8_val: u8 = 255;
    const i16_val: i16 = -1000;
    const u64_val: u64 = 18446744073709551615;
    
    std.debug.print("u8: {d}\n", .{u8_val});
    std.debug.print("i16: {d}\n", .{i16_val});
    std.debug.print("u64: {d}\n", .{u64_val});

    // ============================================
    // Comptime Values
    // ============================================
    
    const comptime_val = comptime 2 + 2;
    std.debug.print("Comptime value: {d}\n", .{comptime_val});

    // ============================================
    // Enums
    // ============================================
    
    const Color = enum { red, green, blue };
    const color = Color.red;
    std.debug.print("Enum: {any}\n", .{color});

    // ============================================
    // Common Format Specifiers Summary
    // ============================================
    // {}    - default formatting
    // {d}   - decimal integer or float
    // {s}   - string/byte slice
    // {c}   - character
    // {x}   - hexadecimal (lowercase)
    // {X}   - hexadecimal (uppercase)
    // {b}   - binary
    // {o}   - octal
    // {e}   - scientific notation
    // {any} - any type (debug format)
    // {*}   - pointer
    // {?}   - optional
    // {!}   - error union
    // {:N}  - width of N characters
    // {:.N} - precision of N decimals
    
    std.debug.print("\n=== All examples completed! ===\n", .{});
}