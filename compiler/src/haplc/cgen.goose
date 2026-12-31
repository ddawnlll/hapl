// C17 code generation from MLIR (spec §8, ADR-0005), ported from
// cgen.rs at 31fdee4. Deterministic, readable C: common header +
// per-module header/source pairs. Byte-identical output is the
// contract (verified against oracle goldens).

import std;
import cx;
import diag;
import ty;
import lexer;
import dictionary;

fn runtime_declared(name: u8[:]) -> bool {
    let names = ["hapl_print", "hapl_println", "hapl_str_from_bytes", "hapl_fs_read_file",
        "hapl_fs_write_file", "hapl_fs_exists", "hapl_getenv2", "hapl_time_now_ns", "strlen",
        "sqrt", "malloc", "free", "realloc", "puts", "putchar", "memcpy", "memmove", "memset",
        "memcmp", "hapl_runtime_args", "hapl_run_capture", "hapl_thread_spawn",
        "hapl_thread_join", "qsort", "hapl_set_trap_handler", "hapl_set_allocator",
        "hapl_reset_allocator", "hapl_cpu_id", "hapl_set_compact_base", "hapl_compact_from_ptr",
        "hapl_compact_to_ptr", "hapl_datastack_init", "hapl_datastack_alloc",
        "hapl_datastack_mark", "hapl_datastack_rewind", "hapl_datastack_reset",
        "hapl_datastack_used", "hapl_alloc_total_bytes", "hapl_arena_reset", "hapl_fail",
        "hapl_alloc", "hapl_alloc_copy", "hapl_check_index"];
    var i = 0;
    while i < names.len {
        if names[i] == name { return true; }
        i += 1;
    }
    return false;
}

fn guard_name(module: u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    out.append("HAPL_");
    for c in module {
        var up = c;
        if c >= 'a' && c <= 'z' { up = c - 32; }
        if (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') {
            out.push(up);
        } else {
            out.push('_');
        }
    }
    out.append("_H");
    return out;
}

fn td_name_text(cx: Cx&, td_idx: i64) -> u8[:] {
    return mstr_text(cx, cx.mtds[td_idx].name);
}

