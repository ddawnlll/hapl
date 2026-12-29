//! Multi-module loading (spec §6.1, v1 merged-program semantics).
//!
//! Loads the entry file plus transitive `from "…" use …` imports,
//! sharing one interner and one SourceMap. Resolution: `std/<name>`
//! maps under the stdlib root; other paths are relative to the
//! importing file. `.hapl` suffix is added when missing.
//!
//! Modules are merged into one program for checking (shared interner),
//! but cross-module visibility is enforced downstream: the resolver
//! requires `pub` declarations to be explicitly imported, and the
//! checker scopes `.raw` to the defining module. If the same top-level
//! name is defined in two modules, declarations and in-file references
//! are qualified per module (`stem::name`) by `qualify_collisions`, so
//! same-named helpers in different modules coexist.

use crate::ast::{
    pattern_binders, Decl, DeclRhs, Expr, ExprKind, Item, LambdaBody, MethodImpl, Program, Stmt,
    StrPartKind, TypeExpr, TypeKind,
};
use crate::diagnostic::Diagnostic;
use crate::interner::Interner;
use crate::parser::lex_and_parse_with;
use crate::span::{FileId, SourceFile, SourceMap};
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

/// Locate the standard library root: explicit dir, `$HAPL_STDPATH`,
/// `compiler/std` under the cwd, `std/` under the cwd, or `std/` next
/// to the compiler crate (relative to the running executable).
pub fn find_std_root(explicit: Option<&Path>) -> Option<PathBuf> {
    if let Some(p) = explicit {
        return Some(p.to_path_buf());
    }
    if let Ok(p) = std::env::var("HAPL_STDPATH") {
        if !p.is_empty() {
            return Some(PathBuf::from(p));
        }
    }
    let cwd = std::env::current_dir().ok()?;
    for cand in [cwd.join("compiler").join("std"), cwd.join("std")] {
        if cand.is_dir() {
            return Some(cand);
        }
    }
    if let Ok(exe) = std::env::current_exe() {
        // exe: .../compiler/target/debug/haplc → .../compiler/std
        if let Some(crate_root) = exe
            .parent()
            .and_then(|p| p.parent())
            .and_then(|p| p.parent())
        {
            let cand = crate_root.join("std");
            if cand.is_dir() {
                return Some(cand);
            }
        }
    }
    None
}

fn with_hapl_ext(path: &Path) -> PathBuf {
    if path.extension().map(|e| e == "hapl").unwrap_or(false) {
        path.to_path_buf()
    } else {
        path.with_extension("hapl")
    }
}

fn resolve_import(importer: &Path, imp: &str, std_root: Option<&Path>) -> Result<PathBuf, String> {
    if let Some(rest) = imp.strip_prefix("std/") {
        let root = std_root.ok_or_else(|| {
            "standard library not found (set HAPL_STDPATH or run from the repository root)"
                .to_string()
        })?;
        return Ok(with_hapl_ext(&root.join(rest)));
    }
    let base = importer.parent().unwrap_or(Path::new(""));
    Ok(with_hapl_ext(&base.join(imp)))
}

pub struct LoadedProgram {
    pub program: Program,
    pub interner: Interner,
    /// (file, comment) pairs across all loaded modules, in load order.
    pub comments: Vec<(crate::span::FileId, crate::lexer::Comment)>,
}

