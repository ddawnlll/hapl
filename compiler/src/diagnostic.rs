//! The single structured diagnostic record (ADR-0006).
//!
//! One record, three renderers: human text, a single valid JSON document
//! (`--json`), and LSP (later). Codes are stable strings, never reused.
//! Contract diagnostics carry the four-state classification
//! (proven/disproven/unknown/malformed) so UNKNOWN can never render as success.

use crate::span::{SourceMap, Span};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Severity {
    Error,
    Warning,
    Note,
}

impl Severity {
    pub fn as_str(&self) -> &'static str {
        match self {
            Severity::Error => "error",
            Severity::Warning => "warning",
            Severity::Note => "note",
        }
    }
}

/// How much an automated fix may be trusted (ADR-0006). Agents may
/// auto-apply only `MachineApplicable`, followed by a re-check.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FixConfidence {
    MachineApplicable,
    MaybeCorrect,
    Unsafe,
}

impl FixConfidence {
    pub fn as_str(&self) -> &'static str {
        match self {
            FixConfidence::MachineApplicable => "machine-applicable",
            FixConfidence::MaybeCorrect => "maybe-correct",
            FixConfidence::Unsafe => "unsafe",
        }
    }
}

/// A machine-applicable (candidate) text edit.
#[derive(Debug, Clone)]
pub struct Fix {
    pub span: Span,
    pub replacement: String,
    pub confidence: FixConfidence,
}

/// A secondary span with a human label ("declared here", …).
#[derive(Debug, Clone)]
pub struct Related {
    pub span: Span,
    pub label: String,
}

/// Contract classification. `Unknown` must never be rendered as success.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ContractState {
    Proven,
    Disproven,
    Unknown,
    Malformed,
}

impl ContractState {
    pub fn as_str(&self) -> &'static str {
        match self {
            ContractState::Proven => "proven",
            ContractState::Disproven => "disproven",
            ContractState::Unknown => "unknown",
            ContractState::Malformed => "malformed",
        }
    }
}

/// Contract context attached to a contract diagnostic.
#[derive(Debug, Clone)]
pub struct ContractInfo {
    pub kind: String, // "requires" | "ensures" | "invariant"
    pub expr: String,
    pub state: ContractState,
}

/// One compiler diagnostic.
#[derive(Debug, Clone)]
pub struct Diagnostic {
    pub code: &'static str,
    pub severity: Severity,
    pub message: String,
    /// Primary span; `None` only for file-level diagnostics (e.g. IO errors
    /// reported by the driver before a file is loaded).
    pub primary: Option<Span>,
    pub related: Vec<Related>,
    pub expected: Option<String>,
    pub found: Option<String>,
    pub contract: Option<ContractInfo>,
    pub fixes: Vec<Fix>,
    /// Capped explanatory children ("help: …", "note: …").
    pub children: Vec<String>,
}

impl Diagnostic {
    pub fn error(code: &'static str, message: impl Into<String>) -> Self {
        Diagnostic {
            code,
            severity: Severity::Error,
            message: message.into(),
            primary: None,
            related: Vec::new(),
            expected: None,
            found: None,
            contract: None,
            fixes: Vec::new(),
            children: Vec::new(),
        }
    }

    pub fn with_span(mut self, span: Span) -> Self {
        self.primary = Some(span);
        self
    }

    pub fn has_error(&self) -> bool {
        self.severity == Severity::Error
    }

    /// Render one record as JSON (object fragment; see [`render_json_document`]).
    pub fn to_json(&self, sources: &SourceMap) -> String {
        let mut s = String::from("{");
        s.push_str(&format!("\"code\":{}", json_str(self.code)));
        s.push_str(&format!(
            ",\"severity\":{}",
            json_str(self.severity.as_str())
        ));
        s.push_str(&format!(",\"message\":{}", json_str(&self.message)));
        s.push_str(",\"primary\":");
        match self.primary {
            Some(span) => s.push_str(&span_json(span, sources, None)),
            None => s.push_str("null"),
        }
        s.push_str(",\"related\":[");
        for (i, r) in self.related.iter().enumerate() {
            if i > 0 {
                s.push(',');
            }
            s.push_str(&span_json(r.span, sources, Some(&r.label)));
        }
        s.push_str("],\"expected\":");
        opt_str_json(&mut s, &self.expected);
        s.push_str(",\"found\":");
        opt_str_json(&mut s, &self.found);
        s.push_str(",\"contract\":");
        match &self.contract {
            Some(c) => {
                s.push_str(&format!(
                    "{{\"kind\":{},\"expr\":{},\"state\":{}}}",
                    json_str(&c.kind),
                    json_str(&c.expr),
                    json_str(c.state.as_str())
                ));
            }
            None => s.push_str("null"),
        }
        s.push_str(",\"fixes\":[");
        for (i, f) in self.fixes.iter().enumerate() {
            if i > 0 {
                s.push(',');
            }
            s.push_str(&format!(
                "{{\"span\":{},\"replacement\":{},\"confidence\":{}}}",
                span_json(f.span, sources, None),
                json_str(&f.replacement),
                json_str(f.confidence.as_str())
            ));
        }
        s.push_str("],\"children\":[");
        for (i, c) in self.children.iter().enumerate() {
            if i > 0 {
                s.push(',');
            }
            s.push_str(&json_str(c));
        }
        s.push_str("]}");
        s
    }

