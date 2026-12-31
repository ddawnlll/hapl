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
    let _loaded = load_program(cx, path);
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

fn file_stem_text(path: u8[:]) -> const u8[:] {
    var base: const u8[:] = path;
    var i = path.len - 1;
    while i >= 0 {
        if path[i] == '/' || path[i] == '\\' {
            base = path[i + 1..];
            break;
        }
        i -= 1;
    }
    var stem: const u8[:] = base;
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
    let _loaded = load_program(cx, path);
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
    module_stems_into(cx, stems);
    let stem_san = mir_sanitize(file_stem_text(path));
    var stem_text: const u8[:] = stem_san;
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

// ---- real driver (G5b; replaces dev shims per command) ----

root struct Manifest {
    name:        const u8[:] = "",
    entry:       const u8[:] = "",
    opt_dev:     const u8[:] = "",
    opt_release: const u8[:] = "",
}

fn drv_arg_copy(i: i64) -> u8[:] {
    var a: u8[>..] = [];
    arg(i, a);
    return ld_arena_copy(a);
}

fn drv_has_flag(lo: i64, hi: i64, flag: u8[:]) -> bool {
    var i = lo;
    while i < hi {
        if arg_at(i) == flag { return true; }
        i += 1;
    }
    return false;
}

fn drv_flag_value(lo: i64, hi: i64, flag: u8[:], out: u8[>..]&) -> bool {
    var i = lo;
    while i < hi {
        if arg_at(i) == flag && i + 1 < hi {
            out.append(arg_at(i + 1));
            return true;
        }
        i += 1;
    }
    return false;
}

fn drv_positional(lo: i64, hi: i64, out: u8[:][>..]&) {
    var i = lo;
    while i < hi {
        let a = arg_at(i);
        if a == "--out" || a == "--cc" || a == "--out-dir" {
            i += 2;
            continue;
        }
        if a.len == 0 || a[0] != '-' {
            out.push(drv_arg_copy(i));
        }
        i += 1;
    }
}

fn drv_opt_flag(lo: i64, hi: i64, out: u8[>..]&) -> bool {
    var i = lo;
    while i < hi {
        let a = arg_at(i);
        if a.len >= 2 && a[0] == '-' && a[1] == 'O' {
            out.append(a);
            return true;
        }
        i += 1;
    }
    return false;
}

fn drv_is_windows() -> bool {
    var v: u8[>..] = [];
    if env("OS", v) && v == "Windows_NT" { return true; }
    return false;
}

fn drv_contains(text: u8[:], needle: u8[:]) -> bool {
    if needle.len == 0 { return true; }
    var i = 0;
    while i + needle.len <= text.len {
        var j = 0;
        var ok = true;
        while j < needle.len {
            if text[i + j] != needle[j] { ok = false; break; }
            j += 1;
        }
        if ok { return true; }
        i += 1;
    }
    return false;
}

fn drv_push_arg(argv: const u8[:][>..]&, text: u8[:]) {
    argv.push(ld_arena_copy(text));
}

fn drv_mkdir_p(path: u8[:]) {
    if path.len == 0 || path == "." { return; }
    var i = 0;
    while i < path.len {
        if path[i] == '/' || path[i] == '\\' {
            if i > 0 { make_dir(path[..i]); }
        }
        i += 1;
    }
    make_dir(path);
}

recursive fn drv_remove_all(path: u8[:]) -> bool {
    if is_dir(path) {
        var names_copy: const u8[:] = "";
        {
            var names: u8[>..] = [];
            if list_dir(path, names) {
                names_copy = ld_arena_copy(names);
            }
        }
        if names_copy.len > 0 || is_dir(path) {
            var i = 0;
            while i < names_copy.len {
                var j = i;
                while j < names_copy.len && names_copy[j] != '\n' { j += 1; }
                if j > i {
                    var child_copy: const u8[:] = "";
                    {
                        var child: u8[>..] = [];
                        child.append(path);
                        if child.len == 0 || (child[child.len - 1] != '/' && child[child.len - 1] != '\\') { child.push('/'); }
                        child.append(names_copy[i..j]);
                        child_copy = ld_arena_copy(child);
                    }
                    drv_remove_all(child_copy);
                }
                i = j + 1;
            }
        }
        return delete_dir(path);
    }
    if file_exists(path) { return delete_file(path); }
    return true;
}

fn drv_manifest_defaults(man: Manifest&, manifest_path: u8[:]) {
    var dir: u8[>..] = [];
    ld_dir_of(manifest_path, dir);
    var base: u8[>..] = [];
    ld_file_stem(dir, base);
    if base.len == 0 { base.append("hapl-app"); }
    man.name = ld_arena_copy(base);
    man.entry = ld_arena_copy("src/main.hapl");
    man.opt_dev = ld_arena_copy("0");
    man.opt_release = ld_arena_copy("2");
}

fn drv_trim_bounds(text: u8[:], lo: i64, hi: i64) -> i64, i64 {
    var a = lo;
    var b = hi;
    while a < b && (text[a] == ' ' || text[a] == '\t' || text[a] == '\r') { a += 1; }
    while b > a && (text[b - 1] == ' ' || text[b - 1] == '\t' || text[b - 1] == '\r') { b -= 1; }
    return a, b;
}

fn drv_parse_manifest(text: u8[:], manifest_path: u8[:], man: Manifest&) -> bool {
    drv_manifest_defaults(man, manifest_path);
    var section: const u8[:] = "";
    var i = 0;
    while i < text.len {
        var j = i;
        while j < text.len && text[j] != '\n' { j += 1; }
        let tlo0, thi0 = drv_trim_bounds(text, i, j);
        if tlo0 < thi0 {
            let c = text[tlo0];
            if c != '#' {
                if c == '[' && text[thi0 - 1] == ']' {
                    section = ld_arena_copy(text[tlo0 + 1..thi0 - 1]);
                } else {
                    var eq = -1;
                    var k = tlo0;
                    while k < thi0 {
                        if text[k] == '=' { eq = k; break; }
                        k += 1;
                    }
                    if eq < 0 { return false; }
                    let klo, khi = drv_trim_bounds(text, tlo0, eq);
                    var vlo, vhi = drv_trim_bounds(text, eq + 1, thi0);
                    if vhi - vlo >= 2 && text[vlo] == '"' && text[vhi - 1] == '"' {
                        vlo += 1;
                        vhi -= 1;
                    }
                    let key: const u8[:] = text[klo..khi];
                    let val: const u8[:] = text[vlo..vhi];
                    if section == "project" && key == "name" { man.name = ld_arena_copy(val); }
                    else if section == "project" && key == "entry" { man.entry = ld_arena_copy(val); }
                    else if section == "profile.dev" && key == "opt" { man.opt_dev = ld_arena_copy(val); }
                    else if section == "profile.release" && key == "opt" { man.opt_release = ld_arena_copy(val); }
                }
            }
        }
        i = j + 1;
    }
    return true;
}

fn drv_find_project(start: u8[:], root_out: u8[>..]&, man: Manifest&) -> bool {
    var cur: const u8[:] = ld_arena_copy(start);
    if file_exists(cur) {
        var dbuf: u8[>..] = [];
        ld_dir_of(cur, dbuf);
        if dbuf.len == 0 { dbuf.append("."); }
        cur = ld_arena_copy(dbuf);
    }
    var iter_count = 0;
    while iter_count < 128 {
        iter_count += 1;
        var cand: u8[>..] = [];
        ld_join(cur, "hapl.toml", cand);
        if file_exists(cand) {
            var text: u8[>..] = [];
            if !read_file(cand, text) { return false; }
            var cand_copy: u8[>..] = [];
            cand_copy.append(cand);
            if !drv_parse_manifest(text, cand_copy, man) { return false; }
            root_out.append(cur);
            return true;
        }
        var pbuf: u8[>..] = [];
        ld_dir_of(cur, pbuf);
        if pbuf.len == 0 {
            if cur == "." { return false; }
            cur = ld_arena_copy(".");
            continue;
        }
        if pbuf == cur { return false; }
        cur = ld_arena_copy(pbuf);
    }
    return false;
}

fn drv_profile_opt(man: Manifest&, release: bool, lo: i64, hi: i64, out: u8[>..]&) {
    var o: u8[>..] = [];
    if drv_opt_flag(lo, hi, o) {
        out.append(o);
        return;
    }
    let raw: const u8[:] = if release { man.opt_release } else { man.opt_dev };
    if raw == "0" { out.append("-O0"); }
    else if raw == "2" { out.append("-O2"); }
    else if raw == "s" { out.append("-Os"); }
    else if raw.len > 0 && raw[0] == '-' { out.append(raw); }
    else if release { out.append("-O2"); }
    else { out.append("-O0"); }
}

fn drv_smt_on(lo: i64, hi: i64) -> bool {
    if drv_has_flag(lo, hi, "--verify-smt") { return true; }
    var v: u8[>..] = [];
    if env("HAPL_VERIFY_SMT", v) && (v == "1" || v == "true") { return true; }
    return false;
}

fn drv_cc(lo: i64, hi: i64, out: u8[>..]&) {
    if drv_flag_value(lo, hi, "--cc", out) { return; }
    var v: u8[>..] = [];
    if env("CC", v) && v.len > 0 {
        out.append(v);
        return;
    }
    // Probe cc/gcc/clang (Goose stdlib has no PATH lookup); first
    // candidate answering --version wins. Falls back to "cc" so the
    // failure diagnostic names the conventional default.
    var cands: const u8[:][>..] = ["cc", "gcc", "clang"];
    var ci = 0;
    while ci < cands.len {
        var argv: const u8[:][>..] = [];
        argv.push(cands[ci]);
        argv.push("--version");
        var sout: u8[>..] = [];
        var serr: u8[>..] = [];
        let rc = spawn_capture(argv, "", "", sout, serr);
        if rc == 0 {
            out.append(cands[ci]);
            return;
        }
        ci += 1;
    }
    out.append("cc");
}

fn drv_pipeline(cx: Cx&, path: u8[:], smt_on: bool) -> bool {
    let _loaded = load_program(cx, path);
    let _rlo, _rhi = resolve_program(cx);
    if has_error_range(cx, 0, cx.diags.len) { return false; }
    var chk = Chk {};
    special_symbols(cx, chk);
    typecheck_program(cx, chk);
    if has_error_range(cx, 0, cx.diags.len) { return false; }
    let _clo, _chi = analyze_contracts(cx, smt_on);
    if has_error_range(cx, 0, cx.diags.len) { return false; }
    let _alo, _ahi = verify_allocation_free(cx);
    if has_error_range(cx, 0, cx.diags.len) { return false; }
    let _rlo2, _rhi2 = verify_resource_budgets(cx);
    if has_error_range(cx, 0, cx.diags.len) { return false; }
    hlir_lower(cx);
    let _mlo, _mhi = analyze_memory(cx);
    if has_error_range(cx, 0, cx.diags.len) { return false; }
    return true;
}

fn drv_lower(cx: Cx&) -> bool {
    var stems: dictionary<i64, i64> = dictionary<i64, i64> {};
    module_stems_into(cx, stems);
    let mlo, mhi = lower_program_mlir(cx, stems);
    if has_error_range(cx, mlo, mhi) { return false; }
    return true;
}

fn drv_print_diags(cx: Cx&, json: bool) {
    if json {
        var out: u8[>..] = [];
        render_json_range(cx, out, 0, cx.diags.len);
        out.push('\n');
        write_stdout(out);
    } else {
        print_diags_human(cx, 0, cx.diags.len);
    }
}

fn drv_copy_runtime(out_dir: u8[:]) -> bool {
    var prefixes: const u8[:][>..] = [];
    var exe: u8[>..] = [];
    arg(0, exe);
    var exedir: u8[>..] = [];
    ld_dir_of(exe, exedir);
    if exedir.len > 0 {
        var p1: u8[>..] = [];
        ld_join(exedir, "runtime/", p1);
        prefixes.push(ld_arena_copy(p1));
        var e2: u8[>..] = [];
        ld_join(exedir, "../runtime/", e2);
        prefixes.push(ld_arena_copy(e2));
        var e3: u8[>..] = [];
        ld_join(exedir, "../../compiler/runtime/", e3);
        prefixes.push(ld_arena_copy(e3));
        var e4: u8[>..] = [];
        ld_join(exedir, "../compiler/runtime/", e4);
        prefixes.push(ld_arena_copy(e4));
        var e5: u8[>..] = [];
        ld_join(exedir, "../../runtime/", e5);
        prefixes.push(ld_arena_copy(e5));
    }
    prefixes.push("compiler/runtime/");
    prefixes.push("../runtime/");
    prefixes.push("runtime/");
    prefixes.push("../../compiler/runtime/");
    var pi = 0;
    while pi < prefixes.len {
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
                if !write_file(op1, htext) { return false; }
                var op2: u8[>..] = [];
                op2.append(out_dir);
                if op2.len == 0 || op2[op2.len - 1] != '/' { op2.push('/'); }
                op2.append("hapl_runtime.c");
                if !write_file(op2, ctext) { return false; }
                return true;
            }
        }
        pi += 1;
    }
    return false;
}

