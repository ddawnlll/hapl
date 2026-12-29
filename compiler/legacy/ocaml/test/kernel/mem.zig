pub fn write_volatile(addr: i64, val: i64) void {
    const ptr: *volatile u8 = @ptrFromInt(@as(usize, @intCast(addr)));
    ptr.* = @as(u8, @intCast(val));
}

pub fn fill_memory(base: i64, count: i64, val: i64, step: i64) void {
    var i: i64 = 0;
    while (i < count) : (i += 1) {
        write_volatile(base + (i * step), val);
    }
}
