//! Source files and byte spans.
//!
//! Invariants: a [`Span`] is a half-open UTF-8 byte range `[start, end)`
//! in one source file. Diagnostics report byte offsets *and* line/col
//! (1-based, columns counted in bytes — LSP clients convert; see ADR-0006).

/// Identifies a loaded source file within a compilation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct FileId(pub u32);

/// A loaded source file: display path plus full text.
#[derive(Debug, Clone)]
pub struct SourceFile {
    pub path: String,
    pub text: String,
}

impl SourceFile {
    pub fn new(path: impl Into<String>, text: impl Into<String>) -> Self {
        SourceFile {
            path: path.into(),
            text: text.into(),
        }
    }

    /// Byte offset of the start of 1-based `line`, or `None` if out of range.
    pub fn line_start(&self, line: u32) -> Option<usize> {
        if line == 0 {
            return None;
        }
        if line == 1 {
            return Some(0);
        }
        let mut cur = 1u32;
        for (i, b) in self.text.bytes().enumerate() {
            if b == b'\n' {
                cur += 1;
                if cur == line {
                    return Some(i + 1);
                }
            }
        }
        None
    }

    /// (line, col), both 1-based, for a byte offset. `col` counts bytes
    /// from the line start. Offsets past EOF clamp to the last position.
    pub fn line_col(&self, offset: usize) -> (u32, u32) {
        let clamped = offset.min(self.text.len());
        let mut line = 1u32;
        let mut line_start = 0usize;
        for (i, b) in self.text.bytes().take(clamped).enumerate() {
            if b == b'\n' {
                line += 1;
                line_start = i + 1;
            }
        }
        (line, (clamped - line_start) as u32 + 1)
    }
}

/// Registry of source files for one compilation.
#[derive(Debug, Default)]
pub struct SourceMap {
    files: Vec<SourceFile>,
}

impl SourceMap {
    pub fn new() -> Self {
        SourceMap { files: Vec::new() }
    }

    pub fn add(&mut self, file: SourceFile) -> FileId {
        let id = FileId(self.files.len() as u32);
        self.files.push(file);
        id
    }

    pub fn files(&self) -> &[SourceFile] {
        &self.files
    }

    pub fn get(&self, id: FileId) -> Option<&SourceFile> {
        self.files.get(id.0 as usize)
    }

    pub fn len(&self) -> usize {
        self.files.len()
    }

    pub fn is_empty(&self) -> bool {
        self.files.is_empty()
    }
}

/// A half-open byte range in one source file.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct Span {
    pub file: FileId,
    pub start: u32,
    pub end: u32,
}

impl Span {
    /// Construct a span; returns `None` if `start > end`.
    pub fn new(file: FileId, start: u32, end: u32) -> Option<Self> {
        if start > end {
            return None;
        }
        Some(Span { file, start, end })
    }

    /// Zero-length span at `offset` (insertion points, EOF).
    pub fn point(file: FileId, offset: u32) -> Self {
        Span {
            file,
            start: offset,
            end: offset,
        }
    }

    pub fn len(&self) -> u32 {
        self.end - self.start
    }

    pub fn is_empty(&self) -> bool {
        self.start == self.end
    }

    pub fn contains(&self, offset: u32) -> bool {
        self.start <= offset && offset < self.end
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn span_rejects_inverted_range() {
        assert!(Span::new(FileId(0), 5, 3).is_none());
        assert!(Span::new(FileId(0), 3, 3).is_some());
    }

    #[test]
    fn line_col_counts_from_line_start() {
        let f = SourceFile::new("a.hapl", "abc\nde\nfghi");
        assert_eq!(f.line_col(0), (1, 1));
        assert_eq!(f.line_col(3), (1, 4)); // at '\n'
        assert_eq!(f.line_col(4), (2, 1));
        assert_eq!(f.line_col(6), (2, 3));
        assert_eq!(f.line_col(7), (3, 1));
        assert_eq!(f.line_col(999), (3, 5)); // clamps to EOF
    }

    #[test]
    fn line_start_round_trips() {
        let f = SourceFile::new("a.hapl", "abc\nde\nfghi");
        assert_eq!(f.line_start(1), Some(0));
        assert_eq!(f.line_start(2), Some(4));
        assert_eq!(f.line_start(3), Some(7));
        assert_eq!(f.line_start(4), None);
        assert_eq!(f.line_start(0), None);
    }

    #[test]
    fn source_map_assigns_sequential_ids() {
        let mut m = SourceMap::new();
        let a = m.add(SourceFile::new("a.hapl", ""));
        let b = m.add(SourceFile::new("b.hapl", "x"));
        assert_eq!((a, b), (FileId(0), FileId(1)));
        assert_eq!(m.len(), 2);
        assert!(m.get(FileId(9)).is_none());
    }
}
