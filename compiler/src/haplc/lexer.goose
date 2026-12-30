// Lexer for HAPL (spec/02 §2.1), ported from lexer.rs at 31fdee4.
// Tokens append to cx.toks, comments to cx.comments (unless suppressed
// for interpolation sub-lexing), diagnostics to cx.diags — the same
// order the Rust pipeline concatenates lex-then-parse diagnostics.
// String interpolations are captured as raw source; the parser
// sub-parses them span-correctly (base offset).
//
// Unicode note: Rust uses char::is_alphabetic/is_whitespace/
// is_alphanumeric (full Unicode tables). Goose works on bytes; we
// decode UTF-8 runes and classify with ASCII fast paths plus broad
// letter/space ranges. Corpus/stdlib/examples are ASCII; exotic
// scripts in identifiers are the known deviation risk (see
// spike-findings.md G2 notes). Invalid UTF-8 bytes decode as U+FFFD
// consuming one byte (the Rust driver rejects invalid UTF-8 files at
// read time; the Goose driver must validate at load — G5 task).

import std;
import cx;
import diag;

struct Lex {
    text:          u8[:] = "",
    file:          i64   = 0,
    base:          i64   = 0,
    pos:           i64   = 0,
    saw_nl:        bool  = false,
    sink_comments: bool  = true,
}

// Decode one UTF-8 rune at pos; returns (rune, byte_len). Invalid
// sequences yield (0xFFFD, 1).
fn utf8_at(text: u8[:], pos: i64) -> i64, i64 {
    if pos >= text.len { return -1, 0; }
    let b0 = text[pos] as i64;
    if b0 < 0x80 { return b0, 1; }
    var need = 0;
    var val = 0;
    if b0 >= 0xC2 && b0 <= 0xDF { need = 2; val = b0 & 0x1F; }
    else if b0 >= 0xE0 && b0 <= 0xEF { need = 3; val = b0 & 0x0F; }
    else if b0 >= 0xF0 && b0 <= 0xF4 { need = 4; val = b0 & 0x07; }
    else { return 0xFFFD, 1; }
    if pos + need > text.len { return 0xFFFD, 1; }
    var i = 1;
    while i < need {
        let b = text[pos + i] as i64;
        if b < 0x80 || b > 0xBF { return 0xFFFD, 1; }
        val = (val << 6) | (b & 0x3F);
        i += 1;
    }
    // Overlong / surrogate / out-of-range checks.
    if need == 3 && val < 0x800 { return 0xFFFD, 1; }
    if need == 4 && val < 0x10000 { return 0xFFFD, 1; }
    if val > 0x10FFFF || (val >= 0xD800 && val <= 0xDFFF) { return 0xFFFD, 1; }
    return val, need;
}

fn utf8_encode(out: u8[>..]&, r: i64) {
    if r < 0x80 {
        out.push(r as! u8);
    } else if r < 0x800 {
        out.push((0xC0 | (r >> 6)) as! u8);
        out.push((0x80 | (r & 0x3F)) as! u8);
    } else if r < 0x10000 {
        out.push((0xE0 | (r >> 12)) as! u8);
        out.push((0x80 | ((r >> 6) & 0x3F)) as! u8);
        out.push((0x80 | (r & 0x3F)) as! u8);
    } else {
        out.push((0xF0 | (r >> 18)) as! u8);
        out.push((0x80 | ((r >> 12) & 0x3F)) as! u8);
        out.push((0x80 | ((r >> 6) & 0x3F)) as! u8);
        out.push((0x80 | (r & 0x3F)) as! u8);
    }
}

