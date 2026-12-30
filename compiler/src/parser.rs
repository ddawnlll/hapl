//! Recoverable recursive-descent / precedence-climbing parser (spec/02).
//!
//! Never panics on invalid input: errors become diagnostics with recovery
//! at item/statement boundaries. String interpolations are sub-parsed with
//! span-correct offsets.

use crate::ast::*;
use crate::diagnostic::Diagnostic;
use crate::interner::{Interner, Symbol};
use crate::lexer::{Comment, Lexer, RawStrPart, Token, TokenKind};
use crate::span::{FileId, Span};

pub struct ParseOutput {
    pub program: Program,
    pub diagnostics: Vec<Diagnostic>,
    /// Next free ExprId after this parse (for multi-file id offsets).
    pub id_end: u32,
    /// Comments recorded by the lexer (for formatter/doc generation).
    pub comments: Vec<Comment>,
}

pub struct Parser<'a> {
    tokens: Vec<Token>,
    pos: usize,
    interner: &'a mut Interner,
    file: FileId,
    next_id: u32,
    depth: u32,
    diagnostics: Vec<Diagnostic>,
}

type PResult<T> = Option<T>;

impl<'a> Parser<'a> {
    pub fn new(tokens: Vec<Token>, interner: &'a mut Interner, file: FileId) -> Self {
        Parser::with_id_seed(tokens, interner, file, 0)
    }

    pub fn with_id_seed(
        tokens: Vec<Token>,
        interner: &'a mut Interner,
        file: FileId,
        id_seed: u32,
    ) -> Self {
        Parser {
            tokens,
            pos: 0,
            interner,
            file,
            next_id: id_seed,
            depth: 0,
            diagnostics: Vec::new(),
        }
    }

    // ---- token cursor helpers ----

    fn peek(&self) -> &TokenKind {
        &self.tokens[self.pos.min(self.tokens.len() - 1)].kind
    }

    fn peek_token(&self) -> &Token {
        &self.tokens[self.pos.min(self.tokens.len() - 1)]
    }

    fn peek_at(&self, ahead: usize) -> &TokenKind {
        let idx = (self.pos + ahead).min(self.tokens.len() - 1);
        &self.tokens[idx].kind
    }

    fn at_eof(&self) -> bool {
        matches!(self.peek(), TokenKind::Eof)
    }

    fn bump(&mut self) -> Token {
        let t = self.tokens[self.pos.min(self.tokens.len() - 1)].clone();
        if self.pos < self.tokens.len() - 1 {
            self.pos += 1;
        }
        t
    }

    fn eat(&mut self, kind: &TokenKind) -> bool {
        if self.peek() == kind {
            self.bump();
            true
        } else {
            false
        }
    }

    fn span_here(&self) -> Span {
        self.peek_token().span
    }

    fn err_expected(&mut self, expected: &str) {
        let tok = self.peek_token().clone();
        let mut d = Diagnostic::error(
            "HAPL_PARSE_EXPECTED",
            format!("expected {expected}, found {}", tok.kind.describe()),
        )
        .with_span(tok.span);
        d.children.push("help: this failed production was skipped; parsing continues at the next declaration or statement".to_string());
        self.diagnostics.push(d);
    }

    fn expect(&mut self, kind: &TokenKind, what: &str) -> PResult<Token> {
        if self.peek() == kind {
            Some(self.bump())
        } else {
            self.err_expected(what);
            None
        }
    }

    fn expect_ident(&mut self, what: &str) -> PResult<(Symbol, Span)> {
        if let TokenKind::Ident(sym) = self.peek().clone() {
            let t = self.bump();
            Some((sym, t.span))
        } else {
            self.err_expected(what);
            None
        }
    }

    /// Contextual keyword check by symbol text (which/with/operators/as is reserved).
    fn at_contextual(&self, word: &str) -> bool {
        if let TokenKind::Ident(sym) = self.peek() {
            self.interner.resolve(*sym) == Some(word)
        } else {
            false
        }
    }

    #[allow(dead_code)]
    fn eat_contextual(&mut self, word: &str) -> bool {
        if self.at_contextual(word) {
            self.bump();
            true
        } else {
            false
        }
    }

    fn fresh_id(&mut self) -> ExprId {
        let id = ExprId(self.next_id);
        self.next_id += 1;
        id
    }

    fn mk_expr(&mut self, span: Span, kind: ExprKind) -> Expr {
        Expr {
            id: self.fresh_id(),
            span,
            kind,
        }
    }

    // ---- recovery ----

    fn sync_item(&mut self) {
        self.depth = 0;
        // Advance to (but not past) the next plausible item start.
        loop {
            match self.peek() {
                TokenKind::Eof => break,
                TokenKind::Pub
                | TokenKind::Abstraction
                | TokenKind::From
                | TokenKind::StaticAssert => {
                    break;
                }
                _ => {
                    self.bump();
                }
            }
        }
    }

    fn sync_stmt(&mut self) {
        self.depth = 0;
        // Advance until a token that could start a statement on a fresh line,
        // a closing brace, or EOF. Always make progress if stuck on '}'.
        let start_pos = self.pos;
        loop {
            if matches!(self.peek(), TokenKind::Eof | TokenKind::RBrace) {
                break;
            }
            if self.pos > start_pos && self.peek_token().preceded_by_newline {
                break;
            }
            self.bump();
            if self.pos == start_pos {
                self.bump();
                break;
            }
        }
    }

    // ---- program / items ----

    pub fn parse_program(&mut self) -> ParseOutput {
        let mut items = Vec::new();
        while !self.at_eof() {
            let before = self.pos;
            match self.parse_item() {
                Some(item) => items.push(item),
                None => {
                    self.sync_item();
                    // guarantee progress
                    if self.pos == before && !self.at_eof() {
                        self.bump();
                    }
                }
            }
        }
        ParseOutput {
            program: Program { items },
            diagnostics: std::mem::take(&mut self.diagnostics),
            id_end: self.next_id,
            comments: Vec::new(), // filled by lex_and_parse_with via attach_comments
        }
    }

    fn parse_item(&mut self) -> PResult<Item> {
        match self.peek() {
            TokenKind::From => self.parse_import().map(Item::Import),
            TokenKind::StaticAssert => {
                let kw = self.bump();
                let expr = self.parse_expr()?;
                self.expect(&TokenKind::Comma, "',' after static_assert condition")?;
                let msg = self.expect_string_text("static_assert message string")?;
                Some(Item::StaticAssert {
                    span: Span {
                        file: kw.span.file,
                        start: kw.span.start,
                        end: self.peek_token().span.start,
                    },
                    expr: Box::new(expr),
                    message: msg,
                })
            }
            TokenKind::Pub | TokenKind::Abstraction => self.parse_decl().map(Item::Decl),
            TokenKind::Ident(sym) if self.interner.resolve(*sym) == Some("thread_local") => {
                self.parse_decl().map(Item::Decl)
            }
            _ => {
                self.err_expected(
                    "a declaration ('abstraction …'), import ('from … use …'), or 'static_assert'",
                );
                None
            }
        }
    }

    fn expect_string_text(&mut self, what: &str) -> PResult<String> {
        if let TokenKind::StrLit(parts) = self.peek().clone() {
            self.bump();
            let mut s = String::new();
            for p in &parts {
                match p {
                    RawStrPart::Text(t) => s.push_str(t),
                    RawStrPart::Expr { .. } => {
                        self.err_expectedwhat(what);
                        return None;
                    }
                }
            }
            Some(s)
        } else {
            self.err_expected(what);
            None
        }
    }

    fn err_expectedwhat(&mut self, what: &str) {
        // helper to reuse err_expected wording
        self.err_expected(what);
    }

    fn parse_import(&mut self) -> PResult<ImportDecl> {
        let from_tok = self.bump(); // from
        let path = self.expect_string_text("import path string after 'from'")?;
        self.expect(&TokenKind::Use, "'use' after import path")?;
        let mut names = Vec::new();
        loop {
            let (sym, span) = self.expect_ident("imported name")?;
            let bound = if self.eat(&TokenKind::As) {
                self.expect_ident("alias after 'as'")?.0
            } else {
                sym
            };
            names.push((bound, sym, span));
            if !self.eat(&TokenKind::Comma) {
                break;
            }
        }
        Some(ImportDecl {
            span: Span {
                file: from_tok.span.file,
                start: from_tok.span.start,
                end: self.peek_token().span.start,
            },
            path,
            names,
            resolved_file: None,
        })
    }

