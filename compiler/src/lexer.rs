//! Lexer for HAPL (spec/02 §2.1).
//!
//! Produces tokens with byte spans, collects (never panics on) diagnostics,
//! and records comments for the future formatter. String interpolations are
//! captured as raw source slices; the parser sub-parses them (span-correct).

use crate::diagnostic::{Diagnostic, Severity};
use crate::interner::{Interner, Symbol};
use crate::span::{FileId, Span};

#[derive(Debug, Clone, PartialEq)]
pub enum RawStrPart {
    Text(String),
    /// `{expr}` interpolation: inner source text plus its span.
    Expr {
        src: String,
        span: Span,
    },
}

#[derive(Debug, Clone, PartialEq)]
pub enum TokenKind {
    Ident(Symbol),
    IntLit(String),
    FloatLit(String),
    StrLit(Vec<RawStrPart>),
    CharLit(String),
    // reserved keywords
    Pub,
    Abstraction,
    Of,
    Opaque,
    Struct,
    Enum,
    Interface,
    Lambda,
    Extern,
    From,
    Use,
    As,
    Bind,
    Mut,
    Requires,
    Ensures,
    Invariant,
    Match,
    If,
    Else,
    While,
    For,
    In,
    Return,
    Break,
    Continue,
    Region,
    Unsafe,
    Inout,
    Comptime,
    True,
    False,
    StaticAssert,
    // punctuation / operators
    Plus,
    Minus,
    Star,
    Slash,
    Percent,
    EqEq,
    NotEq,
    Lt,
    LtEq,
    Gt,
    GtEq,
    AndAnd,
    OrOr,
    Bang,
    Assign,
    PlusEq,
    MinusEq,
    StarEq,
    SlashEq,
    PercentEq,
    Pipe,      // |
    PipeArrow, // |>
    Arrow,     // ->
    FatArrow,  // =>
    Dot,
    DotDot,   // ..
    DotDotEq, // ..=
    Comma,
    Colon,
    Semi,
    LParen,
    RParen,
    LBracket,
    RBracket,
    LBrace,
    RBrace,
    Question,
    Underscore,
    Eof,
}

impl TokenKind {
    /// Short human description for diagnostics ("expected X, found Y").
    pub fn describe(&self) -> String {
        match self {
            TokenKind::Ident(_) => "identifier".into(),
            TokenKind::IntLit(_) => "integer literal".into(),
            TokenKind::FloatLit(_) => "float literal".into(),
            TokenKind::StrLit(_) => "string literal".into(),
            TokenKind::CharLit(_) => "char literal".into(),
            TokenKind::Eof => "end of file".into(),
            TokenKind::Pub => "'pub'".into(),
            TokenKind::Abstraction => "'abstraction'".into(),
            TokenKind::Of => "'of'".into(),
            TokenKind::Opaque => "'opaque'".into(),
            TokenKind::Struct => "'struct'".into(),
            TokenKind::Enum => "'enum'".into(),
            TokenKind::Interface => "'interface'".into(),
            TokenKind::Lambda => "'lambda'".into(),
            TokenKind::Extern => "'extern'".into(),
            TokenKind::From => "'from'".into(),
            TokenKind::Use => "'use'".into(),
            TokenKind::As => "'as'".into(),
            TokenKind::Bind => "'bind'".into(),
            TokenKind::Mut => "'mut'".into(),
            TokenKind::Requires => "'requires'".into(),
            TokenKind::Ensures => "'ensures'".into(),
            TokenKind::Invariant => "'invariant'".into(),
            TokenKind::Match => "'match'".into(),
            TokenKind::If => "'if'".into(),
            TokenKind::Else => "'else'".into(),
            TokenKind::While => "'while'".into(),
            TokenKind::For => "'for'".into(),
            TokenKind::In => "'in'".into(),
            TokenKind::Return => "'return'".into(),
            TokenKind::Break => "'break'".into(),
            TokenKind::Continue => "'continue'".into(),
            TokenKind::Region => "'region'".into(),
            TokenKind::Unsafe => "'unsafe'".into(),
            TokenKind::Inout => "'inout'".into(),
            TokenKind::Comptime => "'comptime'".into(),
            TokenKind::True => "'true'".into(),
            TokenKind::False => "'false'".into(),
            TokenKind::StaticAssert => "'static_assert'".into(),
            TokenKind::Plus => "'+'".into(),
            TokenKind::Minus => "'-'".into(),
            TokenKind::Star => "'*'".into(),
            TokenKind::Slash => "'/'".into(),
            TokenKind::Percent => "'%'".into(),
            TokenKind::EqEq => "'=='".into(),
            TokenKind::NotEq => "'!='".into(),
            TokenKind::Lt => "'<'".into(),
            TokenKind::LtEq => "'<='".into(),
            TokenKind::Gt => "'>'".into(),
            TokenKind::GtEq => "'>='".into(),
            TokenKind::AndAnd => "'&&'".into(),
            TokenKind::OrOr => "'||'".into(),
            TokenKind::Bang => "'!'".into(),
            TokenKind::Assign => "'='".into(),
            TokenKind::PlusEq => "'+='".into(),
            TokenKind::MinusEq => "'-='".into(),
            TokenKind::StarEq => "'*='".into(),
            TokenKind::SlashEq => "'/='".into(),
            TokenKind::PercentEq => "'%='".into(),
            TokenKind::Pipe => "'|'".into(),
            TokenKind::PipeArrow => "'|>'".into(),
            TokenKind::Arrow => "'->'".into(),
            TokenKind::FatArrow => "'=>'".into(),
            TokenKind::Dot => "'.'".into(),
            TokenKind::DotDot => "'..'".into(),
            TokenKind::DotDotEq => "'..='".into(),
            TokenKind::Comma => "','".into(),
            TokenKind::Colon => "':'".into(),
            TokenKind::Semi => "';'".into(),
            TokenKind::LParen => "'('".into(),
            TokenKind::RParen => "')'".into(),
            TokenKind::LBracket => "'['".into(),
            TokenKind::RBracket => "']'".into(),
            TokenKind::LBrace => "'{'".into(),
            TokenKind::RBrace => "'}'".into(),
            TokenKind::Question => "'?'".into(),
            TokenKind::Underscore => "'_'".into(),
        }
    }