/// Load `entry` and its transitive imports into one merged program.
pub fn load_program(
    entry: &Path,
    sources: &mut SourceMap,
    std_root: Option<&Path>,
) -> (LoadedProgram, Vec<Diagnostic>) {
    let mut interner = Interner::new();
    let mut diagnostics: Vec<Diagnostic> = Vec::new();
    let mut items: Vec<Item> = Vec::new();
    let mut all_comments: Vec<(crate::span::FileId, crate::lexer::Comment)> = Vec::new();
    let mut visited: HashSet<PathBuf> = HashSet::new();
    let mut queue: Vec<(PathBuf, Option<crate::span::Span>, bool)> =
        vec![(entry.to_path_buf(), None, true)];
    let mut qi = 0;
    let mut id_offset: u32 = 0;
    while qi < queue.len() {
        let (path, import_span, is_entry) = queue[qi].clone();
        qi += 1;
        let canonical = std::fs::canonicalize(&path).unwrap_or_else(|_| path.clone());
        if !visited.insert(canonical) {
            continue;
        }
        let text = match std::fs::read_to_string(&path) {
            Ok(t) => t,
            Err(e) => {
                if is_entry {
                    let mut d = Diagnostic::error(
                        "HAPL_IO_READ_FAILED",
                        format!("cannot read '{}': {e}", path.display()),
                    );
                    d.children
                        .push("help: check the path and file permissions".into());
                    diagnostics.push(d);
                } else if let Some(span) = import_span {
                    diagnostics.push(
                        Diagnostic::error(
                            "HAPL_IO_IMPORT_NOT_FOUND",
                            format!("cannot read imported module '{}': {e}", path.display()),
                        )
                        .with_span(span),
                    );
                }
                continue;
            }
        };
        let file_id = sources.add(SourceFile::new(path.display().to_string(), text.clone()));
        let (out, lex_diags) =
            lex_and_parse_with(&text, FileId(file_id.0), &mut interner, id_offset);
        id_offset = out.id_end;
        diagnostics.extend(lex_diags);
        diagnostics.extend(out.diagnostics.iter().cloned());
        for c in &out.comments {
            all_comments.push((file_id, c.clone()));
        }
        for item in &out.program.items {
            if let Item::Import(imp) = item {
                match resolve_import(&path, &imp.path, std_root) {
                    Ok(resolved) => {
                        let canon =
                            std::fs::canonicalize(&resolved).unwrap_or_else(|_| resolved.clone());
                        if !visited.contains(&canon) {
                            queue.push((resolved, Some(imp.span), false));
                        }
                    }
                    Err(msg) => {
                        diagnostics.push(
                            Diagnostic::error("HAPL_IO_IMPORT_NOT_FOUND", msg).with_span(imp.span),
                        );
                    }
                }
            }
        }
        items.extend(out.program.items);
    }
    // Fill import resolved_file by canonical path matching.
    {
        let mut by_canon: std::collections::HashMap<PathBuf, crate::span::FileId> =
            std::collections::HashMap::new();
        for (i, f) in sources.files().iter().enumerate() {
            let canon = std::fs::canonicalize(&f.path).unwrap_or_else(|_| PathBuf::from(&f.path));
            by_canon.insert(canon, crate::span::FileId(i as u32));
        }
        let mut prog = Program { items };
        for item in &mut prog.items {
            if let Item::Import(imp) = item {
                let importer = sources.get(imp.span.file).map(|f| PathBuf::from(&f.path));
                if let Some(importer_path) = importer {
                    if let Ok(resolved) = resolve_import(&importer_path, &imp.path, std_root) {
                        let canon = std::fs::canonicalize(&resolved).unwrap_or(resolved);
                        imp.resolved_file = by_canon.get(&canon).copied();
                    }
                }
            }
        }
        qualify_collisions(&mut prog, &mut interner, sources);
        return (
            LoadedProgram {
                program: prog,
                interner,
                comments: all_comments,
            },
            diagnostics,
        );
    }
    #[allow(unreachable_code)]
    (
        LoadedProgram {
            program: Program { items },
            interner,
            comments: all_comments,
        },
        diagnostics,
    )
}

