// Probe: extern fn to a sidecar C file (probe_rt.c) and to the real
// hapl_runtime.c, linked by `goose build` via probe_extern.build.

import std;

extern fn probe_add(a: i64, b: i64) -> i64 = "probe_add";
extern fn hapl_add_i64(a: i64, b: i64) -> i64;

fn main() {
    print("probe_add(2,3)=", probe_add(2, 3), " hapl_add_i64(40,2)=", hapl_add_i64(40, 2));
}