    pub fn is_operator_token(&self) -> bool {
        matches!(
            self,
            TokenKind::Plus
                | TokenKind::Minus
                | TokenKind::Star
                | TokenKind::Slash
                | TokenKind::Percent
                | TokenKind::EqEq
                | TokenKind::NotEq
                | TokenKind::Lt
                | TokenKind::LtEq
                | TokenKind::Gt
                | TokenKind::GtEq
                | TokenKind::AndAnd
                | TokenKind::OrOr
                | TokenKind::Bang
        )
    }

    /// Operator spelling for the operator table (spec/03 §3.2).
    pub fn operator_spelling(&self) -> Option<&'static str> {
        Some(match self {
            TokenKind::Plus => "+",
            TokenKind::Minus => "-",
            TokenKind::Star => "*",
            TokenKind::Slash => "/",
            TokenKind::Percent => "%",
            TokenKind::EqEq => "==",
            TokenKind::NotEq => "!=",
            TokenKind::Lt => "<",
            TokenKind::LtEq => "<=",
            TokenKind::Gt => ">",
            TokenKind::GtEq => ">=",
            TokenKind::AndAnd => "&&",
            TokenKind::OrOr => "||",
            TokenKind::Bang => "!",
            _ => return None,
        })
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Token {
    pub kind: TokenKind,
    pub span: Span,
    /// True if a newline appeared between the previous token and this one.
    pub preceded_by_newline: bool,
}

#[derive(Debug, Clone)]
pub struct Comment {
    pub span: Span,
    pub text: String,
    pub is_doc: bool,
}

pub struct LexOutput {
    pub tokens: Vec<Token>,
    pub comments: Vec<Comment>,
    pub diagnostics: Vec<Diagnostic>,
}

fn keyword(text: &str) -> Option<TokenKind> {
    Some(match text {
        "pub" => TokenKind::Pub,
        "abstraction" => TokenKind::Abstraction,
        "of" => TokenKind::Of,
        "opaque" => TokenKind::Opaque,
        "struct" => TokenKind::Struct,
        "enum" => TokenKind::Enum,
        "interface" => TokenKind::Interface,
        "lambda" => TokenKind::Lambda,
        "extern" => TokenKind::Extern,
        "from" => TokenKind::From,
        "use" => TokenKind::Use,
        "as" => TokenKind::As,
        "bind" => TokenKind::Bind,
        "mut" => TokenKind::Mut,
        "requires" => TokenKind::Requires,
        "ensures" => TokenKind::Ensures,
        "invariant" => TokenKind::Invariant,
        "match" => TokenKind::Match,
        "if" => TokenKind::If,
        "else" => TokenKind::Else,
        "while" => TokenKind::While,
        "for" => TokenKind::For,
        "in" => TokenKind::In,
        "return" => TokenKind::Return,
        "break" => TokenKind::Break,
        "continue" => TokenKind::Continue,
        "region" => TokenKind::Region,
        "unsafe" => TokenKind::Unsafe,
        "inout" => TokenKind::Inout,
        "comptime" => TokenKind::Comptime,
        "true" => TokenKind::True,
        "false" => TokenKind::False,
        "static_assert" => TokenKind::StaticAssert,
        _ => return None,
    })
}

pub struct Lexer<'a> {
    text: &'a str,
    bytes: &'a [u8],
    pos: usize,
    base: usize,
    file: FileId,
    interner: &'a mut Interner,
    diagnostics: Vec<Diagnostic>,
    comments: Vec<Comment>,
    saw_newline: bool,
}