fn by_value_refs(cx: Cx&, td_idx: i64, done: dictionary<i64, bool>&, out_refs: i64[>..]&) {
    let td = cx.mtds[td_idx];
    // collect candidate type texts for this typedef by kind
    var collect: i64[>..] = [];
    if td.kind == MTD_STRUCT {
        var cur = td.kid0;
        while cur >= 0 {
            collect.push(cx.mfields[cx.kids[cur].v].ty);
            cur = cx.kids[cur].next;
        }
    } else if td.kind == MTD_TUPLE {
        var cur = td.kid0;
        while cur >= 0 {
            collect.push(cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
    } else if td.kind == MTD_ENUM {
        var cur = td.kid0;
        while cur >= 0 {
            let pay = cx.mvariants[cx.kids[cur].v].pay;
            if pay >= 0 { collect.push(pay); }
            cur = cx.kids[cur].next;
        }
    } else if td.kind == MTD_OPAQUE {
        collect.push(td.a);
    } else if td.kind == MTD_ARRAY {
        collect.push(td.a);
    } else if td.kind == MTD_CLOSURE {
        var cur = td.kid0;
        while cur >= 0 {
            collect.push(cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        collect.push(td.a);
    }
    var ci = 0;
    while ci < collect.len {
        let ty_text = mstr_text(cx, collect[ci]);
        ci += 1;
        var has_star = false;
        var wi = 0;
        while wi < ty_text.len {
            if ty_text[wi] == '*' { has_star = true; }
            wi += 1;
        }
        if has_star { continue; }
        // word split
        var ti = 0;
        while ti < ty_text.len {
            while ti < ty_text.len && !is_word_byte(ty_text[ti]) { ti += 1; }
            let start = ti;
            while ti < ty_text.len && is_word_byte(ty_text[ti]) { ti += 1; }
            if ti > start {
                let word = ty_text[start..ti];
                var ni = 0;
                while ni < cx.mtds.len {
                    if mstr_text(cx, cx.mtds[ni].name) == word {
                        let nref = cx.mtds[ni].name;
                        var dup = false;
                        var oi = 0;
                        while oi < out_refs.len {
                            if out_refs[oi] == nref { dup = true; }
                            oi += 1;
                        }
                        if !dup { out_refs.push(nref); }
                    }
                    ni += 1;
                }
            }
        }
    }
}

fn is_word_byte(c: u8) -> bool {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
}

fn ordered_td_indices(cx: Cx&) -> i64, i64 {
    // returns kids head/count of td indices in Rust order:
    // prog.typedefs is BTreeMap-sorted by name, then topo passes.
    var sorted: i64[>..] = [];
    var i = 0;
    while i < cx.mtds.len {
        sorted.push(i);
        i += 1;
    }
    sort(sorted) { a, b => slice_lt(td_name_text(cx, a), td_name_text(cx, b)) };
    var done: dictionary<i64, bool> = dictionary<i64, bool> {};
    var out_head = -1;
    var out_tail = -1;
    var remaining: i64[>..] = [];
    remaining.append(sorted);
    loop {
        var progress = false;
        var next_rem: i64[>..] = [];
        var ri = 0;
        while ri < remaining.len {
            let td_idx = remaining[ri];
            var deps: i64[>..] = [];
            by_value_refs(cx, td_idx, done, deps);
            var ready = true;
            var di = 0;
            while di < deps.len {
                let dn = deps[di];
                if dn != cx.mtds[td_idx].name && !done.get(dn) {
                    ready = false;
                }
                di += 1;
            }
            if ready {
                done.insert(cx.mtds[td_idx].name, true);
                cx.kids.push(Kid { v: td_idx, next: -1 });
                let nidx = cx.kids.len - 1;
                if out_head < 0 { out_head = nidx; }
                if out_tail >= 0 { cx.kids[out_tail].next = nidx; }
                out_tail = nidx;
                progress = true;
            } else {
                next_rem.push(td_idx);
            }
            ri += 1;
        }
        remaining.clear();
        remaining.append(next_rem);
        if remaining.len == 0 || !progress {
            var ri2 = 0;
            while ri2 < remaining.len {
                cx.kids.push(Kid { v: remaining[ri2], next: -1 });
                let nidx = cx.kids.len - 1;
                if out_head < 0 { out_head = nidx; }
                if out_tail >= 0 { cx.kids[out_tail].next = nidx; }
                out_tail = nidx;
                ri2 += 1;
            }
            break;
        }
    }
    var cnt = 0;
    var cc = out_head;
    while cc >= 0 {
        cnt += 1;
        cc = cx.kids[cc].next;
    }
    return out_head, cnt;
}

fn cg_fn_params(cx: Cx&, par_head: i64, out: u8[>..]&) {
    if par_head < 0 {
        out.append("void");
        return;
    }
    var cur = par_head;
    var first = true;
    while cur >= 0 {
        let p = cx.mparams[cur];
        if !first { out.append(", "); }
        first = false;
        format(out, mstr_text(cx, p.ty), " ", mstr_text(cx, p.name));
        cur = p.next;
    }
}

fn emit_header(cx: Cx&, module: u8[:], include_private: bool, out: u8[>..]&) {
    let guard_text = guard_name(module);
    format(out, "/* Generated by haplc from HAPL module '", module, "'. Do not edit. */\n");
    format(out, "#ifndef ", guard_text, "\n#define ", guard_text, "\n\n");
    out.append("#include \"hapl_runtime.h\"\n#include <stdbool.h>\n#include <stddef.h>\n#include <stdint.h>\n\n");
    var sorted_td: i64[>..] = [];
    var si2 = 0;
    while si2 < cx.mtds.len {
        sorted_td.push(si2);
        si2 += 1;
    }
    sort(sorted_td) { a, b => slice_lt(td_name_text(cx, a), td_name_text(cx, b)) };
    var i = 0;
    while i < sorted_td.len {
        let td = cx.mtds[sorted_td[i]];
        if td.kind == MTD_STRUCT || td.kind == MTD_ENUM || td.kind == MTD_OPAQUE ||
           td.kind == MTD_TUPLE || td.kind == MTD_SLICE || td.kind == MTD_VEC ||
           td.kind == MTD_ARRAY {
            format(out, "struct ", mstr_text(cx, td.name), ";\ntypedef struct ", mstr_text(cx, td.name), " ", mstr_text(cx, td.name), ";\n");
        }
        i += 1;
    }
    var any_non_array_closure = false;
    i = 0;
    while i < cx.mtds.len {
        let k = cx.mtds[i].kind;
        if k != MTD_ARRAY && k != MTD_CLOSURE { any_non_array_closure = true; }
        i += 1;
    }
    if any_non_array_closure { out.push('\n'); }
    let ohead, _on = ordered_td_indices(cx);
    var oc = ohead;
    while oc >= 0 {
        let td = cx.mtds[cx.kids[oc].v];
        let tname = mstr_text(cx, td.name);
        if td.kind == MTD_STRUCT {
            format(out, "struct ", tname, " {\n");
            var cur = td.kid0;
            while cur >= 0 {
                let f = cx.mfields[cx.kids[cur].v];
                format(out, "    ", mstr_text(cx, f.ty), " ", mstr_text(cx, f.name), ";\n");
                cur = cx.kids[cur].next;
            }
            out.append("};\n");
        } else if td.kind == MTD_TUPLE {
            format(out, "struct ", tname, " {\n");
            var cur = td.kid0;
            var idx = 0;
            while cur >= 0 {
                format(out, "    ", mstr_text(cx, cx.kids[cur].v), " f", idx, ";\n");
                idx += 1;
                cur = cx.kids[cur].next;
            }
            out.append("};\n");
        } else if td.kind == MTD_ENUM {
            format(out, "struct ", tname, " {\n    uint32_t tag;\n    union {\n");
            var cur = td.kid0;
            var idx = 0;
            while cur >= 0 {
                let v = cx.mvariants[cx.kids[cur].v];
                if v.pay >= 0 {
                    format(out, "        ", mstr_text(cx, v.pay), " f", idx, ";\n");
                }
                idx += 1;
                cur = cx.kids[cur].next;
            }
            out.append("        uint8_t _unused;\n    } u;\n};\n");
        } else if td.kind == MTD_OPAQUE {
            format(out, "struct ", tname, " {\n    ", mstr_text(cx, td.a), " v;\n};\n");
        } else if td.kind == MTD_CLOSURE {
            out.append("typedef struct ");
            out.append(tname);
            out.append(" {\n    void* env;\n    ");
            out.append(mstr_text(cx, td.a));
            out.append(" (*fn)(");
            var cur = td.kid0;
            var first = true;
            while cur >= 0 {
                if !first { out.append(", "); }
                first = false;
                out.append(mstr_text(cx, cx.kids[cur].v));
                cur = cx.kids[cur].next;
            }
            format(out, ");\n} ", tname, ";\n");
        } else if td.kind == MTD_SLICE {
            format(out, "struct ", tname, " {\n    ", mstr_text(cx, td.a), "* ptr;\n    size_t len;\n};\n");
        } else if td.kind == MTD_VEC {
            format(out, "struct ", tname, " {\n    ", mstr_text(cx, td.a), "* ptr;\n    size_t len;\n    size_t cap;\n};\n");
        } else if td.kind == MTD_ARRAY {
            format(out, "struct ", tname, " {\n    ", mstr_text(cx, td.a), " elems[", td.b, "];\n};\n");
        }
        oc = cx.kids[oc].next;
    }
    if cx.mtds.len > 0 { out.push('\n'); }
    var gi = 0;
    while gi < cx.mglobals.len {
        let g = cx.mglobals[gi];
        if g.thread_local {
            format(out, "extern _Thread_local ", mstr_text(cx, g.ty), " ", mstr_text(cx, g.cname), ";\n");
        } else {
            format(out, "extern ", mstr_text(cx, g.ty), " ", mstr_text(cx, g.cname), ";\n");
        }
        gi += 1;
    }
    var fi = 0;
    while fi < cx.mfns.len {
        let f = cx.mfns[fi];
        if !(f.is_extern && runtime_declared(mstr_text(cx, f.cname))) {
            if include_private || f.is_pub || f.is_extern {
                var lp: const u8[:] = "";
                if !f.is_pub && !f.is_extern { lp = "static HAPL_UNUSED_FN "; }
                out.append(lp);
                format(out, mstr_text(cx, f.ret), " ", mstr_text(cx, f.cname), "(");
                cg_fn_params(cx, f.par0, out);
                out.append(");\n");
            }
        }
        fi += 1;
    }
    var tmp: u8[>..] = [];
    emit_eq_helpers(cx, out, tmp);
    emit_vec_helpers(cx, out, tmp);
    emit_drop_helpers(cx, out, tmp);
    emit_copy_helpers(cx, out, tmp);
    format(out, "#endif /* ", guard_text, " */\n");
}
fn cg_line(out: u8[>..]&, indent: i64, text: u8[:]) {
    var i = 0;
    while i < indent {
        out.append("    ");
        i += 1;
    }
    out.append(text);
    out.push('\n');
}

recursive fn cg_stmts(cx: Cx&, head: i64, indent: i64, out: u8[>..]&) {
    var cur = head;
    while cur >= 0 {
        cg_stmt(cx, cur, indent, out);
        cur = cx.mstmts[cur].next;
    }
}

recursive fn cg_stmt(cx: Cx&, stmt: i64, indent: i64, out: u8[>..]&) {
    let st = cx.mstmts[stmt];
    if st.kind == MK_LET {
        if mstr_text(cx, st.ty_ref) == "void" {
            if st.a >= 0 {
                var b: u8[>..] = [];
                cg_indent_into(b, indent);
                b.append("(void)(");
                cg_expr(cx, st.a, b);
                b.append(");\n");
                out.append(b);
            }
            return;
        }
        var b: u8[>..] = [];
        cg_indent_into(b, indent);
        b.append(mstr_text(cx, st.ty_ref));
        b.push(' ');
        b.append(mstr_text(cx, st.name_ref));
        if st.a >= 0 {
            b.append(" = ");
            cg_expr(cx, st.a, b);
        }
        b.append(";\n");
        out.append(b);
        return;
    }
    if st.kind == MK_ASSIGN {
        var b: u8[>..] = [];
        cg_indent_into(b, indent);
        cg_expr(cx, st.a, b);
        b.append(" = ");
        cg_expr(cx, st.b, b);
        b.append(";\n");
        out.append(b);
        return;
    }
    if st.kind == MK_RETURN {
        var b: u8[>..] = [];
        cg_indent_into(b, indent);
        if st.a >= 0 && cx.mexprs[st.a].kind == ME_ASM {
            cg_expr(cx, st.a, b);
            b.append(";\n");
            cg_line(out, indent, "return;");
            out.append(b);
            return;
        }
        b.append("return");
        if st.a >= 0 {
            b.push(' ');
            cg_expr(cx, st.a, b);
        }
        b.append(";\n");
        out.append(b);
        return;
    }
    if st.kind == MK_IF {
        cg_indent_into(out, indent);
        out.append("if (");
        let cond_x = cx.mexprs[st.a];
        if cond_x.kind == ME_RAW_BINOP && (mstr_text(cx, cond_x.a) == "==" || mstr_text(cx, cond_x.a) == "!=") {
            cg_expr(cx, cond_x.b, out);
            format(out, " ", mstr_text(cx, cond_x.a), " ");
            cg_expr(cx, cond_x.c, out);
        } else {
            cg_expr(cx, st.a, out);
        }
        out.append(") {\n");
        cg_stmts(cx, st.b, indent + 1, out);
        if st.c < 0 {
            cg_line(out, indent, "}");
        } else {
            cg_line(out, indent, "} else {");
            cg_stmts(cx, st.c, indent + 1, out);
            cg_line(out, indent, "}");
        }
        return;
    }
    if st.kind == MK_WHILE {
        cg_indent_into(out, indent);
        out.append("while (");
        cg_expr(cx, st.a, out);
        out.append(") {\n");
        cg_stmts(cx, st.b, indent + 1, out);
        cg_line(out, indent, "}");
        return;
    }
    if st.kind == MK_BREAK {
        cg_line(out, indent, "break;");
        return;
    }
    if st.kind == MK_CONTINUE {
        cg_line(out, indent, "continue;");
        return;
    }
    if st.kind == MK_EXPR {
        var b: u8[>..] = [];
        cg_indent_into(b, indent);
        if cx.mexprs[st.a].kind == ME_ASM {
            cg_expr(cx, st.a, b);
            b.append(";\n");
        } else {
            b.append("(void)(");
            cg_expr(cx, st.a, b);
            b.append(");\n");
        }
        out.append(b);
        return;
    }
    if st.kind == MK_BLOCK {
        cg_line(out, indent, "{");
        cg_stmts(cx, st.a, indent + 1, out);
        cg_line(out, indent, "}");
        return;
    }
    if st.kind == MK_CHECK {
        var b: u8[>..] = [];
        cg_indent_into(b, indent);
        b.append("if (!(");
        cg_expr(cx, st.a, b);
        b.append(")) { hapl_fail(");
        fmt_c_string(b, mstr_text(cx, st.name_ref));
        b.append("); }");
        out.append(b);
        out.push('\n');
        return;
    }
    if st.kind == MK_DROP {
        let ty_text = mstr_text(cx, st.ty_ref);
        var b: u8[>..] = [];
        cg_indent_into(b, indent);
        if ty_text == "hapl_String" {
            b.append("hapl_drop_string(&(");
            cg_expr(cx, st.a, b);
            b.append("));");
            out.append(b);
            out.push('\n');
            return;
        }
        let td_idx = mir_td_of(cx, st.ty_ref);
        var is_vec = ty_text == "hapl_VecStr";
        var is_compound = false;
        if td_idx >= 0 {
            let tk = cx.mtds[td_idx].kind;
            if tk == MTD_VEC { is_vec = true; }
            if tk == MTD_STRUCT || tk == MTD_ENUM || tk == MTD_TUPLE || tk == MTD_OPAQUE {
                is_compound = true;
            }
        }
        if is_vec {
            b.append("hapl_drop_buffer((");
            cg_expr(cx, st.a, b);
            b.append(").ptr);");
            out.append(b);
            out.push('\n');
            return;
        }
        if is_compound {
            b.append("hapl_drop_");
            b.append(mir_sanitize(ty_text));
            b.append("(&(");
            cg_expr(cx, st.a, b);
            b.append("));");
            out.append(b);
            out.push('\n');
            return;
        }
        {
            var nb: u8[>..] = [];
            nb.append("/* drop noop for ");
            nb.append(ty_text);
            nb.append(" */");
            cg_line(out, indent, nb);
        }
        return;
    }
    if st.kind == MK_MATCH {
        var first = true;
        var ac = st.a;
        while ac >= 0 {
            let arm = cx.marms[ac];
            cg_indent_into(out, indent);
            if first {
                out.append("if (");
                first = false;
            } else {
                out.append("else if (");
            }
            if arm.condn == 0 {
                out.append("1");
            } else {
                var cc = arm.cond0;
                var cfirst = true;
                while cc >= 0 {
                    if !cfirst { out.append(" || "); }
                    cfirst = false;
                    cg_expr(cx, cx.kids[cc].v, out);
                    cc = cx.kids[cc].next;
                }
            }
            out.append(") {\n");
            cg_stmts(cx, arm.bind0, indent + 1, out);
            cg_stmts(cx, arm.body0, indent + 1, out);
            cg_line(out, indent, "}");
            ac = arm.next;
        }
        return;
    }
}

fn concat2(a: u8[:], b: u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    out.append(a);
    out.append(b);
    return out;
}

fn cg_indent_into(out: u8[>..]&, indent: i64) {
    var i = 0;
    while i < indent {
        out.append("    ");
        i += 1;
    }
}

fn int_lit_c(cx: Cx&, raw: u8[:], ty_ref: i64, out: u8[>..]&) {
    var cleaned_b: u8[>..] = [];
    for c in raw {
        if c != '_' { cleaned_b.push(c); }
    }
    var neg = false;
    var start = 0;
    if cleaned_b.len > 0 && cleaned_b[0] == '-' {
        neg = true;
        start = 1;
    }
    let digits = cleaned_b[start..];
    var decimal: u8[>..] = [];
    var is_hex = digits.len >= 2 && digits[0] == '0' && (digits[1] == 'x' || digits[1] == 'X');
    var is_bin = digits.len >= 2 && digits[0] == '0' && (digits[1] == 'b' || digits[1] == 'B');
    if is_hex {
        let v, ok = parse_int(digits[2..], 16);
        if ok { format(decimal, v); }
        else { decimal.append("0"); }
    } else if is_bin {
        let v, ok = parse_int(digits[2..], 2);
        if ok { format(decimal, v); }
        else { decimal.append("0"); }
    } else {
        decimal.append(digits);
    }
    let ty_text = mstr_text(cx, ty_ref);
    var unsigned = false;
    if ty_text.len > 0 && ty_text[0] == 'u' { unsigned = true; }
    if ty_text == "uint64_t" || ty_text == "size_t" { unsigned = true; }
    var suffix: const u8[:] = "LL";
    if unsigned { suffix = "ULL"; }
    out.push('(');
    out.push('(');
    out.append(ty_text);
    out.push(')');
    if neg { out.push('-'); }
    out.append(decimal);
    out.append(suffix);
    out.push(')');
}

fn float_lit_c(cx: Cx&, raw: u8[:], ty_ref: i64, out: u8[>..]&) {
    var cleaned_b: u8[>..] = [];
    for c in raw {
        if c != '_' { cleaned_b.push(c); }
    }
    var has_dot_or_exp = false;
    for c in cleaned_b {
        if c == '.' || c == 'e' || c == 'E' { has_dot_or_exp = true; }
    }
    out.push('(');
    out.push('(');
    out.append(mstr_text(cx, ty_ref));
    out.push(')');
    out.append(cleaned_b);
    if !has_dot_or_exp { out.append(".0"); }
    if mstr_text(cx, ty_ref) == "float" { out.push('f'); }
    out.push(')');
}

fn cg_zero_init(cx: Cx&, ty_ref: i64, out: u8[>..]&) {
    let ty_text = mstr_text(cx, ty_ref);
    if ty_text == "void" {
        out.append("((void)0)");
        return;
    }
    var compound = ty_text == "hapl_String" || ty_text == "hapl_VecStr";
    if !compound {
        let td_idx = mir_td_of(cx, ty_ref);
        if td_idx >= 0 {
            let tk = cx.mtds[td_idx].kind;
            if tk == MTD_STRUCT || tk == MTD_ENUM || tk == MTD_OPAQUE || tk == MTD_TUPLE ||
               tk == MTD_SLICE || tk == MTD_VEC || tk == MTD_CLOSURE || tk == MTD_ARRAY {
                compound = true;
            }
        }
    }
    out.push('(');
    out.push('(');
    out.append(ty_text);
    out.push(')');
    if compound { out.append("{0}"); }
    else { out.append("0"); }
    out.push(')');
}

recursive fn cg_expr(cx: Cx&, e: i64, out: u8[>..]&) {
    let x = cx.mexprs[e];
    let k = x.kind;
    if k == ME_INTLIT {
        int_lit_c(cx, mstr_text(cx, x.a), x.ty, out);
        return;
    }
    if k == ME_FLOATLIT {
        float_lit_c(cx, mstr_text(cx, x.a), x.ty, out);
        return;
    }
    if k == ME_BOOLLIT {
        if x.a == 1 { out.append("true"); }
        else { out.append("false"); }
        return;
    }
    if k == ME_STRLIT {
        let s = mstr_text(cx, x.a);
        out.append("((hapl_String){ .ptr = (char*)");
        fmt_c_string(out, s);
        format(out, ", .len = ", s.len, "u, .cap = ", s.len, "u })");
        return;
    }
    if k == ME_CHARLIT {
        format(out, "((uint32_t)", x.a, "u)");
        return;
    }
    if k == ME_VAR {
        out.append(mstr_text(cx, x.a));
        return;
    }
    if k == ME_ZEROINIT {
        cg_zero_init(cx, x.ty, out);
        return;
    }
    if k == ME_CHECKED_BINOP {
        out.append(mstr_text(cx, x.b));
        out.push('(');
        cg_expr(cx, x.c, out);
        out.append(", ");
        cg_expr(cx, x.d, out);
        out.push(')');
        return;
    }
    if k == ME_RAW_BINOP {
        out.push('(');
        out.push('(');
        cg_expr(cx, x.b, out);
        out.push(')');
        format(out, " ", mstr_text(cx, x.a), " (");
        cg_expr(cx, x.c, out);
        out.append("))");
        return;
    }
    if k == ME_UNARYOP {
        out.push('(');
        out.append(mstr_text(cx, x.a));
        out.push('(');
        cg_expr(cx, x.b, out);
        out.append("))");
        return;
    }
    if k == ME_CALLFN {
        out.append(mstr_text(cx, x.a));
        out.push('(');
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            let a = cx.mcargs[cur];
            if !first { out.append(", "); }
            first = false;
            if a.inout {
                out.append("&(");
                cg_expr(cx, a.expr, out);
                out.push(')');
            } else {
                cg_expr(cx, a.expr, out);
            }
            cur = a.next;
        }
        out.push(')');
        return;
    }
    if k == ME_CALLVALUE {
        out.push('(');
        out.push('(');
        cg_expr(cx, x.a, out);
        out.append(").fn)(");
        out.push('(');
        cg_expr(cx, x.a, out);
        out.append(").env");
        var cur = x.kid0;
        while cur >= 0 {
            let a = cx.mcargs[cur];
            out.append(", ");
            if a.inout {
                out.append("&(");
                cg_expr(cx, a.expr, out);
                out.push(')');
            } else {
                cg_expr(cx, a.expr, out);
            }
            cur = a.next;
        }
        out.push(')');
        return;
    }
    if k == ME_MEMBER {
        out.push('(');
        cg_expr(cx, x.a, out);
        out.append(").");
        out.append(mstr_text(cx, x.b));
        return;
    }
    if k == ME_INDEXCHECKED {
        let base_ty = cx.mexprs[x.a].ty;
        let td_idx = mir_td_of(cx, base_ty);
        var arr_len = -1;
        var slice_like = mstr_text(cx, base_ty) == "hapl_VecStr";
        if td_idx >= 0 {
            let tk = cx.mtds[td_idx].kind;
            if tk == MTD_ARRAY { arr_len = cx.mtds[td_idx].b; }
            if tk == MTD_SLICE || tk == MTD_VEC { slice_like = true; }
        }
        out.push('(');
        cg_expr(cx, x.a, out);
        out.push(')');
        if arr_len >= 0 {
            format(out, ".elems[hapl_check_index((size_t)", arr_len, "u, (uint64_t)(");
            cg_expr(cx, x.b, out);
            out.append("))]");
        } else if slice_like {
            out.append(".ptr[hapl_check_index((");
            cg_expr(cx, x.a, out);
            out.append(").len, (uint64_t)(");
            cg_expr(cx, x.b, out);
            out.append("))]");
        } else {
            out.append("[hapl_check_index((size_t)0u, (uint64_t)(");
            cg_expr(cx, x.b, out);
            out.append("))]");
        }
        return;
    }
    if k == ME_STRUCTINIT {
        out.push('(');
        out.push('(');
        out.append(mstr_text(cx, x.a));
        out.append("){");
        if x.kidn > 0 { out.push(' '); }
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            let f = cx.mfinits[cur];
            if !first { out.append(", "); }
            first = false;
            out.push('.');
            out.append(mstr_text(cx, f.name));
            out.append(" = ");
            cg_expr(cx, f.expr, out);
            cur = f.next;
        }
        if x.kidn > 0 { out.push(' '); }
        out.append("})");
        return;
    }
    if k == ME_VECLIT {
        var elem_c = -1;
        let td_idx = mir_td_of(cx, x.ty);
        if td_idx >= 0 && cx.mtds[td_idx].kind == MTD_VEC {
            elem_c = cx.mtds[td_idx].a;
        } else if mstr_text(cx, x.ty) == "hapl_VecStr" {
            elem_c = mstr_intern(cx, "hapl_String");
        } else if x.kidn > 0 {
            elem_c = cx.mexprs[cx.kids[x.kid0].v].ty;
        } else {
            elem_c = mstr_intern(cx, "int64_t");
        }
        out.append("hapl_vec_from_array_");
        out.append(mir_sanitize(mstr_text(cx, elem_c)));
        out.push('(');
        if x.kidn == 0 {
            out.append("NULL, 0u");
        } else {
            out.push('(');
            out.append(mstr_text(cx, elem_c));
            out.append("[]){ ");
            var cur = x.kid0;
            var first = true;
            while cur >= 0 {
                if !first { out.append(", "); }
                first = false;
                cg_expr(cx, cx.kids[cur].v, out);
                cur = cx.kids[cur].next;
            }
            format(out, " }, ", x.kidn, "u");
        }
        out.push(')');
        return;
    }
    if k == ME_ARRAYINIT {
        out.push('(');
        out.push('(');
        out.append(mstr_text(cx, x.a));
        out.append("){ .elems = { ");
        var cur = x.kid0;
        var first = true;
        while cur >= 0 {
            if !first { out.append(", "); }
            first = false;
            cg_expr(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        out.append(" } })");
        return;
    }
    if k == ME_ENUMINIT {
        format(out, "((", mstr_text(cx, x.a), "){ .tag = ", x.b, "u, .u = { ");
        if x.c >= 0 {
            format(out, ".f", x.b, " = ");
            cg_expr(cx, x.c, out);
        } else {
            out.append("._unused = 0");
        }
        out.append(" } })");
        return;
    }
    if k == ME_OPAQUEINIT {
        out.push('(');
        out.push('(');
        out.append(mstr_text(cx, x.a));
        out.append("){ .v = ");
        cg_expr(cx, x.b, out);
        out.append(" })");
        return;
    }
    if k == ME_CLOSUREINIT {
        out.push('(');
        out.push('(');
        out.append(mstr_text(cx, x.b));
        out.append("){ .env = ");
        if x.c >= 0 {
            cg_expr(cx, x.c, out);
        } else {
            out.append("NULL");
        }
        out.append(", .fn = ");
        if x.c >= 0 {
            let td_idx = mir_td_of(cx, x.b);
            var casted = false;
            if td_idx >= 0 && cx.mtds[td_idx].kind == MTD_CLOSURE {
                format(out, "((", mstr_text(cx, cx.mtds[td_idx].a), " (*)(");
                var cur = cx.mtds[td_idx].kid0;
                var first = true;
                while cur >= 0 {
                    if !first { out.append(", "); }
                    first = false;
                    out.append(mstr_text(cx, cx.kids[cur].v));
                    cur = cx.kids[cur].next;
                }
                format(out, "))", mstr_text(cx, x.a), ")");
                casted = true;
            }
            if !casted {
                out.append(mstr_text(cx, x.a));
            }
        } else {
            out.append(mstr_text(cx, x.a));
        }
        out.append(" })");
        return;
    }
    if k == ME_STRINGCONCAT {
        if x.kidn == 0 {
            out.append("((hapl_String){ .ptr = (char*)\"\", .len = 0u, .cap = 0u })");
            return;
        }
        var opens = x.kidn - 1;
        var oi = 0;
        while oi < opens {
            out.append("hapl_str_concat(");
            oi += 1;
        }
        var cur = x.kid0;
        cg_expr(cx, cx.kids[cur].v, out);
        cur = cx.kids[cur].next;
        while cur >= 0 {
            out.append(", ");
            cg_expr(cx, cx.kids[cur].v, out);
            out.push(')');
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == ME_TOSTRING {
        out.append(mstr_text(cx, x.a));
        out.push('(');
        cg_expr(cx, x.b, out);
        out.push(')');
        return;
    }
    if k == ME_TOCSTRING {
        out.append("hapl_str_to_cstring(&(");
        cg_expr(cx, x.a, out);
        out.append("))");
        return;
    }
    if k == ME_CAST {
        out.push('(');
        out.push('(');
        out.append(mstr_text(cx, x.b));
        out.push(')');
        out.push('(');
        cg_expr(cx, x.a, out);
        out.append("))");
        return;
    }
    if k == ME_DEREF {
        out.append("(*(");
        cg_expr(cx, x.a, out);
        out.append("))");
        return;
    }
    if k == ME_CHECKEXPR {
        out.push('(');
        out.push('(');
        cg_expr(cx, x.a, out);
        out.append(") ? (");
        cg_expr(cx, x.b, out);
        out.append(") : (hapl_fail(");
        fmt_c_string(out, mstr_text(cx, x.s));
        out.append("), (");
        cg_expr(cx, x.b, out);
        out.append(")))");
        return;
    }
    if k == ME_TERNARY {
        out.push('(');
        out.push('(');
        cg_expr(cx, x.a, out);
        out.append(") ? (");
        cg_expr(cx, x.b, out);
        out.append(") : (");
        cg_expr(cx, x.c, out);
        out.append("))");
        return;
    }
    if k == ME_ADDROF {
        out.append("&(");
        cg_expr(cx, x.a, out);
        out.push(')');
        return;
    }
    if k == ME_VOLATILE_DEREF {
        format(out, "(*(volatile ", mstr_text(cx, x.ty), "*)(");
        cg_expr(cx, x.a, out);
        out.append("))");
        return;
    }
    if k == ME_WRITE_PTR {
        if x.c == 1 {
            format(out, "(*(volatile ", mstr_text(cx, cx.mexprs[x.b].ty), "*)(");
            cg_expr(cx, x.a, out);
            out.append(") = ");
            cg_expr(cx, x.b, out);
            out.push(')');
        } else {
            out.append("(*(");
            cg_expr(cx, x.a, out);
            out.append(") = ");
            cg_expr(cx, x.b, out);
            out.push(')');
        }
        return;
    }
    if k == ME_ASM {
        out.append("__asm__ volatile(");
        fmt_c_string(out, mstr_text(cx, x.a));
        if x.kidn == 0 {
            out.append(" ::: \"memory\")");
        } else {
            out.append(" :: ");
            var cur = x.kid0;
            var first = true;
            while cur >= 0 {
                if !first { out.append(", "); }
                first = false;
                out.append("\"r\"(");
                cg_expr(cx, cx.kids[cur].v, out);
                out.push(')');
                cur = cx.kids[cur].next;
            }
            out.append(" : \"memory\")");
        }
        return;
    }
    if k == ME_ATOMIC {
        let order = mstr_text(cx, x.kid0);
        if x.a == AK_LOAD {
            out.append("__atomic_load_n((");
            cg_expr(cx, x.b, out);
            format(out, "), ", order, ")");
        } else if x.a == AK_STORE {
            out.append("__atomic_store_n((");
            cg_expr(cx, x.b, out);
            out.append("), (");
            cg_expr(cx, x.c, out);
            format(out, "), ", order, ")");
        } else if x.a == AK_ADD {
            out.append("__atomic_fetch_add((");
            cg_expr(cx, x.b, out);
            out.append("), (");
            cg_expr(cx, x.c, out);
            format(out, "), ", order, ")");
        } else if x.a == AK_CAS {
            out.append("__atomic_compare_exchange_n((");
            cg_expr(cx, x.b, out);
            out.append("), &(");
            cg_expr(cx, x.d, out);
            out.append("), (");
            cg_expr(cx, x.c, out);
            format(out, "), 0, ", order, ", ", order, ")");
        } else {
            format(out, "__atomic_thread_fence(", order, ")");
        }
        return;
    }
    if k == ME_SIZEOF {
        format(out, "sizeof(", mstr_text(cx, x.a), ")");
        return;
    }
    if k == ME_ALIGNOF {
        format(out, "_Alignof(", mstr_text(cx, x.a), ")");
        return;
    }
    if k == ME_OFFSETOF {
        format(out, "offsetof(", mstr_text(cx, x.a), ", ", mstr_text(cx, x.b), ")");
        return;
    }
    if k == ME_ALLOCCOPY {
        out.append("hapl_copy_");
        out.append(mir_sanitize(mstr_text(cx, cx.mexprs[x.a].ty)));
        out.push('(');
        cg_expr(cx, x.a, out);
        out.push(')');
        return;
    }
}

fn emit_source_filtered(cx: Cx&, include_stem: u8[:], module_filter: i64, include_main: bool, out: u8[>..]&) {
    format(out, "/* Generated by haplc from HAPL module '", include_stem, "'. Do not edit. */\n");
    format(out, "#include \"", include_stem, ".h\"\n\n");
    var emitted_global = false;
    var gi = 0;
    while gi < cx.mglobals.len {
        let g = cx.mglobals[gi];
        var in_module = true;
        if module_filter >= 0 {
            in_module = g.module == module_filter || (mstr_text(cx, g.module).len == 0 && include_main);
        }
        if in_module {
            emitted_global = true;
            if g.init >= 0 {
                if g.thread_local {
                    format(out, "_Thread_local ", mstr_text(cx, g.ty), " ", mstr_text(cx, g.cname), " = ");
                } else {
                    format(out, mstr_text(cx, g.ty), " ", mstr_text(cx, g.cname), " = ");
                }
                cg_expr(cx, g.init, out);
                out.append(";\n");
            } else {
                if g.thread_local {
                    format(out, "_Thread_local ", mstr_text(cx, g.ty), " ", mstr_text(cx, g.cname), ";\n");
                } else {
                    format(out, mstr_text(cx, g.ty), " ", mstr_text(cx, g.cname), ";\n");
                }
            }
        }
        gi += 1;
    }
    var si = 0;
    while si < cx.mstatics.len {
        let sa = cx.mstatics[si];
        var in_module2 = true;
        if module_filter >= 0 {
            in_module2 = sa.stem == module_filter || (mstr_text(cx, sa.stem).len == 0 && include_main);
        }
        if in_module2 {
            out.append("_Static_assert(");
            cg_expr(cx, sa.expr, out);
            out.append(", ");
            fmt_c_string(out, mstr_text(cx, sa.msg));
            out.append(");\n");
        }
        si += 1;
    }
    if emitted_global { out.push('\n'); }
    if include_main {
        var tmp: u8[>..] = [];
        emit_eq_helpers(cx, tmp, out);
        emit_vec_helpers(cx, tmp, out);
        emit_drop_helpers(cx, tmp, out);
        emit_copy_helpers(cx, tmp, out);
    }
    var fi = 0;
    while fi < cx.mfns.len {
        let f = cx.mfns[fi];
        if !f.is_extern {
            var in_mod = true;
            if module_filter >= 0 {
                in_mod = f.module == module_filter || (mstr_text(cx, f.module).len == 0 && include_main);
            }
            if in_mod {
                if mstr_text(cx, f.comment).len > 0 {
                    format(out, "/* ", mstr_text(cx, f.comment), " */\n");
                }
                if !f.is_pub && !f.is_extern {
                    out.append("static HAPL_UNUSED_FN ");
                }
                format(out, mstr_text(cx, f.ret), " ", mstr_text(cx, f.cname), "(");
                cg_fn_params(cx, f.par0, out);
                out.append(") {\n");
                var pc = f.par0;
                while pc >= 0 {
                    format(out, "    (void)", mstr_text(cx, cx.mparams[pc].name), ";\n");
                    pc = cx.mparams[pc].next;
                }
                cg_stmts(cx, f.body0, 1, out);
                if mstr_text(cx, f.ret) != "void" {
                    out.append("    return ");
                    cg_zero_init(cx, f.ret, out);
                    out.append(";\n");
                }
                out.append("}\n\n");
            }
        }
        fi += 1;
    }
    if include_main && cx.mir_init_head >= 0 {
        out.append("static void hapl__init_globals(void) {\n");
        cg_stmts(cx, cx.mir_init_head, 1, out);
        out.append("}\n\n");
    }
    if include_main && cx.mir_has_main {
        out.append("int main(int argc, char** argv) {\n");
        out.append("    hapl_argc = argc;\n    hapl_argv = argv;\n");
        out.append("#if defined(_WIN32) && !defined(HAPL_FREESTANDING)\n    (void)_setmode(_fileno(stdout), _O_BINARY);\n#endif\n");
        if cx.mir_init_head >= 0 {
            out.append("    hapl__init_globals();\n");
        }
        var ret_text: const u8[:] = "void";
        var fi2 = 0;
        while fi2 < cx.mfns.len {
            if cx.mfns[fi2].cname == cx.mir_main_name {
                ret_text = mstr_text(cx, cx.mfns[fi2].ret);
                break;
            }
            fi2 += 1;
        }
        if ret_text == "void" {
            format(out, "    ", mstr_text(cx, cx.mir_main_name), "();\n    return 0;\n");
        } else {
            format(out, "    return (int)", mstr_text(cx, cx.mir_main_name), "();\n");
        }
        out.append("}\n");
        out.append("#ifdef HAPL_NOSTDLIB_ENTRY\n#if defined(__APPLE__) && defined(__aarch64__)\nvoid start(void) {\n    (void)main(0, (char**)0);\n    __asm__ volatile(\"mov x16, #1\\n\\tsvc 0\");\n    for (;;) {\n    }\n}\n#elif defined(__ELF__) && defined(__x86_64__)\n__attribute__((naked)) void _start(void) {\n    __asm__ volatile(\"mov (%rsp), %rdi\\n\\tlea 8(%rsp), %rsi\\n\\txor %rbp, %rbp\\n\\tand $-16, %rsp\\n\\tcall main\\n\\tmov %rax, %rdi\\n\\tmov $60, %rax\\n\\tsyscall\\n\\t\");\n}\n#elif defined(__ELF__) && defined(__aarch64__)\n__attribute__((naked)) void _start(void) {\n    __asm__ volatile(\"ldr x0, [sp]\\n\\tadd x1, sp, #8\\n\\tmov x29, #0\\n\\tand sp, sp, #-16\\n\\tbl main\\n\\tmov x8, #93\\n\\tsvc #0\\n\\t\");\n}\n#endif\n#endif\n");
    }
}

fn cgen_emit_modules(cx: Cx&, stem: u8[:], names: StrRef[>..]&, texts: StrRef[>..]&) {
    let stem_san = mir_sanitize(stem);
    // common header
    var common_mod: u8[>..] = [];
    common_mod.append(stem_san);
    common_mod.append("_common");
    var common_text: u8[>..] = [];
    emit_header(cx, common_mod, false, common_text);
    {
        let off, len = arena_put(common_mod);
        names.push(StrRef { off: off, len: len + 2 });
        // fix name: append .h via separate intern below (overwrite last)
        names.pop();
        var fnb: u8[>..] = [];
        fnb.append(common_mod);
        fnb.append(".h");
        let noff, nlen = arena_put(fnb);
        names.push(StrRef { off: noff, len: nlen });
        let toff, tlen = arena_put(common_text);
        texts.push(StrRef { off: toff, len: tlen });
    }
    var modules: i64[>..] = [];
    var mc = cx.mir_modules_head;
    while mc >= 0 {
        modules.push(cx.kids[mc].v);
        mc = cx.kids[mc].next;
    }
    if modules.len == 0 {
        modules.push(mstr_intern(cx, stem_san));
    }
    var main_module = -1;
    if cx.mir_has_main {
        main_module = cx.mir_main_module;
        var found = false;
        var mi = 0;
        while mi < modules.len {
            if modules[mi] == main_module { found = true; }
            mi += 1;
        }
        if !found {
            main_module = modules[0];
        }
    } else {
        main_module = modules[0];
    }
    var mi = 0;
    while mi < modules.len {
        let mref = modules[mi];
        let mtext = mstr_text(cx, mref);
        var guard_mod: u8[>..] = [];
        guard_mod.append(stem_san);
        guard_mod.push('_');
        guard_mod.append(mtext);
        let guard_text = guard_name(guard_mod);
        var header: u8[>..] = [];
        format(header, "/* Generated by haplc (module '", mtext, "'). Do not edit. */\n#ifndef ", guard_text, "\n#define ", guard_text, "\n#include \"", stem_san, "_common.h\"\n");
        var fi = 0;
        while fi < cx.mfns.len {
            let f = cx.mfns[fi];
            if f.module == mref && !f.is_pub && !f.is_extern &&
               !runtime_declared(mstr_text(cx, f.cname)) {
                format(header, "static HAPL_UNUSED_FN ", mstr_text(cx, f.ret), " ", mstr_text(cx, f.cname), "(");
                cg_fn_params(cx, f.par0, header);
                header.append(");\n");
            }
            fi += 1;
        }
        format(header, "#endif /* ", guard_text, " */\n");
        var hnb: u8[>..] = [];
        format(hnb, stem_san, "_", mtext, ".h");
        {
            let noff, nlen = arena_put(hnb);
            names.push(StrRef { off: noff, len: nlen });
            let toff, tlen = arena_put(header);
            texts.push(StrRef { off: toff, len: tlen });
        }
        var snb: u8[>..] = [];
        snb.append(guard_mod);
        var source: u8[>..] = [];
        emit_source_filtered(cx, snb, mref, mref == main_module, source);
        var cnb: u8[>..] = [];
        format(cnb, stem_san, "_", mtext, ".c");
        {
            let noff, nlen = arena_put(cnb);
            names.push(StrRef { off: noff, len: nlen });
            let toff, tlen = arena_put(source);
            texts.push(StrRef { off: toff, len: tlen });
        }
        mi += 1;
    }
}

// ---- helper scans (eq / vec / copy / drop) ----
// mode: 0 = vec names, 1 = eq names, 2 = copy types.
recursive fn scan_expr(cx: Cx&, e: i64, mode: i64, found: dictionary<i64, i64>&, found_ret: dictionary<i64, i64>&) {
    let x = cx.mexprs[e];
    let k = x.kind;
    if k == ME_CALLFN {
        let nm = mstr_text(cx, x.a);
        if mode == 0 {
            if starts_with(nm, "hapl_vec_push_") || starts_with(nm, "hapl_vec_pop_") {
                found.insert(x.a, x.ty);
            }
        } else if mode == 1 {
            if starts_with(nm, "hapl_eq_") || starts_with(nm, "hapl_vec_eq_") ||
               starts_with(nm, "hapl_slice_eq_") || starts_with(nm, "hapl_array_eq_") {
                found.insert(x.a, 0);
            }
        }
        var cur = x.kid0;
        while cur >= 0 {
            scan_expr(cx, cx.mcargs[cur].expr, mode, found, found_ret);
            cur = cx.mcargs[cur].next;
        }
        return;
    }
    if k == ME_CHECKED_BINOP || k == ME_RAW_BINOP {
        var l = x.c;
        var r = x.d;
        if k == ME_RAW_BINOP { r = x.c; }
        scan_expr(cx, l, mode, found, found_ret);
        scan_expr(cx, r, mode, found, found_ret);
        return;
    }
    if k == ME_UNARYOP || k == ME_DEREF || k == ME_TOSTRING || k == ME_TOCSTRING || k == ME_CAST {
        var child = x.b;
        if k == ME_DEREF || k == ME_TOCSTRING { child = x.a; }
        if k == ME_CAST { child = x.a; }
        scan_expr(cx, child, mode, found, found_ret);
        return;
    }
    if k == ME_ALLOCCOPY {
        if mode == 2 {
            found.insert(cx.mexprs[x.a].ty, 0);
        }
        scan_expr(cx, x.a, mode, found, found_ret);
        return;
    }
    if k == ME_TERNARY {
        if mode != 0 {
            scan_expr(cx, x.a, mode, found, found_ret);
            scan_expr(cx, x.b, mode, found, found_ret);
            scan_expr(cx, x.c, mode, found, found_ret);
        }
        return;
    }
    if k == ME_CALLVALUE {
        scan_expr(cx, x.a, mode, found, found_ret);
        var cur = x.kid0;
        while cur >= 0 {
            scan_expr(cx, cx.mcargs[cur].expr, mode, found, found_ret);
            cur = cx.mcargs[cur].next;
        }
        return;
    }
    if k == ME_MEMBER {
        scan_expr(cx, x.a, mode, found, found_ret);
        return;
    }
    if k == ME_INDEXCHECKED {
        scan_expr(cx, x.a, mode, found, found_ret);
        scan_expr(cx, x.b, mode, found, found_ret);
        return;
    }
    if k == ME_VECLIT {
        if mode == 0 {
            var name_ref = -1;
            if mstr_text(cx, x.ty) == "hapl_VecStr" {
                name_ref = mstr_intern(cx, "hapl_vec_from_array_hapl_String");
            } else if x.kidn > 0 {
                var hb: u8[>..] = [];
                hb.append("hapl_vec_from_array_");
                hb.append(mir_sanitize(mstr_text(cx, cx.mexprs[cx.kids[x.kid0].v].ty)));
                name_ref = mstr_intern(cx, hb);
            } else {
                let ty_text = mstr_text(cx, x.ty);
                if ty_text.len >= 9 && ty_text[..9] == "hapl_Vec_" {
                    var hb: u8[>..] = [];
                    hb.append("hapl_vec_from_array_");
                    hb.append(ty_text[9..]);
                    name_ref = mstr_intern(cx, hb);
                }
            }
            if name_ref >= 0 {
                found.insert(name_ref, x.ty);
            }
        }
        var cur = x.kid0;
        while cur >= 0 {
            scan_expr(cx, cx.kids[cur].v, mode, found, found_ret);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == ME_STRUCTINIT {
        var cur = x.kid0;
        while cur >= 0 {
            scan_expr(cx, cx.mfinits[cur].expr, mode, found, found_ret);
            cur = cx.mfinits[cur].next;
        }
        return;
    }
    if k == ME_ARRAYINIT {
        var cur = x.kid0;
        while cur >= 0 {
            scan_expr(cx, cx.kids[cur].v, mode, found, found_ret);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == ME_ENUMINIT {
        if x.c >= 0 { scan_expr(cx, x.c, mode, found, found_ret); }
        return;
    }
    if k == ME_OPAQUEINIT {
        scan_expr(cx, x.b, mode, found, found_ret);
        return;
    }
    if k == ME_CLOSUREINIT {
        if x.c >= 0 { scan_expr(cx, x.c, mode, found, found_ret); }
        return;
    }
    if k == ME_STRINGCONCAT {
        var cur = x.kid0;
        while cur >= 0 {
            scan_expr(cx, cx.kids[cur].v, mode, found, found_ret);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == ME_CHECKEXPR {
        scan_expr(cx, x.a, mode, found, found_ret);
        scan_expr(cx, x.b, mode, found, found_ret);
        return;
    }
}

fn starts_with(s: u8[:], prefix: u8[:]) -> bool {
    if s.len < prefix.len { return false; }
    return s[..prefix.len] == prefix;
}

recursive fn scan_stmts(cx: Cx&, head: i64, mode: i64, found: dictionary<i64, i64>&, found_ret: dictionary<i64, i64>&) {
    var cur = head;
    while cur >= 0 {
        let st = cx.mstmts[cur];
        if st.kind == MK_LET {
            if st.a >= 0 { scan_expr(cx, st.a, mode, found, found_ret); }
        } else if st.kind == MK_ASSIGN {
            scan_expr(cx, st.a, mode, found, found_ret);
            scan_expr(cx, st.b, mode, found, found_ret);
        } else if st.kind == MK_RETURN {
            if st.a >= 0 { scan_expr(cx, st.a, mode, found, found_ret); }
        } else if st.kind == MK_IF {
            scan_expr(cx, st.a, mode, found, found_ret);
            scan_stmts(cx, st.b, mode, found, found_ret);
            scan_stmts(cx, st.c, mode, found, found_ret);
        } else if st.kind == MK_WHILE {
            scan_expr(cx, st.a, mode, found, found_ret);
            scan_stmts(cx, st.b, mode, found, found_ret);
        } else if st.kind == MK_EXPR {
            scan_expr(cx, st.a, mode, found, found_ret);
        } else if st.kind == MK_BLOCK {
            scan_stmts(cx, st.a, mode, found, found_ret);
        } else if st.kind == MK_CHECK {
            scan_expr(cx, st.a, mode, found, found_ret);
        } else if st.kind == MK_MATCH {
            var ac = st.a;
            while ac >= 0 {
                let arm = cx.marms[ac];
                var cc = arm.cond0;
                while cc >= 0 {
                    scan_expr(cx, cx.kids[cc].v, mode, found, found_ret);
                    cc = cx.kids[cc].next;
                }
                scan_stmts(cx, arm.bind0, mode, found, found_ret);
                scan_stmts(cx, arm.body0, mode, found, found_ret);
                ac = arm.next;
            }
        }
        cur = st.next;
    }
}

fn scan_all(cx: Cx&, mode: i64, found: dictionary<i64, i64>&, found_ret: dictionary<i64, i64>&) {
    var fi = 0;
    while fi < cx.mfns.len {
        scan_stmts(cx, cx.mfns[fi].body0, mode, found, found_ret);
        fi += 1;
    }
    var gi = 0;
    while gi < cx.mglobals.len {
        if cx.mglobals[gi].init >= 0 {
            scan_expr(cx, cx.mglobals[gi].init, mode, found, found_ret);
        }
        gi += 1;
    }
    scan_stmts(cx, cx.mir_init_head, mode, found, found_ret);
}

fn sorted_ref_keys(cx: Cx&, d: dictionary<i64, i64>&) -> i64[>..] {
    var keys: i64[>..] = [];
    d.each() { k, _v => keys.push(k); };
    sort(keys) { a, b => slice_lt(mstr_text(cx, a), mstr_text(cx, b)) };
    return keys;
}

fn find_cand_ref(cx: Cx&, suffix: u8[:]) -> i64 {
    var i = 0;
    while i < cx.mtds.len {
        if mir_sanitize(mstr_text(cx, cx.mtds[i].name)) == suffix {
            return cx.mtds[i].name;
        }
        i += 1;
    }
    let prims = ["int64_t", "uint64_t", "int32_t", "uint32_t", "int16_t", "uint16_t",
        "int8_t", "uint8_t", "float", "double", "bool", "hapl_String", "char*"];
    var j = 0;
    while j < prims.len {
        if mir_sanitize(prims[j]) == suffix {
            return mstr_intern(cx, prims[j]);
        }
        j += 1;
    }
    return -1;
}

fn emit_vec_helpers(cx: Cx&, protos: u8[>..]&, defs: u8[>..]&) {
    var found: dictionary<i64, i64> = dictionary<i64, i64> {};
    var fret:  dictionary<i64, i64> = dictionary<i64, i64> {};
    scan_all(cx, 0, found, fret);
    if found_is_empty(found) { return; }
    let keys = sorted_ref_keys(cx, found);
    var ki = 0;
    while ki < keys.len {
        let name_ref = keys[ki];
        let name = mstr_text(cx, name_ref);
        var suffix: const u8[:] = "";
        if starts_with(name, "hapl_vec_from_array_") {
            suffix = name[20..];
        } else if starts_with(name, "hapl_vec_push_") {
            suffix = name[14..];
        } else if starts_with(name, "hapl_vec_pop_") {
            suffix = name[13..];
        }
        let elem_c = find_cand_ref(cx, suffix);
        if elem_c >= 0 {
            let elem_text = mstr_text(cx, elem_c);
            var vec_c = -1;
            if elem_text == "hapl_String" {
                vec_c = mstr_intern(cx, "hapl_VecStr");
            } else {
                var vb: u8[>..] = [];
                vb.append("hapl_Vec_");
                vb.append(mir_sanitize(elem_text));
                vec_c = mstr_intern(cx, vb);
            }
            let vec_text = mstr_text(cx, vec_c);
            if starts_with(name, "hapl_vec_from_array_") {
                format(protos, vec_text, " ", name, "(", elem_text, "* elems, size_t len);\n");
                format(defs, vec_text, " ", name, "(", elem_text, "* elems, size_t len) {\n    ", vec_text, " v;\n    v.ptr = (", elem_text, "*)hapl_vec_grow(NULL, 0, 0, sizeof(", elem_text, "));\n    v.cap = 4;\n    while (v.cap < len) { v.ptr = (", elem_text, "*)hapl_vec_grow(v.ptr, v.len, v.cap, sizeof(", elem_text, ")); v.cap = v.cap == 0 ? 4 : v.cap * 2; }\n    if (len > 0) { memcpy(v.ptr, elems, len * sizeof(", elem_text, ")); }\n    v.len = len;\n    return v;\n}\n\n");
            } else if starts_with(name, "hapl_vec_push_") {
                format(protos, "void ", name, "(", vec_text, "* v, ", elem_text, " x);\n");
                format(defs, "void ", name, "(", vec_text, "* v, ", elem_text, " x) {\n    if (v->len == v->cap) {\n        size_t ncap = v->cap == 0 ? 4u : v->cap * 2u;\n        v->ptr = (", elem_text, "*)hapl_vec_grow(v->ptr, v->len, v->cap, sizeof(", elem_text, "));\n        v->cap = ncap;\n    }\n    v->ptr[v->len] = x;\n    v->len++;\n}\n\n");
            } else {
                var ret_ref = -1;
                {
                    let g = found.get(name_ref);
                    if g { ret_ref = g; }
                }
                let ret_text = mstr_text(cx, ret_ref);
                format(protos, ret_text, " ", name, "(", vec_text, "* v);\n");
                format(defs, ret_text, " ", name, "(", vec_text, "* v) {\n    ", ret_text, " r;\n    if (v->len == 0) { r.tag = 1u; r.u._unused = 0; return r; }\n    v->len--;\n    r.tag = 0u;\n    r.u.f0 = v->ptr[v->len];\n    return r;\n}\n\n");
            }
        }
        ki += 1;
    }
}

fn found_is_empty(d: dictionary<i64, i64>&) -> bool {
    var any = false;
    d.each() { _k, _v => any = true; };
    return !any;
}

fn field_eq(cx: Cx&, ctype_ref: i64, a: u8[:], b: u8[:], jobs: i64[>..]&, out: u8[>..]&) {
    let ctext = mstr_text(cx, ctype_ref);
    if ctext == "hapl_String" {
        format(out, "hapl_str_equal(", a, ", ", b, ")");
        return;
    }
    if ctext == "hapl_VecStr" {
        jobs.push(mstr_intern(cx, "vec:hapl_String"));
        format(out, "hapl_vec_eq_hapl_String(", a, ", ", b, ")");
        return;
    }
    let td_idx = mir_td_of(cx, ctype_ref);
    if td_idx < 0 {
        format(out, "(", a, " == ", b, ")");
        return;
    }
    let tk = cx.mtds[td_idx].kind;
    if tk == MTD_ENUM || tk == MTD_STRUCT || tk == MTD_TUPLE || tk == MTD_OPAQUE || tk == MTD_CLOSURE {
        var jb: u8[>..] = [];
        jb.append("type:");
        jb.append(ctext);
        jobs.push(mstr_intern(cx, jb));
        format(out, "hapl_eq_", mir_sanitize(ctext), "(", a, ", ", b, ")");
        return;
    }
    if tk == MTD_VEC {
        let elem = cx.mtds[td_idx].a;
        var jb: u8[>..] = [];
        jb.append("vec:");
        jb.append(mstr_text(cx, elem));
        jobs.push(mstr_intern(cx, jb));
        format(out, "hapl_vec_eq_", mir_sanitize(mstr_text(cx, elem)), "(", a, ", ", b, ")");
        return;
    }
    if tk == MTD_SLICE {
        let elem = cx.mtds[td_idx].a;
        var jb: u8[>..] = [];
        jb.append("slice:");
        jb.append(mstr_text(cx, elem));
        jobs.push(mstr_intern(cx, jb));
        format(out, "hapl_slice_eq_", mir_sanitize(mstr_text(cx, elem)), "(", a, ", ", b, ")");
        return;
    }
    if tk == MTD_ARRAY {
        let elem = cx.mtds[td_idx].a;
        var jb: u8[>..] = [];
        format(jb, "array:", mstr_text(cx, elem), ":", cx.mtds[td_idx].b);
        jobs.push(mstr_intern(cx, jb));
        format(out, "hapl_array_eq_", mir_sanitize(mstr_text(cx, elem)), "_", cx.mtds[td_idx].b, "(", a, ", ", b, ")");
        return;
    }
    format(out, "(", a, " == ", b, ")");
}

fn job_add_unique(jobs: i64[>..]&, job_ref: i64) {
    var i = 0;
    while i < jobs.len {
        if jobs[i] == job_ref { return; }
        i += 1;
    }
    jobs.push(job_ref);
}

fn emit_eq_helpers(cx: Cx&, protos: u8[>..]&, defs: u8[>..]&) {
    var found: dictionary<i64, i64> = dictionary<i64, i64> {};
    var fret:  dictionary<i64, i64> = dictionary<i64, i64> {};
    scan_all(cx, 1, found, fret);
    if found_is_empty(found) { return; }
    var jobs: i64[>..] = [];
    let keys = sorted_ref_keys(cx, found);
    var ki = 0;
    while ki < keys.len {
        let name = mstr_text(cx, keys[ki]);
        if starts_with(name, "hapl_eq_") {
            let c = find_cand_ref(cx, name[8..]);
            if c >= 0 {
                var jb: u8[>..] = [];
                jb.append("type:");
                jb.append(mstr_text(cx, c));
                job_add_unique(jobs, mstr_intern(cx, jb));
            }
        } else if starts_with(name, "hapl_vec_eq_") {
            let c = find_cand_ref(cx, name[12..]);
            if c >= 0 {
                var jb: u8[>..] = [];
                jb.append("vec:");
                jb.append(mstr_text(cx, c));
                job_add_unique(jobs, mstr_intern(cx, jb));
            }
        } else if starts_with(name, "hapl_slice_eq_") {
            let c = find_cand_ref(cx, name[14..]);
            if c >= 0 {
                var jb: u8[>..] = [];
                jb.append("slice:");
                jb.append(mstr_text(cx, c));
                job_add_unique(jobs, mstr_intern(cx, jb));
            }
        } else if starts_with(name, "hapl_array_eq_") {
            let rest = name[14..];
            var us = -1;
            var ri = rest.len - 1;
            while ri >= 0 {
                if rest[ri] == '_' {
                    us = ri;
                    break;
                }
                ri -= 1;
            }
            if us > 0 {
                let c = find_cand_ref(cx, rest[..us]);
                if c >= 0 {
                    var jb: u8[>..] = [];
                    format(jb, "array:", mstr_text(cx, c), ":", rest[us + 1..]);
                    job_add_unique(jobs, mstr_intern(cx, jb));
                }
            }
        }
        ki += 1;
    }
    var bodies:     dictionary<i64, i64>  = dictionary<i64, i64> {};
    var sigs:       dictionary<i64, i64>  = dictionary<i64, i64> {};
    var body_texts: StrRef[>..]           = [];
    var sig_texts:  StrRef[>..]           = [];
    var done_jobs:  dictionary<i64, bool> = dictionary<i64, bool> {};
    // bodies/sigs keyed by helper strref; store StrRef of body text in body_texts parallel arrays
    var helper_keys: i64[>..] = [];
    loop {
        // find smallest unprocessed job by text
        var best_job = -1;
        var best_text: const u8[:] = "";
        var ji = 0;
        while ji < jobs.len {
            let jr = jobs[ji];
            if !done_jobs.get(jr) {
                let jt = mstr_text(cx, jr);
                if best_job < 0 || slice_lt(jt, best_text) {
                    best_job = jr;
                    best_text = jt;
                }
            }
            ji += 1;
        }
        if best_job < 0 { break; }
        done_jobs.insert(best_job, true);
        let job = best_text;
        var colon = -1;
        var ci = 0;
        while ci < job.len {
            if job[ci] == ':' {
                colon = ci;
                break;
            }
            ci += 1;
        }
        if colon < 0 { continue; }
        let kind = job[..colon];
        let rest = job[colon + 1..];
        var helper_ref = -1;
        var sig_b:  u8[>..] = [];
        var body_b: u8[>..] = [];
        var generated = true;
        if kind == "type" {
            let cname_ref = mstr_intern(cx, rest);
            let td_idx = mir_td_of(cx, cname_ref);
            if td_idx < 0 { continue; }
            let td = cx.mtds[td_idx];
            helper_ref = mstr_intern(cx, concat2("hapl_eq_", mir_sanitize(rest)));
            format(sig_b, "bool ", mstr_text(cx, helper_ref), "(", rest, " a, ", rest, " b)");
            if td.kind == MTD_ENUM {
                format(body_b, sig_b, " {\n    if (a.tag != b.tag) { return false; }\n    switch (a.tag) {\n");
                var cur = td.kid0;
                var idx = 0;
                while cur >= 0 {
                    let v = cx.mvariants[cx.kids[cur].v];
                    body_b.append("        case ");
                    format(body_b, idx);
                    body_b.append("u: return ");
                    if v.pay >= 0 {
                        var fa: u8[>..] = [];
                        format(fa, "a.u.f", idx);
                        var fb2: u8[>..] = [];
                        format(fb2, "b.u.f", idx);
                        field_eq(cx, v.pay, fa, fb2, jobs, body_b);
                    } else {
                        body_b.append("true");
                    }
                    body_b.append(";\n");
                    idx += 1;
                    cur = cx.kids[cur].next;
                }
                body_b.append("    default: return true;\n    }\n}");
            } else if td.kind == MTD_STRUCT {
                if td.kidn == 0 {
                    format(body_b, sig_b, " { (void)a; (void)b; return true; }");
                } else {
                    format(body_b, sig_b, " { return ");
                    var cur = td.kid0;
                    var first = true;
                    while cur >= 0 {
                        let f = cx.mfields[cx.kids[cur].v];
                        if !first { body_b.append(" && "); }
                        first = false;
                        var fa: u8[>..] = [];
                        format(fa, "a.", mstr_text(cx, f.name));
                        var fb2: u8[>..] = [];
                        format(fb2, "b.", mstr_text(cx, f.name));
                        field_eq(cx, f.ty, fa, fb2, jobs, body_b);
                        cur = cx.kids[cur].next;
                    }
                    body_b.append("; }");
                }
            } else if td.kind == MTD_TUPLE {
                format(body_b, sig_b, " { return ");
                if td.kidn == 0 {
                    body_b.append("true");
                } else {
                    var cur = td.kid0;
                    var idx = 0;
                    var first = true;
                    while cur >= 0 {
                        if !first { body_b.append(" && "); }
                        first = false;
                        var fa: u8[>..] = [];
                        format(fa, "a.f", idx);
                        var fb2: u8[>..] = [];
                        format(fb2, "b.f", idx);
                        field_eq(cx, cx.kids[cur].v, fa, fb2, jobs, body_b);
                        idx += 1;
                        cur = cx.kids[cur].next;
                    }
                }
                body_b.append("; }");
            } else if td.kind == MTD_OPAQUE {
                format(body_b, sig_b, " { return ");
                field_eq(cx, td.a, "a.v", "b.v", jobs, body_b);
                body_b.append("; }");
            } else if td.kind == MTD_CLOSURE {
                format(body_b, sig_b, " { return a.env == b.env && a.fn == b.fn; }");
            } else {
                generated = false;
            }
        } else if kind == "vec" {
            let elem_ref = mstr_intern(cx, rest);
            var vec_c = -1;
            if rest == "hapl_String" {
                vec_c = mstr_intern(cx, "hapl_VecStr");
            } else {
                vec_c = mstr_intern(cx, concat2("hapl_Vec_", mir_sanitize(rest)));
            }
            helper_ref = mstr_intern(cx, concat2("hapl_vec_eq_", mir_sanitize(rest)));
            format(sig_b, "bool ", mstr_text(cx, helper_ref), "(", mstr_text(cx, vec_c), " a, ", mstr_text(cx, vec_c), " b)");
            format(body_b, sig_b, " {\n    if (a.len != b.len) { return false; }\n    for (size_t i = 0; i < a.len; i++) { if (!(");
            field_eq(cx, elem_ref, "a.ptr[i]", "b.ptr[i]", jobs, body_b);
            body_b.append(")) { return false; } }\n    return true;\n}");
        } else if kind == "slice" {
            let elem_ref = mstr_intern(cx, rest);
            var scb: u8[>..] = [];
            scb.append("hapl__slice_");
            scb.append(mir_sanitize(rest));
            let slice_c = mstr_intern(cx, scb);
            helper_ref = mstr_intern(cx, concat2("hapl_slice_eq_", mir_sanitize(rest)));
            format(sig_b, "bool ", mstr_text(cx, helper_ref), "(", mstr_text(cx, slice_c), " a, ", mstr_text(cx, slice_c), " b)");
            format(body_b, sig_b, " {\n    if (a.len != b.len) { return false; }\n    for (size_t i = 0; i < a.len; i++) { if (!(");
            field_eq(cx, elem_ref, "a.ptr[i]", "b.ptr[i]", jobs, body_b);
            body_b.append(")) { return false; } }\n    return true;\n}");
        } else if kind == "array" {
            var colon2 = -1;
            var ri = rest.len - 1;
            while ri >= 0 {
                if rest[ri] == ':' {
                    colon2 = ri;
                    break;
                }
                ri -= 1;
            }
            if colon2 < 0 { continue; }
            let elem_text = rest[..colon2];
            let len_text = rest[colon2 + 1..];
            let elem_ref = mstr_intern(cx, elem_text);
            var acb: u8[>..] = [];
            format(acb, "hapl__array_", mir_sanitize(elem_text), "_", len_text);
            let arr_c = mstr_intern(cx, acb);
            helper_ref = mstr_intern(cx, concat2("hapl_array_eq_", mir_sanitize(elem_text)));
            // helper name includes _len suffix via format below
            var hpb: u8[>..] = [];
            format(hpb, "hapl_array_eq_", mir_sanitize(elem_text), "_", len_text);
            helper_ref = mstr_intern(cx, hpb);
            format(sig_b, "bool ", hpb, "(", mstr_text(cx, arr_c), " a, ", mstr_text(cx, arr_c), " b)");
            format(body_b, sig_b, " {\n    for (size_t i = 0; i < ", len_text, "u; i++) { if (!(");
            field_eq(cx, elem_ref, "a.elems[i]", "b.elems[i]", jobs, body_b);
            body_b.append(")) { return false; } }\n    return true;\n}");
        } else {
            generated = false;
        }
        if generated && helper_ref >= 0 {
            if !bodies.get(helper_ref) {
                bodies.insert(helper_ref, body_b.len);
                let boff, blen = arena_put(body_b);
                body_texts.push(StrRef { off: boff, len: blen });
                helper_keys.push(helper_ref);
                let soff, slen = arena_put(sig_b);
                sig_texts.push(StrRef { off: soff, len: slen });
                sigs.insert(helper_ref, sig_b.len);
            }
        }
    }
    if helper_keys.len == 0 { return; }
    var order: i64[>..] = [];
    var oi = 0;
    while oi < helper_keys.len {
        order.push(oi);
        oi += 1;
    }
    sort(order) { a, b => slice_lt(mstr_text(cx, helper_keys[a]), mstr_text(cx, helper_keys[b])) };
    var hi = 0;
    while hi < order.len {
        let st = sig_texts[order[hi]];
        protos.append(arena_slice(st.off, st.len));
        protos.push(';');
        protos.push('\n');
        hi += 1;
    }
    hi = 0;
    while hi < order.len {
        let bt = body_texts[order[hi]];
        defs.append(arena_slice(bt.off, bt.len));
        defs.append("\n\n");
        hi += 1;
    }
}

recursive fn drop_field_stmts(cx: Cx&, ty_ref: i64, place: u8[:], jobs: i64[>..]&, out: u8[>..]&, count: i64&) {
    let ty_text = mstr_text(cx, ty_ref);
    if ty_text == "hapl_String" {
        if count > 0 { out.append("\n    "); }
        format(out, "hapl_drop_string(&(", place, "));");
        count += 1;
        return;
    }
    var is_vec = ty_text == "hapl_VecStr";
    let td_idx = mir_td_of(cx, ty_ref);
    var tk = -1;
    if td_idx >= 0 {
        tk = cx.mtds[td_idx].kind;
        if tk == MTD_VEC { is_vec = true; }
    }
    if is_vec {
        if count > 0 { out.append("\n    "); }
        format(out, "hapl_drop_buffer((", place, ").ptr);");
        count += 1;
        return;
    }
    if tk == MTD_STRUCT || tk == MTD_ENUM || tk == MTD_TUPLE || tk == MTD_OPAQUE {
        job_add_unique(jobs, ty_ref);
        if count > 0 { out.append("\n    "); }
        format(out, "hapl_drop_", mir_sanitize(ty_text), "(&(", place, "));");
        count += 1;
        return;
    }
    if tk == MTD_ARRAY {
        let elem = cx.mtds[td_idx].a;
        let len_n = cx.mtds[td_idx].b;
        if drop_field_any(cx, elem, jobs) {
            if count > 0 { out.append("\n    "); }
            format(out, "for (size_t i_d_ = 0; i_d_ < ", len_n, "u; i_d_++) { ");
            var ip: const u8[:] = "";
            {
                var ipb: u8[>..] = [];
                ipb.append(place);
                ipb.append(".elems[i_d_]");
                let ipo, ipl = arena_put(ipb);
                ip = arena_slice(ipo, ipl);
            }
            var inner_count: i64 = 0;
            drop_field_stmts(cx, elem, ip, jobs, out, inner_count);
            out.append(" }");
            count += 1;
        }
        return;
    }
}

recursive fn drop_field_any(cx: Cx&, ty_ref: i64, jobs: i64[>..]&) -> bool {
    let ty_text = mstr_text(cx, ty_ref);
    if ty_text == "hapl_String" || ty_text == "hapl_VecStr" { return true; }
    let td_idx2 = mir_td_of(cx, ty_ref);
    if td_idx2 < 0 { return false; }
    let tk2 = cx.mtds[td_idx2].kind;
    if tk2 == MTD_VEC { return true; }
    if tk2 == MTD_STRUCT || tk2 == MTD_ENUM || tk2 == MTD_TUPLE || tk2 == MTD_OPAQUE {
        job_add_unique(jobs, ty_ref);
        return true;
    }
    if tk2 == MTD_ARRAY {
        return drop_field_any(cx, cx.mtds[td_idx2].a, jobs);
    }
    return false;
}

recursive fn collect_drop_tys(cx: Cx&, head: i64, wanted: i64[>..]&) {
    var cur = head;
    while cur >= 0 {
        let st = cx.mstmts[cur];
        if st.kind == MK_DROP {
            job_add_unique(wanted, st.ty_ref);
        } else if st.kind == MK_IF {
            collect_drop_tys(cx, st.b, wanted);
            collect_drop_tys(cx, st.c, wanted);
        } else if st.kind == MK_WHILE {
            collect_drop_tys(cx, st.b, wanted);
        } else if st.kind == MK_BLOCK {
            collect_drop_tys(cx, st.a, wanted);
        } else if st.kind == MK_MATCH {
            var ac = st.a;
            while ac >= 0 {
                let arm = cx.marms[ac];
                collect_drop_tys(cx, arm.bind0, wanted);
                collect_drop_tys(cx, arm.body0, wanted);
                ac = arm.next;
            }
        }
        cur = st.next;
    }
}

fn emit_drop_helpers(cx: Cx&, protos: u8[>..]&, defs: u8[>..]&) {
    var wanted: i64[>..] = [];
    var fi = 0;
    while fi < cx.mfns.len {
        collect_drop_tys(cx, cx.mfns[fi].body0, wanted);
        fi += 1;
    }
    collect_drop_tys(cx, cx.mir_init_head, wanted);
    var jobs: i64[>..] = [];
    var wi = 0;
    while wi < wanted.len {
        let ty_ref = wanted[wi];
        let td_idx = mir_td_of(cx, ty_ref);
        if td_idx >= 0 {
            let tk = cx.mtds[td_idx].kind;
            if tk == MTD_STRUCT || tk == MTD_ENUM || tk == MTD_TUPLE || tk == MTD_OPAQUE {
                job_add_unique(jobs, ty_ref);
            }
        }
        wi += 1;
    }
    if jobs.len == 0 { return; }
    var helper_keys: i64[>..]              = [];
    var body_refs:   i64[>..]              = [];
    var sig_refs:    i64[>..]              = [];
    var done:        dictionary<i64, bool> = dictionary<i64, bool> {};
    loop {
        var best = -1;
        var best_text: const u8[:] = "";
        var ji = 0;
        while ji < jobs.len {
            let jr = jobs[ji];
            if !done.get(jr) {
                let jt = mstr_text(cx, jr);
                if best < 0 || slice_lt(jt, best_text) {
                    best = jr;
                    best_text = jt;
                }
            }
            ji += 1;
        }
        if best < 0 { break; }
        done.insert(best, true);
        let td_idx = mir_td_of(cx, best);
        if td_idx < 0 { continue; }
        let td = cx.mtds[td_idx];
        let tname = mstr_text(cx, best);
        var helper_b: u8[>..] = [];
        helper_b.append("hapl_drop_");
        helper_b.append(mir_sanitize(tname));
        let helper_ref = mstr_intern(cx, helper_b);
        var sig_b: u8[>..] = [];
        format(sig_b, "void ", mstr_text(cx, helper_ref), "(", tname, "* v)");
        var body_b: u8[>..] = [];
        var count:  i64     = 0;
        if td.kind == MTD_STRUCT || td.kind == MTD_TUPLE {
            var cur = td.kid0;
            var idx = 0;
            while cur >= 0 {
                var fty_ref = -1;
                var place_b: u8[>..] = [];
                if td.kind == MTD_STRUCT {
                    let f = cx.mfields[cx.kids[cur].v];
                    fty_ref = f.ty;
                    format(place_b, "v->", mstr_text(cx, f.name));
                } else {
                    fty_ref = cx.kids[cur].v;
                    format(place_b, "v->f", idx);
                }
                drop_field_stmts(cx, fty_ref, place_b, jobs, body_b, count);
                idx += 1;
                cur = cx.kids[cur].next;
            }
        } else if td.kind == MTD_OPAQUE {
            drop_field_stmts(cx, td.a, "v->v", jobs, body_b, count);
        } else if td.kind == MTD_ENUM {
            var cases: u8[>..] = [];
            var cur = td.kid0;
            var idx = 0;
            while cur >= 0 {
                let v = cx.mvariants[cx.kids[cur].v];
                var inner_b:     u8[>..] = [];
                var inner_count: i64     = 0;
                if v.pay >= 0 {
                    var pb: u8[>..] = [];
                    format(pb, "v->u.f", idx);
                    drop_field_stmts(cx, v.pay, pb, jobs, inner_b, inner_count);
                }
                format(cases, "        case ", idx, "u: { ", inner_b, " break; }\n");
                idx += 1;
                cur = cx.kids[cur].next;
            }
            format(body_b, "switch (v->tag) {\n", cases, "        default: break;\n    }");
            count = 1;
        }
        var final_body: u8[>..] = [];
        if count == 0 {
            format(final_body, sig_b, " { (void)v; }");
        } else {
            format(final_body, sig_b, " {\n    ", body_b, "\n}");
        }
        helper_keys.push(helper_ref);
        body_refs.push(mstr_intern(cx, final_body));
        sig_refs.push(mstr_intern(cx, sig_b));
    }
    if helper_keys.len == 0 { return; }
    var order: i64[>..] = [];
    var oi = 0;
    while oi < helper_keys.len {
        order.push(oi);
        oi += 1;
    }
    sort(order) { a, b => slice_lt(mstr_text(cx, helper_keys[a]), mstr_text(cx, helper_keys[b])) };
    var hi = 0;
    while hi < order.len {
        protos.append(mstr_text(cx, sig_refs[order[hi]]));
        protos.append(";\n");
        hi += 1;
    }
    hi = 0;
    while hi < order.len {
        defs.append(mstr_text(cx, body_refs[order[hi]]));
        defs.append("\n\n");
        hi += 1;
    }
}

fn emit_copy_helpers(cx: Cx&, protos: u8[>..]&, defs: u8[>..]&) {
    var found: dictionary<i64, i64> = dictionary<i64, i64> {};
    var fret:  dictionary<i64, i64> = dictionary<i64, i64> {};
    scan_all(cx, 2, found, fret);
    if found_is_empty(found) { return; }
    let keys = sorted_ref_keys(cx, found);
    var ki = 0;
    while ki < keys.len {
        let ty_ref = keys[ki];
        let ty_text = mstr_text(cx, ty_ref);
        if mir_td_of(cx, ty_ref) >= 0 || ty_text == "hapl_VecStr" {
            var hb: u8[>..] = [];
            hb.append("hapl_copy_");
            hb.append(mir_sanitize(ty_text));
            let helper = mstr_text(cx, mstr_intern(cx, hb));
            format(protos, ty_text, "* ", helper, "(", ty_text, " v);\n");
            format(defs, ty_text, "* ", helper, "(", ty_text, " v) {\n    ", ty_text, "* p = (", ty_text, "*)hapl_alloc(sizeof(", ty_text, "), _Alignof(", ty_text, "));\n    *p = v;\n    return p;\n}\n\n");
        }
        ki += 1;
    }
}
