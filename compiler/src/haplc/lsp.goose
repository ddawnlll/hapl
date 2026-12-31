// Minimal JSON parser for LSP (ported from the Json/JsonParser in
// lsp.rs): just enough generic JSON to walk requests — objects,
// arrays, strings (with \u escapes + surrogate pairs), numbers
// (kept as text), bools, null. Nodes live in arena lists.

import std;
import cx;

const JK_NULL: i64 = 0;
const JK_BOOL: i64 = 1;
const JK_NUM:  i64 = 2;
const JK_STR:  i64 = 3;
const JK_ARR:  i64 = 4;
const JK_OBJ:  i64 = 5;

struct JNode {
    kind:  i64 = 0,
    soff:  i64 = 0,
    slen:  i64 = 0,
    kid0:  i64 = -1,
    kidn:  i64 = 0,
    next:  i64 = -1,
    koff:  i64 = 0,
    klen:  i64 = 0,
}

root struct JStore {
    nodes: JNode[>..] = [],
}

root struct JParser {
    data: u8[>..] = [],
    pos:  i64     = 0,
    ok:   bool    = true,
}

fn json_new_node(st: JStore&, kind: i64, soff: i64, slen: i64) -> i64 {
    let idx = st.nodes.len;
    st.nodes.push(JNode { kind: kind, soff: soff, slen: slen, kid0: -1, kidn: 0, next: -1, koff: 0, klen: 0 });
    return idx;
}

fn json_node_text(st: JStore&, idx: i64) -> u8[:] {
    if idx < 0 || idx >= st.nodes.len { return ""; }
    return arena_slice(st.nodes[idx].soff, st.nodes[idx].slen);
}

fn json_node_key(st: JStore&, idx: i64) -> u8[:] {
    if idx < 0 || idx >= st.nodes.len { return ""; }
    return arena_slice(st.nodes[idx].koff, st.nodes[idx].klen);
}

fn json_get(st: JStore&, obj: i64, key: u8[:]) -> i64 {
    if obj < 0 || obj >= st.nodes.len { return -1; }
    if st.nodes[obj].kind != JK_OBJ { return -1; }
    var cur = st.nodes[obj].kid0;
    while cur >= 0 {
        if json_node_key(st, cur) == key { return cur; }
        cur = st.nodes[cur].next;
    }
    return -1;
}

fn json_as_u64(st: JStore&, idx: i64) -> i64 {
    if idx < 0 || idx >= st.nodes.len { return -1; }
    if st.nodes[idx].kind != JK_NUM { return -1; }
    let t = json_node_text(st, idx);
    var i = 0;
    var neg = false;
    if i < t.len && t[i] == '-' {
        neg = true;
        i += 1;
    }
    var v: i64 = 0;
    var any = false;
    while i < t.len && t[i] >= '0' && t[i] <= '9' {
        v = v * 10 + (t[i] - '0');
        any = true;
        i += 1;
    }
    if !any || neg { return -1; }
    if i < t.len && (t[i] == '.' || t[i] == 'e' || t[i] == 'E') {
        // integer-valued floats truncate like the Rust as-cast
    }
    return v;
}

fn jp_ws(p: JParser&) {
    while p.pos < p.data.len {
        let c = p.data[p.pos];
        if c == ' ' || c == '\t' || c == '\n' || c == '\r' {
            p.pos += 1;
        } else {
            break;
        }
    }
}

fn jp_peek(p: JParser&) -> i64 {
    if p.pos >= p.data.len { return -1; }
    return p.data[p.pos];
}

fn jp_utf8_put(out: u8[>..]&, cp_in: i64) {
    var cp = cp_in;
    if cp < 0 { cp = 0xFFFD; }
    if cp < 0x80 {
        out.push(cp as u8);
    } else if cp < 0x800 {
        out.push(0xC0 | (cp >> 6) as u8);
        out.push(0x80 | (cp & 0x3F) as u8);
    } else if cp < 0x10000 {
        out.push(0xE0 | (cp >> 12) as u8);
        out.push(0x80 | ((cp >> 6) & 0x3F) as u8);
        out.push(0x80 | (cp & 0x3F) as u8);
    } else {
        out.push(0xF0 | (cp >> 18) as u8);
        out.push(0x80 | ((cp >> 12) & 0x3F) as u8);
        out.push(0x80 | ((cp >> 6) & 0x3F) as u8);
        out.push(0x80 | (cp & 0x3F) as u8);
    }
}