fn drv_write_emit(cx: Cx&, path: u8[:], out_dir: u8[:], srcs: u8[:][>..]&) -> bool {
    let stem_san = mir_sanitize(file_stem_text(path));
    var stem_text: const u8[:] = stem_san;
    var names: StrRef[>..] = [];
    var texts: StrRef[>..] = [];
    cgen_emit_modules(cx, stem_text, names, texts);
    drv_mkdir_p(out_dir);
    var oi = 0;
    while oi < names.len {
        var fpath: u8[>..] = [];
        fpath.append(out_dir);
        if fpath.len == 0 || fpath[fpath.len - 1] != '/' { fpath.push('/'); }
        fpath.append(arena_slice(names[oi].off, names[oi].len));
        if !write_file(fpath, arena_slice(texts[oi].off, texts[oi].len)) {
            var err: u8[>..] = [];
            format(err, "error[HAPL_IO_WRITE_FAILED]: cannot write ", fpath, "\n");
            write_stderr(err);
            return false;
        }
        if ld_ends_with(fpath, ".c") {
            srcs.push(ld_arena_copy(fpath));
        }
        oi += 1;
    }
    if !drv_copy_runtime(out_dir) {
        write_stderr("error[HAPL_CLI_IO]: cannot find hapl_runtime (looked next to the executable and in ./compiler/runtime)\n");
        return false;
    }
    return true;
}

fn drv_fail_print(cx: Cx&, quiet: bool) {
    if quiet { return; }
    print_diags_human(cx, 0, cx.diags.len);
}

fn drv_build_exe(cx: Cx&, entry: u8[:], out_exe: u8[:], out_dir: u8[:], cc: u8[:], opt: u8[:], sanitize: bool, freestanding: bool, nostdlib: bool, smt_on: bool, quiet: bool) -> i64 {
    if !drv_pipeline(cx, entry, smt_on) {
        drv_fail_print(cx, quiet);
        return 1;
    }
    if !drv_lower(cx) {
        drv_fail_print(cx, quiet);
        return 1;
    }
    if !cx.mir_has_main {
        let d = diag_error(cx, "HAPL_BACKEND_NO_MAIN", "no `main` function found; build requires pub abstraction main of lambda() -> Int32 (or -> Void)");
        drv_fail_print(cx, quiet);
        return 1;
    }
    var srcs: u8[:][>..] = [];
    if !drv_write_emit(cx, entry, out_dir, srcs) {
        return 1;
    }
    let is_cl = drv_contains(cc, "cl") && !drv_contains(cc, "clang");
    if is_cl && (sanitize || freestanding) {
        let d = diag_error(cx, "HAPL_CLI_USAGE", "--sanitize/--freestanding are not supported with MSVC cl");
        drv_fail_print(cx, quiet);
        return 1;
    }
    var argv: const u8[:][>..] = [];
    drv_push_arg(argv, cc);
    var runtime_c: u8[>..] = [];
    runtime_c.append(out_dir);
    if runtime_c.len == 0 || runtime_c[runtime_c.len - 1] != '/' { runtime_c.push('/'); }
    runtime_c.append("hapl_runtime.c");
    if is_cl {
        drv_push_arg(argv, "/std:c17");
        drv_push_arg(argv, "/W4");
        drv_push_arg(argv, "/WX");
        if opt == "-O0" { drv_push_arg(argv, "/Od"); }
        else { drv_push_arg(argv, "/O2"); }
        var fe: u8[>..] = [];
        format(fe, "/Fe:", out_exe);
        drv_push_arg(argv, fe);
        var si = 0;
        while si < srcs.len { drv_push_arg(argv, srcs[si]); si += 1; }
        drv_push_arg(argv, runtime_c);
        if nostdlib { drv_push_arg(argv, "/NODEFAULTLIB"); }
        drv_push_arg(argv, "ws2_32.lib");
    } else {
        drv_push_arg(argv, "-std=c17");
        drv_push_arg(argv, opt);
        drv_push_arg(argv, "-Wall");
        drv_push_arg(argv, "-Wextra");
        drv_push_arg(argv, "-Werror");
        drv_push_arg(argv, "-Wpedantic");
        if freestanding {
            drv_push_arg(argv, "-DHAPL_FREESTANDING");
            drv_push_arg(argv, "-fno-stack-protector");
            drv_push_arg(argv, "-fno-builtin");
            drv_push_arg(argv, "-fno-stack-clash-protection");
        }
        if sanitize {
            drv_push_arg(argv, "-fsanitize=address,undefined");
            drv_push_arg(argv, "-fno-sanitize-recover=all");
        }
        if nostdlib {
            drv_push_arg(argv, "-nostdlib");
            drv_push_arg(argv, "-DHAPL_NOSTDLIB_ENTRY");
            drv_push_arg(argv, "-static");
        }
        drv_push_arg(argv, "-o");
        drv_push_arg(argv, out_exe);
        var si2 = 0;
        while si2 < srcs.len { drv_push_arg(argv, srcs[si2]); si2 += 1; }
        drv_push_arg(argv, runtime_c);
        if !nostdlib { drv_push_arg(argv, "-lm"); }
        if !freestanding && !nostdlib { drv_push_arg(argv, "-pthread"); }
        if drv_is_windows() { drv_push_arg(argv, "-lws2_32"); }
    }
    let rc = spawn_run(argv, "");
    if rc == -1 || rc == -2 {
        var msg: u8[>..] = [];
        format(msg, "cannot run '", cc, "'");
        let d = diag_error(cx, "HAPL_C_COMPILER_NOT_FOUND", msg);
        drv_fail_print(cx, quiet);
        return 1;
    }
    if rc != 0 {
        var msg2: u8[>..] = [];
        format(msg2, "C compiler exited with exit status: ", rc);
        let d = diag_error(cx, "HAPL_C_BUILD_FAILED", msg2);
        drv_fail_print(cx, quiet);
        return 1;
    }
    return 0;
}

fn drv_print_help() {
    write_stdout("haplc — HAPL compiler (Goose implementation)\n\nUsage:\n  haplc --version\n  haplc new <name> | haplc init\n  haplc check [<file.hapl>] [--json] [--verify-smt]\n  haplc emit-c <file.hapl> [--out <dir>]\n  haplc build [<file.hapl>] [--release] [--out <exe>] [--cc <compiler>] [-O0|-O2|-Os]\n              [--sanitize] [--freestanding] [--nostdlib] [--verify-smt]\n  haplc run [<file.hapl>] [-- <args...>]\n  haplc test [<file.hapl>] [--json]\n  haplc fmt [--check] [<files...>]\n  haplc query type|symbols|definition|references|contract|context <file.hapl>[:<byte>] [name]\n  haplc explain <CODE> [--json]\n  haplc fix <file.hapl> [--dry-run|--safe|--all]\n  haplc doc [<file.hapl>] [--out <dir>]\n  haplc lint [--deny-warnings] [--json] [<files...>]\n  haplc clean\n  haplc lsp\n\nFlags:\n  --json          Emit diagnostics as a single JSON document (schema: 1)\n  --out <path>    Output directory (emit-c, default: hapl_build)\n                  or executable path (build, default: <file-stem>)\n  --cc <cmd>      C compiler to invoke (default: $CC or cc; MSVC `cl` supported)\n  --sanitize      Build with AddressSanitizer + UndefinedBehaviorSanitizer\n  --freestanding  Compile with -DHAPL_FREESTANDING (static arena, no libc I/O)\n  --nostdlib      Link without the default C runtime (kernel linking; you supply the entry point)\n");
}

fn drv_basename(path: u8[:], out: u8[>..]&) {
    var base: const u8[:] = path;
    var i = path.len - 1;
    while i >= 0 {
        if path[i] == '/' || path[i] == '\\' {
            base = path[i + 1..];
            break;
        }
        i -= 1;
    }
    out.append(base);
}

fn drv_resolve_entry(lo: i64, hi: i64, entry_out: u8[>..]&, root_out: u8[>..]&, man: Manifest&) -> bool {
    var pos: u8[:][>..] = [];
    drv_positional(lo, hi, pos);
    if pos.len > 0 {
        entry_out.append(pos[0]);
        drv_manifest_defaults(man, pos[0]);
        return true;
    }
    if !drv_find_project(".", root_out, man) {
        write_stderr("error[HAPL_CLI_USAGE]: no <file.hapl> argument and no hapl.toml found in this directory or parents (use `haplc new <name>` to scaffold a project)\n");
        return false;
    }
    ld_join(root_out, man.entry, entry_out);
    return true;
}

fn cmd_check_drv(cx: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    let json = drv_has_flag(lo, hi, "--json");
    let smt_on = drv_smt_on(lo, hi);
    var pos: u8[:][>..] = [];
    drv_positional(lo, hi, pos);
    if pos.len == 0 {
        let d = diag_error(cx, "HAPL_CLI_USAGE", "check requires a <file.hapl> argument");
        drv_print_diags(cx, json);
        return 1;
    }
    var ok = drv_pipeline(cx, pos[0], smt_on);
    if ok { ok = drv_lower(cx); }
    if ok {
        let d = diag_new(cx, SEV_WARNING, "HAPL_NOTE_CODEGEN_AVAILABLE", "all compiler phases passed (lex/parse/resolve/typecheck/contracts/memory/MLIR); use `emit-c` or `build` to generate C");
    }
    drv_print_diags(cx, json);
    if has_error_range(cx, 0, cx.diags.len) { return 1; }
    return 0;
}

fn cmd_emit_c_drv(cx: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    let smt_on = drv_smt_on(lo, hi);
    var pos: u8[:][>..] = [];
    drv_positional(lo, hi, pos);
    if pos.len == 0 {
        write_stderr("error[HAPL_CLI_USAGE]: emit-c requires a <file.hapl> argument\n");
        return 1;
    }
    var out_dir: u8[>..] = [];
    if !drv_flag_value(lo, hi, "--out", out_dir) { out_dir.append("hapl_build"); }
    var ok = drv_pipeline(cx, pos[0], smt_on);
    if ok { ok = drv_lower(cx); }
    print_diags_human(cx, 0, cx.diags.len);
    if !ok { return 1; }
    var srcs: u8[:][>..] = [];
    if !drv_write_emit(cx, pos[0], out_dir, srcs) { return 1; }
    var i = 0;
    while i < srcs.len {
        var line: u8[>..] = [];
        line.append(srcs[i]);
        line.push('\n');
        write_stdout(line);
        i += 1;
    }
    return 0;
}

fn drv_out_paths(root: u8[:], has_root: bool, entry: u8[:], out_flag: u8[:], has_out: bool, out_dir: u8[>..]&, out_exe: u8[>..]&) {
    var stem: u8[>..] = [];
    ld_file_stem(entry, stem);
    if stem.len == 0 { stem.append("main"); }
    if has_root {
        var td: u8[>..] = [];
        ld_join(root, "target", td);
        out_dir.append(td);
        if has_out {
            out_exe.append(out_flag);
        } else {
            ld_join(td, stem, out_exe);
        }
    } else {
        out_dir.append("hapl_build");
        if has_out {
            out_exe.append(out_flag);
        } else {
            out_exe.append(stem);
        }
    }
}

