// Spike skeleton for the Goose haplc: proves args parsing, file IO,
// JSON diagnostic output, exit codes, and emit-c -> build -> run shape.
// Deliberately NOT a compiler: `check` only verifies brace balance.

import std;
import os;
import json;

fn diag_line(out: u8[>..]&, path: u8[:], code: u8[:], message: u8[:]) {
    out.append("{\"code\":");
    json::format_string(out, code);
    out.append(",\"message\":");
    json::format_string(out, message);
    out.append(",\"file\":");
    json::format_string(out, path);
    out.push('}');
}

fn read_or_report(path: u8[:], text: u8[>..]&) -> bool {
    guard read_file(path, text) else {
        var err: u8[>..] = [];
        format(err, "error[HAPL_CLI_IO]: cannot read ", path, "\n");
        write_stderr(err);
        return false;
    };
    return true;
}

fn cmd_check(path: u8[:]) -> i64 {
    var text: u8[>..] = [];
    guard read_or_report(path, text) else { return 1; };
    var open = 0;
    var bad = false;
    for c in text {
        if c == '{' { open += 1; }
        if c == '}' {
            open -= 1;
            if open < 0 { bad = true; }
        }
    }
    if open != 0 { bad = true; }
    var out: u8[>..] = [];
    out.append("{\"schema\":1,\"diagnostics\":[");
    if bad {
        var msg: u8[>..] = [];
        format(msg, "unbalanced braces in ", text.len, " bytes (spike check only)");
        diag_line(out, path, "HAPL_PARSE_UNBALANCED", msg);
    }
    out.append("]}\n");
    write_stdout(out);
    if bad { return 1; }
    return 0;
}

fn cmd_emit_c(path: u8[:], outdir: u8[:]) -> i64 {
    var text: u8[>..] = [];
    guard read_or_report(path, text) else { return 1; };
    make_dir(outdir);
    var cpath: u8[>..] = [];
    cpath.append(outdir);
    if cpath.len > 0 && cpath[cpath.len - 1] != '/' { cpath.push('/'); }
    cpath.append("prog.c");
    var csrc: u8[>..] = [];
    format(csrc, "/* spike emit-c from ", path, " (", text.len, " bytes) */\n");
    csrc.append("#include <stdio.h>\n");
    csrc.append("int main(void) { printf(\"Hello from HAPL!\\n\"); return 0; }\n");
    guard write_file(cpath, csrc) else {
        var err: u8[>..] = [];
        format(err, "error[HAPL_CLI_IO]: cannot write ", cpath, "\n");
        write_stderr(err);
        return 1;
    };
    var ok: u8[>..] = [];
    format(ok, "wrote ", cpath, "\n");
    write_stdout(ok);
    return 0;
}

fn arg_at(i: i64) -> u8[>..] {
    var a: u8[>..] = [];
    if i < arg_count() { arg(i, a); }
    return a;
}

fn usage() -> i64 {
    write_stderr("usage: spike_haplc check|emit-c <file.hapl> [--out dir] | version\n");
    return 2;
}

fn main() {
    let cmd = arg_at(1);
    if cmd == "version" {
        print("haplc-goose-spike 0.2.0-dev (goose spike, not a compiler)");
        return;
    }
    if cmd == "check" {
        guard arg_count() > 2 else { exit(usage()); };
        exit(cmd_check(arg_at(2)));
    }
    if cmd == "emit-c" {
        guard arg_count() > 2 else { exit(usage()); };
        var outdir: u8[>..] = [];
        outdir.append("hapl_build");
        var i = 3;
        while i < arg_count() {
            let a = arg_at(i);
            if a == "--out" && i + 1 < arg_count() {
                outdir.clear();
                outdir.append(arg_at(i + 1));
                i += 1;
            }
            i += 1;
        }
        exit(cmd_emit_c(arg_at(2), outdir));
    }
    exit(usage());
}