impl<'a> Lexer<'a> {
    /// `base` is the byte offset of `text[0]` in the enclosing file
    /// (used when sub-lexing string interpolations).
    pub fn new(text: &'a str, file: FileId, base: usize, interner: &'a mut Interner) -> Self {
        Lexer {
            text,
            bytes: text.as_bytes(),
            pos: 0,
            base,
            file,
            interner,
            diagnostics: Vec::new(),
            comments: Vec::new(),
            saw_newline: false,
        }
    }

    fn span(&self, start: usize, end: usize) -> Span {
        Span {
            file: self.file,
            start: (self.base + start) as u32,
            end: (self.base + end) as u32,
        }
    }

    fn err(&mut self, code: &'static str, msg: impl Into<String>, start: usize, end: usize) {
        let mut d = Diagnostic::error(code, msg).with_span(self.span(start, end));
        d.severity = Severity::Error;
        self.diagnostics.push(d);
    }

    fn peek_byte(&self, ahead: usize) -> Option<u8> {
        self.bytes.get(self.pos + ahead).copied()
    }

    fn peek_char(&self) -> Option<char> {
        self.text[self.pos..].chars().next()
    }

    fn bump_char(&mut self) -> Option<char> {
        let c = self.peek_char()?;
        self.pos += c.len_utf8();
        Some(c)
    }

    fn skip_ws_and_comments(&mut self) {
        loop {
            match self.peek_char() {
                Some(c) if c.is_whitespace() => {
                    if c == '\n' {
                        self.saw_newline = true;
                    }
                    self.bump_char();
                }
                Some('#') => {
                    let start = self.pos;
                    let is_doc = self.peek_byte(1) == Some(b'#') && self.peek_byte(2) != Some(b'#');
                    while let Some(c) = self.peek_char() {
                        if c == '\n' {
                            break;
                        }
                        self.bump_char();
                    }
                    let text = self.text[start..self.pos].trim_end().to_string();
                    self.comments.push(Comment {
                        span: self.span(start, self.pos),
                        text,
                        is_doc,
                    });
                    // newline itself handled next iteration (sets saw_newline)
                }
                _ => break,
            }
        }
    }

    pub fn tokenize(mut self) -> LexOutput {
        let mut tokens = Vec::new();
        loop {
            let tok = self.next_token();
            let is_eof = tok.kind == TokenKind::Eof;
            tokens.push(tok);
            if is_eof {
                break;
            }
            if tokens.len() > 1_000_000 {
                // Defensive: lexer always advances, but never hang forever.
                self.err(
                    "HAPL_LEX_INTERNAL_LIMIT",
                    "token limit exceeded; aborting lexing",
                    self.pos,
                    self.pos,
                );
                break;
            }
        }
        LexOutput {
            tokens,
            comments: self.comments,
            diagnostics: self.diagnostics,
        }
    }