fn cmd_build_drv(cx: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    let smt_on = drv_smt_on(lo, hi);
    var man = Manifest {};
    var rootbuf: u8[>..] = [];
    var entry: u8[>..] = [];
    if !drv_resolve_entry(lo, hi, entry, rootbuf, man) { return 1; }
    let has_root = rootbuf.len > 0;
    let release = drv_has_flag(lo, hi, "--release");
    var opt: u8[>..] = [];
    drv_profile_opt(man, release, lo, hi, opt);
    var cc: u8[>..] = [];
    drv_cc(lo, hi, cc);
    var out_flag: u8[>..] = [];
    let has_out = drv_flag_value(lo, hi, "--out", out_flag);
    var out_dir: u8[>..] = [];
    var out_exe: u8[>..] = [];
    drv_out_paths(rootbuf, has_root, entry, out_flag, has_out, out_dir, out_exe);
    let rc = drv_build_exe(cx, entry, out_exe, out_dir, cc, opt, drv_has_flag(lo, hi, "--sanitize"), drv_has_flag(lo, hi, "--freestanding"), drv_has_flag(lo, hi, "--nostdlib"), smt_on, false);
    if rc == 0 {
        var line: u8[>..] = [];
        line.append(out_exe);
        line.push('\n');
        write_stdout(line);
    }
    return rc;
}

fn cmd_run_drv(cx: Cx&) -> i64 {
    let lo = 2;
    let hi_full = arg_count();
    var split = hi_full;
    var i = lo;
    while i < hi_full {
        if arg_at(i) == "--" { split = i; break; }
        i += 1;
    }
    let smt_on = drv_smt_on(lo, split);
    var man = Manifest {};
    var rootbuf: u8[>..] = [];
    var entry: u8[>..] = [];
    if !drv_resolve_entry(lo, split, entry, rootbuf, man) { return 1; }
    let has_root = rootbuf.len > 0;
    var opt: u8[>..] = [];
    drv_profile_opt(man, false, lo, split, opt);
    var cc: u8[>..] = [];
    drv_cc(lo, split, cc);
    var no_out: u8[>..] = [];
    var out_dir: u8[>..] = [];
    var out_exe: u8[>..] = [];
    drv_out_paths(rootbuf, has_root, entry, no_out, false, out_dir, out_exe);
    let rc = drv_build_exe(cx, entry, out_exe, out_dir, cc, opt, false, false, false, smt_on, false);
    if rc != 0 { return 1; }
    var argv: const u8[:][>..] = [];
    var exe_arg: u8[>..] = [];
    // POSIX execvp PATH-searches bare names; a just-built exe in the
    // cwd needs an explicit ./ prefix (Windows CreateProcess finds
    // it via the cwd, which masked this on Windows dev).
    var has_sep = false;
    var si3 = 0;
    while si3 < out_exe.len {
        if out_exe[si3] == '/' || out_exe[si3] == '\\' { has_sep = true; break; }
        si3 += 1;
    }
    if !has_sep { exe_arg.append("./"); }
    exe_arg.append(out_exe);
    argv.push(ld_arena_copy(exe_arg));
    var j = split + 1;
    while j < hi_full {
        argv.push(drv_arg_copy(j));
        j += 1;
    }
    let src2 = spawn_run(argv, "");
    if src2 < 0 {
        var err: u8[>..] = [];
        format(err, "error[HAPL_CLI_RUN_FAILED]: cannot run ", out_exe, "\n");
        write_stderr(err);
        return 1;
    }
    return src2;
}

recursive fn drv_collect(dir: u8[:], mode: i64, out: u8[:][>..]&) {
    var names_copy: const u8[:] = "";
    {
        var names: u8[>..] = [];
        if !list_dir(dir, names) { return; }
        names_copy = ld_arena_copy(names);
    }
    var i = 0;
    while i < names_copy.len {
        var j = i;
        while j < names_copy.len && names_copy[j] != '\n' { j += 1; }
        if j > i {
            var child_copy: const u8[:] = "";
            {
                var child: u8[>..] = [];
                ld_join(dir, names_copy[i..j], child);
                child_copy = ld_arena_copy(child);
            }
            if is_dir(child_copy) {
                drv_collect(child_copy, mode, out);
            } else if ld_ends_with(child_copy, ".hapl") {
                if mode == 0 || drv_contains(child_copy, "_test") {
                    out.push(ld_arena_copy(child_copy));
                }
            }
        }
        i = j + 1;
    }
}

fn cmd_test_drv(cx0: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    let json = drv_has_flag(lo, hi, "--json");
    let smt_on = drv_smt_on(lo, hi);
    var files: u8[:][>..] = [];
    var rootbuf: u8[>..] = [];
    var man = Manifest {};
    var has_root = false;
    var pos: u8[:][>..] = [];
    drv_positional(lo, hi, pos);
    if pos.len > 0 {
        files.push(pos[0]);
    } else {
        if !drv_find_project(".", rootbuf, man) {
            write_stderr("error[HAPL_CLI_USAGE]: no test file argument and no hapl.toml project found\n");
            return 1;
        }
        has_root = true;
        var tdir: u8[>..] = [];
        ld_join(rootbuf, "tests", tdir);
        drv_collect(tdir, 0, files);
        var sdir: u8[>..] = [];
        ld_join(rootbuf, "src", sdir);
        drv_collect(sdir, 1, files);
    }
    if files.len == 0 {
        write_stderr("error[HAPL_CLI_USAGE]: no test files found (looked in tests/ and src/*_test.hapl)\n");
        return 1;
    }
    var cc: u8[>..] = [];
    drv_cc(lo, hi, cc);
    var rf_file: const u8[:][>..] = [];
    var rf_ok: bool[>..] = [];
    var rf_code: i64[>..] = [];
    var rf_detail: u8[:][>..] = [];
    var fi = 0;
    while fi < files.len {
        let fpath: const u8[:] = files[fi];
        var stem: u8[>..] = [];
        ld_file_stem(fpath, stem);
        if stem.len == 0 { stem.append("test"); }
        var base: u8[>..] = [];
        if has_root { base.append(rootbuf); } else { base.append("."); }
        var od1: u8[>..] = [];
        ld_join(base, "target", od1);
        var od2: u8[>..] = [];
        ld_join(od1, "test", od2);
        var out_dir: u8[>..] = [];
        ld_join(od2, stem, out_dir);
        var exe: u8[>..] = [];
        ld_join(out_dir, stem, exe);
        var tcx = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let brc = drv_build_exe(tcx, fpath, exe, out_dir, cc, "-O0", false, false, false, smt_on, true);
        var ok = false;
        var code = -1;
        var detail: u8[>..] = [];
        if brc == 0 {
            var argv: const u8[:][>..] = [];
            argv.push(ld_arena_copy(exe));
            var sout: u8[>..] = [];
            var serr: u8[>..] = [];
            let rrc = spawn_capture(argv, "", "", sout, serr);
            code = rrc;
            ok = rrc == 0;
            detail.append(sout);
            detail.append(serr);
        } else {
            var di = 0;
            while di < tcx.diags.len {
                diag_human_into(tcx, detail, di);
                detail.push('\n');
                di += 1;
            }
        }
        rf_file.push(fpath);
        rf_ok.push(ok);
        rf_code.push(code);
        rf_detail.push(ld_arena_copy(detail));
        fi += 1;
    }
    var passed = 0;
    var all_pass = true;
    var ri = 0;
    while ri < rf_file.len {
        if rf_ok[ri] { passed += 1; }
        else { all_pass = false; }
        ri += 1;
    }
    if json {
        var out: u8[>..] = [];
        out.append("{\"schema\":1,\"tests\":[");
        ri = 0;
        while ri < rf_file.len {
            if ri > 0 { out.push(','); }
            out.append("{\"file\":");
            json_str_into(out, rf_file[ri]);
            out.append(",\"status\":");
            json_str_into(out, if rf_ok[ri] { "pass" } else { "fail" });
            format(out, ",\"exit_code\":", rf_code[ri], "}");
            ri += 1;
        }
        out.append("]}");
        out.push('\n');
        write_stdout(out);
    } else {
        ri = 0;
        while ri < rf_file.len {
            var line: u8[>..] = [];
            if rf_ok[ri] {
                format(line, "PASS ", rf_file[ri], "\n");
                write_stdout(line);
            } else {
                format(line, "FAIL ", rf_file[ri], " (exit ", rf_code[ri], ")\n");
                write_stdout(line);
                let detail: const u8[:] = rf_detail[ri];
                var trimmed = detail.len;
                while trimmed > 0 && (detail[trimmed - 1] == '\n' || detail[trimmed - 1] == '\r') { trimmed -= 1; }
                var dstart = 0;
                while dstart < trimmed {
                    var dend = dstart;
                    while dend < trimmed && detail[dend] != '\n' { dend += 1; }
                    var dline: u8[>..] = [];
                    dline.append("    ");
                    dline.append(detail[dstart..dend]);
                    dline.push('\n');
                    write_stdout(dline);
                    dstart = dend + 1;
                }
            }
            ri += 1;
        }
        var sum: u8[>..] = [];
        format(sum, passed, "/", rf_file.len, " passed\n");
        write_stdout(sum);
    }
    if all_pass { return 0; }
    return 1;
}

fn drv_write_file(path: u8[:], text: u8[:]) -> bool {
    return write_file(path, text);
}

fn drv_scaffold(dir: u8[:], name: u8[:], err: u8[>..]&) -> bool {
    var toml_path: u8[>..] = [];
    ld_join(dir, "hapl.toml", toml_path);
    if file_exists(toml_path) {
        format(err, toml_path, " already exists (hapl.toml present)");
        return false;
    }
    var srcdir: u8[>..] = [];
    ld_join(dir, "src", srcdir);
    drv_mkdir_p(srcdir);
    var testdir: u8[>..] = [];
    ld_join(dir, "tests", testdir);
    drv_mkdir_p(testdir);
    var toml: u8[>..] = [];
    format(toml, "[project]\nname = \"", name, "\"\nversion = \"0.1.0\"\nentry = \"src/main.hapl\"\n\n[profile.dev]\nopt = \"0\"\n\n[profile.release]\nopt = \"2\"\n");
    if !drv_write_file(toml_path, toml) { format(err, "cannot write ", toml_path); return false; }
    var main_path: u8[>..] = [];
    ld_join(srcdir, "main.hapl", main_path);
    if !drv_write_file(main_path, "from \"std/io\" use println\n\npub abstraction main of lambda() -> Int32 {\n    println(\"Hello from HAPL!\")\n    0\n}\n") { format(err, "cannot write ", main_path); return false; }
    var smoke_path: u8[>..] = [];
    ld_join(testdir, "smoke_test.hapl", smoke_path);
    if !drv_write_file(smoke_path, "from \"std/io\" use println\n\npub abstraction main of lambda() -> Int32 {\n    println(\"smoke ok\")\n    0\n}\n") { format(err, "cannot write ", smoke_path); return false; }
    var readme_path: u8[>..] = [];
    ld_join(dir, "README.md", readme_path);
    var readme: u8[>..] = [];
    format(readme, "# ", name, "\n\nA HAPL project.\n\n```bash\nhaplc build            # build (dev profile)\nhaplc build --release    # build (release profile)\nhaplc run -- arg1        # run with arguments\nhaplc test               # run tests/*_test.hapl\n```\n");
    if !drv_write_file(readme_path, readme) { format(err, "cannot write ", readme_path); return false; }
    return true;
}

fn cmd_new_drv() -> i64 {
    if arg_count() <= 2 {
        write_stderr("error[HAPL_CLI_USAGE]: `new` requires a project name\n");
        return 1;
    }
    var dir: u8[>..] = [];
    arg(2, dir);
    var pname: u8[>..] = [];
    drv_basename(dir, pname);
    if pname.len == 0 { pname.append(dir); }
    var err: u8[>..] = [];
    if !drv_scaffold(dir, pname, err) {
        var line: u8[>..] = [];
        format(line, "error[HAPL_CLI_EXISTS]: ", err, "\n");
        write_stderr(line);
        return 1;
    }
    var line: u8[>..] = [];
    format(line, "created ", dir, "\n");
    write_stdout(line);
    return 0;
}

