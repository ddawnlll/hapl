// The single structured diagnostic record (ADR-0006), ported from
// diagnostic.rs: JSON document rendering and human rendering must be
// byte-identical to the Rust oracle, including the exact json_str
// escaping (quotes, backslash, \n \r \t, other control bytes as \u00xx
// lowercase; non-ASCII passes through as UTF-8).

import std;
import cx;

fn sev_name(sev: i64) -> u8[:] {
    if sev == SEV_ERROR { return "error"; }
    if sev == SEV_WARNING { return "warning"; }
    return "note";
}

fn contract_state_name(state: i64) -> u8[:] {
    if state == CS_PROVEN { return "proven"; }
    if state == CS_DISPROVEN { return "disproven"; }
    if state == CS_MALFORMED { return "malformed"; }
    return "unknown";
}

fn fix_conf_name(conf: i64) -> u8[:] {
    if conf == FIX_MACHINE { return "machine-applicable"; }
    if conf == FIX_MAYBE { return "maybe-correct"; }
    return "unsafe";
}

// Append a new diagnostic; returns its index. The message builder passed
// in is copied into the arena (callers may reuse/clear it).
fn diag_new(cx: Cx&, sev: i64, code: u8[:], msg: u8[:]) -> i64 {
    let coff, clen = arena_put(code);
    let moff, mlen = arena_put(msg);
    var d = Diag {};
    d.sev = sev;
    d.code_off = coff;
    d.code_len = clen;
    d.msg_off = moff;
    d.msg_len = mlen;
    let idx = cx.diags.len;
    cx.diags.push(d);
    return idx;
}

fn diag_error(cx: Cx&, code: u8[:], msg: u8[:]) -> i64 {
    return diag_new(cx, SEV_ERROR, code, msg);
}

fn diag_span(cx: Cx&, idx: i64, file: i64, start: i64, end: i64) {
    cx.diags[idx].file = file;
    cx.diags[idx].start = start;
    cx.diags[idx].end = end;
}

fn diag_expected_found(cx: Cx&, idx: i64, expected: u8[:], found: u8[:]) {
    let eoff, elen = arena_put(expected);
    let foff, flen = arena_put(found);
    cx.diags[idx].exp_off = eoff;
    cx.diags[idx].exp_len = elen;
    cx.diags[idx].exp_has = true;
    cx.diags[idx].found_off = foff;
    cx.diags[idx].found_len = flen;
    cx.diags[idx].found_has = true;
}

fn diag_contract(cx: Cx&, idx: i64, kind: u8[:], expr: u8[:], state: i64) {
    let koff, klen = arena_put(kind);
    let eoff, elen = arena_put(expr);
    cx.diags[idx].contract_has = true;
    cx.diags[idx].contract_kind_off = koff;
    cx.diags[idx].contract_kind_len = klen;
    cx.diags[idx].contract_expr_off = eoff;
    cx.diags[idx].contract_expr_len = elen;
    cx.diags[idx].contract_state = state;
}

fn diag_child(cx: Cx&, idx: i64, child: u8[:]) {
    let off, len = arena_put(child);
    let at = cx.d_children.len;
    cx.d_children.push(StrRef { off: off, len: len });
    if cx.diags[idx].childn == 0 { cx.diags[idx].child0 = at; }
    cx.diags[idx].childn += 1;
}

fn diag_fix(cx: Cx&, idx: i64, file: i64, start: i64, end: i64, replacement: u8[:], conf: i64) {
    let off, len = arena_put(replacement);
    let at = cx.d_fixes.len;
    cx.d_fixes.push(FixRec { file: file, start: start, end: end, repl_off: off, repl_len: len, conf: conf });
    if cx.diags[idx].fixn == 0 { cx.diags[idx].fix0 = at; }
    cx.diags[idx].fixn += 1;
}

fn diag_related(cx: Cx&, idx: i64, file: i64, start: i64, end: i64, label: u8[:]) {
    let off, len = arena_put(label);
    let at = cx.d_related.len;
    cx.d_related.push(RelRec { file: file, start: start, end: end, label_off: off, label_len: len });
    if cx.diags[idx].reln == 0 { cx.diags[idx].rel0 = at; }
    cx.diags[idx].reln += 1;
}

fn diag_has_error_from(cx: Cx&, lo: i64, hi: i64) -> bool {
    var i = lo;
    while i < hi {
        if cx_diags_sev(cx, i) == SEV_ERROR { return true; }
        i += 1;
    }
    return false;
}

// (helper split out only to keep diag_has_error_from readable)
fn cx_diags_sev(cx: Cx&, idx: i64) -> i64 {
    return cx.diags[idx].sev;
}

// Rust json_str clone: byte-for-byte identical escaping.
fn json_str_into(out: u8[>..]&, s: u8[:]) {
    out.push('"');
    for c in s {
        if c == '"' {
            out.append("\\\"");
        } else if c == '\\' {
            out.append("\\\\");
        } else if c == '\n' {
            out.append("\\n");
        } else if c == '\r' {
            out.append("\\r");
        } else if c == '\t' {
            out.append("\\t");
        } else if c < 0x20 {
            // \u00xx lowercase hex, 4 digits (Rust {:04x}).
            out.append("\\u00");
            let hex = "0123456789abcdef";
            out.push(hex[(c >> 4) as! i64]);
            out.push(hex[(c & 15) as! i64]);
        } else {
            out.push(c);
        }
    }
    out.push('"');
}

fn opt_str_into(out: u8[>..]&, has: bool, off: i64, len: i64) {
    if has {
        json_str_into(out, arena_slice(off, len));
    } else {
        out.append("null");
    }
}

