// Multi-module loading (spec §6.1, v1 merged-program semantics),
// ported from loader.rs at 31fdee4. Loads the entry file plus
// transitive `from "…" use …` imports into the shared Cx stores
// (one interner, one source map), breadth-first like the Rust
// loader. `std/<name>` resolves under the stdlib root; other paths
// are relative to the importing file; `.hapl` suffix is added when
// missing (existing extension is replaced, like Path::with_extension).
// Visited-dedup is by lexically normalized path (no canonicalize in
// Goose stdlib); comments are sunk into cx.comments by the lexer.

import std;
import os;
import cx;
import diag;
import parser;
import dictionary;

root struct LdState {
    qpaths:       u8[:][>..] = [],
    qkeys:        u8[:][>..] = [],
    qfile:        i64[>..]   = [],
    qstart:       i64[>..]   = [],
    qend:         i64[>..]   = [],
    qentry:       bool[>..]  = [],
    loaded_keys:  u8[:][>..] = [],
    loaded_files: i64[>..]   = [],
}

fn ld_arena_copy(text: u8[:]) -> u8[:] {
    let o, l = arena_put(text);
    return arena_slice(o, l);
}

fn ld_is_sep(c: u8) -> bool {
    return c == '/' || c == '\\';
}

fn ld_ends_with(text: u8[:], suffix: u8[:]) -> bool {
    if text.len < suffix.len { return false; }
    var i = 0;
    while i < suffix.len {
        if text[text.len - suffix.len + i] != suffix[i] { return false; }
        i += 1;
    }
    return true;
}

fn ld_starts_with(text: u8[:], prefix: u8[:]) -> bool {
    if text.len < prefix.len { return false; }
    var i = 0;
    while i < prefix.len {
        if text[i] != prefix[i] { return false; }
        i += 1;
    }
    return true;
}

// Append path with a .hapl extension (or replace an existing one).
fn ld_with_ext(path: u8[:], out: u8[>..]&) {
    if ld_ends_with(path, ".hapl") {
        out.append(path);
        return;
    }
    var cut = path.len;
    var i = path.len - 1;
    while i >= 0 {
        if ld_is_sep(path[i]) { break; }
        if path[i] == '.' {
            cut = i;
            break;
        }
        i -= 1;
    }
    out.append(path[..cut]);
    out.append(".hapl");
}

// Directory part of path (no trailing separator); "" when none.
fn ld_dir_of(path: u8[:], out: u8[>..]&) {
    var i = path.len - 1;
    while i >= 0 {
        if ld_is_sep(path[i]) {
            out.append(path[..i]);
            return;
        }
        i -= 1;
    }
}

// Join dir/name with '/'.
fn ld_join(dir: u8[:], name: u8[:], out: u8[>..]&) {
    if dir.len > 0 {
        out.append(dir);
        if !ld_is_sep(dir[dir.len - 1]) { out.push('/'); }
    }
    out.append(name);
}

// Lexically normalized path ('/' separators; drive letter and
// leading root preserved; "." dropped; ".." pops when possible).
fn ld_normalize(path: u8[:], out: u8[>..]&) {
    var comps: const u8[:][>..] = [];
    var absolute = false;
    var i = 0;
    var has_drive = false;
    if path.len >= 2 && path[1] == ':' && !ld_is_sep(path[0]) {
        has_drive = true;
        i = 2;
        absolute = true;
    }
    if i < path.len && ld_is_sep(path[i]) { absolute = true; }
    while i < path.len {
        while i < path.len && ld_is_sep(path[i]) { i += 1; }
        if i >= path.len { break; }
        let start = i;
        while i < path.len && !ld_is_sep(path[i]) { i += 1; }
        let comp: const u8[:] = path[start..i];
        if comp == "." {
            // drop
        } else if comp == ".." {
            if comps.len > 0 && comps[comps.len - 1] != ".." {
                comps.pop();
            } else if !absolute {
                comps.push("..");
            }
        } else {
            comps.push(comp);
        }
    }
    if has_drive { out.append(path[..2]); }
    if absolute { out.push('/'); }
    var j = 0;
    while j < comps.len {
        if j > 0 { out.push('/'); }
        out.append(comps[j]);
        j += 1;
    }
}