fn rune_is_alpha(r: i64) -> bool {
    if r < 0x80 {
        return (r >= 'A' && r <= 'Z') || (r >= 'a' && r <= 'z');
    }
    // Broad letter ranges (approximation of Unicode Alphabetic).
    if r >= 0xAA && r <= 0xFF { return r != 0xB7 && r != 0xD7 && r != 0xF7; }
    if r >= 0x100 && r <= 0x24F { return true; }
    if r >= 0x370 && r <= 0x3FF { return true; }
    if r >= 0x400 && r <= 0x4FF { return true; }
    if r >= 0x500 && r <= 0x52F { return true; }
    if r >= 0x531 && r <= 0x58F { return true; }
    if r >= 0x5D0 && r <= 0x5EA { return true; }
    if r >= 0x621 && r <= 0x64A { return true; }
    if r >= 0x901 && r <= 0x939 { return true; }
    if r >= 0x3041 && r <= 0x30FF { return true; }
    if r >= 0x3400 && r <= 0x4DBF { return true; }
    if r >= 0x4E00 && r <= 0x9FFF { return true; }
    if r >= 0xAC00 && r <= 0xD7AF { return true; }
    if r >= 0xF900 && r <= 0xFAFF { return true; }
    return false;
}

fn rune_is_alnum(r: i64) -> bool {
    if r >= '0' && r <= '9' { return true; }
    if rune_is_alpha(r) { return true; }
    if r >= 0x660 && r <= 0x669 { return true; }
    if r >= 0x6F0 && r <= 0x6F9 { return true; }
    if r >= 0x966 && r <= 0x96F { return true; }
    return false;
}

fn rune_is_space(r: i64) -> bool {
    if r == ' ' || r == '\t' || r == '\n' || r == '\r' || r == 0x0B || r == 0x0C { return true; }
    if r == 0x85 || r == 0xA0 || r == 0x1680 { return true; }
    if r >= 0x2000 && r <= 0x200A { return true; }
    return r == 0x2028 || r == 0x2029 || r == 0x202F || r == 0x205F || r == 0x3000;
}

fn lx_rune(lx: Lex&) -> i64, i64 {
    return utf8_at(lx.text, lx.pos);
}

fn lx_byte(lx: Lex&, ahead: i64) -> i64 {
    let p = lx.pos + ahead;
    if p < 0 || p >= lx.text.len { return -1; }
    return lx.text[p];
}

fn lx_err(cx: Cx&, lx: Lex&, code: u8[:], msg: u8[:], start: i64, end: i64) {
    let idx = diag_error(cx, code, msg);
    diag_span(cx, idx, lx.file, lx.base + start, lx.base + end);
}

fn lx_skip_ws(cx: Cx&, lx: Lex&) {
    loop {
        let r, rlen = lx_rune(lx);
        if r < 0 { return; }
        if rune_is_space(r) {
            if r == '\n' { lx.saw_nl = true; }
            lx.pos += rlen;
            continue;
        }
        if r == '#' {
            let start = lx.pos;
            let is_doc = lx_byte(lx, 1) == '#' && lx_byte(lx, 2) != '#';
            lx.pos += rlen;
            while lx.pos < lx.text.len && lx.text[lx.pos] != '\n' {
                let _, l2 = lx_rune(lx);
                lx.pos += l2;
            }
            if lx.sink_comments {
                // trim_end: end offset after the last non-space rune.
                var end = start;
                var p = start;
                while p < lx.pos {
                    let rr, rl = utf8_at(lx.text, p);
                    if rr < 0 { break; }
                    if !rune_is_space(rr) { end = p + rl; }
                    p += rl;
                }
                let off, len = arena_put(lx.text[start..end]);
                cx.comments.push(CommentRec {
                    file: lx.file, start: lx.base + start, end: lx.base + lx.pos,
                    off:  off, len: len, is_doc: is_doc,
                });
            }
            continue;
        }
        return;
    }
}

fn lx_push(cx: Cx&, lx: Lex&, kind: i64, start: i64, end: i64, nl: bool, a: i64, b: i64, c: i64) {
    cx.toks.push(Tok {
        kind: kind, file: lx.file, start: lx.base + start, end: lx.base + end,
        nl:   nl, a: a, b: b, c: c,
    });
}

