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
//! checker scopes `.raw` to the defining module. Remaining limitation:
//! top-level names share one registration namespace, so the same
//! top-level name defined in two modules collides as a duplicate.

use crate::ast::{Item, Program};
use crate::diagnostic::Diagnostic;
use crate::interner::Interner;
use crate::parser::lex_and_parse_with;
use crate::span::{FileId, SourceFile, SourceMap};
use std::collections::HashSet;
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