// Locate the standard library root: $HAPL_STDPATH, then
// `compiler/std` / `std` under the cwd, then `std` three parents
// above the executable (…/compiler/target/debug/haplc -> …/compiler/std).
fn ld_find_std_root(out: u8[>..]&) -> bool {
    var v: u8[>..] = [];
    if env("HAPL_STDPATH", v) && v.len > 0 {
        out.append(v);
        return true;
    }
    if is_dir("compiler/std") {
        out.append("compiler/std");
        return true;
    }
    if is_dir("std") {
        out.append("std");
        return true;
    }
    var exe: u8[>..] = [];
    arg(0, exe);
    var d1: u8[>..] = [];
    ld_dir_of(exe, d1);
    var d2: u8[>..] = [];
    ld_dir_of(d1, d2);
    var d3: u8[>..] = [];
    ld_dir_of(d2, d3);
    var cand: u8[>..] = [];
    ld_join(d3, "std", cand);
    if cand.len > 0 && is_dir(cand) {
        out.append(cand);
        return true;
    }
    return false;
}

// Resolve an import path text to a file path (with .hapl ext).
// Returns false only when imp is std/... but no std root exists.
fn ld_resolve_import(importer: u8[:], imp: u8[:], std_root: u8[:], has_root: bool, out: u8[>..]&) -> bool {
    var joined: u8[>..] = [];
    if ld_starts_with(imp, "std/") {
        if !has_root { return false; }
        ld_join(std_root, imp[4..], joined);
    } else {
        var dir: u8[>..] = [];
        ld_dir_of(importer, dir);
        ld_join(dir, imp, joined);
    }
    ld_with_ext(joined, out);
    return true;
}

fn ld_key_queued(st: LdState&, key: u8[:]) -> bool {
    var i = 0;
    while i < st.qkeys.len {
        if st.qkeys[i] == key { return true; }
        i += 1;
    }
    return false;
}

fn ld_key_loaded(st: LdState&, key: u8[:]) -> i64 {
    var i = 0;
    while i < st.loaded_keys.len {
        if st.loaded_keys[i] == key { return st.loaded_files[i]; }
        i += 1;
    }
    return -1;
}

fn ld_enqueue(st: LdState&, path: u8[:], key: u8[:], file: i64, start: i64, end: i64, entry: bool) {
    st.qpaths.push(ld_arena_copy(path));
    st.qkeys.push(ld_arena_copy(key));
    st.qfile.push(file);
    st.qstart.push(start);
    st.qend.push(end);
    st.qentry.push(entry);
}