fn keyword_kind(s: u8[:]) -> i64 {
    if s == "pub" { return TK_PUB; }
    if s == "abstraction" { return TK_ABSTRACTION; }
    if s == "of" { return TK_OF; }
    if s == "opaque" { return TK_OPAQUEKW; }
    if s == "struct" { return TK_STRUCT; }
    if s == "enum" { return TK_ENUM; }
    if s == "interface" { return TK_INTERFACE; }
    if s == "lambda" { return TK_LAMBDA; }
    if s == "extern" { return TK_EXTERN; }
    if s == "from" { return TK_FROM; }
    if s == "use" { return TK_USE; }
    if s == "as" { return TK_AS; }
    if s == "bind" { return TK_BIND; }
    if s == "mut" { return TK_MUT; }
    if s == "requires" { return TK_REQUIRES; }
    if s == "ensures" { return TK_ENSURES; }
    if s == "invariant" { return TK_INVARIANT; }
    if s == "match" { return TK_MATCH; }
    if s == "if" { return TK_IF; }
    if s == "else" { return TK_ELSE; }
    if s == "while" { return TK_WHILE; }
    if s == "for" { return TK_FOR; }
    if s == "in" { return TK_IN; }
    if s == "return" { return TK_RETURN; }
    if s == "break" { return TK_BREAK; }
    if s == "continue" { return TK_CONTINUE; }
    if s == "region" { return TK_REGION; }
    if s == "unsafe" { return TK_UNSAFE; }
    if s == "inout" { return TK_INOUT; }
    if s == "comptime" { return TK_COMPTIME; }
    if s == "true" { return TK_TRUE; }
    if s == "false" { return TK_FALSE; }
    if s == "static_assert" { return TK_STATIC_ASSERT; }
    return -1;
}

fn tok_describe(kind: i64) -> u8[:] {
    if kind == TK_IDENT { return "identifier"; }
    if kind == TK_INTLIT { return "integer literal"; }
    if kind == TK_FLOATLIT { return "float literal"; }
    if kind == TK_STRLIT { return "string literal"; }
    if kind == TK_CHARLIT { return "char literal"; }
    if kind == TK_EOF { return "end of file"; }
    if kind == TK_PUB { return "'pub'"; }
    if kind == TK_ABSTRACTION { return "'abstraction'"; }
    if kind == TK_OF { return "'of'"; }
    if kind == TK_OPAQUEKW { return "'opaque'"; }
    if kind == TK_STRUCT { return "'struct'"; }
    if kind == TK_ENUM { return "'enum'"; }
    if kind == TK_INTERFACE { return "'interface'"; }
    if kind == TK_LAMBDA { return "'lambda'"; }
    if kind == TK_EXTERN { return "'extern'"; }
    if kind == TK_FROM { return "'from'"; }
    if kind == TK_USE { return "'use'"; }
    if kind == TK_AS { return "'as'"; }
    if kind == TK_BIND { return "'bind'"; }
    if kind == TK_MUT { return "'mut'"; }
    if kind == TK_REQUIRES { return "'requires'"; }
    if kind == TK_ENSURES { return "'ensures'"; }
    if kind == TK_INVARIANT { return "'invariant'"; }
    if kind == TK_MATCH { return "'match'"; }
    if kind == TK_IF { return "'if'"; }
    if kind == TK_ELSE { return "'else'"; }
    if kind == TK_WHILE { return "'while'"; }
    if kind == TK_FOR { return "'for'"; }
    if kind == TK_IN { return "'in'"; }
    if kind == TK_RETURN { return "'return'"; }
    if kind == TK_BREAK { return "'break'"; }
    if kind == TK_CONTINUE { return "'continue'"; }
    if kind == TK_REGION { return "'region'"; }
    if kind == TK_UNSAFE { return "'unsafe'"; }
    if kind == TK_INOUT { return "'inout'"; }
    if kind == TK_COMPTIME { return "'comptime'"; }
    if kind == TK_TRUE { return "'true'"; }
    if kind == TK_FALSE { return "'false'"; }
    if kind == TK_STATIC_ASSERT { return "'static_assert'"; }
    if kind == TK_PLUS { return "'+'"; }
    if kind == TK_MINUS { return "'-'"; }
    if kind == TK_STAR { return "'*'"; }
    if kind == TK_SLASH { return "'/'"; }
    if kind == TK_PERCENT { return "'%'"; }
    if kind == TK_EQEQ { return "'=='"; }
    if kind == TK_NOTEQ { return "'!='"; }
    if kind == TK_LT { return "'<'"; }
    if kind == TK_LTEQ { return "'<='"; }
    if kind == TK_GT { return "'>'"; }
    if kind == TK_GTEQ { return "'>='"; }
    if kind == TK_ANDAND { return "'&&'"; }
    if kind == TK_AMP { return "'&'"; }
    if kind == TK_OROR { return "'||'"; }
    if kind == TK_BANG { return "'!'"; }
    if kind == TK_ASSIGN { return "'='"; }
    if kind == TK_PLUSEQ { return "'+='"; }
    if kind == TK_MINUSEQ { return "'-='"; }
    if kind == TK_STAREQ { return "'*='"; }
    if kind == TK_SLASHEQ { return "'/='"; }
    if kind == TK_PERCENTEQ { return "'%='"; }
    if kind == TK_PIPE { return "'|'"; }
    if kind == TK_PIPEARROW { return "'|>'"; }
    if kind == TK_ARROW { return "'->'"; }
    if kind == TK_FATARROW { return "'=>'"; }
    if kind == TK_DOT { return "'.'"; }
    if kind == TK_DOTDOT { return "'..'"; }
    if kind == TK_DOTDOTEQ { return "'..='"; }
    if kind == TK_COMMA { return "','"; }
    if kind == TK_COLON { return "':'"; }
    if kind == TK_SEMI { return "';'"; }
    if kind == TK_LPAREN { return "'('"; }
    if kind == TK_RPAREN { return "')'"; }
    if kind == TK_LBRACKET { return "'['"; }
    if kind == TK_RBRACKET { return "']'"; }
    if kind == TK_LBRACE { return "'{'"; }
    if kind == TK_RBRACE { return "'}'"; }
    if kind == TK_QUESTION { return "'?'"; }
    if kind == TK_UNDERSCORE { return "'_'"; }
    return "?";
}

