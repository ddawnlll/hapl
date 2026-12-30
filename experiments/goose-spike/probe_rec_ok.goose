// Probe: recursive descent that keeps NO growable alive across the
// recursive call (cursor/text are globals; depth() returns a scalar).
// Also measure native-stack behavior on very deep input.

import std;
import os;

var text: u8[>..] = [];
var pos: i64 = 0;

recursive fn depth() -> i64 {
    var best = 0;
    while pos < text.len {
        let c = text[pos];
        pos += 1;
        if c == '(' {
            let d = depth() + 1;
            if d > best { best = d; }
        } else if c == ')' {
            return best;
        }
    }
    return best;
}

fn main() {
    let path = arg_at(1);
    guard read_file(path, text) else { print("cannot read ", path); exit(1); };
    print("maxdepth=", depth(), " bytes=", text.len);
}

fn arg_at(i: i64) -> u8[>..] {
    var a: u8[>..] = [];
    if i < arg_count() { arg(i, a); }
    return a;
}