fn cmd_init_drv() -> i64 {
    var err: u8[>..] = [];
    if !drv_scaffold(".", "hapl-app", err) {
        var line: u8[>..] = [];
        format(line, "error[HAPL_CLI_EXISTS]: ", err, "\n");
        write_stderr(line);
        return 1;
    }
    write_stdout("initialized .\n");
    return 0;
}

fn cmd_clean_drv() -> i64 {
    var targets: const u8[:][>..] = [];
    var rootbuf: u8[>..] = [];
    var man = Manifest {};
    if drv_find_project(".", rootbuf, man) {
        var t1: u8[>..] = [];
        ld_join(rootbuf, "target", t1);
        targets.push(ld_arena_copy(t1));
        var t2: u8[>..] = [];
        ld_join(rootbuf, "hapl_build", t2);
        targets.push(ld_arena_copy(t2));
    }
    targets.push("hapl_build");
    targets.push("target");
    var seen: u8[:][>..] = [];
    var removed = 0;
    var i = 0;
    while i < targets.len {
        let t: const u8[:] = targets[i];
        var kbuf: u8[>..] = [];
        ld_normalize(t, kbuf);
        var dup = false;
        var si = 0;
        while si < seen.len {
            if seen[si] == kbuf { dup = true; break; }
            si += 1;
        }
        if !dup {
            seen.push(ld_arena_copy(kbuf));
            var bname: u8[>..] = [];
            drv_basename(t, bname);
            if (bname == "target" || bname == "hapl_build") && (is_dir(t) || file_exists(t)) {
                if drv_remove_all(t) {
                    var line: u8[>..] = [];
                    format(line, "removed ", t, "\n");
                    write_stdout(line);
                    removed += 1;
                } else {
                    var line2: u8[>..] = [];
                    format(line2, "error[HAPL_IO_WRITE_FAILED]: cannot remove ", t, "\n");
                    write_stderr(line2);
                    return 1;
                }
            }
        }
        i += 1;
    }
    if removed == 0 {
        write_stdout("clean: nothing to remove\n");
    }
    return 0;
}

fn drv_project_files(mode_test: bool, out: u8[:][>..]&) -> bool {
    var rootbuf: u8[>..] = [];
    var man = Manifest {};
    if !drv_find_project(".", rootbuf, man) { return false; }
    var sdir: u8[>..] = [];
    ld_join(rootbuf, "src", sdir);
    drv_collect(sdir, 0, out);
    var tdir: u8[>..] = [];
    ld_join(rootbuf, "tests", tdir);
    drv_collect(tdir, 0, out);
    var entry: u8[>..] = [];
    ld_join(rootbuf, man.entry, entry);
    if file_exists(entry) {
        var dup = false;
        var i = 0;
        while i < out.len {
            if out[i] == entry { dup = true; break; }
            i += 1;
        }
        if !dup { out.push(ld_arena_copy(entry)); }
    }
    return true;
}

fn cmd_fmt_drv(cx0: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    let check_only = drv_has_flag(lo, hi, "--check");
    var files: u8[:][>..] = [];
    var fi = lo;
    while fi < hi {
        let a = arg_at(fi);
        if a.len == 0 || a[0] != '-' {
            files.push(drv_arg_copy(fi));
        }
        fi += 1;
    }
    if files.len == 0 {
        if !drv_project_files(false, files) {
            write_stderr("error[HAPL_CLI_USAGE]: fmt requires file arguments or a hapl.toml project\n");
            return 1;
        }
    }
    var failed = false;
    var changed: const u8[:][>..] = [];
    var idx = 0;
    while idx < files.len {
        let fpath: const u8[:] = files[idx];
        var textmem: u8[>..] = [];
        if !read_file(fpath, textmem) {
            var line: u8[>..] = [];
            format(line, "error[HAPL_IO_READ_FAILED]: cannot read ", fpath, "\n");
            write_stderr(line);
            failed = true;
            idx += 1;
            continue;
        }
        var tcx = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let file = src_add(tcx, fpath, textmem);
        let _id_end = lex_and_parse_file(tcx, file, 0);
        if diag_has_error_from(tcx, 0, tcx.diags.len) {
            print_diags_human(tcx, 0, tcx.diags.len);
            failed = true;
            idx += 1;
            continue;
        }
        let formatted = format_program(tcx, 0, tcx.items.len);
        if formatted != textmem {
            changed.push(fpath);
            if check_only {
                failed = true;
            } else if !write_file(fpath, formatted) {
                var line2: u8[>..] = [];
                format(line2, "error[HAPL_IO_WRITE_FAILED]: cannot write ", fpath, "\n");
                write_stderr(line2);
                failed = true;
            } else {
                var line3: u8[>..] = [];
                line3.append(fpath);
                line3.push('\n');
                write_stdout(line3);
            }
        }
        idx += 1;
    }
    if check_only {
        var ci = 0;
        while ci < changed.len {
            var line4: u8[>..] = [];
            format(line4, "needs formatting: ", changed[ci], "\n");
            write_stdout(line4);
            ci += 1;
        }
        if changed.len > 0 { failed = true; }
    }
    if failed { return 1; }
    return 0;
}

fn cmd_lint_drv(cx0: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    let json = drv_has_flag(lo, hi, "--json");
    let deny = drv_has_flag(lo, hi, "--deny-warnings");
    var files: u8[:][>..] = [];
    var fi = lo;
    while fi < hi {
        let a = arg_at(fi);
        if a.len == 0 || a[0] != '-' {
            files.push(drv_arg_copy(fi));
        }
        fi += 1;
    }
    if files.len == 0 {
        if !drv_project_files(false, files) {
            write_stderr("error[HAPL_CLI_USAGE]: lint requires file arguments or a hapl.toml project\n");
            return 1;
        }
    }
    var had_errors = false;
    var any_diags = false;
    var idx = 0;
    while idx < files.len {
        let fpath: const u8[:] = files[idx];
        var textmem: u8[>..] = [];
        if !read_file(fpath, textmem) {
            var line: u8[>..] = [];
            format(line, "error[HAPL_IO_READ_FAILED]: cannot read ", fpath, "\n");
            write_stderr(line);
            had_errors = true;
            idx += 1;
            continue;
        }
        var tcx = Cx { sym_dict: dictionary<u8[:], i64> {} };
        let file = src_add(tcx, fpath, textmem);
        let _id_end = lex_and_parse_file(tcx, file, 0);
        if diag_has_error_from(tcx, 0, tcx.diags.len) {
            had_errors = true;
            any_diags = true;
            if json {
                var out: u8[>..] = [];
                render_json_range(tcx, out, 0, tcx.diags.len);
                out.push('\n');
                write_stdout(out);
            } else {
                print_diags_human(tcx, 0, tcx.diags.len);
            }
        } else {
            let dlo, dhi = lint_program(tcx);
            if dhi > dlo {
                any_diags = true;
                if json {
                    var out2: u8[>..] = [];
                    render_json_range(tcx, out2, dlo, dhi);
                    out2.push('\n');
                    write_stdout(out2);
                } else {
                    print_diags_human(tcx, dlo, dhi);
                }
            }
        }
        idx += 1;
    }
    if !json && !any_diags && !had_errors {
        write_stdout("lint: no issues\n");
    }
    if had_errors || (deny && any_diags) { return 1; }
    return 0;
}

fn drv_span_json(cx: Cx&, file: i64, start: i64, end: i64, out: u8[>..]&) {
    let l1, c1 = span_line_col(cx, file, start);
    let l2, c2 = span_line_col(cx, file, end);
    out.append("{\"file\":");
    json_str_into(out, src_path(cx, file));
    format(out, ",\"bytes\":[", start, ",", end, "],\"line\":[", l1, ",", l2, "],\"col\":[", c1, ",", c2, "]}");
}

fn drv_file_id_of(cx: Cx&, path: u8[:]) -> i64 {
    var i = 0;
    while i < cx.srcs.len {
        if src_path(cx, i) == path { return i; }
        i += 1;
    }
    var want: u8[>..] = [];
    ld_normalize(path, want);
    i = 0;
    while i < cx.srcs.len {
        var have: u8[>..] = [];
        ld_normalize(src_path(cx, i), have);
        if have == want { return i; }
        i += 1;
    }
    return -1;
}

fn drv_find_expr(cx: Cx&, file: i64, byte: i64, ident_only: bool) -> i64 {
    var best = -1;
    var best_size = 0;
    var i = 0;
    while i < cx.exprs.len {
        let e = cx.exprs[i];
        if e.file == file && e.start <= byte && byte < e.end {
            if !ident_only || e.kind == EK_IDENT {
                let sz = e.end - e.start;
                if best < 0 || sz < best_size {
                    best = i;
                    best_size = sz;
                }
            }
        }
        i += 1;
    }
    return best;
}

fn drv_decl_kind_name(rhs: i64) -> u8[:] {
    if rhs == RHS_FUNCTION { return "function"; }
    if rhs == RHS_EXTERN { return "extern"; }
    if rhs == RHS_STRUCT { return "struct"; }
    if rhs == RHS_ENUM { return "enum"; }
    if rhs == RHS_OPAQUE { return "semantic-type"; }
    if rhs == RHS_INTERFACE { return "interface"; }
    return "value";
}

fn drv_bool_text(b: bool) -> u8[:] {
    if b { return "true"; }
    return "false";
}