fn tok_is_operator(kind: i64) -> bool {
    return kind == TK_PLUS || kind == TK_MINUS || kind == TK_STAR || kind == TK_SLASH ||
        kind == TK_PERCENT || kind == TK_EQEQ || kind == TK_NOTEQ || kind == TK_LT ||
        kind == TK_LTEQ || kind == TK_GT || kind == TK_GTEQ || kind == TK_ANDAND ||
        kind == TK_OROR || kind == TK_BANG;
}

// Operator spelling for the operator table; "" when not an operator.
fn tok_op_spelling(kind: i64) -> u8[:] {
    if kind == TK_PLUS { return "+"; }
    if kind == TK_MINUS { return "-"; }
    if kind == TK_STAR { return "*"; }
    if kind == TK_SLASH { return "/"; }
    if kind == TK_PERCENT { return "%"; }
    if kind == TK_EQEQ { return "=="; }
    if kind == TK_NOTEQ { return "!="; }
    if kind == TK_LT { return "<"; }
    if kind == TK_LTEQ { return "<="; }
    if kind == TK_GT { return ">"; }
    if kind == TK_GTEQ { return ">="; }
    if kind == TK_ANDAND { return "&&"; }
    if kind == TK_OROR { return "||"; }
    if kind == TK_BANG { return "!"; }
    return "";
}

// \u{...} escape tail; the \u is already consumed. Appends the decoded
// rune (or U+FFFD) to out. esc_start is the position of the backslash.
fn lx_unicode_escape(cx: Cx&, lx: Lex&, out: u8[>..]&, esc_start: i64) {
    if lx.pos >= lx.text.len || lx.text[lx.pos] != '{' {
        lx_err(cx, lx, "HAPL_LEX_INVALID_ESCAPE", "expected '{' after \\u", esc_start, lx.pos);
        utf8_encode(out, 0xFFFD);
        return;
    }
    lx.pos += 1;
    var hex: u8[>..] = [];
    while lx.pos < lx.text.len {
        let c = lx.text[lx.pos];
        let is_hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
        if c == '}' { break; }
        if is_hex && hex.len < 6 {
            hex.push(c);
            lx.pos += 1;
        } else { break; }
    }
    if lx.pos < lx.text.len && lx.text[lx.pos] == '}' {
        lx.pos += 1;
    } else {
        lx_err(cx, lx, "HAPL_LEX_INVALID_ESCAPE", "unterminated \\u{…} escape", esc_start, lx.pos);
        utf8_encode(out, 0xFFFD);
        return;
    }
    var val: i64 = 0;
    var ok = hex.len > 0;
    for c in hex {
        val *= 16;
        if c >= '0' && c <= '9' { val += c - '0'; }
        else if c >= 'a' && c <= 'f' { val += c - 'a' + 10; }
        else { val += c - 'A' + 10; }
    }
    if ok && (val > 0x10FFFF || (val >= 0xD800 && val <= 0xDFFF)) { ok = false; }
    if ok {
        utf8_encode(out, val);
    } else {
        var msg: u8[>..] = [];
        format(msg, "invalid unicode escape \\u{", hex, "}");
        lx_err(cx, lx, "HAPL_LEX_INVALID_ESCAPE", msg, esc_start, lx.pos);
        utf8_encode(out, 0xFFFD);
    }
}