// Load entry + transitive imports into cx. Returns true iff the
// entry file was read. Diagnostics are appended to cx.diags.
fn load_program(cx: Cx&, entry: u8[:]) -> bool {
    var st = LdState {};
    var std_root_buf: u8[>..] = [];
    let has_root = ld_find_std_root(std_root_buf);
    var std_root: const u8[:] = "";
    if has_root {
        std_root = ld_arena_copy(std_root_buf);
    }
    var entry_key_buf: u8[>..] = [];
    ld_normalize(entry, entry_key_buf);
    ld_enqueue(st, entry, entry_key_buf, -1, 0, 0, true);
    var id_offset = 0;
    var entry_loaded = false;
    var qi = 0;
    while qi < st.qpaths.len {
        let path: u8[:] = st.qpaths[qi];
        let key: u8[:] = st.qkeys[qi];
        let span_file = st.qfile[qi];
        let span_start = st.qstart[qi];
        let span_end = st.qend[qi];
        let is_entry = st.qentry[qi];
        qi += 1;
        if ld_key_loaded(st, key) >= 0 { continue; }
        var textmem: u8[>..] = [];
        if !read_file(path, textmem) {
            var msg: u8[>..] = [];
            if is_entry {
                format(msg, "cannot read '", path, "'");
                let d = diag_error(cx, "HAPL_IO_READ_FAILED", msg);
                diag_child(cx, d, "help: check the path and file permissions");
            } else {
                format(msg, "cannot read imported module '", path, "'");
                let d = diag_error(cx, "HAPL_IO_IMPORT_NOT_FOUND", msg);
                diag_span(cx, d, span_file, span_start, span_end);
            }
            continue;
        }
        let file = src_add(cx, path, textmem);
        st.loaded_keys.push(key);
        st.loaded_files.push(file);
        if is_entry { entry_loaded = true; }
        let item_start = cx.items.len;
        id_offset = lex_and_parse_file(cx, file, id_offset);
        var j = item_start;
        while j < cx.items.len {
            let it = cx.items[j];
            if it.kind == 0 {
                let imp = cx.imports[it.a];
                let imp_path: u8[:] = arena_slice(imp.path_off, imp.path_len);
                var resolved_buf: u8[>..] = [];
                if ld_resolve_import(path, imp_path, std_root, has_root, resolved_buf) {
                    var kbuf: u8[>..] = [];
                    ld_normalize(resolved_buf, kbuf);
                    if ld_key_loaded(st, kbuf) < 0 && !ld_key_queued(st, kbuf) {
                        ld_enqueue(st, resolved_buf, kbuf, imp.file, imp.start, imp.end, false);
                    }
                } else {
                    let d = diag_error(cx, "HAPL_IO_IMPORT_NOT_FOUND", "standard library not found (set HAPL_STDPATH or run from the repository root)");
                    diag_span(cx, d, imp.file, imp.start, imp.end);
                }
            }
            j += 1;
        }
    }
    // Fill ImportDecl.resolved by normalized-path matching.
    var ii = 0;
    while ii < cx.imports.len {
        let imp = cx.imports[ii];
        let importer_path: const u8[:] = src_path(cx, imp.file);
        let imp_path: const u8[:] = arena_slice(imp.path_off, imp.path_len);
        var resolved_buf: u8[>..] = [];
        if ld_resolve_import(importer_path, imp_path, std_root, has_root, resolved_buf) {
            var kbuf: u8[>..] = [];
            ld_normalize(resolved_buf, kbuf);
            cx.imports[ii].resolved = ld_key_loaded(st, kbuf);
        }
        ii += 1;
    }
    qualify_collisions(cx);
    return entry_loaded;
}