fn cmd_query_drv(cx: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    var pos: u8[:][>..] = [];
    drv_positional(lo, hi, pos);
    if pos.len == 0 {
        write_stderr("error[HAPL_CLI_USAGE]: query requires a subcommand: type|symbols|definition|references|contract|context\n");
        return 1;
    }
    let sub: const u8[:] = pos[0];
    if sub == "unsafe" {
        if pos.len < 2 {
            write_stderr("error[HAPL_CLI_USAGE]: query unsafe requires a <file.hapl> argument\n");
            return 1;
        }
        let path: const u8[:] = pos[1];
        if !drv_pipeline(cx, path, drv_smt_on(lo, hi)) { return 1; }
        if !drv_lower(cx) { return 1; }
        var hits: i64[>..] = [];
        var ei = 0;
        while ei < cx.exprs.len {
            if cx.exprs[ei].kind == EK_UNSAFE { hits.push(ei); }
            ei += 1;
        }
        var a = 1;
        while a < hits.len {
            var bidx = a;
            while bidx > 0 && cx.exprs[hits[bidx - 1]].start > cx.exprs[hits[bidx]].start {
                let tmp = hits[bidx - 1];
                hits[bidx - 1] = hits[bidx];
                hits[bidx] = tmp;
                bidx -= 1;
            }
            a += 1;
        }
        var hi2 = 0;
        while hi2 < hits.len {
            let e = cx.exprs[hits[hi2]];
            var ctx: const u8[:] = "static_assert";
            var di = 0;
            while di < cx.items.len {
                let it = cx.items[di];
                if it.kind == 1 {
                    let d = cx.decls[it.a];
                    if d.file == e.file && d.start <= e.start && e.start < d.end {
                        ctx = sym_text(cx, d.name);
                        break;
                    }
                }
                di += 1;
            }
            let ln, col = span_line_col(cx, e.file, e.start);
            var line: u8[>..] = [];
            format(line, src_path(cx, e.file), ":", ln, ":", col, ": unsafe block in ", ctx, "\n");
            write_stdout(line);
            hi2 += 1;
        }
        var tail: u8[>..] = [];
        format(tail, "{\"unsafe_blocks\":", hits.len, "}\n");
        write_stdout(tail);
        return 0;
    }
    if sub == "stack" {
        if pos.len < 2 {
            write_stderr("error[HAPL_CLI_USAGE]: query stack requires a <file.hapl> argument\n");
            return 1;
        }
        let path: const u8[:] = pos[1];
        let _loaded = load_program(cx, path);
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
        var rep = StackRep {};
        analyze_stack(cx, rep);
        var fi = 0;
        while fi < rep.frames.len {
            var line: u8[>..] = [];
            format(line, sym_text(cx, rep.frames[fi].sym), ": frame=", rep.frames[fi].size, "\n");
            write_stdout(line);
            fi += 1;
        }
        if rep.has_worst {
            var joined: u8[>..] = [];
            var cur = rep.worst_head;
            var first = true;
            while cur >= 0 {
                if !first { joined.append(" -> "); }
                first = false;
                joined.append(sym_text(cx, cx.kids[cur].v));
                cur = cx.kids[cur].next;
            }
            var tail2: u8[>..] = [];
            format(tail2, "worst_case_stack: ", rep.worst_total, " bytes via ", joined, "\n");
            write_stdout(tail2);
        } else if rep.has_cycle {
            var joined2: u8[>..] = [];
            var cur2 = rep.cycle_head;
            var first2 = true;
            while cur2 >= 0 {
                if !first2 { joined2.append(" -> "); }
                first2 = false;
                joined2.append(sym_text(cx, cx.kids[cur2].v));
                cur2 = cx.kids[cur2].next;
            }
            var tail3: u8[>..] = [];
            format(tail3, "worst_case_stack: unbounded (recursive cycle: ", joined2, ")\n");
            write_stdout(tail3);
        } else {
            write_stdout("worst_case_stack: 0 bytes\n");
        }
        return 0;
    }
    let json = drv_has_flag(lo, hi, "--json");
    var path_text: const u8[:] = "";
    var byte = -1;
    var pi2 = 1;
    while pi2 < pos.len {
        if drv_contains(pos[pi2], ".hapl") {
            path_text = pos[pi2];
            break;
        }
        pi2 += 1;
    }
    var byte_ok = false;
    var last_colon = -1;
    var ci = 0;
    while ci < path_text.len {
        if path_text[ci] == ':' { last_colon = ci; }
        ci += 1;
    }
    var clean_path: const u8[:] = path_text;
    if last_colon >= 0 {
        var digits = true;
        var v = 0;
        var k = last_colon + 1;
        if k >= path_text.len { digits = false; }
        while k < path_text.len {
            if path_text[k] < '0' || path_text[k] > '9' { digits = false; break; }
            v = v * 10 + (path_text[k] - '0');
            k += 1;
        }
        if digits && k > last_colon + 1 {
            byte_ok = true;
            byte = v;
            clean_path = ld_arena_copy(path_text[..last_colon]);
        }
    }
    if clean_path.len == 0 {
        write_stderr("error[HAPL_CLI_USAGE]: query requires a <file.hapl> or <file.hapl>:<byte> argument\n");
        return 1;
    }
    var pipe_ok = drv_pipeline(cx, clean_path, drv_smt_on(lo, hi));
    if pipe_ok && sub != "symbols" { pipe_ok = drv_lower(cx); }
    if has_error_range(cx, 0, cx.diags.len) && sub != "symbols" {
        drv_print_diags(cx, json);
        return 1;
    }
    if sub == "symbols" {
        var out: u8[>..] = [];
        out.append("{\"schema\":1,\"symbols\":[");
        var first = true;
        var ii = 0;
        while ii < cx.items.len {
            let it = cx.items[ii];
            if it.kind == 1 {
                let d = cx.decls[it.a];
                if !first { out.push(','); }
                first = false;
                out.append("{\"name\":");
                json_str_into(out, sym_text(cx, d.name));
                out.append(",\"kind\":");
                json_str_into(out, drv_decl_kind_name(d.rhs));
                format(out, ",\"pub\":", drv_bool_text(d.is_pub), ",\"span\":");
                drv_span_json(cx, d.file, d.nstart, d.nend, out);
                out.push('}');
            }
            ii += 1;
        }
        out.append("]}");
        out.push('\n');
        write_stdout(out);
        return 0;
    }
    if !pipe_ok {
        drv_print_diags(cx, json);
        return 1;
    }
    let target_file = drv_file_id_of(cx, clean_path);
    if sub == "type" {
        if !byte_ok {
            write_stderr("error[HAPL_CLI_USAGE]: query type requires <file>:<byte>\n");
            return 1;
        }
        let best = drv_find_expr(cx, target_file, byte, false);
        if best < 0 {
            var err: u8[>..] = [];
            format(err, "error[HAPL_QUERY_NO_EXPRESSION]: no expression contains byte ", byte, "\n");
            write_stderr(err);
            return 1;
        }
        var ty_text: const u8[:] = "<unknown>";
        let got = cx.type_names.get(best);
        if got { ty_text = arena_slice(got.off, got.len); }
        var out2: u8[>..] = [];
        out2.append("{\"schema\":1,\"span\":");
        drv_span_json(cx, cx.exprs[best].file, cx.exprs[best].start, cx.exprs[best].end, out2);
        out2.append(",\"type\":");
        json_str_into(out2, ty_text);
        out2.append("}");
        out2.push('\n');
        write_stdout(out2);
        return 0;
    }
    if sub == "definition" || sub == "references" {
        if !byte_ok {
            var err2: u8[>..] = [];
            format(err2, "error[HAPL_CLI_USAGE]: query ", sub, " requires <file>:<byte>\n");
            write_stderr(err2);
            return 1;
        }
        let best = drv_find_expr(cx, target_file, byte, true);
        if best < 0 {
            var err3: u8[>..] = [];
            format(err3, "error[HAPL_QUERY_NO_EXPRESSION]: no identifier at byte ", byte, "\n");
            write_stderr(err3);
            return 1;
        }
        let target_sym = cx.exprs[best].a;
        if sub == "definition" {
            var ii2 = 0;
            while ii2 < cx.items.len {
                let it = cx.items[ii2];
                if it.kind == 1 && cx.decls[it.a].name == target_sym {
                    let d = cx.decls[it.a];
                    var out3: u8[>..] = [];
                    out3.append("{\"schema\":1,\"name\":");
                    json_str_into(out3, sym_text(cx, target_sym));
                    out3.append(",\"span\":");
                    drv_span_json(cx, d.file, d.nstart, d.nend, out3);
                    out3.append("}");
                    out3.push('\n');
                    write_stdout(out3);
                    return 0;
                }
                ii2 += 1;
            }
            var err4: u8[>..] = [];
            format(err4, "error[HAPL_QUERY_NO_DEFINITION]: no top-level definition for '", sym_text(cx, target_sym), "' (local binder resolution is name-based in v1 queries)\n");
            write_stderr(err4);
            return 1;
        }
        var refs: i64[>..] = [];
        var ei2 = 0;
        while ei2 < cx.exprs.len {
            if cx.exprs[ei2].kind == EK_IDENT && cx.exprs[ei2].a == target_sym {
                refs.push(ei2);
            }
            ei2 += 1;
        }
        var sa = 1;
        while sa < refs.len {
            var sb = sa;
            while sb > 0 && cx.exprs[refs[sb - 1]].start > cx.exprs[refs[sb]].start {
                let tmp = refs[sb - 1];
                refs[sb - 1] = refs[sb];
                refs[sb] = tmp;
                sb -= 1;
            }
            sa += 1;
        }
        var out4: u8[>..] = [];
        out4.append("{\"schema\":1,\"name\":");
        json_str_into(out4, sym_text(cx, target_sym));
        out4.append(",\"references\":[");
        var ri3 = 0;
        while ri3 < refs.len {
            if ri3 > 0 { out4.push(','); }
            drv_span_json(cx, cx.exprs[refs[ri3]].file, cx.exprs[refs[ri3]].start, cx.exprs[refs[ri3]].end, out4);
            ri3 += 1;
        }
        out4.append("]}");
        out4.push('\n');
        write_stdout(out4);
        return 0;
    }
    if sub == "contract" {
        var fname: const u8[:] = "";
        var pi3 = 1;
        while pi3 < pos.len {
            if !drv_contains(pos[pi3], ".hapl") {
                fname = pos[pi3];
                break;
            }
            pi3 += 1;
        }
        if fname.len == 0 {
            write_stderr("error[HAPL_CLI_USAGE]: query contract requires a function name\n");
            return 1;
        }
        var out5: u8[>..] = [];
        out5.append("{\"schema\":1,\"function\":");
        json_str_into(out5, fname);
        out5.append(",\"clauses\":[");
        var first5 = true;
        var si2 = 0;
        while si2 < cx.sites.len {
            let site = cx.sites[si2];
            if arena_slice(site.fn_off, site.fn_len) == fname {
                if !first5 { out5.push(','); }
                first5 = false;
                var ebuf: u8[>..] = [];
                render_expr(cx, site.expr, ebuf);
                out5.append("{\"kind\":");
                json_str_into(out5, arena_slice(site.kind_off, site.kind_len));
                out5.append(",\"state\":");
                json_str_into(out5, contract_state_name(site.state));
                out5.append(",\"expr\":");
                json_str_into(out5, ebuf);
                out5.append(",\"clause_span\":");
                drv_span_json(cx, site.file, site.start, site.end, out5);
                out5.append(",\"site_span\":");
                drv_span_json(cx, site.file, site.start, site.end, out5);
                out5.push('}');
            }
            si2 += 1;
        }
        out5.append("]}");
        out5.push('\n');
        write_stdout(out5);
        return 0;
    }
    if sub == "context" {
        var out6: u8[>..] = [];
        out6.append("{\"schema\":1,\"modules\":[");
        var first6 = true;
        var fi2 = 0;
        while fi2 < cx.srcs.len {
            if !first6 { out6.push(','); }
            first6 = false;
            out6.append("{\"file\":");
            json_str_into(out6, src_path(cx, fi2));
            out6.append(",\"declarations\":[");
            var firstd = true;
            var ii3 = 0;
            while ii3 < cx.items.len {
                let it = cx.items[ii3];
                if it.kind == 1 && cx.decls[it.a].file == fi2 {
                    if !firstd { out6.push(','); }
                    firstd = false;
                    out6.append("{\"name\":");
                    json_str_into(out6, sym_text(cx, cx.decls[it.a].name));
                    format(out6, ",\"pub\":", drv_bool_text(cx.decls[it.a].is_pub), "}");
                }
                ii3 += 1;
            }
            out6.append("]}");
            fi2 += 1;
        }
        out6.append("]}");
        out6.push('\n');
        write_stdout(out6);
        return 0;
    }
    var err5: u8[>..] = [];
    format(err5, "error[HAPL_CLI_USAGE]: unknown query subcommand '", sub, "'\n");
    write_stderr(err5);
    return 1;
}