/// Map each loaded file to a sanitized C module stem (deduplicated).
pub fn module_stems(sources: &SourceMap) -> std::collections::HashMap<crate::span::FileId, String> {
    let mut map = std::collections::HashMap::new();
    let mut seen: std::collections::HashMap<String, usize> = std::collections::HashMap::new();
    for (i, f) in sources.files().iter().enumerate() {
        let base = std::path::Path::new(&f.path)
            .file_stem()
            .map(|s| crate::mlir::sanitize(&s.to_string_lossy()))
            .filter(|s| !s.is_empty())
            .unwrap_or_else(|| format!("module{i}"));
        let n = seen.entry(base.clone()).or_insert(0);
        let stem = if *n == 0 {
            base
        } else {
            format!("{base}__{i}")
        };
        *n += 1;
        map.insert(crate::span::FileId(i as u32), stem);
    }
    map
}

/// Qualify same-named top-level declarations from different modules.
///
/// When two loaded files define the same top-level name, each defining
/// file's declaration is renamed to an interned `stem::name` symbol and
/// in-file references (value identifiers, type heads, constructions)
/// are rewritten, honouring local shadowing. Imported colliding names
/// referenced in an importing file are rewritten to the defining
/// module's qualified symbol; importing the same bound name from two
/// modules leaves it unqualified (ambiguous — downstream errors).
fn qualify_collisions(prog: &mut Program, interner: &mut Interner, sources: &SourceMap) {
    let mut defined: HashMap<crate::interner::Symbol, HashSet<FileId>> = HashMap::new();
    for item in &prog.items {
        if let Item::Decl(d) = item {
            defined.entry(d.name).or_default().insert(d.span.file);
        }
    }
    let colliding: HashSet<crate::interner::Symbol> = defined
        .iter()
        .filter(|(_, fs)| fs.len() > 1)
        .map(|(n, _)| *n)
        .collect();
    if colliding.is_empty() {
        return;
    }
    let stems = module_stems(sources);
    let mut own_map: HashMap<FileId, HashMap<crate::interner::Symbol, crate::interner::Symbol>> =
        HashMap::new();
    for (name, files) in &defined {
        if !colliding.contains(name) {
            continue;
        }
        let text = interner.resolve(*name).unwrap_or("?").to_string();
        for f in files {
            let stem = stems
                .get(f)
                .cloned()
                .unwrap_or_else(|| format!("module{}", f.0));
            let q = interner.intern(&format!("{stem}::{text}"));
            own_map.entry(*f).or_default().insert(*name, q);
        }
    }
    // Reference map per file: own definitions + imported colliding names.
    let mut ref_map: HashMap<FileId, HashMap<crate::interner::Symbol, crate::interner::Symbol>> =
        HashMap::new();
    for (f, m) in &own_map {
        ref_map.insert(*f, m.clone());
    }
    for item in &prog.items {
        if let Item::Import(imp) = item {
            let Some(tf) = imp.resolved_file else {
                continue;
            };
            let Some(tmap) = own_map.get(&tf) else {
                continue;
            };
            let entry = ref_map.entry(imp.span.file).or_default();
            for (bound, original, _) in &imp.names {
                if let Some(q) = tmap.get(original).copied() {
                    // Same bound name imported from two modules: ambiguous,
                    // leave unqualified so downstream resolution errors.
                    if let Some(existing) = entry.get(bound).copied() {
                        if existing != q {
                            entry.remove(bound);
                            entry.remove(original);
                            continue;
                        }
                    }
                    entry.insert(*bound, q);
                    entry.insert(*original, q);
                }
            }
        }
    }
    for item in &mut prog.items {
        match item {
            Item::Decl(d) => {
                let f = d.span.file;
                if let Some(m) = ref_map.get(&f).cloned() {
                    if let Some(q) = m.get(&d.name).copied() {
                        d.name = q;
                    }
                    let tsh: HashSet<crate::interner::Symbol> =
                        d.type_params.iter().map(|tp| tp.name).collect();
                    walk_decl(d, &m, &tsh);
                }
            }
            Item::Import(imp) => {
                if let Some(tf) = imp.resolved_file {
                    if let Some(tmap) = own_map.get(&tf).cloned() {
                        for (bound, original, _) in &mut imp.names {
                            if let Some(q) = tmap.get(original).copied() {
                                let was_alias = *bound != *original;
                                *original = q;
                                if !was_alias {
                                    *bound = q;
                                }
                            }
                        }
                    }
                }
            }
            Item::StaticAssert { expr, .. } => {
                let f = expr.span.file;
                if let Some(m) = ref_map.get(&f).cloned() {
                    walk_expr(expr, &m, &HashSet::new(), &HashSet::new());
                }
            }
        }
    }
}

