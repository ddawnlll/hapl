// std/print.zig
// Simple print utilities wrapping std.debug.print

const std = @import("std");

// ============================================
// String Print Functions
// ============================================

/// Print a string with newline
pub fn println(s: []const u8) void {
    std.debug.print("{s}\n", .{s});
}

/// Print a string without newline
pub fn print_str(s: []const u8) void {
    std.debug.print("{s}", .{s});
}

/// Print just a newline
pub fn print_endline() void {
    std.debug.print("\n", .{});
}

// ============================================
// Integer Print Functions
// ============================================

/// Print an integer with newline
pub fn print_int(n: isize) void {
    std.debug.print("{d}\n", .{n});
}

/// Print an unsigned integer with newline
pub fn print_uint(n: usize) void {
    std.debug.print("{d}\n", .{n});
}

/// Print an integer in hexadecimal
pub fn print_hex(n: usize) void {
    std.debug.print("0x{x}\n", .{n});
}

/// Print an integer in binary
pub fn print_bin(n: usize) void {
    std.debug.print("0b{b}\n", .{n});
}

// ============================================
// Float Print Functions
// ============================================

/// Print a float with newline
pub fn print_float(f: f64) void {
    std.debug.print("{d}\n", .{f});
}

/// Print a float with 2 decimal places
pub fn print_float2(f: f64) void {
    std.debug.print("{d:.2}\n", .{f});
}

// ============================================
// Boolean Print Functions
// ============================================

/// Print a boolean with newline
pub fn print_bool(b: bool) void {
    std.debug.print("{}\n", .{b});
}

// ============================================
// Character Print Functions
// ============================================

/// Print a single character
pub fn print_char(c: u8) void {
    std.debug.print("{c}", .{c});
}

/// Print a single character with newline
pub fn print_charln(c: u8) void {
    std.debug.print("{c}\n", .{c});
}

// ============================================
// Debug/Any Print Functions
// ============================================

/// Print any value using debug format
pub fn print_any(value: anytype) void {
    std.debug.print("{any}\n", .{value});
}

/// Print any value without newline
pub fn debug(value: anytype) void {
    std.debug.print("[DEBUG] {any}\n", .{value});
}

// ============================================
// Formatted Print (printf-style)
// ============================================

/// Print with format string and arguments
pub fn printf(comptime fmt: []const u8, args: anytype) void {
    std.debug.print(fmt, args);
}

// ============================================
// Test main function
// ============================================

pub fn main() !void {
    println("Hello from HAPL print module!");
    
    print_str("No newline: ");
    println("this continues.");
    
    print_int(42);
    print_int(-100);
    
    print_float(3.14159);
    print_float2(3.14159);
    
    print_bool(true);
    print_bool(false);
    
    print_hex(255);
    print_bin(10);
    
    print_char('A');
    print_endline();
    
    printf("Formatted: {s} = {d}\n", .{ "answer", 42 });
    
    println("=== Print module test complete! ===");
}