fn jp_hex4(p: JParser&) -> i64 {
    if p.pos + 4 > p.data.len {
        p.ok = false;
        return 0;
    }
    var v: i64 = 0;
    var i = 0;
    while i < 4 {
        let c = p.data[p.pos + i];
        var d: i64 = -1;
        if c >= '0' && c <= '9' { d = c - '0'; }
        else if c >= 'a' && c <= 'f' { d = c - 'a' + 10; }
        else if c >= 'A' && c <= 'F' { d = c - 'A' + 10; }
        else { p.ok = false; return 0; }
        v = v * 16 + d;
        i += 1;
    }
    p.pos += 4;
    return v;
}

// Parse a JSON string starting at the opening quote. Returns
// (off, len) of the decoded text in the arena; p.ok=false on error.
fn jp_string(p: JParser&) -> i64, i64 {
    var out: u8[>..] = [];
    p.pos += 1; // opening quote
    while p.ok {
        if p.pos >= p.data.len {
            p.ok = false;
            break;
        }
        let c = p.data[p.pos];
        if c == '"' {
            p.pos += 1;
            break;
        }
        if c == '\\' {
            p.pos += 1;
            if p.pos >= p.data.len {
                p.ok = false;
                break;
            }
            let e = p.data[p.pos];
            p.pos += 1;
            if e == 'n' { out.push('\n'); }
            else if e == 't' { out.push('\t'); }
            else if e == 'r' { out.push('\r'); }
            else if e == '"' { out.push('"'); }
            else if e == '\\' { out.push('\\'); }
            else if e == '/' { out.push('/'); }
            else if e == 'b' { out.push(8); }
            else if e == 'f' { out.push(12); }
            else if e == 'u' {
                let cp = jp_hex4(p);
                if !p.ok { break; }
                if cp >= 0xD800 && cp < 0xDC00 {
                    var combined = -1;
                    if p.pos + 1 < p.data.len && p.data[p.pos] == '\\' && p.data[p.pos + 1] == 'u' {
                        p.pos += 2;
                        let lo = jp_hex4(p);
                        if p.ok && lo >= 0xDC00 && lo < 0xE000 {
                            combined = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                        }
                    }
                    if combined >= 0 {
                        jp_utf8_put(out, combined);
                    } else {
                        jp_utf8_put(out, 0xFFFD);
                    }
                } else {
                    jp_utf8_put(out, cp);
                }
            } else {
                p.ok = false;
                break;
            }
        } else {
            out.push(c);
            p.pos += 1;
        }
    }
    if !p.ok { return 0, 0; }
    return arena_put(out);
}

