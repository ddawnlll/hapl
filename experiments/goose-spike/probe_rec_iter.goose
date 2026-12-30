// Probe: iterative explicit-stack version of the nesting walk — the
// expected workaround for deep recursion in parser/checker tree walks.
// No call recursion at all; the stack is one growable local.

import std;
import os;

fn arg_at(i: i64) -> u8[>..] {
    var a: u8[>..] = [];
    if i < arg_count() { arg(i, a); }
    return a;
}

fn main() {
    let path = arg_at(1);
    var text: u8[>..] = [];
    guard read_file(path, text) else { print("cannot read ", path); exit(1); };
    var stack: i64[>..] = [];
    var cur = 0;
    var best = 0;
    var total = 0;
    for c in text {
        if c == '(' {
            total += 1;
            cur += 1;
            stack.push(cur);
            if cur > best { best = cur; }
        } else if c == ')' {
            cur -= 1;
            if stack.len > 0 { stack.pop(); }
        }
    }
    print("maxdepth=", best, " opens=", total, " finalstack=", stack.len, " bytes=", text.len);
}