fn walk_decl(
    d: &mut Decl,
    map: &HashMap<crate::interner::Symbol, crate::interner::Symbol>,
    tsh: &HashSet<crate::interner::Symbol>,
) {
    for tp in &mut d.type_params {
        if let Some(b) = &mut tp.bound {
            walk_type(b, map, tsh);
        }
    }
    for c in &mut d.conforms {
        walk_type(c, map, tsh);
    }
    for m in &mut d.methods {
        walk_method(m, map, tsh);
    }
    let empty: HashSet<crate::interner::Symbol> = HashSet::new();
    match &mut d.rhs {
        DeclRhs::Opaque {
            repr,
            operators,
            contracts,
        } => {
            walk_type(repr, map, tsh);
            for op in operators {
                walk_type(&mut op.ty, map, tsh);
                if let Some(impl_e) = &mut op.implementation {
                    walk_expr(impl_e, map, &empty, tsh);
                }
            }
            for c in contracts {
                walk_expr(&mut c.expr, map, &empty, tsh);
            }
        }
        DeclRhs::Struct {
            fields, contracts, ..
        } => {
            for f in fields {
                walk_type(&mut f.ty, map, tsh);
            }
            for c in contracts {
                walk_expr(&mut c.expr, map, &empty, tsh);
            }
        }
        DeclRhs::Enum {
            variants,
            contracts,
        } => {
            for v in variants {
                match &mut v.payload {
                    crate::ast::VariantPayload::Unit => {}
                    crate::ast::VariantPayload::Tuple(tys) => {
                        for t in tys {
                            walk_type(t, map, tsh);
                        }
                    }
                    crate::ast::VariantPayload::Struct(fields) => {
                        for f in fields {
                            walk_type(&mut f.ty, map, tsh);
                        }
                    }
                }
            }
            for c in contracts {
                walk_expr(&mut c.expr, map, &empty, tsh);
            }
        }
        DeclRhs::Interface { methods } => {
            for m in methods {
                walk_type(&mut m.ty, map, tsh);
            }
        }
        DeclRhs::Function {
            sig,
            contracts,
            body,
        } => {
            let mut vsh: HashSet<crate::interner::Symbol> = HashSet::new();
            for p in &mut sig.params {
                if let Some(ty) = &mut p.ty {
                    walk_type(ty, map, tsh);
                }
                vsh.insert(p.name);
            }
            walk_type(&mut sig.ret, map, tsh);
            for c in contracts {
                walk_expr(&mut c.expr, map, &vsh, tsh);
            }
            walk_block(body, map, &mut vsh, tsh);
        }
        DeclRhs::Extern { sig, .. } => {
            for p in &mut sig.params {
                if let Some(ty) = &mut p.ty {
                    walk_type(ty, map, tsh);
                }
            }
            walk_type(&mut sig.ret, map, tsh);
        }
        DeclRhs::Value { ty, value } => {
            walk_type(ty, map, tsh);
            walk_expr(value, map, &empty, tsh);
        }
    }
}

