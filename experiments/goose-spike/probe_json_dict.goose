// Probe: LSP/query primitives — json.parse/member for incoming
// messages, json.format_string for outgoing diagnostics, and a
// dictionary<u8[:], i64> keyed by slices into one owned text buffer
// (the haplc interner/symbol-table shape).

import std;
import os;
import json;
import dictionary;

fn main() {
    // Parse an LSP-ish initialize request and pull fields out.
    let req = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"rootUri\":\"file:///tmp/x\"}}";
    var docpool: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let doc, err = json::parse(req, docpool, decoded);
    guard doc else { print("json parse error: ", err); exit(1); };
    let method, mok = json::as_string(json::member(doc, "method"));
    let id, iok = json::as_i64(json::member(doc, "id"));
    print("method_ok=", mok, " method=", method, " id_ok=", iok, " id=", id);

    // Format a diagnostic-ish JSON document with json.format_string.
    var out: u8[>..] = [];
    out.append("{\"schema\":1,\"diagnostics\":[{\"code\":");
    json::format_string(out, "HAPL_TYPE_MISMATCH");
    out.append(",\"message\":");
    json::format_string(out, "expected i32, found \"str\" \\ test");
    out.append("}]}\n");
    write_stdout(out);

    // Dictionary over slices into one owned buffer (interner shape).
    var text: u8[>..] = [];
    text.append("check check emit-c check\nbuild build\n");
    var counts = dictionary<u8[:], i64> {};
    var i = 0;
    while i < text.len {
        while i < text.len && (text[i] == ' ' || text[i] == '\n') { i += 1; }
        let start = i;
        while i < text.len && text[i] != ' ' && text[i] != '\n' { i += 1; }
        if i > start {
            let w = text[start..i];
            counts.update(w, 0) { it += 1; };
        }
    }
    let got = counts.get("check");
    if got { print("dict got=", got, " contains_build=", counts.contains("build")); }
    else { print("dict missing"); exit(1); }
}
