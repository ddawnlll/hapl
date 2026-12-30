// haplc entry point (Goose implementation, goal mya8pt5b-5s07vr).
//
// DEV SHIMS while the port lands phase by phase:
//   frontend-check <file> [--json]  lex+parse+resolve only; prints the
//                                   JSON diagnostic document (or human
//                                   lines) for those phases. Exit 1 iff
//                                   any error diagnostic (frontend).
//   fmt [--check] <file>            canonical formatting (fmt.rs port).
// The real driver (check/emit-c/build/run/test/query/explain/fix/doc/
// lsp) replaces these shims in the driver task.

import std;
import os;
import dictionary;
import haplc from "./haplc";   // package root loads all sibling modules

fn arg_at(i: i64) -> u8[>..] {
    var a: u8[>..] = [];
    if i < arg_count() { arg(i, a); }
    return a;
}

fn load_one(cx: Cx&, path: u8[:]) -> i64 {
    var text: u8[>..] = [];
    guard read_file(path, text) else {
        var err: u8[>..] = [];
        format(err, "error[HAPL_CLI_IO]: cannot read ", path, "\n");
        write_stderr(err);
        exit(1);
    };
    return src_add(cx, path, text);
}

fn cmd_frontend_check(cx: Cx&, path: u8[:], json: bool) -> i64 {
    let file = load_one(cx, path);
    lex_and_parse_file(cx, file, 0);
    let _rlo, _rhi = resolve_program(cx);
    var has_error = false;
    var i = 0;
    while i < cx.diags.len {
        if cx.diags[i].sev == SEV_ERROR { has_error = true; }
        i += 1;
    }
    if json {
        var out: u8[>..] = [];
        render_json_range(cx, out, 0, cx.diags.len);
        out.push('\n');
        write_stdout(out);
    } else {
        var i2 = 0;
        while i2 < cx.diags.len {
            var out: u8[>..] = [];
            diag_human_into(cx, out, i2);
            out.push('\n');
            write_stdout(out);
            i2 += 1;
        }
    }
    if has_error { return 1; }
    return 0;
}

fn cmd_fmt(cx: Cx&, path: u8[:], check: bool) -> i64 {
    let file = load_one(cx, path);
    let lo = cx.diags.len;
    let _id_end = lex_and_parse_file(cx, file, 0);
    if diag_has_error_from(cx, lo, cx.diags.len) {
        // Rust fmt surfaces parse diagnostics and fails; approximate by
        // printing the JSON document to stderr (G5 driver will match
        // the real driver behavior exactly; shim is for differentials
        // on clean inputs).
        var out: u8[>..] = [];
        render_json_range(cx, out, lo, cx.diags.len);
        out.push('\n');
        write_stderr(out);
        return 1;
    }
    let text = format_program(cx, 0, cx.items.len);
    if check {
        var orig: u8[>..] = [];
        guard read_file(path, orig) else { return 1; }
        if text == orig { return 0; }
        var err: u8[>..] = [];
        format(err, "would reformat: ", path, "\n");
        write_stderr(err);
        return 1;
    }
    write_stdout(text);
    return 0;
}

fn cmd_check(cx: Cx&, path: u8[:], json: bool) -> i64 {
    let file = load_one(cx, path);
    lex_and_parse_file(cx, file, 0);
    let _rlo, _rhi = resolve_program(cx);
    var frontend_error = false;
    var i = 0;
    while i < cx.diags.len {
        if cx.diags[i].sev == SEV_ERROR { frontend_error = true; }
        i += 1;
    }
    if !frontend_error {
        var chk = Chk {};
        special_symbols(cx, chk);
        typecheck_program(cx, chk);
        var types_error = false;
        var ti = 0;
        while ti < cx.diags.len {
            if cx.diags[ti].sev == SEV_ERROR { types_error = true; }
            ti += 1;
        }
        if !types_error {
            var smt_flag: u8[>..] = [];
            var smt_on = false;
            if env("HAPL_VERIFY_SMT", smt_flag) {
                if smt_flag == "1" || smt_flag == "true" { smt_on = true; }
            }
            let _clo, _chi = analyze_contracts(cx, smt_on);
            var stage_error = false;
            var ci2 = 0;
            while ci2 < cx.diags.len {
                if cx.diags[ci2].sev == SEV_ERROR { stage_error = true; }
                ci2 += 1;
            }
            if !stage_error {
                let _alo, _ahi = verify_allocation_free(cx);
                var ci3 = 0;
                while ci3 < cx.diags.len {
                    if cx.diags[ci3].sev == SEV_ERROR { stage_error = true; }
                    ci3 += 1;
                }
            }
            if !stage_error {
                let _rlo, _rhi = verify_resource_budgets(cx);
                var ci4 = 0;
                while ci4 < cx.diags.len {
                    if cx.diags[ci4].sev == SEV_ERROR { stage_error = true; }
                    ci4 += 1;
                }
            }
            if !stage_error {
                hlir_lower(cx);
                let _mlo, _mhi = analyze_memory(cx);
            }
        }
    }
    var has_error = false;
    var j = 0;
    while j < cx.diags.len {
        if cx.diags[j].sev == SEV_ERROR { has_error = true; }
        j += 1;
    }
    if json {
        var out: u8[>..] = [];
        render_json_range(cx, out, 0, cx.diags.len);
        out.push('\n');
        write_stdout(out);
    } else {
        var k = 0;
        while k < cx.diags.len {
            var out2: u8[>..] = [];
            diag_human_into(cx, out2, k);
            out2.push('\n');
            write_stdout(out2);
            k += 1;
        }
    }
    if has_error { return 1; }
    return 0;
}

fn main() {
    var cx = Cx { sym_dict: dictionary<u8[:], i64> {} };
    let cmd = arg_at(1);
    if cmd == "version" || cmd == "--version" {
        print("haplc-goose-dev (frontend shim)");
        return;
    }
    if cmd == "frontend-check" {
        guard arg_count() > 2 else { write_stderr("usage: haplc frontend-check <file.hapl> [--json]\n"); exit(2); };
        var json = false;
        var i = 3;
        while i < arg_count() {
            if arg_at(i) == "--json" { json = true; }
            i += 1;
        }
        exit(cmd_frontend_check(cx, arg_at(2), json));
    }
    if cmd == "check" {
        guard arg_count() > 2 else { write_stderr("usage: haplc check <file.hapl> [--json]\n"); exit(2); };
        var json = false;
        var i = 3;
        while i < arg_count() {
            if arg_at(i) == "--json" { json = true; }
            i += 1;
        }
        exit(cmd_check(cx, arg_at(2), json));
    }
    if cmd == "fmt" {
        var check = false;
        var path: u8[>..] = [];
        var i = 2;
        while i < arg_count() {
            let a = arg_at(i);
            if a == "--check" { check = true; }
            else if path.len == 0 { path.append(a); }
            i += 1;
        }
        guard path.len > 0 else { write_stderr("usage: haplc fmt [--check] <file.hapl>\n"); exit(2); };
        exit(cmd_fmt(cx, path, check));
    }
    write_stderr("usage: haplc frontend-check|check|fmt|version (goose dev shim)\n");
    exit(2);
}