fn walk_method(
    m: &mut MethodImpl,
    map: &HashMap<crate::interner::Symbol, crate::interner::Symbol>,
    tsh: &HashSet<crate::interner::Symbol>,
) {
    let mut vsh: HashSet<crate::interner::Symbol> = HashSet::new();
    for p in &mut m.params {
        if let Some(ty) = &mut p.ty {
            walk_type(ty, map, tsh);
        }
        vsh.insert(p.name);
    }
    if let Some(r) = &mut m.ret {
        walk_type(r, map, tsh);
    }
    match &mut m.body {
        LambdaBody::Expr(e) => walk_expr(e, map, &vsh, tsh),
        LambdaBody::Block(b) => walk_block(b, map, &mut vsh, tsh),
    }
}

fn walk_block(
    b: &mut crate::ast::Block,
    map: &HashMap<crate::interner::Symbol, crate::interner::Symbol>,
    vsh: &mut HashSet<crate::interner::Symbol>,
    tsh: &HashSet<crate::interner::Symbol>,
) {
    for stmt in &mut b.stmts {
        match stmt {
            Stmt::Bind {
                pattern, ty, value, ..
            } => {
                if let Some(ty) = ty {
                    walk_type(ty, map, tsh);
                }
                walk_expr(value, map, vsh, tsh);
                let mut binders = Vec::new();
                pattern_binders(pattern, &mut binders);
                for (s, _) in binders {
                    vsh.insert(s);
                }
            }
            Stmt::Assign { target, value, .. } => {
                walk_expr(target, map, vsh, tsh);
                walk_expr(value, map, vsh, tsh);
            }
            Stmt::Return { value, .. } => {
                if let Some(v) = value {
                    walk_expr(v, map, vsh, tsh);
                }
            }
            Stmt::Expr(e) => walk_expr(e, map, vsh, tsh),
            Stmt::Break { .. } | Stmt::Continue { .. } => {}
        }
    }
    if let Some(fe) = &mut b.final_expr {
        walk_expr(fe, map, vsh, tsh);
    }
}