fn drv_explain_text(code: u8[:], out: u8[>..]&) -> bool {
    if code == "HAPL_IO_READ_FAILED" { out.append("The compiler could not read the input file. Check the path and permissions."); return true; }
    if code == "HAPL_IO_IMPORT_NOT_FOUND" { out.append("An imported module could not be found. Imports are resolved relative to the importing file, or under the stdlib root for std/ paths (set HAPL_STDPATH)."); return true; }
    if code == "HAPL_PARSE_EXPECTED" { out.append("The parser expected a different token here. The failed production was skipped and parsing continued at the next declaration or statement."); return true; }
    if code == "HAPL_RESOLVE_UNDEFINED_NAME" { out.append("This name is not defined in scope. Check spelling, or add an import with `from \"...\" use <name>`."); return true; }
    if code == "HAPL_RESOLVE_UNDEFINED_TYPE" { out.append("This type name is not defined or imported in scope."); return true; }
    if code == "HAPL_RESOLVE_DUPLICATE_DEFINITION" { out.append("The same top-level name is defined twice in the merged program. Rename one of them (merged multi-module programs share one namespace in v1)."); return true; }
    if code == "HAPL_TYPE_MISMATCH" { out.append("The expected type (from context) differs from the found type. Semantic types are nominal: distinct meanings never unify, even with equal representations. Use an explicit conversion function or Type.make(...) at boundaries."); return true; }
    if code == "HAPL_TYPE_UNKNOWN_OPERATOR" { out.append("This operator is not in the type's operator table. Semantic types only support their declared operations; add the operation to the type's table or write a named conversion function."); return true; }
    if code == "HAPL_TYPE_NONEXHAUSTIVE_MATCH" { out.append("A match does not cover every variant. Add the missing arms (the compiler lists them) or a wildcard arm."); return true; }
    if code == "HAPL_TYPE_NOT_CALLABLE" { out.append("This value's type is not a function type, so it cannot be called."); return true; }
    if code == "HAPL_TYPE_ARG_COUNT" { out.append("The number of arguments does not match the function signature."); return true; }
    if code == "HAPL_TYPE_RAW_PRIVATE" { out.append(".raw access to an opaque type's representation is private to its defining module. Use the type's operations or a conversion function instead."); return true; }
    if code == "HAPL_CONTRACT_MALFORMED" { out.append("A contract clause is ill-formed: it must be a pure, total boolean expression (no calls except Type.make in v1; old/result only in ensures; division only by provably nonzero values)."); return true; }
    if code == "HAPL_CONTRACT_DISPROVEN" { out.append("Static interval/constant analysis found a counterexample to this contract clause at this site. Fix the value or the clause."); return true; }
    if code == "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK" { out.append("This contract clause could not be proven statically (state: unknown). Under the default check-unknown policy a runtime trap check will be emitted. This is never reported as proven."); return true; }
    if code == "HAPL_ALLOC_IN_ALLOCATION_FREE" { out.append("Allocating expression inside a function designated allocation_free. Remove the allocation or drop the clause."); return true; }
    if code == "HAPL_ALLOC_BUDGET_EXCEEDED" { out.append("Static allocation-site count exceeds the function's alloc_budget clause."); return true; }
    if code == "HAPL_ALLOC_BAD_CLAUSE" { out.append("allocation_free and alloc_budget clauses conflict, are duplicated, or alloc_budget is not a non-negative integer literal."); return true; }
    if code == "HAPL_TYPE_UNSAFE_REQUIRED" { out.append("This operation requires an 'unsafe' block: raw-pointer dereference or arithmetic, address-of-mut, volatile access, or inline assembly."); return true; }
    if code == "HAPL_TYPE_BAD_POINTER_OPERAND" { out.append("Raw-pointer operand has the wrong shape for this operation (e.g. writing through a *const pointer, adding two pointers, address-of a non-place)."); return true; }
    if code == "HAPL_ASM_TEMPLATE_NOT_LITERAL" { out.append("The inline-assembly template must be a string literal."); return true; }
    if code == "HAPL_ASM_BAD_OPERAND" { out.append("Inline-assembly operands must be scalar (integer/float/bool/char) or raw-pointer values."); return true; }
    if code == "HAPL_ATOMIC_BAD_ORDER" { out.append("Atomic ordering argument must be a MemoryOrder variant (Relaxed/Acquire/Release/AcqRel/SeqCst)."); return true; }
    if code == "HAPL_ATOMIC_BAD_TYPE" { out.append("Atomic target type is not supported for this operation (atomic_add requires an integer target)."); return true; }
    if code == "HAPL_ATOMIC_BAD_OPERAND" { out.append("Atomic operand shape is wrong (e.g. not a *mut pointer, or expected value not passed inout)."); return true; }
    if code == "HAPL_TLS_BAD_DECLARATION" { out.append("thread_local is only supported on value declarations in v1."); return true; }
    if code == "HAPL_CALLBACK_CAPTURE_UNSUPPORTED" { out.append("Capturing closures cannot be passed to plain C callbacks; use an env-first extern convention or a capture-free function."); return true; }
    if code == "HAPL_STACK_BUDGET_EXCEEDED" { out.append("Worst-case static stack depth from this function exceeds its stack_budget clause (recursive cycles are unbounded)."); return true; }
    if code == "HAPL_HANDLE_BUDGET_EXCEEDED" { out.append("Static handle-acquiring call-site count exceeds the function's handle_budget clause."); return true; }
    if code == "HAPL_RESOURCE_BAD_CLAUSE" { out.append("stack_budget/handle_budget clause is duplicated or is not a non-negative integer literal."); return true; }
    if code == "HAPL_STATIC_ASSERT_FAILED" { out.append("The static_assert condition evaluated to false under the documented layout model."); return true; }
    if code == "HAPL_LAYOUT_UNKNOWN_TYPE" { out.append("sizeof/alignof/offsetof requires a concrete type without type parameters (offsetof also requires a struct field)."); return true; }
    if code == "HAPL_MEMORY_ASSIGN_IMMUTABLE" { out.append("Assignment requires a `mut` binding or an `inout` parameter projection. Bindings are immutable by default."); return true; }
    if code == "HAPL_MEMORY_INOUT_OVERLAP" { out.append("Two inout projections in one call overlap (same place or one contains the other). Project disjoint places."); return true; }
    if code == "HAPL_MEMORY_REGION_ESCAPE" { out.append("A value or closure captures a binding from a region and escapes that region. Return owned values or read-only projections of parameters instead."); return true; }
    if code == "HAPL_MEMORY_USE_AFTER_MOVE" { out.append("This value was moved at its last use and is used again afterwards. Bind a copy explicitly before the move if both uses are needed."); return true; }
    if code == "HAPL_BACKEND_UNSUPPORTED" { out.append("The v1 C backend does not support this construct yet. The diagnostic names the construct; see PLAN.md limitations."); return true; }
    if code == "HAPL_BACKEND_NO_MAIN" { out.append("A buildable program needs `pub abstraction main of lambda() -> Int32` (or -> Void)."); return true; }
    if code == "HAPL_CLI_USAGE" { out.append("Command-line usage error. Run `haplc --help`."); return true; }
    if code == "HAPL_CLI_MANIFEST" { out.append("The hapl.toml manifest could not be parsed."); return true; }
    if drv_contains(code, "HAPL_LEX_") && ld_starts_with(code, "HAPL_LEX_") { out.append("Lexical error in the source text. Fix the highlighted token (string/number/comment syntax)."); return true; }
    if ld_starts_with(code, "HAPL_MEMORY_") { out.append("Memory-model violation (ownership, regions, or inout projections). See spec §5."); return true; }
    if ld_starts_with(code, "HAPL_TYPE_") { out.append("Type error. Expected/found types are shown in the diagnostic; semantic types are nominal and never implicitly convert."); return true; }
    return false;
}

fn cmd_explain_drv() -> i64 {
    let lo = 2;
    let hi = arg_count();
    let json = drv_has_flag(lo, hi, "--json");
    var code: u8[>..] = [];
    var found = false;
    var i = lo;
    while i < hi {
        let a = arg_at(i);
        if a.len == 0 || a[0] != '-' {
            code.append(a);
            found = true;
            break;
        }
        i += 1;
    }
    if !found {
        write_stderr("error[HAPL_CLI_USAGE]: explain requires a diagnostic code, e.g. `haplc explain HAPL_TYPE_MISMATCH`\n");
        return 1;
    }
    var text: u8[>..] = [];
    if !drv_explain_text(code, text) {
        var err: u8[>..] = [];
        format(err, "error[HAPL_CLI_UNKNOWN_CODE]: no explanation registered for '", code, "'\n");
        write_stderr(err);
        return 1;
    }
    if json {
        var out: u8[>..] = [];
        out.append("{\"schema\":1,\"code\":");
        json_str_into(out, code);
        out.append(",\"explanation\":");
        json_str_into(out, text);
        out.append("}");
        out.push('\n');
        write_stdout(out);
    } else {
        var out2: u8[>..] = [];
        format(out2, code, "\n\n", text, "\n");
        write_stdout(out2);
    }
    return 0;
}

fn cmd_fix_drv(cx: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    let dry_run = drv_has_flag(lo, hi, "--dry-run");
    let apply_all = drv_has_flag(lo, hi, "--all");
    var pos: u8[:][>..] = [];
    drv_positional(lo, hi, pos);
    if pos.len == 0 {
        write_stderr("error[HAPL_CLI_USAGE]: fix requires a <file.hapl> argument\n");
        return 1;
    }
    let pipe_ok = drv_pipeline(cx, pos[0], drv_smt_on(lo, hi));
    var edits_file: i64[>..] = [];
    var edits_start: i64[>..] = [];
    var edits_end: i64[>..] = [];
    var edits_text: const u8[:][>..] = [];
    var report: u8[>..] = [];
    report.append("{\"schema\":1,\"dry_run\":");
    report.append(drv_bool_text(dry_run));
    report.append(",\"fixes\":[");
    var first_rep = true;
    var di = 0;
    while di < cx.diags.len {
        let d = cx.diags[di];
        var fj = d.fix0;
        while fj < d.fix0 + d.fixn {
            let fx = cx.d_fixes[fj];
            let applicable = apply_all || fix_conf_name(fx.conf) == "machine-applicable";
            let applied = applicable && !dry_run;
            if !first_rep { report.push(','); }
            first_rep = false;
            report.append("{\"file\":");
            json_str_into(report, src_path(cx, fx.file));
            report.append(",\"code\":");
            json_str_into(report, arena_slice(d.code_off, d.code_len));
            report.append(",\"replacement\":");
            json_str_into(report, arena_slice(fx.repl_off, fx.repl_len));
            report.append(",\"confidence\":");
            json_str_into(report, fix_conf_name(fx.conf));
            format(report, ",\"applied\":", drv_bool_text(applied), "}");
            if applied {
                edits_file.push(fx.file);
                edits_start.push(fx.start);
                edits_end.push(fx.end);
                edits_text.push(ld_arena_copy(arena_slice(fx.repl_off, fx.repl_len)));
            }
            fj += 1;
        }
        di += 1;
    }
    report.append("]}");
    report.push('\n');
    write_stdout(report);
    if dry_run { return 0; }
    var files_seen: i64[>..] = [];
    var ei = 0;
    while ei < edits_file.len {
        let fid = edits_file[ei];
        var seen = false;
        var sj = 0;
        while sj < files_seen.len {
            if files_seen[sj] == fid { seen = true; break; }
            sj += 1;
        }
        if seen {
            ei += 1;
            continue;
        }
        files_seen.push(fid);
        var starts: i64[>..] = [];
        var ends: i64[>..] = [];
        var texts: const u8[:][>..] = [];
        var ej = 0;
        while ej < edits_file.len {
            if edits_file[ej] == fid {
                starts.push(edits_start[ej]);
                ends.push(edits_end[ej]);
                texts.push(edits_text[ej]);
            }
            ej += 1;
        }
        var sa = 1;
        while sa < starts.len {
            var sb = sa;
            while sb > 0 && starts[sb - 1] < starts[sb] {
                let t1 = starts[sb - 1];
                starts[sb - 1] = starts[sb];
                starts[sb] = t1;
                let t2 = ends[sb - 1];
                ends[sb - 1] = ends[sb];
                ends[sb] = t2;
                let t3: const u8[:] = texts[sb - 1];
                texts[sb - 1] = texts[sb];
                texts[sb] = t3;
                sb -= 1;
            }
            sa += 1;
        }
        var cur_text: u8[>..] = [];
        cur_text.append(cx.srcs[fid]);
        var last_start = -1;
        var applied_any = false;
        var ai = 0;
        while ai < starts.len {
            let s0 = starts[ai];
            let e0 = ends[ai];
            if !(last_start >= 0 && e0 > last_start) {
                var nb: u8[>..] = [];
                nb.append(cur_text[..s0]);
                nb.append(texts[ai]);
                nb.append(cur_text[e0..]);
                cur_text.clear();
                cur_text.append(nb);
                last_start = s0;
                applied_any = true;
            }
            ai += 1;
        }
        let path: const u8[:] = src_path(cx, fid);
        if !write_file(path, cur_text) {
            var err: u8[>..] = [];
            format(err, "error[HAPL_IO_WRITE_FAILED]: cannot write ", path, "\n");
            write_stderr(err);
            return 1;
        }
        var line: u8[>..] = [];
        format(line, "fixed ", path, "\n");
        write_stdout(line);
        ei += 1;
    }
    return 0;
}

fn drv_html_escape(text: u8[:], out: u8[>..]&) {
    var i = 0;
    while i < text.len {
        let c = text[i];
        if c == '&' { out.append("&amp;"); }
        else if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else { out.push(c); }
        i += 1;
    }
}

fn drv_trim_text(text: u8[:], out: u8[>..]&) {
    var a = 0;
    var b = text.len;
    while a < b && (text[a] == ' ' || text[a] == '\t' || text[a] == '\n' || text[a] == '\r') { a += 1; }
    while b > a && (text[b - 1] == ' ' || text[b - 1] == '\t' || text[b - 1] == '\n' || text[b - 1] == '\r') { b -= 1; }
    out.append(text[a..b]);
}