recursive fn jp_value(p: JParser&, st: JStore&) -> i64 {
    jp_ws(p);
    let c = jp_peek(p);
    if c < 0 {
        p.ok = false;
        return -1;
    }
    if c == '{' {
        p.pos += 1;
        let obj = json_new_node(st, JK_OBJ, 0, 0);
        jp_ws(p);
        if jp_peek(p) == '}' {
            p.pos += 1;
            return obj;
        }
        var tail = -1;
        loop {
            jp_ws(p);
            if jp_peek(p) != '"' {
                p.ok = false;
                return -1;
            }
            let koff, klen = jp_string(p);
            if !p.ok { return -1; }
            jp_ws(p);
            if jp_peek(p) != ':' {
                p.ok = false;
                return -1;
            }
            p.pos += 1;
            let child = jp_value(p, st);
            if !p.ok { return -1; }
            st.nodes[child].koff = koff;
            st.nodes[child].klen = klen;
            if tail < 0 {
                st.nodes[obj].kid0 = child;
            } else {
                st.nodes[tail].next = child;
            }
            tail = child;
            st.nodes[obj].kidn += 1;
            jp_ws(p);
            let nc = jp_peek(p);
            if nc == ',' {
                p.pos += 1;
                continue;
            }
            if nc == '}' {
                p.pos += 1;
                break;
            }
            p.ok = false;
            return -1;
        }
        return obj;
    }
    if c == '[' {
        p.pos += 1;
        let arr = json_new_node(st, JK_ARR, 0, 0);
        jp_ws(p);
        if jp_peek(p) == ']' {
            p.pos += 1;
            return arr;
        }
        var tail2 = -1;
        loop {
            let child2 = jp_value(p, st);
            if !p.ok { return -1; }
            if tail2 < 0 {
                st.nodes[arr].kid0 = child2;
            } else {
                st.nodes[tail2].next = child2;
            }
            tail2 = child2;
            st.nodes[arr].kidn += 1;
            jp_ws(p);
            let nc2 = jp_peek(p);
            if nc2 == ',' {
                p.pos += 1;
                continue;
            }
            if nc2 == ']' {
                p.pos += 1;
                break;
            }
            p.ok = false;
            return -1;
        }
        return arr;
    }
    if c == '"' {
        let soff, slen = jp_string(p);
        if !p.ok { return -1; }
        return json_new_node(st, JK_STR, soff, slen);
    }
    if c == 't' {
        if p.pos + 4 <= p.data.len && p.data[p.pos..p.pos + 4] == "true" {
            p.pos += 4;
            return json_new_node(st, JK_BOOL, 1, 0);
        }
        p.ok = false;
        return -1;
    }
    if c == 'f' {
        if p.pos + 5 <= p.data.len && p.data[p.pos..p.pos + 5] == "false" {
            p.pos += 5;
            return json_new_node(st, JK_BOOL, 0, 0);
        }
        p.ok = false;
        return -1;
    }
    if c == 'n' {
        if p.pos + 4 <= p.data.len && p.data[p.pos..p.pos + 4] == "null" {
            p.pos += 4;
            return json_new_node(st, JK_NULL, 0, 0);
        }
        p.ok = false;
        return -1;
    }
    let start = p.pos;
    while p.pos < p.data.len {
        let ch = p.data[p.pos];
        let is_num = (ch >= '0' && ch <= '9') || ch == '-' || ch == '+' || ch == '.' || ch == 'e' || ch == 'E';
        if !is_num { break; }
        p.pos += 1;
    }
    if p.pos == start {
        p.ok = false;
        return -1;
    }
    let noff, nlen = arena_put(p.data[start..p.pos]);
    return json_new_node(st, JK_NUM, noff, nlen);
}

fn json_parse(st: JStore&, text: u8[:]) -> i64 {
    var p = JParser {};
    p.data.append(text);
    let root = jp_value(p, st);
    if !p.ok { return -1; }
    jp_ws(p);
    if p.pos != p.data.len { return -1; }
    return root;
}

// UTF-16 code units in the first `byte_count` bytes of a UTF-8 line
// (byte_count clamped to a char boundary, like Rust utf16_col).
fn utf16_col_of(line: u8[:], byte_count: i64) -> i64 {
    var upto = byte_count;
    if upto > line.len { upto = line.len; }
    if upto < 0 { upto = 0; }
    var units: i64 = 0;
    var i = 0;
    while i < upto {
        let c = line[i];
        var adv: i64 = 1;
        var cp: i64 = c;
        if c >= 0xF0 { adv = 4; cp = c & 0x07; }
        else if c >= 0xE0 { adv = 3; cp = c & 0x0F; }
        else if c >= 0xC0 { adv = 2; cp = c & 0x1F; }
        var k = 1;
        while k < adv && i + k < line.len {
            cp = (cp << 6) | (line[i + k] & 0x3F);
            k += 1;
        }
        if cp > 0xFFFF { units += 2; }
        else { units += 1; }
        i += adv;
    }
    return units;
}

// Byte offset within a UTF-8 line for a UTF-16 column (mirrors
// Rust utf16_to_byte): first char index whose unit offset >= col.
fn utf16_to_byte_of(line: u8[:], u16col: i64) -> i64 {
    var units: i64 = 0;
    var i = 0;
    while i < line.len {
        if units >= u16col { return i; }
        let c = line[i];
        var adv: i64 = 1;
        var cp: i64 = c;
        if c >= 0xF0 { adv = 4; cp = c & 0x07; }
        else if c >= 0xE0 { adv = 3; cp = c & 0x0F; }
        else if c >= 0xC0 { adv = 2; cp = c & 0x1F; }
        var k = 1;
        while k < adv && i + k < line.len {
            cp = (cp << 6) | (line[i + k] & 0x3F);
            k += 1;
        }
        if cp > 0xFFFF { units += 2; }
        else { units += 1; }
        i += adv;
    }
    return line.len;
}