fn span_json_into(cx: Cx&, out: u8[>..]&, file: i64, start: i64, end: i64, label_has: bool, label_off: i64, label_len: i64) {
    // Resolve file path/line/col exactly as span_json in diagnostic.rs.
    var path: const u8[:] = "<unknown>";
    var line = 0;
    var col = 0;
    var end_line = 0;
    var end_col = 0;
    if file >= 0 && file < cx.srcs.len {
        path = src_path(cx, file);
        let l1, c1 = span_line_col(cx, file, start);
        let l2, c2 = span_line_col(cx, file, end);
        line = l1;
        col = c1;
        end_line = l2;
        end_col = c2;
    }
    out.append("{\"file\":");
    json_str_into(out, path);
    format(out, ",\"bytes\":[", start, ",", end, "],\"line\":[", line, ",", end_line, "],\"col\":[", col, ",", end_col, "]");
    if label_has {
        out.append(",\"label\":");
        json_str_into(out, arena_slice(label_off, label_len));
    }
    out.push('}');
}

fn diag_json_into(cx: Cx&, out: u8[>..]&, idx: i64) {
    let d = cx.diags[idx];
    out.push('{');
    out.append("\"code\":");
    json_str_into(out, arena_slice(d.code_off, d.code_len));
    out.append(",\"severity\":");
    json_str_into(out, sev_name(d.sev));
    out.append(",\"message\":");
    json_str_into(out, arena_slice(d.msg_off, d.msg_len));
    out.append(",\"primary\":");
    if d.file >= 0 {
        span_json_into(cx, out, d.file, d.start, d.end, false, 0, 0);
    } else {
        out.append("null");
    }
    out.append(",\"related\":[");
    var i = 0;
    while i < d.reln {
        if i > 0 { out.push(','); }
        let r = cx.d_related[d.rel0 + i];
        span_json_into(cx, out, r.file, r.start, r.end, true, r.label_off, r.label_len);
        i += 1;
    }
    out.append("],\"expected\":");
    opt_str_into(out, d.exp_has, d.exp_off, d.exp_len);
    out.append(",\"found\":");
    opt_str_into(out, d.found_has, d.found_off, d.found_len);
    out.append(",\"contract\":");
    if d.contract_has {
        out.append("{\"kind\":");
        json_str_into(out, arena_slice(d.contract_kind_off, d.contract_kind_len));
        out.append(",\"expr\":");
        json_str_into(out, arena_slice(d.contract_expr_off, d.contract_expr_len));
        out.append(",\"state\":");
        json_str_into(out, contract_state_name(d.contract_state));
        out.push('}');
    } else {
        out.append("null");
    }
    out.append(",\"fixes\":[");
    i = 0;
    while i < d.fixn {
        if i > 0 { out.push(','); }
        let f = cx.d_fixes[d.fix0 + i];
        out.append("{\"span\":");
        span_json_into(cx, out, f.file, f.start, f.end, false, 0, 0);
        out.append(",\"replacement\":");
        json_str_into(out, arena_slice(f.repl_off, f.repl_len));
        out.append(",\"confidence\":");
        json_str_into(out, fix_conf_name(f.conf));
        out.push('}');
        i += 1;
    }
    out.append("],\"children\":[");
    i = 0;
    while i < d.childn {
        if i > 0 { out.push(','); }
        let ch = cx.d_children[d.child0 + i];
        json_str_into(out, arena_slice(ch.off, ch.len));
        i += 1;
    }
    out.append("]}");
}

// Render diagnostics [lo,hi) as one JSON document (schema 1).
fn render_json_range(cx: Cx&, out: u8[>..]&, lo: i64, hi: i64) {
    out.append("{\"schema\":1,\"diagnostics\":[");
    var i = lo;
    while i < hi {
        if i > lo { out.push(','); }
        diag_json_into(cx, out, i);
        i += 1;
    }
    out.append("]}");
}

// Human rendering, mirroring Diagnostic::to_human (caret line capped at
// 40 carets, min 1; expected/found and contract lines; children lines).
fn diag_human_into(cx: Cx&, out: u8[>..]&, idx: i64) {
    let d = cx.diags[idx];
    format(out, sev_name(d.sev), "[", arena_slice(d.code_off, d.code_len), "]: ", arena_slice(d.msg_off, d.msg_len));
    if d.file >= 0 && d.file < cx.srcs.len {
        let line, col = span_line_col(cx, d.file, d.start);
        format(out, "\n  --> ", src_path(cx, d.file), ":", line, ":", col);
        let srcline = src_line_text(cx, d.file, line);
        var carets = d.end - d.start;
        if carets < 1 { carets = 1; }
        if carets > 40 { carets = 40; }
        out.append("\n   | ");
        out.append(srcline);
        out.append("\n   | ");
        var p = 1;
        while p < col { out.push(' '); p += 1; }
        p = 0;
        while p < carets { out.push('^'); p += 1; }
    }
    if d.exp_has && d.found_has {
        format(out, "\n   | = expected ", arena_slice(d.exp_off, d.exp_len), ", found ", arena_slice(d.found_off, d.found_len));
    }
    if d.contract_has {
        format(out, "\n   | = contract ", arena_slice(d.contract_kind_off, d.contract_kind_len), " [", contract_state_name(d.contract_state), "]: ", arena_slice(d.contract_expr_off, d.contract_expr_len));
    }
    var i = 0;
    while i < d.childn {
        let ch = cx.d_children[d.child0 + i];
        format(out, "\n   = ", arena_slice(ch.off, ch.len));
        i += 1;
    }
}