    /// One-line human rendering: `error[CODE]: message` + `-->` location.
    pub fn to_human(&self, sources: &SourceMap) -> String {
        let mut s = format!(
            "{}[{}]: {}",
            self.severity.as_str(),
            self.code,
            self.message
        );
        if let Some(span) = self.primary {
            if let Some(f) = sources.get(span.file) {
                let (line, col) = f.line_col(span.start as usize);
                s.push_str(&format!("\n  --> {}:{}:{}", f.path, line, col));
                if let Some(src_line) = f.text.lines().nth((line - 1) as usize) {
                    let carets = "^".repeat((span.len() as usize).clamp(1, 40));
                    s.push_str(&format!(
                        "\n   | {}\n   | {}{}",
                        src_line,
                        " ".repeat((col - 1) as usize),
                        carets
                    ));
                }
            }
        }
        if let (Some(e), Some(fnd)) = (&self.expected, &self.found) {
            s.push_str(&format!("\n   | = expected {}, found {}", e, fnd));
        }
        if let Some(c) = &self.contract {
            s.push_str(&format!(
                "\n   | = contract {} [{}]: {}",
                c.kind,
                c.state.as_str(),
                c.expr
            ));
        }
        for child in &self.children {
            s.push_str(&format!("\n   = {}", child));
        }
        s
    }
}

/// Render a full `--json` document: one valid JSON value (ADR-0006).
pub fn render_json_document(diags: &[Diagnostic], sources: &SourceMap) -> String {
    let mut s = String::from("{\"schema\":1,\"diagnostics\":[");
    for (i, d) in diags.iter().enumerate() {
        if i > 0 {
            s.push(',');
        }
        s.push_str(&d.to_json(sources));
    }
    s.push_str("]}");
    s
}

fn span_json(span: Span, sources: &SourceMap, label: Option<&str>) -> String {
    let (file, line, col, end_line, end_col) = match sources.get(span.file) {
        Some(f) => {
            let (l, c) = f.line_col(span.start as usize);
            let (el, ec) = f.line_col(span.end as usize);
            (json_str(&f.path), l, c, el, ec)
        }
        None => (json_str("<unknown>"), 0, 0, 0, 0),
    };
    let label_part = match label {
        Some(l) => format!(",\"label\":{}", json_str(l)),
        None => String::new(),
    };
    format!(
        "{{\"file\":{},\"bytes\":[{},{}],\"line\":[{},{}],\"col\":[{},{}]{}}}",
        file, span.start, span.end, line, end_line, col, end_col, label_part
    )
}

fn opt_str_json(out: &mut String, v: &Option<String>) {
    match v {
        Some(s) => out.push_str(&json_str(s)),
        None => out.push_str("null"),
    }
}

/// Minimal JSON string escaping (quotes, backslash, control chars).
/// Non-ASCII text passes through as UTF-8, which is valid JSON.
pub fn json_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::span::{FileId, SourceFile};

    fn sample() -> (SourceMap, Diagnostic) {
        let mut sources = SourceMap::new();
        let file = sources.add(SourceFile::new("a.hapl", "x: Celsius\ny: Fahrenheit\n"));
        let primary = Span::new(file, 12, 22).unwrap();
        let related = Span::new(file, 3, 10).unwrap();
        let mut d = Diagnostic::error("HAPL_TYPE_MISMATCH", "incompatible semantic types")
            .with_span(primary);
        d.related.push(Related {
            span: related,
            label: "declared here".into(),
        });
        d.expected = Some("Celsius".into());
        d.found = Some("Fahrenheit".into());
        d.contract = Some(ContractInfo {
            kind: "requires".into(),
            expr: "b != 0".into(),
            state: ContractState::Unknown,
        });
        d.fixes.push(Fix {
            span: primary,
            replacement: "celsius_to_fahrenheit(y)".into(),
            confidence: FixConfidence::MachineApplicable,
        });
        d.children.push("help: convert explicitly".into());
        (sources, d)
    }

    #[test]
    fn json_document_is_single_valid_shape() {
        let (sources, d) = sample();
        let doc = render_json_document(std::slice::from_ref(&d), &sources);
        assert!(doc.starts_with("{\"schema\":1,\"diagnostics\":[{"));
        assert!(doc.ends_with("]}"));
        assert!(doc.contains("\"code\":\"HAPL_TYPE_MISMATCH\""));
        assert!(doc.contains("\"state\":\"unknown\""));
        assert!(doc.contains("\"confidence\":\"machine-applicable\""));
        assert!(doc.contains("\"bytes\":[12,22]"));
        // Balanced braces sanity (escaping of quotes in strings).
        assert_eq!(doc.matches('{').count(), doc.matches('}').count());
        assert_eq!(doc.matches('[').count(), doc.matches(']').count());
    }

    #[test]
    fn human_rendering_shows_location_and_contract_state() {
        let (sources, d) = sample();
        let h = d.to_human(&sources);
        assert!(h.starts_with("error[HAPL_TYPE_MISMATCH]"));
        assert!(
            h.contains("a.hapl:2:1") || h.contains("a.hapl:2:"),
            "got: {h}"
        );
        assert!(h.contains("[unknown]"), "got: {h}");
        assert!(h.contains("expected Celsius, found Fahrenheit"), "got: {h}");
    }

    #[test]
    fn json_escaping_handles_quotes_and_controls() {
        assert_eq!(json_str("a\"b\\c\nd"), "\"a\\\"b\\\\c\\nd\"");
        assert_eq!(json_str("\u{1}"), "\"\\u0001\"");
        assert_eq!(json_str("héllo"), "\"héllo\"");
    }

    #[test]
    fn empty_document_renders() {
        let sources = SourceMap::new();
        assert_eq!(
            render_json_document(&[], &sources),
            "{\"schema\":1,\"diagnostics\":[]}"
        );
        let _ = FileId(0);
    }
}