    fn parse_decl(&mut self) -> PResult<Decl> {
        let start_tok = self.peek_token().clone();
        let thread_local = self.eat_contextual("thread_local");
        let is_pub = self.eat(&TokenKind::Pub);
        self.expect(&TokenKind::Abstraction, "'abstraction'")?;
        let (name, name_span) = self.expect_ident("declaration name after 'abstraction'")?;
        let mut type_params = Vec::new();
        if self.eat(&TokenKind::LBracket) {
            loop {
                let (pname, pspan) = self.expect_ident("type parameter name")?;
                let bound = if self.eat(&TokenKind::Colon) {
                    Some(Box::new(self.parse_type()?))
                } else {
                    None
                };
                type_params.push(TypeParam {
                    name: pname,
                    span: pspan,
                    bound,
                });
                if !self.eat(&TokenKind::Comma) {
                    break;
                }
                if matches!(self.peek(), TokenKind::RBracket) {
                    break;
                }
            }
            self.expect(&TokenKind::RBracket, "']' after type parameters")?;
        }
        self.expect(&TokenKind::Of, "'of' after declaration name")?;
        let rhs = self.parse_decl_rhs()?;
        // Optional conformance declarations and method implementations.
        let mut conforms: Vec<TypeExpr> = Vec::new();
        let mut methods: Vec<MethodImpl> = Vec::new();
        loop {
            if self.eat_contextual("conforms") {
                conforms.push(self.parse_type()?);
            } else if self.at_contextual("methods") {
                self.bump();
                self.expect(&TokenKind::LBrace, "'{' after 'methods'")?;
                while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
                    let before = self.pos;
                    let (mname, mspan) = self.expect_ident("method name")?;
                    self.expect(&TokenKind::Colon, "':' after method name")?;
                    self.expect(&TokenKind::Lambda, "'lambda' in method implementation")?;
                    let params = self.parse_params()?;
                    let ret = if self.eat(&TokenKind::Arrow) {
                        Some(Box::new(self.parse_type()?))
                    } else {
                        None
                    };
                    let body = if matches!(self.peek(), TokenKind::LBrace) {
                        LambdaBody::Block(self.parse_block()?)
                    } else if self.eat(&TokenKind::Colon) {
                        LambdaBody::Expr(Box::new(self.parse_expr()?))
                    } else {
                        self.err_expected("block or ':' expression body for method");
                        break;
                    };
                    methods.push(MethodImpl {
                        name: mname,
                        name_span: mspan,
                        params,
                        ret,
                        body,
                    });
                    self.eat(&TokenKind::Comma);
                    if self.pos == before {
                        self.bump();
                    }
                }
                self.expect(&TokenKind::RBrace, "'}' after methods block")?;
            } else {
                break;
            }
        }
        Some(Decl {
            span: Span {
                file: start_tok.span.file,
                start: start_tok.span.start,
                end: self.peek_token().span.start,
            },
            is_pub,
            thread_local,
            name,
            name_span,
            type_params,
            rhs,
            conforms,
            methods,
        })
    }

    fn parse_contracts(&mut self, allow: &[ContractKind]) -> Vec<Contract> {
        let mut out = Vec::new();
        loop {
            let kind = match self.peek() {
                TokenKind::Requires => ContractKind::Requires,
                TokenKind::Ensures => ContractKind::Ensures,
                TokenKind::Invariant => ContractKind::Invariant,
                TokenKind::Ident(sym) if self.interner.resolve(*sym) == Some("allocation_free") => {
                    ContractKind::AllocationFree
                }
                TokenKind::Ident(sym) if self.interner.resolve(*sym) == Some("stack_budget") => {
                    ContractKind::StackBudget
                }
                TokenKind::Ident(sym) if self.interner.resolve(*sym) == Some("handle_budget") => {
                    ContractKind::HandleBudget
                }
                TokenKind::Ident(sym) if self.interner.resolve(*sym) == Some("alloc_budget") => {
                    ContractKind::AllocBudget
                }
                _ => break,
            };
            if !allow.contains(&kind) {
                break;
            }
            let kw = self.bump();
            let expr = match kind {
                ContractKind::AllocationFree => self.mk_expr(kw.span, ExprKind::BoolLit(true)),
                ContractKind::AllocBudget
                | ContractKind::StackBudget
                | ContractKind::HandleBudget => {
                    if !self.eat(&TokenKind::Colon) {
                        self.err_expected("':' after budget clause name");
                        break;
                    }
                    match self.parse_expr() {
                        Some(e) => e,
                        None => break,
                    }
                }
                _ => match self.parse_expr() {
                    Some(e) => e,
                    None => break,
                },
            };
            let mut message = None;
            if matches!(self.peek(), TokenKind::Else) {
                self.bump();
                message = self.expect_string_text("contract message string after 'else'");
            }
            out.push(Contract {
                kind,
                span: Span {
                    file: kw.span.file,
                    start: kw.span.start,
                    end: expr.span.end,
                },
                expr: Box::new(expr),
                message,
            });
        }
        out
    }

    fn parse_operators_block(&mut self) -> PResult<Vec<OperatorEntry>> {
        let mut operators = Vec::new();
        self.expect(&TokenKind::LBrace, "'{' after 'operators'")?;
        while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
            let before = self.pos;
            match self.parse_operator_entry() {
                Some(e) => operators.push(e),
                None => {
                    while !matches!(
                        self.peek(),
                        TokenKind::RBrace | TokenKind::Eof | TokenKind::Comma
                    ) {
                        self.bump();
                    }
                    self.eat(&TokenKind::Comma);
                }
            }
            if self.pos == before {
                self.bump();
            }
        }
        self.expect(&TokenKind::RBrace, "'}' after operators block")?;
        Some(operators)
    }

    fn parse_decl_rhs(&mut self) -> PResult<DeclRhs> {
        match self.peek().clone() {
            TokenKind::Struct => {
                self.bump();
                let repr_c = self.parse_repr_c()?;
                let fields = self.parse_field_list()?;
                let contracts = self.parse_contracts(&[
                    ContractKind::Ensures,
                    ContractKind::Invariant,
                    ContractKind::Requires,
                ]);
                Some(DeclRhs::Struct {
                    fields,
                    contracts,
                    repr_c,
                })
            }
            TokenKind::Enum => {
                self.bump();
                self.expect(&TokenKind::LBrace, "'{' after 'enum'")?;
                let mut variants = Vec::new();
                while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
                    let before = self.pos;
                    match self.parse_variant() {
                        Some(v) => variants.push(v),
                        None => {
                            while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
                                self.bump();
                            }
                        }
                    }
                    self.eat(&TokenKind::Comma);
                    if self.pos == before {
                        self.bump();
                    }
                }
                self.expect(&TokenKind::RBrace, "'}' after enum variants")?;
                let contracts = self.parse_contracts(&[
                    ContractKind::Ensures,
                    ContractKind::Invariant,
                    ContractKind::Requires,
                ]);
                Some(DeclRhs::Enum {
                    variants,
                    contracts,
                })
            }
            TokenKind::Interface => {
                self.bump();
                self.expect(&TokenKind::LBrace, "'{' after 'interface'")?;
                let mut methods = Vec::new();
                while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
                    let before = self.pos;
                    let (mname, mspan) = match self.expect_ident("interface method name") {
                        Some(x) => x,
                        None => break,
                    };
                    self.expect(&TokenKind::Colon, "':' after method name")?;
                    let ty = match self.parse_type() {
                        Some(t) => t,
                        None => break,
                    };
                    methods.push(MethodDecl {
                        name: mname,
                        name_span: mspan,
                        ty: Box::new(ty),
                    });
                    self.eat(&TokenKind::Comma);
                    if self.pos == before {
                        self.bump();
                    }
                }
                self.expect(&TokenKind::RBrace, "'}' after interface methods")?;
                Some(DeclRhs::Interface { methods })
            }
            TokenKind::Lambda => {
                let sig = self.parse_fn_sig()?;
                let contracts = self.parse_contracts(&[
                    ContractKind::Requires,
                    ContractKind::Ensures,
                    ContractKind::AllocationFree,
                    ContractKind::AllocBudget,
                    ContractKind::StackBudget,
                    ContractKind::HandleBudget,
                ]);
                let body = self.parse_block()?;
                Some(DeclRhs::Function {
                    sig,
                    contracts,
                    body,
                })
            }
            TokenKind::LParen => {
                // sugar: (params) -> Ret [contracts] block
                let sig = self.parse_sugar_sig()?;
                let contracts = self.parse_contracts(&[
                    ContractKind::Requires,
                    ContractKind::Ensures,
                    ContractKind::AllocationFree,
                    ContractKind::AllocBudget,
                    ContractKind::StackBudget,
                    ContractKind::HandleBudget,
                ]);
                let body = self.parse_block()?;
                Some(DeclRhs::Function {
                    sig,
                    contracts,
                    body,
                })
            }
            TokenKind::Extern => {
                self.bump();
                let symbol = self.expect_string_text("extern symbol string")?;
                let sig = self.parse_fn_sig()?;
                Some(DeclRhs::Extern { symbol, sig })
            }
            _ => {
                // opaque decl: abstraction X of ReprType opaque {operators/contracts…}
                // value decl:  abstraction x of Type = expr
                let ty = self.parse_type()?;
                if self.eat(&TokenKind::Opaque) {
                    let mut operators = Vec::new();
                    let mut contracts = Vec::new();
                    loop {
                        if self.at_contextual("operators") {
                            self.bump();
                            operators = self.parse_operators_block()?;
                        } else if matches!(
                            self.peek(),
                            TokenKind::Requires | TokenKind::Ensures | TokenKind::Invariant
                        ) {
                            contracts.extend(self.parse_contracts(&[
                                ContractKind::Ensures,
                                ContractKind::Invariant,
                                ContractKind::Requires,
                            ]));
                        } else {
                            break;
                        }
                    }
                    return Some(DeclRhs::Opaque {
                        repr: Box::new(ty),
                        operators,
                        contracts,
                    });
                }
                self.expect(&TokenKind::Assign, "'=' in value declaration (or 'opaque' after the representation type for a semantic type)")?;
                let value = self.parse_expr()?;
                Some(DeclRhs::Value {
                    ty: Box::new(ty),
                    value: Box::new(value),
                })
            }
        }
    }

    /// Optional `repr(C)` after `struct` (spec §6.4). `repr` is contextual.
    fn parse_repr_c(&mut self) -> PResult<bool> {
        if !self.at_contextual("repr") {
            return Some(false);
        }
        self.bump();
        self.expect(&TokenKind::LParen, "'(' after 'repr'")?;
        if !self.at_contextual("C") {
            self.err_expected("'C' inside repr(…)");
            return None;
        }
        self.bump();
        self.expect(&TokenKind::RParen, "')' after repr(C")?;
        Some(true)
    }

    fn parse_operator_entry(&mut self) -> PResult<OperatorEntry> {
        let optok = self.bump();
        let Some(op) = optok.kind.operator_spelling() else {
            self.err_expected("operator symbol in operators table");
            return None;
        };
        self.expect(&TokenKind::Colon, "':' after operator")?;
        let ty = self.parse_type()?;
        let mut implementation = None;
        if self.eat(&TokenKind::Assign) {
            implementation = Some(Box::new(self.parse_expr()?));
        }
        self.eat(&TokenKind::Comma);
        Some(OperatorEntry {
            op,
            span: optok.span,
            ty: Box::new(ty),
            implementation,
        })
    }

    fn parse_field_list(&mut self) -> PResult<Vec<FieldDecl>> {
        self.expect(&TokenKind::LBrace, "'{' to open field list")?;
        let mut fields = Vec::new();
        while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
            let before = self.pos;
            let (fname, fspan) = match self.expect_ident("field name") {
                Some(x) => x,
                None => break,
            };
            self.expect(&TokenKind::Colon, "':' after field name")?;
            let ty = match self.parse_type() {
                Some(t) => t,
                None => break,
            };
            fields.push(FieldDecl {
                name: fname,
                name_span: fspan,
                ty: Box::new(ty),
            });
            self.eat(&TokenKind::Comma);
            if self.pos == before {
                self.bump();
            }
        }
        self.expect(&TokenKind::RBrace, "'}' after field list")?;
        Some(fields)
    }

    fn parse_variant(&mut self) -> PResult<VariantDecl> {
        let (name, name_span) = self.expect_ident("enum variant name")?;
        let payload = match self.peek() {
            TokenKind::LParen => {
                self.bump();
                let mut tys = Vec::new();
                if !matches!(self.peek(), TokenKind::RParen) {
                    loop {
                        tys.push(self.parse_type()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                    }
                }
                self.expect(&TokenKind::RParen, "')' after variant payload types")?;
                VariantPayload::Tuple(tys)
            }
            TokenKind::Struct => {
                self.bump();
                VariantPayload::Struct(self.parse_field_list()?)
            }
            _ => VariantPayload::Unit,
        };
        Some(VariantDecl {
            name,
            name_span,
            payload,
        })
    }

    fn parse_params(&mut self) -> PResult<Vec<Param>> {
        self.expect(&TokenKind::LParen, "'(' starting parameter list")?;
        let mut params = Vec::new();
        if matches!(self.peek(), TokenKind::RParen) {
            self.bump();
            return Some(params);
        }
        loop {
            let inout = self.eat(&TokenKind::Inout);
            let (pname, pspan) = self.expect_ident("parameter name")?;
            let ty = if self.eat(&TokenKind::Colon) {
                Some(Box::new(self.parse_type()?))
            } else {
                None
            };
            params.push(Param {
                name: pname,
                name_span: pspan,
                inout,
                ty,
            });
            if !self.eat(&TokenKind::Comma) {
                break;
            }
            if matches!(self.peek(), TokenKind::RParen) {
                break;
            }
        }
        self.expect(&TokenKind::RParen, "')' after parameters")?;
        Some(params)
    }

    fn parse_fn_sig(&mut self) -> PResult<FnSig> {
        let kw = self.expect(&TokenKind::Lambda, "'lambda'")?;
        let params = self.parse_params()?;
        self.expect(&TokenKind::Arrow, "'->' result type in function signature")?;
        let ret = self.parse_type()?;
        Some(FnSig {
            span: Span {
                file: kw.span.file,
                start: kw.span.start,
                end: ret.span.end,
            },
            params,
            ret: Box::new(ret),
        })
    }

    fn parse_sugar_sig(&mut self) -> PResult<FnSig> {
        let start = self.span_here();
        let params = self.parse_params()?;
        self.expect(&TokenKind::Arrow, "'->' result type in function signature")?;
        let ret = self.parse_type()?;
        Some(FnSig {
            span: Span {
                file: start.file,
                start: start.start,
                end: ret.span.end,
            },
            params,
            ret: Box::new(ret),
        })
    }

    // ---- types ----

    fn parse_type(&mut self) -> PResult<TypeExpr> {
        let tok = self.peek_token().clone();
        match tok.kind.clone() {
            TokenKind::Star => {
                self.bump();
                // *const T | *mut T
                let mutable = if self.eat(&TokenKind::Mut) {
                    true
                } else if self.at_contextual("const") {
                    self.bump();
                    false
                } else {
                    self.err_expected("'const' or 'mut' after '*'");
                    return None;
                };
                let inner = self.parse_type()?;
                Some(TypeExpr {
                    span: Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: inner.span.end,
                    },
                    kind: TypeKind::Pointer {
                        mutable,
                        inner: Box::new(inner),
                    },
                })
            }
            TokenKind::Inout => {
                self.bump();
                let inner = self.parse_type()?;
                Some(TypeExpr {
                    span: Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: inner.span.end,
                    },
                    kind: TypeKind::Inout(Box::new(inner)),
                })
            }
            TokenKind::Lambda => {
                // fn type: lambda(params) -> ret
                self.bump();
                self.expect(&TokenKind::LParen, "'(' in function type")?;
                let mut params = Vec::new();
                if !matches!(self.peek(), TokenKind::RParen) {
                    loop {
                        params.push(self.parse_fn_param_type()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                        if matches!(self.peek(), TokenKind::RParen) {
                            break;
                        }
                    }
                }
                self.expect(&TokenKind::RParen, "')' in function type")?;
                self.expect(&TokenKind::Arrow, "'->' result in function type")?;
                let ret = self.parse_type()?;
                Some(TypeExpr {
                    span: Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: ret.span.end,
                    },
                    kind: TypeKind::Fn {
                        params,
                        ret: Box::new(ret),
                    },
                })
            }
            TokenKind::LBracket => {
                self.bump();
                let elem = self.parse_type()?;
                if self.eat(&TokenKind::Semi) {
                    let len = self.parse_expr()?;
                    let end = self.expect(&TokenKind::RBracket, "']' after array length")?;
                    Some(TypeExpr {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: end.span.end,
                        },
                        kind: TypeKind::Array {
                            elem: Box::new(elem),
                            len: Box::new(len),
                        },
                    })
                } else {
                    let end = self.expect(&TokenKind::RBracket, "']' after slice element type")?;
                    Some(TypeExpr {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: end.span.end,
                        },
                        kind: TypeKind::Slice(Box::new(elem)),
                    })
                }
            }
            TokenKind::LParen => {
                self.bump();
                if matches!(self.peek(), TokenKind::RParen) {
                    let end = self.bump();
                    if self.eat(&TokenKind::Arrow) {
                        // unit function type: () -> R
                        let ret = self.parse_type()?;
                        return Some(TypeExpr {
                            span: Span {
                                file: tok.span.file,
                                start: tok.span.start,
                                end: ret.span.end,
                            },
                            kind: TypeKind::Fn {
                                params: Vec::new(),
                                ret: Box::new(ret),
                            },
                        });
                    }
                    return Some(TypeExpr {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: end.span.end,
                        },
                        kind: TypeKind::Tuple(Vec::new()),
                    });
                }
                let mut tys = vec![self.parse_type()?];
                let mut is_tuple = false;
                while self.eat(&TokenKind::Comma) {
                    is_tuple = true;
                    if matches!(self.peek(), TokenKind::RParen | TokenKind::Arrow) {
                        break;
                    }
                    tys.push(self.parse_type()?);
                }
                let rp = self.expect(&TokenKind::RParen, "')' after parenthesised type")?;
                if self.eat(&TokenKind::Arrow) {
                    // bare function type: (A, B) -> R   (operator tables)
                    let ret = self.parse_type()?;
                    let params = tys
                        .into_iter()
                        .map(|ty| FnParamType {
                            name: None,
                            ty: Box::new(ty),
                        })
                        .collect();
                    return Some(TypeExpr {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: ret.span.end,
                        },
                        kind: TypeKind::Fn {
                            params,
                            ret: Box::new(ret),
                        },
                    });
                }
                let _ = is_tuple;
                if tys.len() == 1 {
                    let mut only = tys.into_iter().next().unwrap();
                    only.span.start = tok.span.start;
                    Some(only)
                } else {
                    Some(TypeExpr {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: rp.span.end,
                        },
                        kind: TypeKind::Tuple(tys),
                    })
                }
            }
            TokenKind::Ident(_) => {
                let (name, name_span) = self.expect_ident("type name")?;
                let mut args = Vec::new();
                let mut end = name_span.end;
                if self.eat(&TokenKind::LBracket) {
                    loop {
                        let a = self.parse_type()?;
                        args.push(a);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                        if matches!(self.peek(), TokenKind::RBracket) {
                            break;
                        }
                    }
                    let rb = self.expect(&TokenKind::RBracket, "']' after type arguments")?;
                    end = rb.span.end;
                }
                Some(TypeExpr {
                    span: Span {
                        file: name_span.file,
                        start: name_span.start,
                        end,
                    },
                    kind: TypeKind::Named {
                        name,
                        name_span,
                        args,
                    },
                })
            }
            _ => {
                self.err_expected("a type");
                None
            }
        }
    }

    fn parse_fn_param_type(&mut self) -> PResult<FnParamType> {
        // named param: Ident ":" type   (but not a generic type head followed by '[')
        if let TokenKind::Ident(sym) = self.peek() {
            if matches!(self.peek_at(1), TokenKind::Colon) {
                let name = *sym;
                self.bump();
                self.bump(); // colon
                let ty = self.parse_type()?;
                return Some(FnParamType {
                    name: Some(name),
                    ty: Box::new(ty),
                });
            }
        }
        let ty = self.parse_type()?;
        Some(FnParamType {
            name: None,
            ty: Box::new(ty),
        })
    }

    // ---- blocks & statements ----

    fn parse_block(&mut self) -> PResult<Block> {
        let open = self.expect(&TokenKind::LBrace, "'{' starting block")?;
        let mut stmts = Vec::new();
        loop {
            while self.eat(&TokenKind::Semi) {}
            if matches!(self.peek(), TokenKind::RBrace) {
                let close = self.bump();
                return Some(Block {
                    span: Span {
                        file: open.span.file,
                        start: open.span.start,
                        end: close.span.end,
                    },
                    stmts,
                    final_expr: None,
                });
            }
            if self.at_eof() {
                self.err_expected("'}' closing block");
                return Some(Block {
                    span: Span {
                        file: open.span.file,
                        start: open.span.start,
                        end: self.span_here().end,
                    },
                    stmts,
                    final_expr: None,
                });
            }
            let before = self.pos;
            match self.peek() {
                TokenKind::Bind | TokenKind::Return | TokenKind::Break | TokenKind::Continue => {
                    match self.parse_stmt() {
                        Some(s) => stmts.push(s),
                        None => self.sync_stmt(),
                    }
                }
                _ => match self.parse_expr() {
                    Some(expr) => {
                        if let ExprKind::Assign { target, op, value } = &expr.kind {
                            // convert to assignment statement (clone parts)
                            let (t, v, o, sp) = (
                                target.as_ref().clone(),
                                value.as_ref().clone(),
                                *op,
                                expr.span,
                            );
                            let _ = t;
                            stmts.push(Stmt::Assign {
                                span: sp,
                                target: Box::new(target.as_ref().clone()),
                                op: o,
                                value: Box::new(v),
                            });
                            continue;
                        }
                        if matches!(self.peek(), TokenKind::RBrace) {
                            let close_end = self.peek_token().span.end;
                            let sp = Span {
                                file: open.span.file,
                                start: open.span.start,
                                end: close_end,
                            };
                            self.bump();
                            return Some(Block {
                                span: sp,
                                stmts,
                                final_expr: Some(Box::new(expr)),
                            });
                        }
                        if matches!(self.peek(), TokenKind::Semi)
                            || self.peek_token().preceded_by_newline
                        {
                            stmts.push(Stmt::Expr(Box::new(expr)));
                            continue;
                        }
                        self.err_expected("statement separator (newline or ';')");
                        stmts.push(Stmt::Expr(Box::new(expr)));
                        self.sync_stmt();
                    }
                    None => self.sync_stmt(),
                },
            }
            if self.pos == before {
                self.bump();
            }
        }
    }

    fn parse_stmt(&mut self) -> PResult<Stmt> {
        let tok = self.peek_token().clone();
        match tok.kind {
            TokenKind::Bind => {
                self.bump();
                let mutable = self.eat(&TokenKind::Mut);
                let pattern = self.parse_pattern()?;
                let ty = if self.eat(&TokenKind::Colon) {
                    Some(Box::new(self.parse_type()?))
                } else {
                    None
                };
                self.expect(&TokenKind::Assign, "'=' in bind statement")?;
                let value = self.parse_expr()?;
                Some(Stmt::Bind {
                    span: Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: value.span.end,
                    },
                    mutable,
                    pattern,
                    ty,
                    value: Box::new(value),
                })
            }
            TokenKind::Return => {
                self.bump();
                let value = if matches!(
                    self.peek(),
                    TokenKind::RBrace | TokenKind::Semi | TokenKind::Eof
                ) || self.peek_token().preceded_by_newline
                {
                    None
                } else {
                    self.parse_expr().map(Box::new)
                };
                let end = value.as_ref().map(|v| v.span.end).unwrap_or(tok.span.end);
                Some(Stmt::Return {
                    span: Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    },
                    value,
                })
            }
            TokenKind::Break => {
                self.bump();
                Some(Stmt::Break { span: tok.span })
            }
            TokenKind::Continue => {
                self.bump();
                Some(Stmt::Continue { span: tok.span })
            }
            _ => {
                self.err_expected("statement");
                None
            }
        }
    }

    // ---- expressions (precedence climbing) ----

    fn parse_expr(&mut self) -> PResult<Expr> {
        self.parse_binary(1)
    }

    fn binop_of(kind: &TokenKind) -> Option<(BinOp, u8, bool)> {
        // (op, precedence, right_associative)
        Some(match kind {
            TokenKind::PipeArrow => (BinOp::Pipe, 2, false),
            TokenKind::OrOr => (BinOp::Or, 3, false),
            TokenKind::AndAnd => (BinOp::And, 4, false),
            TokenKind::EqEq => (BinOp::Eq, 5, false),
            TokenKind::NotEq => (BinOp::NotEq, 5, false),
            TokenKind::Lt => (BinOp::Lt, 6, false),
            TokenKind::LtEq => (BinOp::LtEq, 6, false),
            TokenKind::Gt => (BinOp::Gt, 6, false),
            TokenKind::GtEq => (BinOp::GtEq, 6, false),
            TokenKind::Plus => (BinOp::Add, 7, false),
            TokenKind::Minus => (BinOp::Sub, 7, false),
            TokenKind::Star => (BinOp::Mul, 8, false),
            TokenKind::Slash => (BinOp::Div, 8, false),
            TokenKind::Percent => (BinOp::Mod, 8, false),
            _ => return None,
        })
    }

    fn assignop_of(kind: &TokenKind) -> Option<AssignOp> {
        Some(match kind {
            TokenKind::Assign => AssignOp::Eq,
            TokenKind::PlusEq => AssignOp::AddEq,
            TokenKind::MinusEq => AssignOp::SubEq,
            TokenKind::StarEq => AssignOp::MulEq,
            TokenKind::SlashEq => AssignOp::DivEq,
            TokenKind::PercentEq => AssignOp::ModEq,
            _ => return None,
        })
    }

    fn parse_binary(&mut self, min_prec: u8) -> PResult<Expr> {
        self.depth += 1;
        if self.depth > 256 {
            let tok = self.peek_token().clone();
            self.diagnostics.push(
                Diagnostic::error(
                    "HAPL_PARSE_TOO_DEEP",
                    "expression nesting too deep (limit 256); simplify the expression",
                )
                .with_span(tok.span),
            );
            self.depth = self.depth.saturating_sub(1);
            return None;
        }
        let r = self.parse_binary_inner(min_prec);
        self.depth = self.depth.saturating_sub(1);
        r
    }

    fn parse_binary_inner(&mut self, min_prec: u8) -> PResult<Expr> {
        let mut left = self.parse_unary()?;
        loop {
            // assignment (prec 1, right-assoc)
            if min_prec <= 1 {
                if let Some(op) = Self::assignop_of(self.peek()) {
                    self.bump();
                    let value = self.parse_binary(1)?;
                    let span = Span {
                        file: left.span.file,
                        start: left.span.start,
                        end: value.span.end,
                    };
                    left = self.mk_expr(
                        span,
                        ExprKind::Assign {
                            target: Box::new(left),
                            op,
                            value: Box::new(value),
                        },
                    );
                    continue;
                }
            }
            let Some((op, prec, right_assoc)) = Self::binop_of(self.peek()) else {
                break;
            };
            if prec < min_prec {
                break;
            }
            self.bump();
            let rhs = self.parse_binary(if right_assoc { prec } else { prec + 1 })?;
            let span = Span {
                file: left.span.file,
                start: left.span.start,
                end: rhs.span.end,
            };
            left = self.mk_expr(
                span,
                ExprKind::BinOp {
                    op,
                    left: Box::new(left),
                    right: Box::new(rhs),
                },
            );
        }
        Some(left)
    }

    fn parse_unary(&mut self) -> PResult<Expr> {
        self.depth += 1;
        if self.depth > 512 {
            let tok = self.peek_token().clone();
            self.diagnostics.push(
                Diagnostic::error(
                    "HAPL_PARSE_TOO_DEEP",
                    "expression nesting too deep (limit 512); simplify the expression",
                )
                .with_span(tok.span),
            );
            self.depth = self.depth.saturating_sub(1);
            return None;
        }
        let r = self.parse_unary_inner();
        self.depth = self.depth.saturating_sub(1);
        r
    }

    fn parse_unary_inner(&mut self) -> PResult<Expr> {
        match self.peek() {
            TokenKind::Minus => {
                let t = self.bump();
                let e = self.parse_unary()?;
                let span = Span {
                    file: t.span.file,
                    start: t.span.start,
                    end: e.span.end,
                };
                Some(self.mk_expr(
                    span,
                    ExprKind::Unop {
                        op: UnOp::Neg,
                        expr: Box::new(e),
                    },
                ))
            }
            TokenKind::Bang => {
                let t = self.bump();
                let e = self.parse_unary()?;
                let span = Span {
                    file: t.span.file,
                    start: t.span.start,
                    end: e.span.end,
                };
                Some(self.mk_expr(
                    span,
                    ExprKind::Unop {
                        op: UnOp::Not,
                        expr: Box::new(e),
                    },
                ))
            }
            TokenKind::Star => {
                let t = self.bump();
                let e = self.parse_unary()?;
                let span = Span {
                    file: t.span.file,
                    start: t.span.start,
                    end: e.span.end,
                };
                let sym = self.interner.intern("read_ptr");
                let callee = Box::new(self.mk_expr(t.span, ExprKind::Ident(sym)));
                Some(self.mk_expr(
                    span,
                    ExprKind::Call {
                        callee,
                        args: vec![CallArg {
                            inout: false,
                            expr: Box::new(e),
                        }],
                    },
                ))
            }
            TokenKind::Amp => {
                let t = self.bump();
                let mutable = self.eat(&TokenKind::Mut);
                let e = self.parse_unary()?;
                let span = Span {
                    file: t.span.file,
                    start: t.span.start,
                    end: e.span.end,
                };
                let sym = self
                    .interner
                    .intern(if mutable { "addr_of_mut" } else { "addr_of" });
                let callee = Box::new(self.mk_expr(t.span, ExprKind::Ident(sym)));
                Some(self.mk_expr(
                    span,
                    ExprKind::Call {
                        callee,
                        args: vec![CallArg {
                            inout: false,
                            expr: Box::new(e),
                        }],
                    },
                ))
            }
            _ => self.parse_postfix(),
        }
    }

    fn parse_postfix(&mut self) -> PResult<Expr> {
        let mut expr = self.parse_primary()?;
        loop {
            // A '(' or '[' on a following line starts a new statement/final
            // expression (e.g. a tuple/grouped final expression), it does
            // not continue this postfix chain across the newline.
            if matches!(self.peek(), TokenKind::LParen | TokenKind::LBracket)
                && self.peek_token().preceded_by_newline
            {
                break;
            }
            match self.peek().clone() {
                TokenKind::LParen => {
                    self.bump();
                    let mut args = Vec::new();
                    if !matches!(self.peek(), TokenKind::RParen) {
                        loop {
                            let inout = self.eat(&TokenKind::Inout);
                            let e = self.parse_expr()?;
                            args.push(CallArg {
                                inout,
                                expr: Box::new(e),
                            });
                            if !self.eat(&TokenKind::Comma) {
                                break;
                            }
                            if matches!(self.peek(), TokenKind::RParen) {
                                break;
                            }
                        }
                    }
                    let rp = self.expect(&TokenKind::RParen, "')' after call arguments")?;
                    let span = Span {
                        file: expr.span.file,
                        start: expr.span.start,
                        end: rp.span.end,
                    };
                    expr = self.mk_expr(
                        span,
                        ExprKind::Call {
                            callee: Box::new(expr),
                            args,
                        },
                    );
                }
                TokenKind::LBracket => {
                    self.bump();
                    let idx = self.parse_expr()?;
                    if self.eat(&TokenKind::DotDot) {
                        let hi = self.parse_expr()?;
                        let rb = self.expect(&TokenKind::RBracket, "']' after slice range")?;
                        let span = Span {
                            file: expr.span.file,
                            start: expr.span.start,
                            end: rb.span.end,
                        };
                        expr = self.mk_expr(
                            span,
                            ExprKind::SliceRange {
                                base: Box::new(expr),
                                lo: Box::new(idx),
                                hi: Box::new(hi),
                            },
                        );
                        continue;
                    }
                    let rb = self.expect(&TokenKind::RBracket, "']' after index")?;
                    let span = Span {
                        file: expr.span.file,
                        start: expr.span.start,
                        end: rb.span.end,
                    };
                    expr = self.mk_expr(
                        span,
                        ExprKind::Index {
                            base: Box::new(expr),
                            index: Box::new(idx),
                        },
                    );
                }
                TokenKind::Dot => {
                    self.bump();
                    // tuple projection: .0 .1 ...
                    if let TokenKind::IntLit(raw) = self.peek().clone() {
                        let itok = self.bump();
                        let name = self.interner.intern(&raw);
                        let span = Span {
                            file: expr.span.file,
                            start: expr.span.start,
                            end: itok.span.end,
                        };
                        expr = self.mk_expr(
                            span,
                            ExprKind::Member {
                                base: Box::new(expr),
                                name,
                                name_span: itok.span,
                            },
                        );
                        continue;
                    }
                    let (name, name_span) = self.expect_ident("member name after '.'")?;
                    let span = Span {
                        file: expr.span.file,
                        start: expr.span.start,
                        end: name_span.end,
                    };
                    expr = self.mk_expr(
                        span,
                        ExprKind::Member {
                            base: Box::new(expr),
                            name,
                            name_span,
                        },
                    );
                }
                TokenKind::Question => {
                    let t = self.bump();
                    let span = Span {
                        file: expr.span.file,
                        start: expr.span.start,
                        end: t.span.end,
                    };
                    expr = self.mk_expr(span, ExprKind::Try(Box::new(expr)));
                }
                TokenKind::Ident(_) if self.at_contextual("with") => {
                    self.bump();
                    let fields = self.parse_field_inits()?;
                    let end = fields
                        .last()
                        .map(|f| f.value.span.end)
                        .unwrap_or(expr.span.end);
                    let span = Span {
                        file: expr.span.file,
                        start: expr.span.start,
                        end,
                    };
                    expr = self.mk_expr(
                        span,
                        ExprKind::With {
                            base: Box::new(expr),
                            fields,
                        },
                    );
                }
                _ => break,
            }
        }
        Some(expr)
    }

    fn parse_field_inits(&mut self) -> PResult<Vec<FieldInit>> {
        self.expect(&TokenKind::LBrace, "'{' starting field initialisers")?;
        let mut fields = Vec::new();
        while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
            let before = self.pos;
            let (fname, fspan) = match self.expect_ident("field name") {
                Some(x) => x,
                None => break,
            };
            self.expect(&TokenKind::Colon, "':' after field name")?;
            let value = match self.parse_expr() {
                Some(v) => v,
                None => break,
            };
            fields.push(FieldInit {
                name: fname,
                name_span: fspan,
                value: Box::new(value),
            });
            self.eat(&TokenKind::Comma);
            if self.pos == before {
                self.bump();
            }
        }
        self.expect(&TokenKind::RBrace, "'}' after field initialisers")?;
        Some(fields)
    }

    fn parse_primary(&mut self) -> PResult<Expr> {
        let tok = self.peek_token().clone();
        match tok.kind.clone() {
            TokenKind::IntLit(raw) => {
                self.bump();
                Some(self.mk_expr(tok.span, ExprKind::IntLit(raw)))
            }
            TokenKind::FloatLit(raw) => {
                self.bump();
                Some(self.mk_expr(tok.span, ExprKind::FloatLit(raw)))
            }
            TokenKind::CharLit(raw) => {
                self.bump();
                Some(self.mk_expr(tok.span, ExprKind::CharLit(raw)))
            }
            TokenKind::True => {
                self.bump();
                Some(self.mk_expr(tok.span, ExprKind::BoolLit(true)))
            }
            TokenKind::False => {
                self.bump();
                Some(self.mk_expr(tok.span, ExprKind::BoolLit(false)))
            }
            TokenKind::StrLit(parts) => {
                self.bump();
                self.build_string_expr(tok.span, parts)
            }
            TokenKind::Ident(sym) => {
                // Vec literal: vec![a, b, ...]
                if self.interner.resolve(sym) == Some("vec")
                    && matches!(self.peek_at(1), TokenKind::Bang)
                    && matches!(self.peek_at(2), TokenKind::LBracket)
                {
                    self.bump(); // vec
                    self.bump(); // !
                    self.bump(); // [
                    let mut elems = Vec::new();
                    if !matches!(self.peek(), TokenKind::RBracket) {
                        loop {
                            elems.push(self.parse_expr()?);
                            if !self.eat(&TokenKind::Comma) {
                                break;
                            }
                            if matches!(self.peek(), TokenKind::RBracket) {
                                break;
                            }
                        }
                    }
                    let rb = self.expect(&TokenKind::RBracket, "']' after vec literal")?;
                    let span = Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: rb.span.end,
                    };
                    return Some(self.mk_expr(span, ExprKind::VecLit(elems)));
                }
                // Type which { … } construction?
                let lookahead_which = matches!(self.peek_at(1), TokenKind::Ident(_)) && {
                    // check second token text without consuming
                    if let TokenKind::Ident(s2) = self.peek_at(1) {
                        self.interner.resolve(*s2) == Some("which")
                    } else {
                        false
                    }
                };
                if lookahead_which && matches!(self.peek_at(2), TokenKind::LBrace) {
                    let name_tok = self.bump();
                    self.bump(); // which
                    let fields = self.parse_field_inits()?;
                    let end = fields
                        .last()
                        .map(|f| f.value.span.end)
                        .unwrap_or(tok.span.end);
                    let span = Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    };
                    return Some(self.mk_expr(
                        span,
                        ExprKind::Construct {
                            type_name: sym,
                            type_span: name_tok.span,
                            fields,
                        },
                    ));
                }
                self.bump();
                Some(self.mk_expr(tok.span, ExprKind::Ident(sym)))
            }
            TokenKind::LParen => {
                self.bump();
                if matches!(self.peek(), TokenKind::RParen) {
                    let end = self.bump();
                    let span = Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: end.span.end,
                    };
                    return Some(self.mk_expr(span, ExprKind::Tuple(Vec::new())));
                }
                let first = self.parse_expr()?;
                if self.eat(&TokenKind::Comma) {
                    let mut elems = vec![first];
                    loop {
                        if matches!(self.peek(), TokenKind::RParen) {
                            break;
                        }
                        elems.push(self.parse_expr()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                    }
                    let rp = self.expect(&TokenKind::RParen, "')' after tuple")?;
                    let span = Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: rp.span.end,
                    };
                    return Some(self.mk_expr(span, ExprKind::Tuple(elems)));
                }
                let rp = self.expect(&TokenKind::RParen, "')' after grouped expression")?;
                let mut grouped = first;
                grouped.span.end = rp.span.end;
                Some(grouped)
            }
            TokenKind::LBracket => {
                self.bump();
                let mut elems = Vec::new();
                if !matches!(self.peek(), TokenKind::RBracket) {
                    loop {
                        elems.push(self.parse_expr()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                        if matches!(self.peek(), TokenKind::RBracket) {
                            break;
                        }
                    }
                }
                let rb = self.expect(&TokenKind::RBracket, "']' after array literal")?;
                let span = Span {
                    file: tok.span.file,
                    start: tok.span.start,
                    end: rb.span.end,
                };
                Some(self.mk_expr(span, ExprKind::Array(elems)))
            }
            TokenKind::LBrace => {
                let b = self.parse_block()?;
                let span = b.span;
                Some(self.mk_expr(span, ExprKind::Block(b)))
            }
            TokenKind::Lambda => {
                let sig_start = tok.span;
                self.bump();
                let params = self.parse_params()?;
                let ret = if self.eat(&TokenKind::Arrow) {
                    Some(Box::new(self.parse_type()?))
                } else {
                    None
                };
                let body = if matches!(self.peek(), TokenKind::LBrace) {
                    LambdaBody::Block(self.parse_block()?)
                } else if self.eat(&TokenKind::Colon) {
                    LambdaBody::Expr(Box::new(self.parse_expr()?))
                } else {
                    self.err_expected("':' expression or block body after lambda parameters");
                    return None;
                };
                let end = match &body {
                    LambdaBody::Expr(e) => e.span.end,
                    LambdaBody::Block(b) => b.span.end,
                };
                let ty_end = ret.as_ref().map(|r| r.span.end).unwrap_or(end);
                let _ = ty_end;
                Some(self.mk_expr(
                    Span {
                        file: sig_start.file,
                        start: sig_start.start,
                        end,
                    },
                    ExprKind::Lambda { params, ret, body },
                ))
            }
            TokenKind::If => {
                self.bump();
                let cond = self.parse_expr()?;
                let then_block = self.parse_block()?;
                let else_expr = if self.eat(&TokenKind::Else) {
                    if matches!(self.peek(), TokenKind::If) {
                        Some(Box::new(self.parse_primary()?))
                    } else {
                        let b = self.parse_block()?;
                        let sp = b.span;
                        Some(Box::new(self.mk_expr(sp, ExprKind::Block(b))))
                    }
                } else {
                    None
                };
                let end = else_expr
                    .as_ref()
                    .map(|e| e.span.end)
                    .unwrap_or(then_block.span.end);
                Some(self.mk_expr(
                    Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    },
                    ExprKind::If {
                        cond: Box::new(cond),
                        then_block,
                        else_expr,
                    },
                ))
            }
            TokenKind::Match => {
                self.bump();
                let scrutinee = self.parse_expr()?;
                self.expect(&TokenKind::LBrace, "'{' starting match arms")?;
                let mut arms = Vec::new();
                while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
                    let before = self.pos;
                    match self.parse_match_arm() {
                        Some(a) => arms.push(a),
                        None => {
                            while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
                                self.bump();
                            }
                            break;
                        }
                    }
                    self.eat(&TokenKind::Comma);
                    if self.pos == before {
                        self.bump();
                    }
                }
                let rb = self.expect(&TokenKind::RBrace, "'}' closing match")?;
                Some(self.mk_expr(
                    Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: rb.span.end,
                    },
                    ExprKind::Match {
                        scrutinee: Box::new(scrutinee),
                        arms,
                    },
                ))
            }
            TokenKind::While => {
                self.bump();
                let cond = self.parse_expr()?;
                let body = self.parse_block()?;
                let end = body.span.end;
                Some(self.mk_expr(
                    Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    },
                    ExprKind::While {
                        cond: Box::new(cond),
                        body,
                    },
                ))
            }
            TokenKind::For => {
                self.bump();
                let pattern = self.parse_pattern()?;
                self.expect(&TokenKind::In, "'in' in for loop")?;
                let iter = self.parse_expr()?;
                let body = self.parse_block()?;
                let end = body.span.end;
                Some(self.mk_expr(
                    Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    },
                    ExprKind::For {
                        pattern,
                        iter: Box::new(iter),
                        body,
                    },
                ))
            }
            TokenKind::Region => {
                self.bump();
                let b = self.parse_block()?;
                let end = b.span.end;
                Some(self.mk_expr(
                    Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    },
                    ExprKind::Region(b),
                ))
            }
            TokenKind::Unsafe => {
                self.bump();
                let b = self.parse_block()?;
                let end = b.span.end;
                Some(self.mk_expr(
                    Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    },
                    ExprKind::Unsafe(b),
                ))
            }
            TokenKind::Comptime => {
                self.bump();
                let e = self.parse_unary()?;
                let end = e.span.end;
                Some(self.mk_expr(
                    Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end,
                    },
                    ExprKind::Comptime(Box::new(e)),
                ))
            }
            _ => {
                self.err_expected("an expression");
                None
            }
        }
    }

    fn parse_match_arm(&mut self) -> PResult<MatchArm> {
        let start = self.span_here();
        let pattern = self.parse_pattern()?;
        let guard = if self.eat(&TokenKind::If) {
            Some(Box::new(self.parse_expr()?))
        } else {
            None
        };
        self.expect(&TokenKind::FatArrow, "'=>' after match pattern")?;
        let expr = self.parse_expr()?;
        Some(MatchArm {
            span: Span {
                file: start.file,
                start: start.start,
                end: expr.span.end,
            },
            pattern,
            guard,
            expr: Box::new(expr),
        })
    }

    fn build_string_expr(&mut self, span: Span, parts: Vec<RawStrPart>) -> PResult<Expr> {
        let mut out: Vec<StrPart> = Vec::new();
        let mut has_expr = false;
        for part in parts {
            match part {
                RawStrPart::Text(t) => out.push(StrPart {
                    span,
                    kind: StrPartKind::Text(t),
                }),
                RawStrPart::Expr { src, span: espan } => {
                    has_expr = true;
                    // sub-lex + sub-parse the interpolation source
                    let lexed =
                        Lexer::new(&src, self.file, espan.start as usize, self.interner).tokenize();
                    self.diagnostics.extend(lexed.diagnostics);
                    let mut sub = Parser::new(lexed.tokens, self.interner, self.file);
                    // share the id counter range by seeding from ours, then adopt back
                    sub.next_id = self.next_id;
                    let expr = match sub.parse_expr() {
                        Some(e) => e,
                        None => {
                            self.diagnostics.append(&mut sub.diagnostics);
                            continue;
                        }
                    };
                    self.next_id = sub.next_id;
                    self.diagnostics.append(&mut sub.diagnostics);
                    out.push(StrPart {
                        span: espan,
                        kind: StrPartKind::Expr(Box::new(expr)),
                    });
                }
            }
        }
        if !has_expr {
            let mut s = String::new();
            for p in &out {
                if let StrPartKind::Text(t) = &p.kind {
                    s.push_str(t);
                }
            }
            return Some(self.mk_expr(span, ExprKind::StrLit(s)));
        }
        Some(self.mk_expr(span, ExprKind::Interp(out)))
    }

    // ---- patterns ----

    fn parse_pattern(&mut self) -> PResult<Pattern> {
        let first = self.parse_pattern_atom()?;
        if matches!(self.peek(), TokenKind::Pipe) {
            let mut alts = vec![first];
            while self.eat(&TokenKind::Pipe) {
                alts.push(self.parse_pattern_atom()?);
            }
            let end = alts.last().unwrap().span.end;
            let span = Span {
                file: alts[0].span.file,
                start: alts[0].span.start,
                end,
            };
            return Some(Pattern {
                span,
                kind: PatternKind::Or(alts),
            });
        }
        Some(first)
    }

    fn parse_pattern_atom(&mut self) -> PResult<Pattern> {
        let tok = self.peek_token().clone();
        let pat = match tok.kind.clone() {
            TokenKind::Underscore => {
                self.bump();
                Pattern {
                    span: tok.span,
                    kind: PatternKind::Wildcard,
                }
            }
            TokenKind::IntLit(raw) => {
                self.bump();
                Pattern {
                    span: tok.span,
                    kind: PatternKind::IntLit(raw),
                }
            }
            TokenKind::FloatLit(raw) => {
                self.bump();
                Pattern {
                    span: tok.span,
                    kind: PatternKind::FloatLit(raw),
                }
            }
            TokenKind::StrLit(parts) => {
                self.bump();
                let mut s = String::new();
                for p in &parts {
                    if let RawStrPart::Text(t) = p {
                        s.push_str(t);
                    }
                }
                Pattern {
                    span: tok.span,
                    kind: PatternKind::StrLit(s),
                }
            }
            TokenKind::CharLit(raw) => {
                self.bump();
                Pattern {
                    span: tok.span,
                    kind: PatternKind::CharLit(raw),
                }
            }
            TokenKind::True => {
                self.bump();
                Pattern {
                    span: tok.span,
                    kind: PatternKind::BoolLit(true),
                }
            }
            TokenKind::False => {
                self.bump();
                Pattern {
                    span: tok.span,
                    kind: PatternKind::BoolLit(false),
                }
            }
            TokenKind::Minus => {
                // negative numeric literal pattern
                self.bump();
                let inner = self.parse_pattern_atom()?;
                let neg = match inner.kind {
                    PatternKind::IntLit(r) => Pattern {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: inner.span.end,
                        },
                        kind: PatternKind::IntLit(format!("-{r}")),
                    },
                    PatternKind::FloatLit(r) => Pattern {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: inner.span.end,
                        },
                        kind: PatternKind::FloatLit(format!("-{r}")),
                    },
                    _ => {
                        self.err_expected("numeric literal after '-' in pattern");
                        return None;
                    }
                };
                neg
            }
            TokenKind::LParen => {
                self.bump();
                let mut pats = vec![self.parse_pattern()?];
                while self.eat(&TokenKind::Comma) {
                    if matches!(self.peek(), TokenKind::RParen) {
                        break;
                    }
                    pats.push(self.parse_pattern()?);
                }
                let rp = self.expect(&TokenKind::RParen, "')' after pattern")?;
                if pats.len() == 1 {
                    let mut only = pats.into_iter().next().unwrap();
                    only.span.end = rp.span.end;
                    only
                } else {
                    Pattern {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: rp.span.end,
                        },
                        kind: PatternKind::Tuple(pats),
                    }
                }
            }
            TokenKind::LBracket => {
                self.bump();
                let mut pats = Vec::new();
                if !matches!(self.peek(), TokenKind::RBracket) {
                    loop {
                        pats.push(self.parse_pattern()?);
                        if !self.eat(&TokenKind::Comma) {
                            break;
                        }
                        if matches!(self.peek(), TokenKind::RBracket) {
                            break;
                        }
                    }
                }
                let rb = self.expect(&TokenKind::RBracket, "']' after array pattern")?;
                Pattern {
                    span: Span {
                        file: tok.span.file,
                        start: tok.span.start,
                        end: rb.span.end,
                    },
                    kind: PatternKind::Array(pats),
                }
            }
            TokenKind::Ident(sym) => {
                self.bump();
                let mut sym = sym;
                let mut tok = tok.clone();
                // qualified variant: Type.Variant  /  Type.Variant(args)
                if matches!(self.peek(), TokenKind::Dot) {
                    if let TokenKind::Ident(vsym) = self.peek_at(1).clone() {
                        self.bump(); // .
                        let vtok = self.bump();
                        sym = vsym;
                        tok = vtok;
                    }
                }
                if matches!(self.peek(), TokenKind::LParen) {
                    self.bump();
                    let mut args = Vec::new();
                    if !matches!(self.peek(), TokenKind::RParen) {
                        loop {
                            args.push(self.parse_pattern()?);
                            if !self.eat(&TokenKind::Comma) {
                                break;
                            }
                            if matches!(self.peek(), TokenKind::RParen) {
                                break;
                            }
                        }
                    }
                    let rp =
                        self.expect(&TokenKind::RParen, "')' after variant pattern arguments")?;
                    Pattern {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: rp.span.end,
                        },
                        kind: PatternKind::Variant {
                            name: sym,
                            name_span: tok.span,
                            args,
                        },
                    }
                } else if matches!(self.peek(), TokenKind::Struct) {
                    self.bump();
                    self.expect(&TokenKind::LBrace, "'{' after 'struct' in pattern")?;
                    let mut fields = Vec::new();
                    let mut rest = false;
                    while !matches!(self.peek(), TokenKind::RBrace | TokenKind::Eof) {
                        if matches!(self.peek(), TokenKind::DotDot) {
                            self.bump();
                            rest = true;
                            break;
                        }
                        let (fname, fspan) = match self.expect_ident("field name in pattern") {
                            Some(x) => x,
                            None => break,
                        };
                        let fpat = if self.eat(&TokenKind::Colon) {
                            match self.parse_pattern() {
                                Some(p) => p,
                                None => break,
                            }
                        } else {
                            Pattern {
                                span: fspan,
                                kind: PatternKind::Binder(fname),
                            }
                        };
                        fields.push((fname, fspan, fpat));
                        self.eat(&TokenKind::Comma);
                    }
                    let rb = self.expect(&TokenKind::RBrace, "'}' after struct pattern")?;
                    Pattern {
                        span: Span {
                            file: tok.span.file,
                            start: tok.span.start,
                            end: rb.span.end,
                        },
                        kind: PatternKind::StructVariant {
                            name: sym,
                            name_span: tok.span,
                            fields,
                            rest,
                        },
                    }
                } else if sym_is_upper(self.interner, sym) {
                    // Bare uppercase name = unit variant (checked in resolution
                    // against enum declarations; parser records Variant).
                    Pattern {
                        span: tok.span,
                        kind: PatternKind::Variant {
                            name: sym,
                            name_span: tok.span,
                            args: Vec::new(),
                        },
                    }
                } else {
                    Pattern {
                        span: tok.span,
                        kind: PatternKind::Binder(sym),
                    }
                }
            }
            _ => {
                self.err_expected("a pattern");
                return None;
            }
        };
        // range pattern: lit .. [=] lit
        if matches!(self.peek(), TokenKind::DotDot | TokenKind::DotDotEq)
            && is_literal_pattern(&pat.kind)
        {
            let inclusive = matches!(self.peek(), TokenKind::DotDotEq);
            self.bump();
            let hi = self.parse_pattern_atom()?;
            let end = hi.span.end;
            return Some(Pattern {
                span: Span {
                    file: pat.span.file,
                    start: pat.span.start,
                    end,
                },
                kind: PatternKind::Range {
                    lo: Box::new(pat),
                    hi: Box::new(hi),
                    inclusive,
                },
            });
        }
        Some(pat)
    }
}

