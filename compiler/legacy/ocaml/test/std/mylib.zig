const std = @import("std");

// Primitives
pub fn add(a: i32, b: i32) i32 {
    return a + b;
}

pub fn isEven(n: i32) bool {
    return @mod(n, 2) == 0;
}

// Structs
pub const Point = struct { 
    x: i32, 
    y: i32 
};

pub fn createPoint(x: i32, y: i32) Point {
    return Point{ .x = x, .y = y };
}

pub fn addPoints(p1: Point, p2: Point) Point {
    return Point{ .x = p1.x + p2.x, .y = p1.y + p2.y };
}

pub fn pointToString(p: Point) void {
    std.debug.print("Point({d}, {d})\n", .{p.x, p.y});
}

// Enums
pub const Color = enum { Red, Green, Blue };

pub fn isRed(c: Color) bool {
    return c == Color.Red;
}

// Arrays / Slices
pub fn sumArray(arr: anytype) i32 {
    var sum: i32 = 0;
    inline for (arr) |item| {
        sum += item;
    }
    return sum;
}

pub fn printHelloWorld() void {
    std.debug.print("Hello, World from Zig!\n", .{});
}
