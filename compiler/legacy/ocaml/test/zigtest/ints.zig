const std = @import("std");

test "all Zig integer types" {

    // --------------------------------------------------
    // 1. Signed fixed-width integers
    // --------------------------------------------------
    const i8_val: i8 = -128;
    const i16_val: i16 = -32768;
    const i32_val: i32 = -2147483648;
    const i64_val: i64 = -9223372036854775808;
    const i128_val: i128 = -170141183460469231731687303715884105728;

    const i3_val: i3 = -4;      // -4..3
    const i13_val: i13 = -4096; // -4096..4095

    _ = i8_val;
    _ = i16_val;
    _ = i32_val;
    _ = i64_val;
    _ = i128_val;
    _ = i3_val;
    _ = i13_val;

    // --------------------------------------------------
    // 2. Unsigned fixed-width integers
    // --------------------------------------------------
    const u8_val: u8 = 255;
    const u16_val: u16 = 65535;
    const u32_val: u32 = 4294967295;
    const u64_val: u64 = 18446744073709551615;
    const u128_val: u128 = 340282366920938463463374607431768211455;

    const u1_val: u1 = 1;
    const u5_val: u5 = 31;
    const u9_val: u9 = 511;

    _ = u8_val;
    _ = u16_val;
    _ = u32_val;
    _ = u64_val;
    _ = u128_val;
    _ = u1_val;
    _ = u5_val;
    _ = u9_val;

    // --------------------------------------------------
    // 3. Pointer-sized integers
    // --------------------------------------------------
    const usize_val: usize = 12345;
    const isize_val: isize = -12345;

    _ = usize_val;
    _ = isize_val;

    // --------------------------------------------------
    // 4. comptime_int
    // --------------------------------------------------
    const big_number = 1 << 200; // comptime_int
    comptime {
        if (big_number <= 0) @compileError("impossible");
    }

    const big_u64: u64 = 1 << 63;
    _ = big_u64;

    // --------------------------------------------------
    // 5. C ABI integer types
    // --------------------------------------------------
    const c = std.c;

    const c_char_val: c.char = 0;
    const c_short_val: c.short = 1;
    const c_ushort_val: c.ushort = 2;
    const c_int_val: c.int = 3;
    const c_uint_val: c.uint = 4;
    const c_long_val: c.long = 5;
    const c_ulong_val: c.ulong = 6;
    const c_longlong_val: c.longlong = 7;
    const c_ulonglong_val: c.ulonglong = 8;

    _ = c_char_val;
    _ = c_short_val;
    _ = c_ushort_val;
    _ = c_int_val;
    _ = c_uint_val;
    _ = c_long_val;
    _ = c_ulong_val;
    _ = c_longlong_val;
    _ = c_ulonglong_val;

    // --------------------------------------------------
    // 6. Zero-bit integers
    // --------------------------------------------------
    const one_value: u0 = 0;
    _ = one_value;
    // i0 cannot exist

    // --------------------------------------------------
    // 7. Enum-backed integers
    // --------------------------------------------------
    const Color = enum(u8) {
        red = 1,
        green = 2,
        blue = 3,
    };

    const color: Color = .green;
    const color_int: u8 = @intFromEnum(color);
    try std.testing.expect(color_int == 2);

    // --------------------------------------------------
    // 8. Boolean
    // --------------------------------------------------
    const flag: bool = true;
    try std.testing.expect(flag);
}

pub fn main()void{}