fn lx_number(cx: Cx&, lx: Lex&, nl: bool) {
    let start = lx.pos;
    let b0 = lx_byte(lx, 0);
    let b1 = lx_byte(lx, 1);
    if b0 == '0' && (b1 == 'x' || b1 == 'X' || b1 == 'b' || b1 == 'B') {
        let hex = b1 == 'x' || b1 == 'X';
        lx.pos += 2;
        while lx.pos < lx.text.len {
            let b = lx.text[lx.pos];
            let is_hex = (b >= '0' && b <= '9') || (b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F');
            let ok = is_hex || b == '_' || (!hex && (b == '0' || b == '1'));
            if ok { lx.pos += 1; } else { break; }
        }
        let off, len = arena_put(lx.text[start..lx.pos]);
        lx_push(cx, lx, TK_INTLIT, start, lx.pos, nl, off, len, 0);
        return;
    }
    while lx.pos < lx.text.len {
        let b = lx.text[lx.pos];
        if (b >= '0' && b <= '9') || b == '_' { lx.pos += 1; } else { break; }
    }
    var is_float = false;
    if lx_byte(lx, 0) == '.' {
        let b1c = lx_byte(lx, 1);
        if b1c >= '0' && b1c <= '9' {
            is_float = true;
            lx.pos += 1;
            while lx.pos < lx.text.len {
                let b = lx.text[lx.pos];
                if (b >= '0' && b <= '9') || b == '_' { lx.pos += 1; } else { break; }
            }
        }
    }
    let eb = lx_byte(lx, 0);
    if eb == 'e' || eb == 'E' {
        let save = lx.pos;
        lx.pos += 1;
        let sb = lx_byte(lx, 0);
        if sb == '+' || sb == '-' { lx.pos += 1; }
        let d0 = lx_byte(lx, 0);
        if d0 >= '0' && d0 <= '9' {
            is_float = true;
            while lx.pos < lx.text.len {
                let b = lx.text[lx.pos];
                if (b >= '0' && b <= '9') || b == '_' { lx.pos += 1; } else { break; }
            }
        } else {
            lx.pos = save;
        }
    }
    // Letter suffix: diagnose, consume, recover (Rust v1 behavior).
    let pr, pr_len = lx_rune(lx);
    if pr >= 0 && rune_is_alpha(pr) {
        let sstart = lx.pos;
        while lx.pos < lx.text.len {
            let r, rl = lx_rune(lx);
            if r >= 0 && (rune_is_alnum(r) || r == '_') { lx.pos += rl; } else { break; }
        }
        var msg: u8[>..] = [];
        format(msg, "invalid numeric suffix '", lx.text[sstart..lx.pos], "': suffixed literals are not supported (use Type.make!(value))");
        lx_err(cx, lx, "HAPL_LEX_INVALID_NUMBER_SUFFIX", msg, sstart, lx.pos);
    }
    let off, len = arena_put(lx.text[start..lx.pos]);
    if is_float {
        lx_push(cx, lx, TK_FLOATLIT, start, lx.pos, nl, off, len, 0);
    } else {
        lx_push(cx, lx, TK_INTLIT, start, lx.pos, nl, off, len, 0);
    }
}

fn lx_string(cx: Cx&, lx: Lex&, nl: bool) {
    let start = lx.pos;
    lx.pos += 1; // opening quote
    let part0 = cx.parts.len;
    var partn = 0;
    var text: u8[>..] = [];
    loop {
        if lx.pos >= lx.text.len {
            lx_err(cx, lx, "HAPL_LEX_UNTERMINATED_STRING", "unterminated string literal", start, lx.pos);
            break;
        }
        let c = lx.text[lx.pos];
        if c == '"' {
            lx.pos += 1;
            break;
        }
        if c == '\n' {
            lx_err(cx, lx, "HAPL_LEX_UNTERMINATED_STRING", "unterminated string literal (newline in string)", start, lx.pos);
            break;
        }
        if c == '\\' {
            let esc_start = lx.pos;
            lx.pos += 1;
            if lx.pos >= lx.text.len {
                lx_err(cx, lx, "HAPL_LEX_UNTERMINATED_STRING", "unterminated string literal", start, lx.pos);
                break;
            }
            let e = lx.text[lx.pos];
            lx.pos += 1;
            if e == 'n' { text.push('\n'); }
            else if e == 'r' { text.push('\r'); }
            else if e == 't' { text.push('\t'); }
            else if e == '"' { text.push('"'); }
            else if e == '\\' { text.push('\\'); }
            else if e == '0' { text.push(0); }
            else if e == '{' { text.push('{'); }
            else if e == '}' { text.push('}'); }
            else if e == 'u' { lx_unicode_escape(cx, lx, text, esc_start); }
            else {
                var msg: u8[>..] = [];
                msg.append("invalid escape '\\");
                msg.push(e);
                msg.push('\'');
                // Rust formats the char itself; single-byte escapes are the
                // only reachable case here (e is one byte).
                lx_err(cx, lx, "HAPL_LEX_INVALID_ESCAPE", msg, esc_start, lx.pos);
                text.push(e);
            }
            continue;
        }
        if c == '{' {
            if lx_byte(lx, 1) == '{' {
                lx.pos += 2;
                text.push('{');
                continue;
            }
            if text.len > 0 {
                let off, len = arena_put(text);
                cx.parts.push(StrPart { is_expr: false, off: off, len: len, file: lx.file, start: lx.base + start, end: lx.base + lx.pos, expr: -1 });
                partn += 1;
                text.clear();
            }
            lx.pos += 1; // {
            let expr_start = lx.pos;
            var depth = 1;
            var in_str = false;
            var escaped = false;
            var closed = false;
            while lx.pos < lx.text.len {
                let ch = lx.text[lx.pos];
                if in_str {
                    lx.pos += 1;
                    if escaped { escaped = false; }
                    else if ch == '\\' { escaped = true; }
                    else if ch == '"' { in_str = false; }
                    continue;
                }
                if ch == '"' {
                    in_str = true;
                    lx.pos += 1;
                } else if ch == '{' {
                    depth += 1;
                    lx.pos += 1;
                } else if ch == '}' {
                    depth -= 1;
                    if depth == 0 {
                        closed = true;
                        break;
                    }
                    lx.pos += 1;
                } else {
                    // advance one rune (Rust bumps chars)
                    let ur, rl = lx_rune(lx);
                    lx.pos += rl;
                }
            }
            let expr_end = lx.pos;
            if closed {
                lx.pos += 1; // }
            } else {
                lx_err(cx, lx, "HAPL_LEX_UNTERMINATED_INTERPOLATION", "unterminated string interpolation", expr_start, lx.pos);
            }
            let off, len = arena_put(lx.text[expr_start..expr_end]);
            cx.parts.push(StrPart { is_expr: true, off: off, len: len, file: lx.file, start: lx.base + expr_start, end: lx.base + expr_end, expr: -1 });
            partn += 1;
            continue;
        }
        if c == '}' {
            if lx_byte(lx, 1) == '}' { lx.pos += 2; } else { lx.pos += 1; }
            text.push('}');
            continue;
        }
        let ur, rl = lx_rune(lx);
        var i = 0;
        while i < rl { text.push(lx.text[lx.pos + i]); i += 1; }
        lx.pos += rl;
    }
    if text.len > 0 || partn == 0 {
        let off, len = arena_put(text);
        cx.parts.push(StrPart { is_expr: false, off: off, len: len, file: lx.file, start: lx.base + start, end: lx.base + lx.pos, expr: -1 });
        partn += 1;
    }
    lx_push(cx, lx, TK_STRLIT, start, lx.pos, nl, part0, partn, 0);
}

fn lx_char(cx: Cx&, lx: Lex&, nl: bool) {
    let start = lx.pos;
    lx.pos += 1; // '
    var raw: u8[>..] = [];
    if lx.pos < lx.text.len && lx.text[lx.pos] == '\\' {
        lx.pos += 1;
        if lx.pos < lx.text.len {
            let e = lx.text[lx.pos];
            lx.pos += 1;
            if e == 'n' { raw.append("\\n"); }
            else if e == 'r' { raw.append("\\r"); }
            else if e == 't' { raw.append("\\t"); }
            else if e == '0' { raw.append("\\0"); }
            else if e == '\\' { raw.append("\\\\"); }
            else if e == '\'' { raw.append("\\'"); }
            else if e == 'u' {
                // decode into a scratch builder, then copy its bytes as raw
                var scratch: u8[>..] = [];
                lx_unicode_escape(cx, lx, scratch, start);
                raw.append(scratch);
            } else {
                var msg: u8[>..] = [];
                msg.append("invalid escape '\\");
                msg.push(e);
                msg.append("' in char literal");
                lx_err(cx, lx, "HAPL_LEX_INVALID_ESCAPE", msg, start, lx.pos);
                raw.push(e);
            }
        } else {
            lx_err(cx, lx, "HAPL_LEX_UNTERMINATED_CHAR", "unterminated char literal", start, lx.pos);
        }
    } else if lx.pos >= lx.text.len || lx.text[lx.pos] == '\'' {
        lx_err(cx, lx, "HAPL_LEX_UNTERMINATED_CHAR", "unterminated char literal", start, lx.pos);
    } else {
        let ur, rl = lx_rune(lx);
        var i = 0;
        while i < rl { raw.push(lx.text[lx.pos + i]); i += 1; }
        lx.pos += rl;
    }
    if lx.pos < lx.text.len && lx.text[lx.pos] == '\'' {
        lx.pos += 1;
    } else {
        lx_err(cx, lx, "HAPL_LEX_UNTERMINATED_CHAR", "unterminated char literal (expected closing '\\'')", start, lx.pos);
        while lx.pos < lx.text.len {
            let c = lx.text[lx.pos];
            if c == '\'' {
                lx.pos += 1;
                break;
            }
            if c == '\n' { break; }
            let ur, rl = lx_rune(lx);
            lx.pos += rl;
        }
    }
    let off, len = arena_put(raw);
    lx_push(cx, lx, TK_CHARLIT, start, lx.pos, nl, off, len, 0);
}

// Lex one token (appended to cx.toks). Returns true if it was EOF.
fn lx_next(cx: Cx&, lx: Lex&) -> bool {
    lx_skip_ws(cx, lx);
    let start = lx.pos;
    let nl = lx.saw_nl;
    lx.saw_nl = false;
    if lx.pos >= lx.text.len {
        lx_push(cx, lx, TK_EOF, start, lx.pos, nl, -1, 0, 0);
        return true;
    }
    let r, rlen = lx_rune(lx);
    if r == '_' || rune_is_alpha(r) {
        let id_start = lx.pos;
        while lx.pos < lx.text.len {
            let rr, rl = lx_rune(lx);
            if rr == '_' || rune_is_alnum(rr) { lx.pos += rl; } else { break; }
        }
        let word = lx.text[id_start..lx.pos];
        if word == "_" {
            lx_push(cx, lx, TK_UNDERSCORE, start, lx.pos, nl, -1, 0, 0);
            return false;
        }
        let kw = keyword_kind(word);
        if kw >= 0 {
            lx_push(cx, lx, kw, start, lx.pos, nl, -1, 0, 0);
        } else {
            let sym = sym_intern(cx, word);
            lx_push(cx, lx, TK_IDENT, start, lx.pos, nl, sym, 0, 0);
        }
        return false;
    }
    if r >= '0' && r <= '9' {
        lx_number(cx, lx, nl);
        return false;
    }
    if r == '"' {
        lx_string(cx, lx, nl);
        return false;
    }
    if r == '\'' {
        lx_char(cx, lx, nl);
        return false;
    }
    // Punctuation / operators: one rune, then longest-match suffixes.
    lx.pos += rlen;
    let b1 = lx_byte(lx, 0);
    var kind = TK_COMMA;
    var matched = true;
    if r == '+' {
        if b1 == '=' { lx.pos += 1; kind = TK_PLUSEQ; } else { kind = TK_PLUS; }
    } else if r == '-' {
        if b1 == '=' { lx.pos += 1; kind = TK_MINUSEQ; }
        else if b1 == '>' { lx.pos += 1; kind = TK_ARROW; }
        else { kind = TK_MINUS; }
    } else if r == '*' {
        if b1 == '=' { lx.pos += 1; kind = TK_STAREQ; } else { kind = TK_STAR; }
    } else if r == '/' {
        if b1 == '=' { lx.pos += 1; kind = TK_SLASHEQ; } else { kind = TK_SLASH; }
    } else if r == '%' {
        if b1 == '=' { lx.pos += 1; kind = TK_PERCENTEQ; } else { kind = TK_PERCENT; }
    } else if r == '=' {
        if b1 == '=' { lx.pos += 1; kind = TK_EQEQ; }
        else if b1 == '>' { lx.pos += 1; kind = TK_FATARROW; }
        else { kind = TK_ASSIGN; }
    } else if r == '!' {
        if b1 == '=' { lx.pos += 1; kind = TK_NOTEQ; } else { kind = TK_BANG; }
    } else if r == '<' {
        if b1 == '=' { lx.pos += 1; kind = TK_LTEQ; } else { kind = TK_LT; }
    } else if r == '>' {
        if b1 == '=' { lx.pos += 1; kind = TK_GTEQ; } else { kind = TK_GT; }
    } else if r == '&' {
        if b1 == '&' { lx.pos += 1; kind = TK_ANDAND; } else { kind = TK_AMP; }
    } else if r == '|' {
        if b1 == '|' { lx.pos += 1; kind = TK_OROR; }
        else if b1 == '>' { lx.pos += 1; kind = TK_PIPEARROW; }
        else { kind = TK_PIPE; }
    } else if r == '.' {
        if b1 == '.' {
            lx.pos += 1;
            if lx_byte(lx, 0) == '=' { lx.pos += 1; kind = TK_DOTDOTEQ; }
            else { kind = TK_DOTDOT; }
        } else { kind = TK_DOT; }
    } else if r == '(' { kind = TK_LPAREN; }
    else if r == ')' { kind = TK_RPAREN; }
    else if r == '[' { kind = TK_LBRACKET; }
    else if r == ']' { kind = TK_RBRACKET; }
    else if r == '{' { kind = TK_LBRACE; }
    else if r == '}' { kind = TK_RBRACE; }
    else if r == ',' { kind = TK_COMMA; }
    else if r == ':' { kind = TK_COLON; }
    else if r == ';' { kind = TK_SEMI; }
    else if r == '?' { kind = TK_QUESTION; }
    else { matched = false; }
    if !matched {
        var msg: u8[>..] = [];
        format(msg, "unexpected character '");
        var i = start;
        while i < lx.pos { msg.push(lx.text[i]); i += 1; }
        msg.append("'");
        lx_err(cx, lx, "HAPL_LEX_UNEXPECTED_CHAR", msg, start, lx.pos);
        kind = TK_COMMA;
    }
    lx_push(cx, lx, kind, start, lx.pos, nl, -1, 0, 0);
    return false;
}

// Tokenize text (starting at byte offset `base` in file `file`) into
// cx.toks. Returns the index of the first appended token.
fn lex_tokenize(cx: Cx&, text: u8[:], file: i64, base: i64, sink_comments: bool) -> i64 {
    var lx = Lex { text: text, file: file, base: base, pos: 0, saw_nl: false, sink_comments: sink_comments };
    let first = cx.toks.len;
    loop {
        let done = lx_next(cx, lx);
        if done { break; }
        if cx.toks.len - first > 1000000 {
            // Defensive: lexer always advances, but never hang forever.
            lx_err(cx, lx, "HAPL_LEX_INTERNAL_LIMIT", "token limit exceeded; aborting lexing", lx.pos, lx.pos);
            break;
        }
    }
    return first;
}