fn sym_is_upper(interner: &Interner, sym: Symbol) -> bool {
    interner
        .resolve(sym)
        .map(|s| s.chars().next().is_some_and(|c| c.is_uppercase()))
        .unwrap_or(false)
}

fn is_literal_pattern(kind: &PatternKind) -> bool {
    matches!(
        kind,
        PatternKind::IntLit(_)
            | PatternKind::FloatLit(_)
            | PatternKind::CharLit(_)
            | PatternKind::BoolLit(_)
    )
}

/// Convenience: lex + parse one source text. Returns (program, all diagnostics
/// from lexing and parsing, interner) so callers can resolve names.
pub fn lex_and_parse(text: &str, file: FileId) -> (ParseOutput, Interner, Vec<Diagnostic>) {
    let mut interner = Interner::new();
    let lexed = Lexer::new(text, file, 0, &mut interner).tokenize();
    let lex_diags = lexed.diagnostics;
    let comments = lexed.comments;
    let mut parser = Parser::new(lexed.tokens, &mut interner, file);
    let mut out = parser.parse_program();
    out.comments = comments;
    (out, interner, lex_diags)
}

/// Like [`lex_and_parse`] but with a caller-owned interner (multi-module
/// loading shares one interner across files so symbols unify).
pub fn lex_and_parse_with(
    text: &str,
    file: FileId,
    interner: &mut Interner,
    id_seed: u32,
) -> (ParseOutput, Vec<Diagnostic>) {
    let lexed = Lexer::new(text, file, 0, interner).tokenize();
    let lex_diags = lexed.diagnostics;
    let comments = lexed.comments;
    let mut parser = Parser::with_id_seed(lexed.tokens, interner, file, id_seed);
    let mut out = parser.parse_program();
    out.comments = comments;
    (out, lex_diags)
}