fn cmd_doc_drv(cx: Cx&) -> i64 {
    let lo = 2;
    let hi = arg_count();
    var man = Manifest {};
    var rootbuf: u8[>..] = [];
    var entry: u8[>..] = [];
    if !drv_resolve_entry(lo, hi, entry, rootbuf, man) { return 1; }
    var out_dir: u8[>..] = [];
    if !drv_flag_value(lo, hi, "--out", out_dir) { out_dir.append("docs/hapl"); }
    var ok = drv_pipeline(cx, entry, drv_smt_on(lo, hi));
    if ok { ok = drv_lower(cx); }
    if !ok {
        print_diags_human(cx, 0, cx.diags.len);
        return 1;
    }
    var doc_idx: i64[>..] = [];
    var ci2 = 0;
    while ci2 < cx.comments.len {
        if cx.comments[ci2].is_doc { doc_idx.push(ci2); }
        ci2 += 1;
    }
    var da = 1;
    while da < doc_idx.len {
        var db = da;
        while db > 0 && cx.comments[doc_idx[db - 1]].start > cx.comments[doc_idx[db]].start {
            let tmp = doc_idx[db - 1];
            doc_idx[db - 1] = doc_idx[db];
            doc_idx[db] = tmp;
            db -= 1;
        }
        da += 1;
    }
    var pub_items: i64[>..] = [];
    var ii4 = 0;
    while ii4 < cx.items.len {
        if cx.items[ii4].kind == 1 && cx.decls[cx.items[ii4].a].is_pub {
            pub_items.push(ii4);
        }
        ii4 += 1;
    }
    var pa = 1;
    while pa < pub_items.len {
        var pb = pa;
        while pb > 0 && cx.decls[cx.items[pub_items[pb - 1]].a].start > cx.decls[cx.items[pub_items[pb]].a].start {
            let tmp2 = pub_items[pb - 1];
            pub_items[pb - 1] = pub_items[pb];
            pub_items[pb] = tmp2;
            pb -= 1;
        }
        pa += 1;
    }
    var html: u8[>..] = [];
    html.append("<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><title>HAPL API</title><style>body{font-family:system-ui;max-width:56em;margin:2em auto;padding:0 1em}pre{background:#f4f4f4;padding:1em;overflow:auto}code{font-family:ui-monospace,monospace}</style></head><body>\n");
    html.append("<h1>HAPL API — ");
    drv_html_escape(entry, html);
    html.append("</h1>\n");
    var prev_end = 0;
    var pi4 = 0;
    while pi4 < pub_items.len {
        let item_i = pub_items[pi4];
        let d = cx.decls[cx.items[item_i].a];
        html.append("<h2 id=\"");
        drv_html_escape(sym_text(cx, d.name), html);
        html.append("\"><code>");
        drv_html_escape(sym_text(cx, d.name), html);
        html.append("</code></h2>\n");
        var dj = 0;
        while dj < doc_idx.len {
            let cm = cx.comments[doc_idx[dj]];
            if cm.file == d.file && cm.start < d.start && cm.start >= prev_end {
                let raw: const u8[:] = arena_slice(cm.off, cm.len);
                var t0 = 0;
                while t0 < raw.len && raw[t0] == '#' { t0 += 1; }
                var trimmed: u8[>..] = [];
                drv_trim_text(raw[t0..], trimmed);
                html.append("<p>");
                drv_html_escape(trimmed, html);
                html.append("</p>\n");
            }
            dj += 1;
        }
        prev_end = d.end;
        let sig = format_program(cx, item_i, item_i + 1);
        var sig_trim: u8[>..] = [];
        drv_trim_text(sig, sig_trim);
        html.append("<pre>");
        drv_html_escape(sig_trim, html);
        html.append("</pre>\n");
        pi4 += 1;
    }
    html.append("</body></html>\n");
    drv_mkdir_p(out_dir);
    var out_path: u8[>..] = [];
    ld_join(out_dir, "index.html", out_path);
    if !write_file(out_path, html) {
        var err: u8[>..] = [];
        format(err, "error[HAPL_IO_WRITE_FAILED]: cannot write ", out_path, "\n");
        write_stderr(err);
        return 1;
    }
    var line: u8[>..] = [];
    line.append(out_path);
    line.push('\n');
    write_stdout(line);
    return 0;
}

fn lsp_send(body: u8[:]) {
    var out: u8[>..] = [];
    format(out, "Content-Length: ", body.len, "\r\n\r\n");
    out.append(body);
    write_stdout(out);
    flush_stdout();
}

fn lsp_read_message(body: u8[>..]&) -> bool {
    var content_len = -1;
    loop {
        var line: u8[>..] = [];
        if !read_line(line) { return false; }
        var llen = line.len;
        if llen > 0 && line[llen - 1] == '\r' { llen -= 1; }
        if llen == 0 { break; }
        if ld_starts_with(line[..llen], "Content-Length:") {
            var v: i64 = 0;
            var i = 15;
            while i < llen {
                let c = line[i];
                if c >= '0' && c <= '9' { v = v * 10 + (c - '0'); }
                i += 1;
            }
            content_len = v;
        }
    }
    if content_len <= 0 { return false; }
    body.clear();
    while body.len < content_len {
        var chunk: u8[>..] = [];
        if !read_stdin(chunk, content_len - body.len) { return false; }
        if chunk.len == 0 { return false; }
        body.append(chunk);
    }
    return true;
}

fn lsp_id_into(st: JStore&, id_node: i64, out: u8[>..]&) {
    if id_node < 0 || id_node >= st.nodes.len {
        out.append("null");
        return;
    }
    let kind = st.nodes[id_node].kind;
    if kind == JK_NUM {
        let t = json_node_text(st, id_node);
        var is_int = true;
        var i = 0;
        if i < t.len && t[i] == '-' { i += 1; }
        while i < t.len {
            if t[i] < '0' || t[i] > '9' { is_int = false; break; }
            i += 1;
        }
        if is_int {
            out.append(t);
        } else {
            // integral floats print as integers (Rust fract()==0 arm)
            var j = 0;
            var neg = false;
            if j < t.len && t[j] == '-' { neg = true; j += 1; }
            var v: i64 = 0;
            var any = false;
            while j < t.len && t[j] >= '0' && t[j] <= '9' {
                v = v * 10 + (t[j] - '0');
                any = true;
                j += 1;
            }
            var frac_zero = true;
            if j < t.len && t[j] == '.' {
                j += 1;
                while j < t.len && t[j] >= '0' && t[j] <= '9' {
                    if t[j] != '0' { frac_zero = false; }
                    j += 1;
                }
            }
            if any && frac_zero && (j >= t.len || t[j] == 'e' || t[j] == 'E') && !neg {
                format(out, v);
            } else {
                out.append(t);
            }
        }
        return;
    }
    if kind == JK_STR {
        json_str_into(out, json_node_text(st, id_node));
        return;
    }
    out.append("null");
}

fn lsp_uri_to_path(uri: u8[:], out: u8[>..]&) -> bool {
    if !ld_starts_with(uri, "file://") { return false; }
    var rest: const u8[:] = uri[7..];
    if ld_starts_with(rest, "localhost") { rest = rest[9..]; }
    if rest.len == 0 { return false; }
    out.append(rest);
    return true;
}

fn lsp_doc_index(uris: const u8[:][>..]&, uri: u8[:]) -> i64 {
    var i = 0;
    while i < uris.len {
        if uris[i] == uri { return i; }
        i += 1;
    }
    return -1;
}

fn lsp_mirror_path(mirror_dir: u8[:], uri: u8[:], out: u8[>..]&) {
    var base: const u8[:] = uri;
    var i = uri.len - 1;
    while i >= 0 {
        if uri[i] == '/' {
            base = uri[i + 1..];
            break;
        }
        i -= 1;
    }
    var safe: u8[>..] = [];
    var j = 0;
    while j < base.len {
        let c = base[j];
        let ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' || c == '_' || c == '-';
        if ok { safe.push(c); }
        else { safe.push('_'); }
        j += 1;
    }
    if safe.len == 0 { safe.append("doc.hapl"); }
    ld_join(mirror_dir, safe, out);
}

fn lsp_line_text(text: u8[:], line1: i64) -> u8[:] {
    var cur = 1;
    var start = 0;
    var i = 0;
    while i < text.len {
        if cur == line1 { break; }
        if text[i] == '\n' {
            cur += 1;
            start = i + 1;
        }
        i += 1;
    }
    if cur != line1 { return ""; }
    var end = start;
    while end < text.len && text[end] != '\n' { end += 1; }
    return text[start..end];
}

fn lsp_range_json(cx: Cx&, file: i64, start: i64, end: i64, out: u8[>..]&) {
    let l1, c1 = span_line_col(cx, file, start);
    let l2, c2 = span_line_col(cx, file, end);
    let line1 = lsp_line_text(cx.srcs[file], l1);
    let line2 = lsp_line_text(cx.srcs[file], l2);
    let u1 = utf16_col_of(line1, c1 - 1);
    let u2 = utf16_col_of(line2, c2 - 1);
    var ch1 = u1 - 1;
    if ch1 < 0 { ch1 = 0; }
    var ch2 = u2 - 1;
    if ch2 < 0 { ch2 = 0; }
    var l1z = l1 - 1;
    if l1z < 0 { l1z = 0; }
    var l2z = l2 - 1;
    if l2z < 0 { l2z = 0; }
    format(out, "{\"start\":{\"line\":", l1z, ",\"character\":", ch1, "},\"end\":{\"line\":", l2z, ",\"character\":", ch2, "}}");
}

fn lsp_doc_matches(uri: u8[:], mirror: u8[:], path: u8[:]) -> bool {
    if path == mirror { return true; }
    var rp: u8[>..] = [];
    if lsp_uri_to_path(uri, rp) && path == rp { return true; }
    return false;
}

fn lsp_entry_for(uri: u8[:], text: u8[:], mirror: u8[:], out: u8[>..]&) {
    var rp: u8[>..] = [];
    if lsp_uri_to_path(uri, rp) && file_exists(rp) {
        var disk: u8[>..] = [];
        if read_file(rp, disk) && disk == text {
            out.append(rp);
            return;
        }
    }
    write_file(mirror, text);
    out.append(mirror);
}

fn lsp_publish(uris: const u8[:][>..]&, texts: const u8[:][>..]&, mirrors: const u8[:][>..]&, uri: u8[:]) {
    let idx = lsp_doc_index(uris, uri);
    if idx < 0 { return; }
    var entry: u8[>..] = [];
    lsp_entry_for(uri, texts[idx], mirrors[idx], entry);
    var acx = Cx { sym_dict: dictionary<u8[:], i64> {} };
    var ok = drv_pipeline(acx, entry, false);
    if ok { ok = drv_lower(acx); }
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":");
    json_str_into(body, uri);
    body.append(",\"diagnostics\":[");
    var first = true;
    var di = 0;
    while di < acx.diags.len {
        let d = acx.diags[di];
        if d.file >= 0 && d.file < acx.srcs.len && lsp_doc_matches(uri, mirrors[idx], src_path(acx, d.file)) {
            if !first { body.push(','); }
            first = false;
            body.append("{\"range\":");
            lsp_range_json(acx, d.file, d.start, d.end, body);
            var sev = 2;
            if d.sev == SEV_ERROR { sev = 1; }
            format(body, ",\"severity\":", sev, ",\"code\":");
            json_str_into(body, arena_slice(d.code_off, d.code_len));
            body.append(",\"message\":");
            json_str_into(body, arena_slice(d.msg_off, d.msg_len));
            body.append(",\"source\":\"haplc\"}");
        }
        di += 1;
    }
    body.append("]}}");
    lsp_send(body);
}

fn lsp_position_byte(text: u8[:], st: JStore&, params: i64) -> i64 {
    let pos = json_get(st, params, "position");
    if pos < 0 { return -1; }
    let line_no = json_as_u64(st, json_get(st, pos, "line"));
    let u16col = json_as_u64(st, json_get(st, pos, "character"));
    if line_no < 0 || u16col < 0 { return -1; }
    var cur = 0;
    var start = 0;
    var i = 0;
    while i < text.len {
        if cur == line_no { break; }
        if text[i] == '\n' {
            cur += 1;
            start = i + 1;
            if cur == line_no { break; }
        }
        i += 1;
    }
    if line_no == 0 { start = 0; }
    let line_text = lsp_line_text(text, line_no + 1);
    return start + utf16_to_byte_of(line_text, u16col);
}

