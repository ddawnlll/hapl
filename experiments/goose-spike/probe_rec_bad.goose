// Probe (expected to FAIL compilation): a recursive function that keeps
// a growable local alive across the recursive call. Goose forbids this
// ("Recursive functions cannot keep growable data across a recursive
// call", goose homepage Limitations). Capture the exact error.

import std;

recursive fn dive(n: i64) -> i64 {
    var acc: i64[>..] = [];
    acc.push(n);
    if n > 0 {
        let m = dive(n - 1);
        acc.push(m);
    }
    return acc.len;
}

fn main() {
    print(dive(3));
}
