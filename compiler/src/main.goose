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

fn file_stem_text(path: u8[:]) -> u8[:] {
    var base: u8[:] = path;
    var i = path.len - 1;
    while i >= 0 {
        if path[i] == '/' || path[i] == '\\' {
            base = path[i + 1..];
            break;
        }
        i -= 1;
    }
    var stem: u8[:] = base;
    var j = base.len - 1;
    while j >= 0 {
        if base[j] == '.' {
            if j > 0 {
                stem = base[..j];
            }
            break;
        }
        j -= 1;
    }
    return stem;
}

fn print_diags_human(cx: Cx&, lo: i64, hi: i64) {
    var i = lo;
    while i < hi {
        var out: u8[>..] = [];
        diag_human_into(cx, out, i);
        out.push('\n');
        write_stderr(out);
        i += 1;
    }
}

fn has_error_range(cx: Cx&, lo: i64, hi: i64) -> bool {
    var i = lo;
    while i < hi {
        if cx.diags[i].sev == SEV_ERROR { return true; }
        i += 1;
    }
    return false;
}

fn cmd_emit_c(cx: Cx&, path: u8[:], out_dir: u8[:], smt_on: bool) -> i64 {
    let file = load_one(cx, path);
    lex_and_parse_file(cx, file, 0);
    let _rlo, _rhi = resolve_program(cx);
    if has_error_range(cx, 0, cx.diags.len) {
        print_diags_human(cx, 0, cx.diags.len);
        return 1;
    }
    var chk = Chk {};
    special_symbols(cx, chk);
    typecheck_program(cx, chk);
    if has_error_range(cx, 0, cx.diags.len) {
        print_diags_human(cx, 0, cx.diags.len);
        return 1;
    }
    let _clo, _chi = analyze_contracts(cx, smt_on);
    if has_error_range(cx, 0, cx.diags.len) {
        print_diags_human(cx, 0, cx.diags.len);
        return 1;
    }
    let _alo, _ahi = verify_allocation_free(cx);
    if has_error_range(cx, 0, cx.diags.len) {
        print_diags_human(cx, 0, cx.diags.len);
        return 1;
    }
    let _rlo2, _rhi2 = verify_resource_budgets(cx);
    if has_error_range(cx, 0, cx.diags.len) {
        print_diags_human(cx, 0, cx.diags.len);
        return 1;
    }
    hlir_lower(cx);
    let _mlo, _mhi = analyze_memory(cx);
    if has_error_range(cx, 0, cx.diags.len) {
        print_diags_human(cx, 0, cx.diags.len);
        return 1;
    }
    var stems: dictionary<i64, i64> = dictionary<i64, i64> {};
    let stem_san = mir_sanitize(file_stem_text(path));
    var stem_text: const u8[:] = stem_san;
    stems.insert(file, mstr_intern(cx, stem_text));
    let mlo, mhi = lower_program_mlir(cx, stems);
    if has_error_range(cx, mlo, mhi) {
        print_diags_human(cx, mlo, mhi);
        return 1;
    }
    var names: StrRef[>..] = [];
    var texts: StrRef[>..] = [];
    cgen_emit_modules(cx, stem_text, names, texts);
    make_dir(out_dir);
    var oi = 0;
    while oi < names.len {
        var fpath: u8[>..] = [];
        fpath.append(out_dir);
        if fpath.len == 0 || fpath[fpath.len - 1] != '/' { fpath.push('/'); }
        fpath.append(arena_slice(names[oi].off, names[oi].len));
        if !write_file(fpath, arena_slice(texts[oi].off, texts[oi].len)) {
            var err: u8[>..] = [];
            format(err, "error[HAPL_CLI_IO]: cannot write ", fpath, "\n");
            write_stderr(err);
            return 1;
        }
        oi += 1;
    }
    // runtime copies (dev-shim resolution: CWD-relative candidates)
    let prefixes = ["compiler/runtime/", "../runtime/", "runtime/", "../../compiler/runtime/"];
    var pi = 0;
    var copied = false;
    while pi < prefixes.len && !copied {
        var hp: u8[>..] = [];
        hp.append(prefixes[pi]);
        hp.append("hapl_runtime.h");
        var htext: u8[>..] = [];
        if read_file(hp, htext) {
            var cp: u8[>..] = [];
            cp.append(prefixes[pi]);
            cp.append("hapl_runtime.c");
            var ctext: u8[>..] = [];
            if read_file(cp, ctext) {
                var op1: u8[>..] = [];
                op1.append(out_dir);
                if op1.len == 0 || op1[op1.len - 1] != '/' { op1.push('/'); }
                op1.append("hapl_runtime.h");
                write_file(op1, htext);
                var op2: u8[>..] = [];
                op2.append(out_dir);
                if op2.len == 0 || op2[op2.len - 1] != '/' { op2.push('/'); }
                op2.append("hapl_runtime.c");
                write_file(op2, ctext);
                copied = true;
            }
        }
        pi += 1;
    }
    if !copied {
        write_stderr("error[HAPL_CLI_IO]: cannot find hapl_runtime (run from repo root in dev shim)\n");
        return 1;
    }
    var ok: u8[>..] = [];
    ok.append(out_dir);
    ok.push('\n');
    write_stdout(ok);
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
    if cmd == "emit-c" {
        var path:    u8[>..] = [];
        var out_dir: u8[>..] = [];
        out_dir.append("hapl_build");
        var smt_on = false;
        {
            var ef: u8[>..] = [];
            if env("HAPL_VERIFY_SMT", ef) {
                if ef == "1" || ef == "true" { smt_on = true; }
            }
        }
        var i = 2;
        while i < arg_count() {
            let a = arg_at(i);
            if a == "--out" && i + 1 < arg_count() {
                out_dir.clear();
                out_dir.append(arg_at(i + 1));
                i += 1;
            } else if a == "--verify-smt" {
                smt_on = true;
            } else if path.len == 0 && a.len > 0 && a[0] != '-' {
                path.append(a);
            }
            i += 1;
        }
        if path.len == 0 {
            write_stderr("error[HAPL_CLI_USAGE]: emit-c requires a <file.hapl> argument\n");
            exit(1);
        }
        exit(cmd_emit_c(cx, path, out_dir, smt_on));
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