fn lsp_loc_json(acx: Cx&, uri: u8[:], mirror: u8[:], file: i64, start: i64, end: i64, out: u8[>..]&) {
    out.append("{\"uri\":");
    if file >= 0 && file < acx.srcs.len && lsp_doc_matches(uri, mirror, src_path(acx, file)) {
        json_str_into(out, uri);
    } else {
        var u: u8[>..] = [];
        u.append("file://");
        if file >= 0 && file < acx.srcs.len { u.append(src_path(acx, file)); }
        json_str_into(out, u);
    }
    out.append(",\"range\":");
    if file >= 0 && file < acx.srcs.len {
        lsp_range_json(acx, file, start, end, out);
    } else {
        out.append("{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":0}}");
    }
    out.push('}');
}

fn cmd_lsp_drv() -> i64 {
    var tmpbase: u8[>..] = [];
    if !env("TMP", tmpbase) && !env("TEMP", tmpbase) { tmpbase.append("."); }
    var mirror_dir: u8[>..] = [];
    format(mirror_dir, tmpbase, "/hapl_lsp_", time_ns());
    make_dir(mirror_dir);
    var mirror_dir_copy: const u8[:] = ld_arena_copy(mirror_dir);
    var doc_uris: const u8[:][>..] = [];
    var doc_texts: const u8[:][>..] = [];
    var doc_mirrors: const u8[:][>..] = [];
    var shutdown = false;
    loop {
        var body: u8[>..] = [];
        if !lsp_read_message(body) { return 0; }
        var st = JStore {};
        let root = json_parse(st, body);
        if root < 0 { continue; }
        let method_node = json_get(st, root, "method");
        var method: const u8[:] = "";
        if method_node >= 0 && st.nodes[method_node].kind == JK_STR {
            method = json_node_text(st, method_node);
        }
        let id_node = json_get(st, root, "id");
        let params = json_get(st, root, "params");
        if method == "initialize" {
            var resp: u8[>..] = [];
            resp.append("{\"jsonrpc\":\"2.0\",\"id\":");
            lsp_id_into(st, id_node, resp);
            resp.append(",\"result\":{\"capabilities\":{\"textDocumentSync\":1,\"hoverProvider\":true,\"definitionProvider\":true,\"referencesProvider\":true},\"serverInfo\":{\"name\":\"haplc-lsp\",\"version\":\"0.2.0\"}}}");
            lsp_send(resp);
            continue;
        }
        if method == "initialized" { continue; }
        if method == "shutdown" {
            shutdown = true;
            if id_node >= 0 {
                var resp2: u8[>..] = [];
                resp2.append("{\"jsonrpc\":\"2.0\",\"id\":");
                lsp_id_into(st, id_node, resp2);
                resp2.append(",\"result\":null}");
                lsp_send(resp2);
            }
            continue;
        }
        if method == "exit" {
            if shutdown { return 0; }
            return 1;
        }
        if method == "textDocument/didOpen" {
            let td = json_get(st, params, "textDocument");
            if td >= 0 {
                let uri_node = json_get(st, td, "uri");
                let text_node = json_get(st, td, "text");
                var uri: const u8[:] = "";
                var text: const u8[:] = "";
                if uri_node >= 0 && st.nodes[uri_node].kind == JK_STR { uri = json_node_text(st, uri_node); }
                if text_node >= 0 && st.nodes[text_node].kind == JK_STR { text = json_node_text(st, text_node); }
                var mirror: u8[>..] = [];
                lsp_mirror_path(mirror_dir_copy, uri, mirror);
                let existing = lsp_doc_index(doc_uris, uri);
                if existing >= 0 {
                    doc_texts[existing] = ld_arena_copy(text);
                    doc_mirrors[existing] = ld_arena_copy(mirror);
                } else {
                    doc_uris.push(ld_arena_copy(uri));
                    doc_texts.push(ld_arena_copy(text));
                    doc_mirrors.push(ld_arena_copy(mirror));
                }
                lsp_publish(doc_uris, doc_texts, doc_mirrors, uri);
            }
            continue;
        }
        if method == "textDocument/didChange" {
            let td2 = json_get(st, params, "textDocument");
            var uri2: const u8[:] = "";
            if td2 >= 0 {
                let un = json_get(st, td2, "uri");
                if un >= 0 && st.nodes[un].kind == JK_STR { uri2 = json_node_text(st, un); }
            }
            let changes = json_get(st, params, "contentChanges");
            var new_text_node = -1;
            if changes >= 0 && st.nodes[changes].kind == JK_ARR {
                var cur = st.nodes[changes].kid0;
                var last = -1;
                while cur >= 0 {
                    last = cur;
                    cur = st.nodes[cur].next;
                }
                if last >= 0 { new_text_node = json_get(st, last, "text"); }
            }
            let didx = lsp_doc_index(doc_uris, uri2);
            if didx >= 0 && new_text_node >= 0 && st.nodes[new_text_node].kind == JK_STR {
                doc_texts[didx] = ld_arena_copy(json_node_text(st, new_text_node));
            }
            if didx >= 0 {
                lsp_publish(doc_uris, doc_texts, doc_mirrors, uri2);
            }
            continue;
        }
        if method == "textDocument/didClose" {
            let td3 = json_get(st, params, "textDocument");
            var uri3: const u8[:] = "";
            if td3 >= 0 {
                let un3 = json_get(st, td3, "uri");
                if un3 >= 0 && st.nodes[un3].kind == JK_STR { uri3 = json_node_text(st, un3); }
            }
            let didx3 = lsp_doc_index(doc_uris, uri3);
            if didx3 >= 0 {
                doc_uris[didx3] = "";
            }
            var resp3: u8[>..] = [];
            resp3.append("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{\"uri\":");
            json_str_into(resp3, uri3);
            resp3.append(",\"diagnostics\":[]}}");
            lsp_send(resp3);
            continue;
        }
        if method == "textDocument/hover" || method == "textDocument/definition" || method == "textDocument/references" {
            var result: u8[>..] = [];
            result.append("null");
            let td4 = json_get(st, params, "textDocument");
            var uri4: const u8[:] = "";
            if td4 >= 0 {
                let un4 = json_get(st, td4, "uri");
                if un4 >= 0 && st.nodes[un4].kind == JK_STR { uri4 = json_node_text(st, un4); }
            }
            let didx4 = lsp_doc_index(doc_uris, uri4);
            if didx4 >= 0 {
                let byte = lsp_position_byte(doc_texts[didx4], st, params);
                if byte >= 0 {
                    var entry: u8[>..] = [];
                    lsp_entry_for(uri4, doc_texts[didx4], doc_mirrors[didx4], entry);
                    var acx = Cx { sym_dict: dictionary<u8[:], i64> {} };
                    var aok = drv_pipeline(acx, entry, false);
                    if aok { aok = drv_lower(acx); }
                    if method == "textDocument/hover" {
                        var best = -1;
                        var best_size = 0;
                        var ei = 0;
                        while ei < acx.exprs.len {
                            let e = acx.exprs[ei];
                            if e.start <= byte && byte < e.end {
                                let sz = e.end - e.start;
                                if best < 0 || sz < best_size {
                                    best = ei;
                                    best_size = sz;
                                }
                            }
                            ei += 1;
                        }
                        if best >= 0 {
                            let got_ty = acx.type_names.get(best);
                            if got_ty {
                                var val: u8[>..] = [];
                                val.append("```hapl\n");
                                val.append(arena_slice(got_ty.off, got_ty.len));
                                val.append("\n```");
                                result.clear();
                                result.append("{\"contents\":{\"kind\":\"markdown\",\"value\":");
                                json_str_into(result, val);
                                result.append("}}");
                            }
                        }
                    } else {
                        var best2 = -1;
                        var best2_size = 0;
                        var ei2 = 0;
                        while ei2 < acx.exprs.len {
                            let e2 = acx.exprs[ei2];
                            if e2.kind == EK_IDENT && e2.start <= byte && byte < e2.end {
                                let sz2 = e2.end - e2.start;
                                if best2 < 0 || sz2 < best2_size {
                                    best2 = ei2;
                                    best2_size = sz2;
                                }
                            }
                            ei2 += 1;
                        }
                        if best2 >= 0 {
                            let target_sym = acx.exprs[best2].a;
                            if method == "textDocument/references" {
                                var parts: const u8[:][>..] = [];
                                var ei3 = 0;
                                while ei3 < acx.exprs.len {
                                    if acx.exprs[ei3].kind == EK_IDENT && acx.exprs[ei3].a == target_sym {
                                        var lb: u8[>..] = [];
                                        lsp_loc_json(acx, uri4, doc_mirrors[didx4], acx.exprs[ei3].file, acx.exprs[ei3].start, acx.exprs[ei3].end, lb);
                                        parts.push(ld_arena_copy(lb));
                                    }
                                    ei3 += 1;
                                }
                                sort(parts) { a, b => slice_lt(a, b) };
                                result.clear();
                                result.push('[');
                                var prev_text: const u8[:] = "";
                                var pi5 = 0;
                                var first5 = true;
                                while pi5 < parts.len {
                                    if first5 || parts[pi5] != prev_text {
                                        if !first5 { result.push(','); }
                                        first5 = false;
                                        result.append(parts[pi5]);
                                        prev_text = parts[pi5];
                                    }
                                    pi5 += 1;
                                }
                                result.push(']');
                            } else {
                                var di5 = 0;
                                while di5 < acx.items.len {
                                    let it5 = acx.items[di5];
                                    if it5.kind == 1 && acx.decls[it5.a].name == target_sym {
                                        let d5 = acx.decls[it5.a];
                                        result.clear();
                                        result.push('{');
                                        lsp_loc_json(acx, uri4, doc_mirrors[didx4], d5.file, d5.nstart, d5.nend, result);
                                        result.push('}');
                                        break;
                                    }
                                    di5 += 1;
                                }
                            }
                        }
                    }
                }
            }
            var resp4: u8[>..] = [];
            resp4.append("{\"jsonrpc\":\"2.0\",\"id\":");
            lsp_id_into(st, id_node, resp4);
            resp4.append(",\"result\":");
            resp4.append(result);
            resp4.push('}');
            lsp_send(resp4);
            continue;
        }
        if id_node >= 0 {
            var resp5: u8[>..] = [];
            resp5.append("{\"jsonrpc\":\"2.0\",\"id\":");
            lsp_id_into(st, id_node, resp5);
            resp5.append(",\"error\":{\"code\":-32601,\"message\":");
            var merr: u8[>..] = [];
            format(merr, "method not found: ", method);
            json_str_into(resp5, merr);
            resp5.append("}}");
            lsp_send(resp5);
        }
    }
    return 0;
}

fn main() {
    var cx = Cx { sym_dict: dictionary<u8[:], i64> {} };
    let cmd = arg_at(1);
    if cmd == "--help" || cmd == "-h" || cmd == "help" {
        drv_print_help();
        return;
    }
    if cmd == "check" { exit(cmd_check_drv(cx)); }
    if cmd == "emit-c" { exit(cmd_emit_c_drv(cx)); }
    if cmd == "build" { exit(cmd_build_drv(cx)); }
    if cmd == "run" { exit(cmd_run_drv(cx)); }
    if cmd == "test" { exit(cmd_test_drv(cx)); }
    if cmd == "new" { exit(cmd_new_drv()); }
    if cmd == "init" { exit(cmd_init_drv()); }
    if cmd == "clean" { exit(cmd_clean_drv()); }
    if cmd == "fmt" { exit(cmd_fmt_drv(cx)); }
    if cmd == "lint" { exit(cmd_lint_drv(cx)); }
    if cmd == "query" { exit(cmd_query_drv(cx)); }
    if cmd == "explain" { exit(cmd_explain_drv()); }
    if cmd == "fix" { exit(cmd_fix_drv(cx)); }
    if cmd == "doc" { exit(cmd_doc_drv(cx)); }
    if cmd == "lsp" { exit(cmd_lsp_drv()); }
    if cmd == "version" || cmd == "--version" || cmd == "-V" {
        print("haplc 0.2.0");
        return;
    }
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