    fn next_token(&mut self) -> Token {
        self.skip_ws_and_comments();
        let start = self.pos;
        let preceded_by_newline = self.saw_newline;
        self.saw_newline = false;
        macro_rules! make {
            ($kind:expr) => {
                Token {
                    kind: $kind,
                    span: self.span(start, self.pos),
                    preceded_by_newline,
                }
            };
        }

        let Some(c) = self.peek_char() else {
            return make!(TokenKind::Eof);
        };

        // Identifiers / keywords / underscore
        if c == '_' || c.is_alphabetic() {
            let mut s = String::new();
            while let Some(ch) = self.peek_char() {
                if ch == '_' || ch.is_alphanumeric() {
                    s.push(ch);
                    self.bump_char();
                } else {
                    break;
                }
            }
            if s == "_" {
                return make!(TokenKind::Underscore);
            }
            return match keyword(&s) {
                Some(k) => make!(k),
                None => {
                    let sym = self.interner.intern(&s);
                    make!(TokenKind::Ident(sym))
                }
            };
        }

        // Numbers
        if c.is_ascii_digit() {
            return self.lex_number(preceded_by_newline);
        }

        // Strings and chars
        if c == '"' {
            return self.lex_string(preceded_by_newline);
        }
        if c == '\'' {
            return self.lex_char(preceded_by_newline);
        }

        // Punctuation / operators (longest match first)
        self.bump_char();
        let kind = match c {
            '+' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::PlusEq
                } else {
                    TokenKind::Plus
                }
            }
            '-' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::MinusEq
                } else if self.peek_byte(0) == Some(b'>') {
                    self.pos += 1;
                    TokenKind::Arrow
                } else {
                    TokenKind::Minus
                }
            }
            '*' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::StarEq
                } else {
                    TokenKind::Star
                }
            }
            '/' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::SlashEq
                } else {
                    TokenKind::Slash
                }
            }
            '%' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::PercentEq
                } else {
                    TokenKind::Percent
                }
            }
            '=' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::EqEq
                } else if self.peek_byte(0) == Some(b'>') {
                    self.pos += 1;
                    TokenKind::FatArrow
                } else {
                    TokenKind::Assign
                }
            }
            '!' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::NotEq
                } else {
                    TokenKind::Bang
                }
            }
            '<' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::LtEq
                } else {
                    TokenKind::Lt
                }
            }
            '>' => {
                if self.peek_byte(0) == Some(b'=') {
                    self.pos += 1;
                    TokenKind::GtEq
                } else {
                    TokenKind::Gt
                }
            }
            '&' => {
                if self.peek_byte(0) == Some(b'&') {
                    self.pos += 1;
                    TokenKind::AndAnd
                } else {
                    self.err(
                        "HAPL_LEX_UNEXPECTED_CHAR",
                        "unexpected character '&' (did you mean '&&'?)",
                        start,
                        self.pos,
                    );
                    TokenKind::AndAnd
                }
            }
            '|' => {
                if self.peek_byte(0) == Some(b'|') {
                    self.pos += 1;
                    TokenKind::OrOr
                } else if self.peek_byte(0) == Some(b'>') {
                    self.pos += 1;
                    TokenKind::PipeArrow
                } else {
                    TokenKind::Pipe
                }
            }
            '.' => {
                if self.peek_byte(0) == Some(b'.') {
                    self.pos += 1;
                    if self.peek_byte(0) == Some(b'=') {
                        self.pos += 1;
                        TokenKind::DotDotEq
                    } else {
                        TokenKind::DotDot
                    }
                } else {
                    TokenKind::Dot
                }
            }
            '(' => TokenKind::LParen,
            ')' => TokenKind::RParen,
            '[' => TokenKind::LBracket,
            ']' => TokenKind::RBracket,
            '{' => TokenKind::LBrace,
            '}' => TokenKind::RBrace,
            ',' => TokenKind::Comma,
            ':' => TokenKind::Colon,
            ';' => TokenKind::Semi,
            '?' => TokenKind::Question,
            other => {
                self.err(
                    "HAPL_LEX_UNEXPECTED_CHAR",
                    format!("unexpected character '{other}'"),
                    start,
                    self.pos,
                );
                // Recover as a comma (a benign separator) to keep parsing moving.
                TokenKind::Comma
            }
        };
        make!(kind)
    }

    fn lex_number(&mut self, preceded_by_newline: bool) -> Token {
        let start = self.pos;
        macro_rules! make {
            ($kind:expr) => {
                Token {
                    kind: $kind,
                    span: self.span(start, self.pos),
                    preceded_by_newline,
                }
            };
        }
        // hex / binary
        if self.peek_byte(0) == Some(b'0')
            && matches!(
                self.peek_byte(1),
                Some(b'x') | Some(b'X') | Some(b'b') | Some(b'B')
            )
        {
            let radix_ok = |b: u8, hex: bool| {
                b.is_ascii_hexdigit() || b == b'_' || (!hex && (b == b'0' || b == b'1'))
            };
            let hex = matches!(self.peek_byte(1), Some(b'x') | Some(b'X'));
            self.pos += 2;
            while let Some(b) = self.peek_byte(0) {
                if radix_ok(b, hex) {
                    self.pos += 1;
                } else {
                    break;
                }
            }
            let raw = self.text[start..self.pos].to_string();
            return make!(TokenKind::IntLit(raw));
        }
        while matches!(self.peek_byte(0), Some(b) if b.is_ascii_digit() || b == b'_') {
            self.pos += 1;
        }
        let mut is_float = false;
        // fraction: '.' followed by digit (but not '..' range)
        if self.peek_byte(0) == Some(b'.')
            && matches!(self.peek_byte(1), Some(b) if b.is_ascii_digit())
        {
            is_float = true;
            self.pos += 1;
            while matches!(self.peek_byte(0), Some(b) if b.is_ascii_digit() || b == b'_') {
                self.pos += 1;
            }
        }
        // exponent
        if matches!(self.peek_byte(0), Some(b'e') | Some(b'E')) {
            let save = self.pos;
            self.pos += 1;
            if matches!(self.peek_byte(0), Some(b'+') | Some(b'-')) {
                self.pos += 1;
            }
            if matches!(self.peek_byte(0), Some(b) if b.is_ascii_digit()) {
                is_float = true;
                while matches!(self.peek_byte(0), Some(b) if b.is_ascii_digit() || b == b'_') {
                    self.pos += 1;
                }
            } else {
                self.pos = save;
            }
        }
        // Letter suffix: v1 has no suffixed literals — diagnose, consume, recover.
        if matches!(self.peek_char(), Some(ch) if ch.is_alphabetic()) {
            let sstart = self.pos;
            while matches!(self.peek_char(), Some(ch) if ch.is_alphanumeric() || ch == '_') {
                self.bump_char();
            }
            let suffix = &self.text[sstart..self.pos];
            self.err(
                "HAPL_LEX_INVALID_NUMBER_SUFFIX",
                format!("invalid numeric suffix '{suffix}': suffixed literals are not supported (use Type.make!(value))"),
                sstart,
                self.pos,
            );
        }
        let raw = self.text[start..self.pos].to_string();
        if is_float {
            make!(TokenKind::FloatLit(raw))
        } else {
            make!(TokenKind::IntLit(raw))
        }
    }

    fn lex_string(&mut self, preceded_by_newline: bool) -> Token {
        let start = self.pos;
        macro_rules! make {
            ($kind:expr) => {
                Token {
                    kind: $kind,
                    span: self.span(start, self.pos),
                    preceded_by_newline,
                }
            };
        }
        self.bump_char(); // opening quote
        let mut parts: Vec<RawStrPart> = Vec::new();
        let mut text = String::new();
        loop {
            let Some(c) = self.peek_char() else {
                self.err(
                    "HAPL_LEX_UNTERMINATED_STRING",
                    "unterminated string literal",
                    start,
                    self.pos,
                );
                break;
            };
            match c {
                '"' => {
                    self.bump_char();
                    break;
                }
                '\n' => {
                    self.err(
                        "HAPL_LEX_UNTERMINATED_STRING",
                        "unterminated string literal (newline in string)",
                        start,
                        self.pos,
                    );
                    break;
                }
                '\\' => {
                    self.bump_char();
                    match self.bump_char() {
                        Some('n') => text.push('\n'),
                        Some('r') => text.push('\r'),
                        Some('t') => text.push('\t'),
                        Some('"') => text.push('"'),
                        Some('\\') => text.push('\\'),
                        Some('0') => text.push('\0'),
                        Some('{') => text.push('{'),
                        Some('}') => text.push('}'),
                        Some('u') => {
                            let ch = self.lex_unicode_escape();
                            text.push(ch);
                        }
                        Some(other) => {
                            self.err(
                                "HAPL_LEX_INVALID_ESCAPE",
                                format!("invalid escape '\\{other}'"),
                                self.pos.saturating_sub(2),
                                self.pos,
                            );
                            text.push(other);
                        }
                        None => {
                            self.err(
                                "HAPL_LEX_UNTERMINATED_STRING",
                                "unterminated string literal",
                                start,
                                self.pos,
                            );
                            break;
                        }
                    }
                }
                '{' => {
                    if self.peek_byte(1) == Some(b'{') {
                        self.pos += 2;
                        text.push('{');
                        continue;
                    }
                    // interpolation: flush text, capture balanced-brace source
                    if !text.is_empty() {
                        parts.push(RawStrPart::Text(std::mem::take(&mut text)));
                    }
                    self.bump_char(); // {
                    let expr_start = self.pos;
                    let mut depth = 1usize;
                    let mut in_str = false;
                    let mut escaped = false;
                    let mut closed = false;
                    while let Some(ch) = self.peek_char() {
                        if in_str {
                            self.bump_char();
                            if escaped {
                                escaped = false;
                            } else if ch == '\\' {
                                escaped = true;
                            } else if ch == '"' {
                                in_str = false;
                            }
                            continue;
                        }
                        match ch {
                            '"' => {
                                in_str = true;
                                self.bump_char();
                            }
                            '{' => {
                                depth += 1;
                                self.bump_char();
                            }
                            '}' => {
                                depth -= 1;
                                if depth == 0 {
                                    closed = true;
                                    break;
                                }
                                self.bump_char();
                            }
                            _ => {
                                self.bump_char();
                            }
                        }
                    }
                    let expr_end = self.pos;
                    if closed {
                        self.bump_char(); // closing }
                    } else {
                        self.err(
                            "HAPL_LEX_UNTERMINATED_INTERPOLATION",
                            "unterminated string interpolation",
                            expr_start,
                            self.pos,
                        );
                    }
                    parts.push(RawStrPart::Expr {
                        src: self.text[expr_start..expr_end].to_string(),
                        span: self.span(expr_start, expr_end),
                    });
                }
                '}' => {
                    if self.peek_byte(1) == Some(b'}') {
                        self.pos += 2;
                    } else {
                        self.bump_char();
                    }
                    text.push('}');
                }
                _ => {
                    text.push(c);
                    self.bump_char();
                }
            }
        }
        if !text.is_empty() || parts.is_empty() {
            parts.push(RawStrPart::Text(text));
        }
        make!(TokenKind::StrLit(parts))
    }

    fn lex_unicode_escape(&mut self) -> char {
        // assumes `\u` consumed; expects `{XXXXXX}`
        let esc_start = self.pos.saturating_sub(2);
        if self.peek_char() != Some('{') {
            self.err(
                "HAPL_LEX_INVALID_ESCAPE",
                "expected '{' after \\u",
                esc_start,
                self.pos,
            );
            return '\u{FFFD}';
        }
        self.bump_char();
        let mut hex = String::new();
        while let Some(c) = self.peek_char() {
            if c == '}' {
                break;
            }
            if c.is_ascii_hexdigit() && hex.len() < 6 {
                hex.push(c);
                self.bump_char();
            } else {
                break;
            }
        }
        if self.peek_char() == Some('}') {
            self.bump_char();
        } else {
            self.err(
                "HAPL_LEX_INVALID_ESCAPE",
                "unterminated \\u{…} escape",
                esc_start,
                self.pos,
            );
            return '\u{FFFD}';
        }
        match u32::from_str_radix(&hex, 16).ok().and_then(char::from_u32) {
            Some(c) => c,
            None => {
                self.err(
                    "HAPL_LEX_INVALID_ESCAPE",
                    format!("invalid unicode escape \\u{{{hex}}}"),
                    esc_start,
                    self.pos,
                );
                '\u{FFFD}'
            }
        }
    }

    fn lex_char(&mut self, preceded_by_newline: bool) -> Token {
        let start = self.pos;
        macro_rules! make {
            ($kind:expr) => {
                Token {
                    kind: $kind,
                    span: self.span(start, self.pos),
                    preceded_by_newline,
                }
            };
        }
        self.bump_char(); // '
        let mut raw = String::new();
        match self.peek_char() {
            Some('\\') => {
                self.bump_char();
                match self.bump_char() {
                    Some('n') => raw.push_str("\\n"),
                    Some('r') => raw.push_str("\\r"),
                    Some('t') => raw.push_str("\\t"),
                    Some('0') => raw.push_str("\\0"),
                    Some('\\') => raw.push_str("\\\\"),
                    Some('\'') => raw.push_str("\\'"),
                    Some('u') => {
                        let c = self.lex_unicode_escape();
                        raw.push(c);
                    }
                    Some(other) => {
                        self.err(
                            "HAPL_LEX_INVALID_ESCAPE",
                            format!("invalid escape '\\{other}' in char literal"),
                            start,
                            self.pos,
                        );
                        raw.push(other);
                    }
                    None => {
                        self.err(
                            "HAPL_LEX_UNTERMINATED_CHAR",
                            "unterminated char literal",
                            start,
                            self.pos,
                        );
                    }
                }
            }
            Some('\'') | None => {
                self.err(
                    "HAPL_LEX_UNTERMINATED_CHAR",
                    "unterminated char literal",
                    start,
                    self.pos,
                );
            }
            Some(c) => {
                raw.push(c);
                self.bump_char();
            }
        }
        if self.peek_char() == Some('\'') {
            self.bump_char();
        } else {
            self.err(
                "HAPL_LEX_UNTERMINATED_CHAR",
                "unterminated char literal (expected closing '\\'')",
                start,
                self.pos,
            );
            // recover to the closing quote or newline
            while let Some(c) = self.peek_char() {
                if c == '\'' {
                    self.bump_char();
                    break;
                }
                if c == '\n' {
                    break;
                }
                self.bump_char();
            }
        }
        make!(TokenKind::CharLit(raw))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::span::SourceMap;

    fn lex(src: &str) -> (LexOutput, Interner) {
        let mut interner = Interner::new();
        let out = Lexer::new(src, FileId(0), 0, &mut interner).tokenize();
        (out, interner)
    }

    fn kinds(out: &LexOutput) -> Vec<String> {
        out.tokens.iter().map(|t| t.kind.describe()).collect()
    }

    #[test]
    fn tokenizes_declaration() {
        let (out, _) = lex("pub abstraction main of lambda() -> Int32 { 0 }");
        assert!(out.diagnostics.is_empty(), "{:?}", out.diagnostics);
        let ks = kinds(&out);
        assert_eq!(ks[0], "'pub'");
        assert_eq!(ks[1], "'abstraction'");
        assert!(ks.contains(&"'->'".to_string()));
        assert_eq!(*ks.last().unwrap(), "end of file");
    }

    #[test]
    fn numbers_and_ranges() {
        let (out, _) = lex("1..=10 0xFF 1_000 2.5e-3");
        assert!(out.diagnostics.is_empty());
        assert!(out.tokens.iter().any(|t| t.kind == TokenKind::DotDotEq));
        assert!(out
            .tokens
            .iter()
            .any(|t| matches!(t.kind, TokenKind::FloatLit(_))));
    }

    #[test]
    fn string_interpolation_splits_parts() {
        let (out, _) = lex("\"hi {name} and {x + 1}!\"");
        assert_eq!(out.diagnostics.len(), 0);
        match &out.tokens[0].kind {
            TokenKind::StrLit(parts) => {
                assert_eq!(parts.len(), 5);
                assert!(matches!(parts[1], RawStrPart::Expr { .. }));
            }
            other => panic!("expected string, got {other:?}"),
        }
    }

    #[test]
    fn unterminated_string_is_diagnostic_not_panic() {
        let (out, _) = lex("\"abc");
        assert!(out
            .diagnostics
            .iter()
            .any(|d| d.code == "HAPL_LEX_UNTERMINATED_STRING"));
    }

    #[test]
    fn invalid_suffix_diagnosed() {
        let (out, _) = lex("42s");
        assert!(out
            .diagnostics
            .iter()
            .any(|d| d.code == "HAPL_LEX_INVALID_NUMBER_SUFFIX"));
    }

    #[test]
    fn comments_recorded_and_skipped() {
        let (out, _) = lex("# hello\n## doc\n42 # trailing");
        assert_eq!(out.comments.len(), 3);
        assert!(out.comments[1].is_doc);
        assert!(out
            .tokens
            .iter()
            .any(|t| matches!(t.kind, TokenKind::IntLit(_))));
    }

    #[test]
    fn spans_are_byte_offsets() {
        let mut sources = SourceMap::new();
        let _ = sources.add(crate::span::SourceFile::new("t.hapl", "ab cd"));
        let (out, _) = lex("ab cd");
        let t2 = &out.tokens[1];
        assert_eq!((t2.span.start, t2.span.end), (3, 5));
    }
}
