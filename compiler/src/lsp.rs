//! Minimal LSP server over stdio (spec §7.4).
//!
//! Methods: initialize, shutdown, textDocument/didOpen|didChange|didClose
//! (diagnostics), hover (expression types), definition, references.
//! Positions are line/character with character counted in UTF-8 bytes
//! (exact for ASCII; approximate for non-ASCII — documented v1 limit).
//! Open documents are analyzed via a temp-file mirror, so relative
//! imports resolve relative to the temp mirror directory in v1.

use crate::diagnostic::json_str;
use crate::pipeline::run_pipeline_full;
use crate::span::SourceMap;
use std::collections::HashMap;
use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;

// ---------- minimal JSON ----------

#[allow(dead_code)]
#[derive(Debug, Clone)]
enum Json {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<Json>),
    Obj(Vec<(String, Json)>),
}

impl Json {
    fn get(&self, key: &str) -> Option<&Json> {
        match self {
            Json::Obj(pairs) => pairs.iter().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }
    fn as_str(&self) -> Option<&str> {
        match self {
            Json::Str(s) => Some(s),
            _ => None,
        }
    }
    fn as_u64(&self) -> Option<u64> {
        match self {
            Json::Num(n) if *n >= 0.0 => Some(*n as u64),
            _ => None,
        }
    }
}

struct JsonParser<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl<'a> JsonParser<'a> {
    fn parse(text: &str) -> Result<Json, String> {
        let mut p = JsonParser {
            bytes: text.as_bytes(),
            pos: 0,
        };
        p.ws();
        let v = p.value()?;
        p.ws();
        if p.pos != p.bytes.len() {
            return Err("trailing characters".into());
        }
        Ok(v)
    }
    fn ws(&mut self) {
        while self.pos < self.bytes.len() && (self.bytes[self.pos] as char).is_whitespace() {
            self.pos += 1;
        }
    }
    fn peek(&self) -> Option<u8> {
        self.bytes.get(self.pos).copied()
    }
    fn value(&mut self) -> Result<Json, String> {
        self.ws();
        match self.peek().ok_or("eof")? {
            b'{' => {
                self.pos += 1;
                let mut pairs = Vec::new();
                self.ws();
                if self.peek() == Some(b'}') {
                    self.pos += 1;
                    return Ok(Json::Obj(pairs));
                }
                loop {
                    self.ws();
                    let k = match self.value()? {
                        Json::Str(s) => s,
                        _ => return Err("object key must be string".into()),
                    };
                    self.ws();
                    if self.peek() != Some(b':') {
                        return Err("expected ':'".into());
                    }
                    self.pos += 1;
                    let v = self.value()?;
                    pairs.push((k, v));
                    self.ws();
                    match self.peek() {
                        Some(b',') => self.pos += 1,
                        Some(b'}') => {
                            self.pos += 1;
                            break;
                        }
                        _ => return Err("expected ',' or '}'".into()),
                    }
                }
                Ok(Json::Obj(pairs))
            }
            b'[' => {
                self.pos += 1;
                let mut items = Vec::new();
                self.ws();
                if self.peek() == Some(b']') {
                    self.pos += 1;
                    return Ok(Json::Arr(items));
                }
                loop {
                    items.push(self.value()?);
                    self.ws();
                    match self.peek() {
                        Some(b',') => self.pos += 1,
                        Some(b']') => {
                            self.pos += 1;
                            break;
                        }
                        _ => return Err("expected ',' or ']'".into()),
                    }
                }
                Ok(Json::Arr(items))
            }
            b'"' => Ok(Json::Str(self.string()?)),
            b't' => {
                self.expect_lit("true")?;
                Ok(Json::Bool(true))
            }
            b'f' => {
                self.expect_lit("false")?;
                Ok(Json::Bool(false))
            }
            b'n' => {
                self.expect_lit("null")?;
                Ok(Json::Null)
            }
            _ => {
                let start = self.pos;
                while matches!(self.peek(), Some(b) if b.is_ascii_digit() || matches!(b, b'-' | b'+' | b'.' | b'e' | b'E'))
                {
                    self.pos += 1;
                }
                let s =
                    std::str::from_utf8(&self.bytes[start..self.pos]).map_err(|_| "bad number")?;
                s.parse::<f64>()
                    .map(Json::Num)
                    .map_err(|_| "bad number".to_string())
            }
        }
    }
    fn expect_lit(&mut self, lit: &str) -> Result<(), String> {
        if self.bytes[self.pos..].starts_with(lit.as_bytes()) {
            self.pos += lit.len();
            Ok(())
        } else {
            Err(format!("expected {lit}"))
        }
    }
    fn string(&mut self) -> Result<String, String> {
        // assumes current char is '"'
        self.pos += 1;
        let mut out = String::new();
        loop {
            let Some(b) = self.peek() else {
                return Err("unterminated string".into());
            };
            match b {
                b'"' => {
                    self.pos += 1;
                    return Ok(out);
                }
                b'\\' => {
                    self.pos += 1;
                    let e = self.peek().ok_or("bad escape")?;
                    self.pos += 1;
                    match e {
                        b'n' => out.push('\n'),
                        b't' => out.push('\t'),
                        b'r' => out.push('\r'),
                        b'"' => out.push('"'),
                        b'\\' => out.push('\\'),
                        b'/' => out.push('/'),
                        b'b' => out.push('\u{08}'),
                        b'f' => out.push('\u{0C}'),
                        b'u' => {
                            let cp = self.hex4()?;
                            if (0xD800..0xDC00).contains(&cp) {
                                // surrogate pair
                                if self.peek() == Some(b'\\') {
                                    self.pos += 1;
                                    if self.peek() == Some(b'u') {
                                        self.pos += 1;
                                        let lo = self.hex4()?;
                                        let c = 0x10000
                                            + ((cp - 0xD800) << 10)
                                            + (lo.wrapping_sub(0xDC00));
                                        out.push(char::from_u32(c).unwrap_or('\u{FFFD}'));
                                        continue;
                                    }
                                }
                                out.push('\u{FFFD}');
                            } else {
                                out.push(char::from_u32(cp).unwrap_or('\u{FFFD}'));
                            }
                        }
                        _ => return Err("bad escape".into()),
                    }
                }
                _ => {
                    // consume one UTF-8 char
                    let rest =
                        std::str::from_utf8(&self.bytes[self.pos..]).map_err(|_| "bad utf8")?;
                    let ch = rest.chars().next().ok_or("eof in string")?;
                    out.push(ch);
                    self.pos += ch.len_utf8();
                }
            }
        }
    }
    fn hex4(&mut self) -> Result<u32, String> {
        if self.pos + 4 > self.bytes.len() {
            return Err("bad \\u escape".into());
        }
        let s = std::str::from_utf8(&self.bytes[self.pos..self.pos + 4]).map_err(|_| "bad \\u")?;
        let v = u32::from_str_radix(s, 16).map_err(|_| "bad \\u".to_string())?;
        self.pos += 4;
        Ok(v)
    }
}

// ---------- server ----------

struct Doc {
    text: String,
    uri: String,
    mirror: PathBuf,
}

pub fn run_stdio() -> ExitCode {
    let stdin = std::io::stdin();
    let mut reader = std::io::BufReader::new(stdin.lock());
    let stdout = std::io::stdout();
    let mut writer = std::io::BufWriter::new(stdout.lock());
    let mirror_dir = std::env::temp_dir().join(format!("hapl_lsp_{}", std::process::id()));
    let _ = std::fs::create_dir_all(&mirror_dir);
    let mut docs: HashMap<String, Doc> = HashMap::new();
    let mut shutdown = false;

    loop {
        let Some(body) = read_message(&mut reader) else {
            return ExitCode::SUCCESS;
        };
        let Ok(req) = JsonParser::parse(&body) else {
            continue;
        };
        let method = req
            .get("method")
            .and_then(|m| m.as_str())
            .unwrap_or("")
            .to_string();
        let id_json = req.get("id").cloned();
        let params = req.get("params").cloned().unwrap_or(Json::Null);
        match method.as_str() {
            "initialize" => {
                send(&mut writer, &format!(
                    "{{\"jsonrpc\":\"2.0\",\"id\":{},\"result\":{{\"capabilities\":{{\"textDocumentSync\":1,\"hoverProvider\":true,\"definitionProvider\":true,\"referencesProvider\":true}},\"serverInfo\":{{\"name\":\"haplc-lsp\",\"version\":\"0.1.0-dev\"}}}}}}",
                    id_str(&id_json)
                ));
            }
            "initialized" => {}
            "shutdown" => {
                shutdown = true;
                if id_json.is_some() {
                    send(
                        &mut writer,
                        &format!(
                            "{{\"jsonrpc\":\"2.0\",\"id\":{},\"result\":null}}",
                            id_str(&id_json)
                        ),
                    );
                }
            }
            "exit" => {
                return if shutdown {
                    ExitCode::SUCCESS
                } else {
                    ExitCode::FAILURE
                };
            }
            "textDocument/didOpen" => {
                if let Some(td) = params.get("textDocument") {
                    let uri = td
                        .get("uri")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .to_string();
                    let text = td
                        .get("text")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .to_string();
                    let mirror = mirror_path(&mirror_dir, &uri);
                    docs.insert(
                        uri.clone(),
                        Doc {
                            uri: uri.clone(),
                            text,
                            mirror,
                        },
                    );
                    publish_diagnostics(&mut writer, &docs, &uri);
                }
            }
            "textDocument/didChange" => {
                let uri = params
                    .get("textDocument")
                    .and_then(|td| td.get("uri"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let new_text = match params.get("contentChanges") {
                    Some(Json::Arr(items)) => items
                        .last()
                        .and_then(|l| l.get("text"))
                        .and_then(|v| v.as_str())
                        .map(|s| s.to_string()),
                    _ => None,
                };
                if let (Some(text), Some(doc)) = (new_text, docs.get_mut(&uri)) {
                    doc.text = text;
                }
                if docs.contains_key(&uri) {
                    publish_diagnostics(&mut writer, &docs, &uri);
                }
            }
            "textDocument/didClose" => {
                let uri = params
                    .get("textDocument")
                    .and_then(|td| td.get("uri"))
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                docs.remove(&uri);
                send(&mut writer, &format!(
                    "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{{\"uri\":{},\"diagnostics\":[]}}}}",
                    json_str(&uri)
                ));
            }
            "textDocument/hover" => {
                let resp = handle_hover(&docs, &params);
                send(
                    &mut writer,
                    &format!(
                        "{{\"jsonrpc\":\"2.0\",\"id\":{},\"result\":{}}}",
                        id_str(&id_json),
                        resp.unwrap_or_else(|| "null".to_string())
                    ),
                );
            }
            "textDocument/definition" => {
                let resp = handle_definition(&docs, &params, false);
                send(
                    &mut writer,
                    &format!(
                        "{{\"jsonrpc\":\"2.0\",\"id\":{},\"result\":{}}}",
                        id_str(&id_json),
                        resp
                    ),
                );
            }
            "textDocument/references" => {
                let resp = handle_definition(&docs, &params, true);
                send(
                    &mut writer,
                    &format!(
                        "{{\"jsonrpc\":\"2.0\",\"id\":{},\"result\":{}}}",
                        id_str(&id_json),
                        resp
                    ),
                );
            }
            other => {
                if id_json.is_some() {
                    send(&mut writer, &format!(
                        "{{\"jsonrpc\":\"2.0\",\"id\":{},\"error\":{{\"code\":-32601,\"message\":{}}}}}",
                        id_str(&id_json),
                        json_str(&format!("method not found: {other}"))
                    ));
                }
            }
        }
    }
}

fn id_str(id: &Option<Json>) -> String {
    match id {
        Some(Json::Num(n)) => {
            if n.fract() == 0.0 {
                format!("{}", *n as i64)
            } else {
                format!("{n}")
            }
        }
        Some(Json::Str(s)) => json_str(s),
        _ => "null".into(),
    }
}

fn send(writer: &mut impl Write, body: &str) {
    let _ = write!(writer, "Content-Length: {}\r\n\r\n{}", body.len(), body);
    let _ = writer.flush();
}

fn read_message(reader: &mut impl BufRead) -> Option<String> {
    let mut content_length: usize = 0;
    loop {
        let mut line = String::new();
        match reader.read_line(&mut line) {
            Ok(0) => return None,
            Ok(_) => {}
            Err(_) => return None,
        }
        let trimmed = line.trim_end();
        if trimmed.is_empty() {
            break;
        }
        if let Some(v) = trimmed.strip_prefix("Content-Length:") {
            content_length = v.trim().parse().ok()?;
        }
    }
    if content_length == 0 {
        return None;
    }
    let mut buf = vec![0u8; content_length];
    reader.read_exact(&mut buf).ok()?;
    String::from_utf8(buf).ok()
}

fn mirror_path(dir: &std::path::Path, uri: &str) -> PathBuf {
    let base = uri.rsplit('/').next().unwrap_or("doc.hapl");
    let safe: String = base
        .chars()
        .map(|c| {
            if c.is_alphanumeric() || c == '.' || c == '_' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect();
    dir.join(if safe.is_empty() {
        "doc.hapl".to_string()
    } else {
        safe
    })
}

fn uri_to_path(uri: &str) -> Option<PathBuf> {
    let rest = uri.strip_prefix("file://")?;
    let rest = rest.strip_prefix("localhost").unwrap_or(rest);
    if rest.is_empty() {
        None
    } else {
        Some(PathBuf::from(rest))
    }
}

fn doc_matches(doc: &Doc, path: &str) -> bool {
    Path::new(path) == doc.mirror.as_path()
        || uri_to_path(&doc.uri)
            .map(|p| Path::new(path) == p.as_path())
            .unwrap_or(false)
}

fn analyze(doc: &Doc) -> (SourceMap, crate::pipeline::PipelineFull) {
    // Prefer the real on-disk file when its contents match the buffer
    // (preserves correct module resolution for multi-file projects);
    // otherwise analyse a mirror temp file with the buffer contents.
    let entry = uri_to_path(&doc.uri)
        .filter(|rp| {
            rp.exists()
                && std::fs::read_to_string(rp)
                    .map(|c| c == doc.text)
                    .unwrap_or(false)
        })
        .unwrap_or_else(|| {
            let _ = std::fs::write(&doc.mirror, &doc.text);
            doc.mirror.clone()
        });
    let mut sources = SourceMap::new();
    let full = run_pipeline_full(&entry.display().to_string(), &mut sources);
    (sources, full)
}

/// UTF-16 code-unit column for a byte offset within one line (LSP spec).
fn utf16_col(line_text: &str, byte_col0: usize) -> u32 {
    let mut upto = byte_col0.min(line_text.len());
    while upto > 0 && !line_text.is_char_boundary(upto) {
        upto -= 1;
    }
    line_text[..upto]
        .chars()
        .map(|c| c.len_utf16() as u32)
        .sum()
}

/// Byte offset (within `line_text`) for a UTF-16 code-unit column.
fn utf16_to_byte(line_text: &str, utf16_col: usize) -> usize {
    let mut units = 0usize;
    for (idx, ch) in line_text.char_indices() {
        if units >= utf16_col {
            return idx;
        }
        units += ch.len_utf16();
    }
    line_text.len()
}

fn publish_diagnostics(writer: &mut impl Write, docs: &HashMap<String, Doc>, uri: &str) {
    let Some(doc) = docs.get(uri) else { return };
    let (sources, full) = analyze(doc);
    let mut diags_json: Vec<String> = Vec::new();
    for d in &full.diags {
        let Some(span) = d.primary else { continue };
        // only diagnostics in this document's mirror file
        let in_doc = sources
            .get(span.file)
            .map(|f| doc_matches(doc, &f.path))
            .unwrap_or(false);
        if !in_doc {
            continue;
        }
        let Some(f) = sources.get(span.file) else {
            continue;
        };
        let (l1, c1) = f.line_col(span.start as usize);
        let (l2, c2) = f.line_col(span.end as usize);
        let line1_text = f
            .text
            .lines()
            .nth(l1.saturating_sub(1) as usize)
            .unwrap_or("");
        let line2_text = f
            .text
            .lines()
            .nth(l2.saturating_sub(1) as usize)
            .unwrap_or("");
        let c1 = utf16_col(line1_text, c1.saturating_sub(1) as usize);
        let c2 = utf16_col(line2_text, c2.saturating_sub(1) as usize);
        let severity = if d.has_error() { 1 } else { 2 };
        diags_json.push(format!(
            "{{\"range\":{{\"start\":{{\"line\":{},\"character\":{}}},\"end\":{{\"line\":{},\"character\":{}}}}},\"severity\":{},\"code\":{},\"message\":{},\"source\":\"haplc\"}}",
            l1.saturating_sub(1),
            c1.saturating_sub(1),
            l2.saturating_sub(1),
            c2.saturating_sub(1),
            severity,
            json_str(d.code),
            json_str(&d.message)
        ));
    }
    send(writer, &format!(
        "{{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/publishDiagnostics\",\"params\":{{\"uri\":{},\"diagnostics\":[{}]}}}}",
        json_str(uri),
        diags_json.join(",")
    ));
}

fn position_byte(doc: &Doc, params: &Json) -> Option<usize> {
    let pos = params.get("position")?;
    let line = pos.get("line")?.as_u64()? as usize;
    let character = pos.get("character")?.as_u64()? as usize;
    // locate line start byte offset + line text
    let mut cur = 0usize;
    let mut start = 0usize;
    for (off, ch) in doc.text.char_indices() {
        if cur == line {
            start = off;
            break;
        }
        if ch == '\n' {
            cur += 1;
            start = off + 1;
            if cur == line {
                break;
            }
        }
    }
    if line == 0 {
        start = 0;
    }
    let line_text = doc.text[start..].lines().next().unwrap_or("");
    Some(start + utf16_to_byte(line_text, character))
}

fn handle_hover(docs: &HashMap<String, Doc>, params: &Json) -> Option<String> {
    let uri = params.get("textDocument")?.get("uri")?.as_str()?;
    let doc = docs.get(uri)?;
    let byte = position_byte(doc, params)? as u32;
    let (_sources, full) = analyze(doc);
    let program = full.program.as_ref()?;
    let mut exprs = Vec::new();
    crate::pipeline::collect_exprs(program, &mut exprs);
    let best = exprs
        .iter()
        .filter(|(_, sp, _)| sp.start <= byte && byte < sp.end)
        .min_by_key(|(_, sp, _)| sp.end - sp.start)?;
    let ty = full.type_names.get(&best.0)?;
    Some(format!(
        "{{\"contents\":{{\"kind\":\"markdown\",\"value\":{}}}}}",
        json_str(&format!("```hapl\n{ty}\n```"))
    ))
}

fn handle_definition(docs: &HashMap<String, Doc>, params: &Json, references: bool) -> String {
    let uri = params
        .get("textDocument")
        .and_then(|td| td.get("uri"))
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let Some(doc) = docs.get(&uri) else {
        return "null".into();
    };
    let Some(byte) = position_byte(doc, params).map(|b| b as u32) else {
        return "null".into();
    };
    let (sources, full) = analyze(doc);
    let (Some(program), Some(interner)) = (&full.program, &full.interner) else {
        return "null".into();
    };
    let mut exprs = Vec::new();
    crate::pipeline::collect_exprs(program, &mut exprs);
    let target = exprs
        .iter()
        .filter(|(_, sp, id_)| id_.is_some() && sp.start <= byte && byte < sp.end)
        .min_by_key(|(_, sp, _)| sp.end - sp.start)
        .and_then(|(_, _, id_)| *id_);
    let Some(target_sym) = target else {
        return "null".into();
    };
    let loc_of = |span: crate::span::Span| -> String {
        let (u, range) = range_json(span, &sources, &uri, doc);
        format!("{{\"uri\":{},\"range\":{}}}", json_str(&u), range)
    };
    if references {
        let mut parts: Vec<String> = exprs
            .iter()
            .filter(|(_, _, id_)| *id_ == Some(target_sym))
            .map(|(_, sp, _)| loc_of(*sp))
            .collect();
        parts.sort();
        // dedupe preserving order
        parts.dedup();
        format!("[{}]", parts.join(","))
    } else {
        for item in &program.items {
            if let crate::ast::Item::Decl(d) = item {
                if d.name == target_sym {
                    let _ = interner;
                    return format!("{{{}}}", loc_of(d.name_span));
                }
            }
        }
        "null".into()
    }
}

fn range_json(
    span: crate::span::Span,
    sources: &SourceMap,
    doc_uri: &str,
    doc: &Doc,
) -> (String, String) {
    let Some(f) = sources.get(span.file) else {
        return (
            doc_uri.to_string(),
            "{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":0}}".into(),
        );
    };
    let uri = if doc_matches(doc, &f.path) {
        doc_uri.to_string()
    } else {
        format!("file://{}", f.path)
    };
    let (l1, c1) = f.line_col(span.start as usize);
    let (l2, c2) = f.line_col(span.end as usize);
    let line1_text = f
        .text
        .lines()
        .nth(l1.saturating_sub(1) as usize)
        .unwrap_or("");
    let line2_text = f
        .text
        .lines()
        .nth(l2.saturating_sub(1) as usize)
        .unwrap_or("");
    let c1 = utf16_col(line1_text, c1.saturating_sub(1) as usize);
    let c2 = utf16_col(line2_text, c2.saturating_sub(1) as usize);
    (
        uri,
        format!(
            "{{\"start\":{{\"line\":{},\"character\":{}}},\"end\":{{\"line\":{},\"character\":{}}}}}",
            l1.saturating_sub(1),
            c1.saturating_sub(1),
            l2.saturating_sub(1),
            c2.saturating_sub(1)
        ),
    )
}