fn ld_sanitize(s: u8[:], out: u8[>..]&) {
    // Mirrors mir_sanitize (mlir.goose) without importing mlir.
    var i = 0;
    while i < s.len {
        let c = s[i];
        let ok = (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
        if ok { out.push(c); }
        else { out.push('_'); }
        i += 1;
    }
    if out.len == 0 { out.push('_'); }
    if out.len > 0 && out[0] >= '0' && out[0] <= '9' {
        var out2: u8[>..] = [];
        out2.push('_');
        out2.append(out);
        out.clear();
        out.append(out2);
    }
}

fn ld_file_stem(path: u8[:], out: u8[>..]&) {
    var base: const u8[:] = path;
    var i = path.len - 1;
    while i >= 0 {
        if ld_is_sep(path[i]) {
            base = path[i + 1..];
            break;
        }
        i -= 1;
    }
    var stem: const u8[:] = base;
    var j = base.len - 1;
    while j >= 0 {
        if base[j] == '.' {
            if j > 0 { stem = base[..j]; }
            break;
        }
        j -= 1;
    }
    out.append(stem);
}

// Map each loaded file to a sanitized, deduplicated C module stem
// (interned in cx.mstrs), mirroring Rust module_stems: first use of
// a base stem wins; later collisions get `__{file_id}` suffix;
// empty stems fall back to `module{i}`.
fn module_stems_into(cx: Cx&, stems: dictionary<i64, i64>&) {
    var seen_names: const u8[:][>..] = [];
    var seen_counts: i64[>..] = [];
    var i = 0;
    while i < cx.srcs.len {
        var raw: u8[>..] = [];
        ld_file_stem(src_path(cx, i), raw);
        var base: u8[>..] = [];
        ld_sanitize(raw, base);
        var stem_buf: u8[>..] = [];
        if base.len == 0 || (base.len == 1 && base[0] == '_') {
            format(stem_buf, "module", i);
        } else {
            var found = -1;
            var k = 0;
            while k < seen_names.len {
                if seen_names[k] == base { found = k; break; }
                k += 1;
            }
            if found < 0 {
                seen_names.push(ld_arena_copy(base));
                seen_counts.push(1);
                stem_buf.append(base);
            } else {
                seen_counts[found] += 1;
                format(stem_buf, base, "__", i);
            }
        }
        stems.insert(i, mstr_intern(cx, stem_buf));
        i += 1;
    }
}

// ---- collision qualification (loader.rs qualify_collisions) ----
// Same-named top-level decls in different files are renamed to
// interned `stem::name` symbols; in-file references (idents, type
// heads, construct heads) are rewritten honouring local shadowing
// (mark/truncate on the shadow lists). Imported colliding names
// are rewritten to the defining module's qualified symbol; the
// same bound name imported from two modules is left unqualified
// (ambiguous, downstream resolve errors) — mirroring Rust.

root struct QcState {
    own_file: i64[>..] = [],
    own_name: i64[>..] = [],
    own_qual: i64[>..] = [],
    ref_file: i64[>..] = [],
    ref_key:  i64[>..] = [],
    ref_val:  i64[>..] = [],
    // shared empty shadow list (§7.8: no growable locals across cycle calls)
    qc_empty: i64[>..] = [],
    // shadow lists threaded through the walk cycle (§7.8 same-storage rule)
    qc_vsh:   i64[>..] = [],
    qc_tsh:   i64[>..] = [],
}

fn qc_sym_in(list: i64[>..]&, sym: i64) -> bool {
    var i = 0;
    while i < list.len {
        if list[i] == sym { return true; }
        i += 1;
    }
    return false;
}

fn qc_own_get(st: QcState&, file: i64, name: i64) -> i64 {
    var i = 0;
    while i < st.own_file.len {
        if st.own_file[i] == file && st.own_name[i] == name { return st.own_qual[i]; }
        i += 1;
    }
    return -1;
}

fn qc_ref_get(st: QcState&, file: i64, key: i64) -> i64 {
    var i = 0;
    while i < st.ref_file.len {
        if st.ref_file[i] == file && st.ref_key[i] == key { return st.ref_val[i]; }
        i += 1;
    }
    return -1;
}

fn qc_ref_put(st: QcState&, file: i64, key: i64, val: i64) {
    var i = 0;
    while i < st.ref_file.len {
        if st.ref_file[i] == file && st.ref_key[i] == key {
            st.ref_val[i] = val;
            return;
        }
        i += 1;
    }
    st.ref_file.push(file);
    st.ref_key.push(key);
    st.ref_val.push(val);
}

fn qc_truncate(list: i64[>..]&, saved: i64) {
    while list.len > saved { list.pop(); }
}

fn qc_rewrite(st: QcState&, file: i64, sym: i64) -> i64 {
    let q = qc_ref_get(st, file, sym);
    return q;
}

recursive fn qc_walk_type(cx: Cx&, st: QcState&, file: i64, ty: i64) {
    if ty < 0 || ty >= cx.tys.len { return; }
    let t = cx.tys[ty];
    if t.kind == TY_NAMED {
        if !qc_sym_in(st.qc_tsh, t.a) {
            let q = qc_rewrite(st, file, t.a);
            if q >= 0 { cx.tys[ty].a = q; }
        }
        var cur = t.kid0;
        while cur >= 0 {
            qc_walk_type(cx, st, file, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if t.kind == TY_FN {
        var cur = t.kid0;
        while cur >= 0 {
            let fp = cx.fnpts[cur];
            qc_walk_type(cx, st, file, fp.ty);
            cur = fp.next;
        }
        qc_walk_type(cx, st, file, t.a);
        return;
    }
    if t.kind == TY_TUPLE {
        var cur = t.kid0;
        while cur >= 0 {
            qc_walk_type(cx, st, file, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if t.kind == TY_SLICE || t.kind == TY_INOUT {
        qc_walk_type(cx, st, file, t.a);
        return;
    }
    if t.kind == TY_ARRAY {
        qc_walk_type(cx, st, file, t.a);
        if t.b >= 0 && t.b < cx.exprs.len {
            qc_walk_expr(cx, st, file, t.b);
        }
        return;
    }
    if t.kind == TY_POINTER {
        qc_walk_type(cx, st, file, t.b);
        return;
    }
}

recursive fn qc_pat_binders(cx: Cx&, pat: i64, out: i64[>..]&) {
    if pat < 0 || pat >= cx.pats.len { return; }
    let p = cx.pats[pat];
    if p.kind == PK_BINDER {
        out.push(p.a);
        return;
    }
    if p.kind == PK_STRUCTVARIANT {
        var cur = p.kid0;
        while cur >= 0 {
            let f = cx.patflds[cur];
            qc_pat_binders(cx, f.pat, out);
            cur = f.next;
        }
        return;
    }
    if p.kind == PK_VARIANT || p.kind == PK_TUPLE || p.kind == PK_ARRAY || p.kind == PK_OR || p.kind == PK_RANGE {
        var cur = p.kid0;
        while cur >= 0 {
            qc_pat_binders(cx, cx.kids[cur].v, out);
            cur = cx.kids[cur].next;
        }
        return;
    }
}

recursive fn qc_walk_block(cx: Cx&, st: QcState&, file: i64, blk: i64) {
    if blk < 0 || blk >= cx.blocks.len { return; }
    var cur = cx.blocks[blk].stmt0;
    while cur >= 0 {
        let s = cx.stmts[cur];
        let next = s.next;
        if s.kind == ST_BIND {
            if s.c >= 0 { qc_walk_type(cx, st, file, s.c); }
            if s.d >= 0 { qc_walk_expr(cx, st, file, s.d); }
            qc_pat_binders(cx, s.b, st.qc_vsh);
        } else if s.kind == ST_ASSIGN {
            if s.a >= 0 { qc_walk_expr(cx, st, file, s.a); }
            if s.c >= 0 { qc_walk_expr(cx, st, file, s.c); }
        } else if s.kind == ST_RETURN {
            if s.a >= 0 { qc_walk_expr(cx, st, file, s.a); }
        } else if s.kind == ST_EXPR {
            if s.a >= 0 { qc_walk_expr(cx, st, file, s.a); }
        }
        cur = next;
    }
    let fe = cx.blocks[blk].final_expr;
    if fe >= 0 { qc_walk_expr(cx, st, file, fe); }
}

recursive fn qc_walk_expr(cx: Cx&, st: QcState&, file: i64, e: i64) {
    if e < 0 || e >= cx.exprs.len { return; }
    let x = cx.exprs[e];
    let k = x.kind;
    if k == EK_IDENT {
        if !qc_sym_in(st.qc_vsh, x.a) {
            let q = qc_rewrite(st, file, x.a);
            if q >= 0 { cx.exprs[e].a = q; }
        }
        return;
    }
    if k == EK_INTERP {
        var cur = x.a;
        while cur >= 0 {
            let part = cx.parts[cur];
            if part.is_expr { qc_walk_expr(cx, st, file, part.expr); }
            cur = part.next;
        }
        return;
    }
    if k == EK_TUPLE || k == EK_ARRAY || k == EK_VECLIT {
        var cur = x.kid0;
        while cur >= 0 {
            qc_walk_expr(cx, st, file, cx.kids[cur].v);
            cur = cx.kids[cur].next;
        }
        return;
    }
    if k == EK_LAMBDA {
        var i = x.a;
        while i < x.a + x.b {
            if cx.params[i].ty >= 0 { qc_walk_type(cx, st, file, cx.params[i].ty); }
            i += 1;
        }
        if x.c >= 0 { qc_walk_type(cx, st, file, x.c); }
        let saved = st.qc_vsh.len;
        var j = x.a;
        while j < x.a + x.b { st.qc_vsh.push(cx.params[j].name); j += 1; }
        if x.e >= 0 { qc_walk_expr(cx, st, file, x.e); }
        if x.d >= 0 { qc_walk_block(cx, st, file, x.d); }
        qc_truncate(st.qc_vsh, saved);
        return;
    }
    if k == EK_IF {
        qc_walk_expr(cx, st, file, x.a);
        let saved = st.qc_vsh.len;
        qc_walk_block(cx, st, file, x.b);
        qc_truncate(st.qc_vsh, saved);
        if x.c >= 0 { qc_walk_expr(cx, st, file, x.c); }
        return;
    }
    if k == EK_MATCH {
        qc_walk_expr(cx, st, file, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let arm = cx.arms[cur];
            let saved = st.qc_vsh.len;
            qc_pat_binders(cx, arm.pattern, st.qc_vsh);
            if arm.guard_expr >= 0 { qc_walk_expr(cx, st, file, arm.guard_expr); }
            if arm.expr >= 0 { qc_walk_expr(cx, st, file, arm.expr); }
            qc_truncate(st.qc_vsh, saved);
            cur = arm.next;
        }
        return;
    }
    if k == EK_WHILE {
        qc_walk_expr(cx, st, file, x.a);
        let saved = st.qc_vsh.len;
        qc_walk_block(cx, st, file, x.b);
        qc_truncate(st.qc_vsh, saved);
        return;
    }
    if k == EK_FOR {
        qc_walk_expr(cx, st, file, x.b);
        let saved = st.qc_vsh.len;
        qc_pat_binders(cx, x.a, st.qc_vsh);
        qc_walk_block(cx, st, file, x.c);
        qc_truncate(st.qc_vsh, saved);
        return;
    }
    if k == EK_REGION || k == EK_UNSAFE || k == EK_BLOCK {
        let saved = st.qc_vsh.len;
        qc_walk_block(cx, st, file, x.a);
        qc_truncate(st.qc_vsh, saved);
        return;
    }
    if k == EK_COMPTIME || k == EK_TRY {
        qc_walk_expr(cx, st, file, x.a);
        return;
    }
    if k == EK_CALL {
        qc_walk_expr(cx, st, file, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let ca = cx.callargs[cur];
            qc_walk_expr(cx, st, file, ca.expr);
            cur = ca.next;
        }
        return;
    }
    if k == EK_INDEX {
        qc_walk_expr(cx, st, file, x.a);
        qc_walk_expr(cx, st, file, x.b);
        return;
    }
    if k == EK_SLICERANGE {
        qc_walk_expr(cx, st, file, x.a);
        qc_walk_expr(cx, st, file, x.b);
        qc_walk_expr(cx, st, file, x.c);
        return;
    }
    if k == EK_MEMBER {
        qc_walk_expr(cx, st, file, x.a);
        return;
    }
    if k == EK_WITH {
        qc_walk_expr(cx, st, file, x.a);
        var cur = x.kid0;
        while cur >= 0 {
            let f = cx.finits[cur];
            qc_walk_expr(cx, st, file, f.value);
            cur = f.next;
        }
        return;
    }
    if k == EK_CONSTRUCT {
        if !qc_sym_in(st.qc_tsh, x.a) {
            let q = qc_rewrite(st, file, x.a);
            if q >= 0 { cx.exprs[e].a = q; }
        }
        var cur = x.kid0;
        while cur >= 0 {
            let f = cx.finits[cur];
            qc_walk_expr(cx, st, file, f.value);
            cur = f.next;
        }
        return;
    }
    if k == EK_UNOP {
        qc_walk_expr(cx, st, file, x.b);
        return;
    }
    if k == EK_BINOP {
        qc_walk_expr(cx, st, file, x.b);
        qc_walk_expr(cx, st, file, x.c);
        return;
    }
    if k == EK_ASSIGN {
        qc_walk_expr(cx, st, file, x.a);
        qc_walk_expr(cx, st, file, x.c);
        return;
    }
}

fn qc_walk_sig(cx: Cx&, st: QcState&, file: i64, sig: i64) {
    if sig < 0 || sig >= cx.sigs.len { return; }
    let s = cx.sigs[sig];
    var i = s.param0;
    while i < s.param0 + s.paramn {
        if cx.params[i].ty >= 0 { qc_walk_type(cx, st, file, cx.params[i].ty); }
        st.qc_vsh.push(cx.params[i].name);
        i += 1;
    }
    if s.ret >= 0 { qc_walk_type(cx, st, file, s.ret); }
}

fn qc_walk_contracts(cx: Cx&, st: QcState&, file: i64, start: i64, count: i64) {
    var i = start;
    while i < start + count {
        if i >= 0 && i < cx.contracts.len {
            qc_walk_expr(cx, st, file, cx.contracts[i].expr);
        }
        i += 1;
    }
}

fn qc_walk_decl(cx: Cx&, st: QcState&, decl: i64) {
    let d = cx.decls[decl];
    let file = d.file;
    qc_truncate(st.qc_tsh, 0);
    var ti = d.tp0;
    while ti < d.tp0 + d.tpn {
        st.qc_tsh.push(cx.tparams[ti].name);
        if cx.tparams[ti].bound >= 0 { qc_walk_type(cx, st, file, cx.tparams[ti].bound); }
        ti += 1;
    }
    var cur = d.conf0;
    while cur >= 0 {
        qc_walk_type(cx, st, file, cx.kids[cur].v);
        cur = cx.kids[cur].next;
    }
    var mj = d.meth0;
    while mj < d.meth0 + d.methn {
        let m = cx.methods[mj];
        qc_truncate(st.qc_vsh, 0);
        var pi = m.param0;
        while pi < m.param0 + m.paramn {
            if cx.params[pi].ty >= 0 { qc_walk_type(cx, st, file, cx.params[pi].ty); }
            st.qc_vsh.push(cx.params[pi].name);
            pi += 1;
        }
        if m.ret >= 0 { qc_walk_type(cx, st, file, m.ret); }
        if m.body_expr >= 0 { qc_walk_expr(cx, st, file, m.body_expr); }
        if m.body_block >= 0 { qc_walk_block(cx, st, file, m.body_block); }
        mj += 1;
    }
    if d.rhs == RHS_OPAQUE {
        qc_walk_type(cx, st, file, d.a);
        var j = d.b;
        while j < d.b + d.c {
            qc_walk_type(cx, st, file, cx.ops[j].ty);
            if cx.ops[j].impl_expr >= 0 { qc_walk_expr(cx, st, file, cx.ops[j].impl_expr); }
            j += 1;
        }
        qc_walk_contracts(cx, st, file, d.d, d.e);
    } else if d.rhs == RHS_STRUCT {
        var j = d.a;
        while j < d.a + d.b {
            qc_walk_type(cx, st, file, cx.fdecls[j].ty);
            j += 1;
        }
        qc_walk_contracts(cx, st, file, d.d, d.e);
    } else if d.rhs == RHS_ENUM {
        var j = d.a;
        while j < d.a + d.b {
            let v = cx.variants[j];
            if v.payload == 1 {
                var cur2 = v.a;
                while cur2 >= 0 {
                    qc_walk_type(cx, st, file, cx.kids[cur2].v);
                    cur2 = cx.kids[cur2].next;
                }
            } else if v.payload == 2 {
                var fj = v.a;
                while fj < v.a + v.b {
                    qc_walk_type(cx, st, file, cx.fdecls[fj].ty);
                    fj += 1;
                }
            }
            j += 1;
        }
        qc_walk_contracts(cx, st, file, d.d, d.e);
    } else if d.rhs == RHS_INTERFACE {
        var j = d.a;
        while j < d.a + d.b {
            qc_walk_type(cx, st, file, cx.mdecls[j].ty);
            j += 1;
        }
    } else if d.rhs == RHS_FUNCTION {
        qc_truncate(st.qc_vsh, 0);
        qc_walk_sig(cx, st, file, d.a);
        qc_walk_contracts(cx, st, file, d.b, d.c);
        qc_walk_block(cx, st, file, d.d);
    } else if d.rhs == RHS_EXTERN {
        qc_truncate(st.qc_vsh, 0);
        qc_walk_sig(cx, st, file, d.c);
    } else if d.rhs == RHS_VALUE {
        qc_walk_type(cx, st, file, d.a);
        qc_walk_expr(cx, st, file, d.b);
    }
}

fn qualify_collisions(cx: Cx&) {
    // Collect (name, file) per decl; find names defined in >1 file.
    var coll: i64[>..] = [];
    var ii = 0;
    while ii < cx.items.len {
        let it = cx.items[ii];
        if it.kind == 1 {
            let d = cx.decls[it.a];
            var dup = false;
            var jj = 0;
            while jj < cx.items.len {
                let it2 = cx.items[jj];
                if it2.kind == 1 {
                    let d2 = cx.decls[it2.a];
                    if d2.name == d.name && d2.file != d.file { dup = true; break; }
                }
                jj += 1;
            }
            if dup && !qc_sym_in(coll, d.name) { coll.push(d.name); }
        }
        ii += 1;
    }
    if coll.len == 0 { return; }
    var st = QcState {};
    var stems: dictionary<i64, i64> = dictionary<i64, i64> {};
    module_stems_into(cx, stems);
    ii = 0;
    while ii < cx.items.len {
        let it = cx.items[ii];
        if it.kind == 1 {
            let d = cx.decls[it.a];
            if qc_sym_in(coll, d.name) {
                var stem_text: const u8[:] = "";
                let got = stems.get(d.file);
                if got { stem_text = mstr_text(cx, got); }
                var buf: u8[>..] = [];
                format(buf, stem_text, "::", sym_text(cx, d.name));
                let q = sym_intern(cx, buf);
                st.own_file.push(d.file);
                st.own_name.push(d.name);
                st.own_qual.push(q);
            }
        }
        ii += 1;
    }
    // ref map init: own definitions per file.
    var oi = 0;
    while oi < st.own_file.len {
        qc_ref_put(st, st.own_file[oi], st.own_name[oi], st.own_qual[oi]);
        oi += 1;
    }
    // Imported colliding names (ambiguity removes the entry).
    var mi = 0;
    while mi < cx.imports.len {
        let imp = cx.imports[mi];
        if imp.resolved >= 0 {
            var nj = imp.name0;
            while nj < imp.name0 + imp.namen {
                let nm = cx.impnames[nj];
                let q = qc_own_get(st, imp.resolved, nm.orig);
                if q >= 0 {
                    let existing = qc_ref_get(st, imp.file, nm.bound);
                    if existing >= 0 && existing != q {
                        qc_ref_put(st, imp.file, nm.bound, -1);
                        qc_ref_put(st, imp.file, nm.orig, -1);
                    } else {
                        qc_ref_put(st, imp.file, nm.bound, q);
                        qc_ref_put(st, imp.file, nm.orig, q);
                    }
                }
                nj += 1;
            }
        }
        mi += 1;
    }
    // Rewrite decl names, decl bodies, imports, static asserts.
    ii = 0;
    while ii < cx.items.len {
        let it = cx.items[ii];
        if it.kind == 1 {
            let d = cx.decls[it.a];
            let q = qc_ref_get(st, d.file, d.name);
            if q >= 0 { cx.decls[it.a].name = q; }
            qc_walk_decl(cx, st, it.a);
        } else if it.kind == 2 {
            qc_truncate(st.qc_tsh, 0);
            qc_truncate(st.qc_vsh, 0);
            qc_walk_expr(cx, st, it.file, it.a);
        }
        ii += 1;
    }
    mi = 0;
    while mi < cx.imports.len {
        let imp = cx.imports[mi];
        if imp.resolved >= 0 {
            var nj = imp.name0;
            while nj < imp.name0 + imp.namen {
                let nm = cx.impnames[nj];
                let q = qc_own_get(st, imp.resolved, nm.orig);
                if q >= 0 {
                    let was_alias = nm.bound != nm.orig;
                    cx.impnames[nj].orig = q;
                    if !was_alias { cx.impnames[nj].bound = q; }
                }
                nj += 1;
            }
        }
        mi += 1;
    }
}