fn walk_expr(
    e: &mut Expr,
    map: &HashMap<crate::interner::Symbol, crate::interner::Symbol>,
    vsh: &HashSet<crate::interner::Symbol>,
    tsh: &HashSet<crate::interner::Symbol>,
) {
    match &mut e.kind {
        ExprKind::IntLit(_)
        | ExprKind::FloatLit(_)
        | ExprKind::StrLit(_)
        | ExprKind::CharLit(_)
        | ExprKind::BoolLit(_) => {}
        ExprKind::Ident(s) => {
            if !vsh.contains(s) {
                if let Some(q) = map.get(s).copied() {
                    *s = q;
                }
            }
        }
        ExprKind::Interp(parts) => {
            for p in parts {
                if let StrPartKind::Expr(ex) = &mut p.kind {
                    walk_expr(ex, map, vsh, tsh);
                }
            }
        }
        ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
            for x in es {
                walk_expr(x, map, vsh, tsh);
            }
        }
        ExprKind::Lambda { params, ret, body } => {
            for p in params.iter_mut() {
                if let Some(ty) = &mut p.ty {
                    walk_type(ty, map, tsh);
                }
            }
            if let Some(r) = ret {
                walk_type(r, map, tsh);
            }
            let mut v2 = vsh.clone();
            for p in params.iter() {
                v2.insert(p.name);
            }
            match body {
                LambdaBody::Expr(ex) => walk_expr(ex, map, &v2, tsh),
                LambdaBody::Block(b) => walk_block(b, map, &mut v2, tsh),
            }
        }
        ExprKind::If {
            cond,
            then_block,
            else_expr,
        } => {
            walk_expr(cond, map, vsh, tsh);
            let mut v2 = vsh.clone();
            walk_block(then_block, map, &mut v2, tsh);
            if let Some(el) = else_expr {
                walk_expr(el, map, vsh, tsh);
            }
        }
        ExprKind::Match { scrutinee, arms } => {
            walk_expr(scrutinee, map, vsh, tsh);
            for arm in arms {
                let mut binders = Vec::new();
                pattern_binders(&arm.pattern, &mut binders);
                let mut v2 = vsh.clone();
                for (s, _) in binders {
                    v2.insert(s);
                }
                if let Some(g) = &mut arm.guard {
                    walk_expr(g, map, &v2, tsh);
                }
                walk_expr(&mut arm.expr, map, &v2, tsh);
            }
        }
        ExprKind::While { cond, body } => {
            walk_expr(cond, map, vsh, tsh);
            let mut v2 = vsh.clone();
            walk_block(body, map, &mut v2, tsh);
        }
        ExprKind::For {
            pattern,
            iter,
            body,
        } => {
            walk_expr(iter, map, vsh, tsh);
            let mut binders = Vec::new();
            pattern_binders(pattern, &mut binders);
            let mut v2 = vsh.clone();
            for (s, _) in binders {
                v2.insert(s);
            }
            walk_block(body, map, &mut v2, tsh);
        }
        ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
            let mut v2 = vsh.clone();
            walk_block(b, map, &mut v2, tsh);
        }
        ExprKind::Comptime(inner) | ExprKind::Try(inner) => {
            walk_expr(inner, map, vsh, tsh);
        }
        ExprKind::Call { callee, args } => {
            walk_expr(callee, map, vsh, tsh);
            for a in args {
                walk_expr(&mut a.expr, map, vsh, tsh);
            }
        }
        ExprKind::Index { base, index } => {
            walk_expr(base, map, vsh, tsh);
            walk_expr(index, map, vsh, tsh);
        }
        ExprKind::SliceRange { base, lo, hi } => {
            walk_expr(base, map, vsh, tsh);
            walk_expr(lo, map, vsh, tsh);
            walk_expr(hi, map, vsh, tsh);
        }
        ExprKind::Member { base, .. } => {
            walk_expr(base, map, vsh, tsh);
        }
        ExprKind::With { base, fields } => {
            walk_expr(base, map, vsh, tsh);
            for f in fields {
                walk_expr(&mut f.value, map, vsh, tsh);
            }
        }
        ExprKind::Construct {
            type_name, fields, ..
        } => {
            if !tsh.contains(type_name) {
                if let Some(q) = map.get(type_name).copied() {
                    *type_name = q;
                }
            }
            for f in fields {
                walk_expr(&mut f.value, map, vsh, tsh);
            }
        }
        ExprKind::Unop { expr, .. } => {
            walk_expr(expr, map, vsh, tsh);
        }
        ExprKind::BinOp { left, right, .. } => {
            walk_expr(left, map, vsh, tsh);
            walk_expr(right, map, vsh, tsh);
        }
        ExprKind::Assign { target, value, .. } => {
            walk_expr(target, map, vsh, tsh);
            walk_expr(value, map, vsh, tsh);
        }
    }
}

fn walk_type(
    te: &mut TypeExpr,
    map: &HashMap<crate::interner::Symbol, crate::interner::Symbol>,
    tsh: &HashSet<crate::interner::Symbol>,
) {
    match &mut te.kind {
        TypeKind::Named { name, args, .. } => {
            if !tsh.contains(name) {
                if let Some(q) = map.get(name).copied() {
                    *name = q;
                }
            }
            for a in args {
                walk_type(a, map, tsh);
            }
        }
        TypeKind::Fn { params, ret } => {
            for p in params {
                walk_type(&mut p.ty, map, tsh);
            }
            walk_type(ret, map, tsh);
        }
        TypeKind::Tuple(ts) => {
            for t in ts {
                walk_type(t, map, tsh);
            }
        }
        TypeKind::Slice(inner) => walk_type(inner, map, tsh),
        TypeKind::Array { elem, len } => {
            walk_type(elem, map, tsh);
            walk_expr(len, map, &HashSet::new(), tsh);
        }
        TypeKind::Pointer { inner, .. } => walk_type(inner, map, tsh),
        TypeKind::Inout(inner) => walk_type(inner, map, tsh),
    }
}
