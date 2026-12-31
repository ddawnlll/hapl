// Compilation state for the Goose haplc: one Cx passed by reference to
// every phase. All stores are grow-only arrays of fixed-size structs
// addressed by i64 indices (no stored references), so indices (scalars)
// may be held across recursive calls (Goose §7.8). Strings live in two
// global arenas; nodes store (offset,len) or Symbol ids, never slices
// into per-file text. This mirrors the Rust structs in
// compiler/src/{span,interner,lexer,ast,diagnostic}.rs at 31fdee4.

import std;
import dictionary;

// Interned strings (symbols, literal text, diagnostic strings) and
// source texts. Globals so slices into them are rooted at globals and
// can be stored in Cx fields. Append-only; cleared only when a whole
// Cx is discarded (LSP re-analysis).
var g_arena:     u8[>..] = [];
var g_src_arena: u8[>..] = [];

// ---- token kinds (order mirrors Rust TokenKind) ----
const TK_EOF:           i64 = 0;
const TK_IDENT:         i64 = 1;
const TK_INTLIT:        i64 = 2;
const TK_FLOATLIT:      i64 = 3;
const TK_STRLIT:        i64 = 4;
const TK_CHARLIT:       i64 = 5;
const TK_PUB:           i64 = 6;
const TK_ABSTRACTION:   i64 = 7;
const TK_OF:            i64 = 8;
const TK_OPAQUEKW:      i64 = 9;
const TK_STRUCT:        i64 = 10;
const TK_ENUM:          i64 = 11;
const TK_INTERFACE:     i64 = 12;
const TK_LAMBDA:        i64 = 13;
const TK_EXTERN:        i64 = 14;
const TK_FROM:          i64 = 15;
const TK_USE:           i64 = 16;
const TK_AS:            i64 = 17;
const TK_BIND:          i64 = 18;
const TK_MUT:           i64 = 19;
const TK_REQUIRES:      i64 = 20;
const TK_ENSURES:       i64 = 21;
const TK_INVARIANT:     i64 = 22;
const TK_MATCH:         i64 = 23;
const TK_IF:            i64 = 24;
const TK_ELSE:          i64 = 25;
const TK_WHILE:         i64 = 26;
const TK_FOR:           i64 = 27;
const TK_IN:            i64 = 28;
const TK_RETURN:        i64 = 29;
const TK_BREAK:         i64 = 30;
const TK_CONTINUE:      i64 = 31;
const TK_REGION:        i64 = 32;
const TK_UNSAFE:        i64 = 33;
const TK_INOUT:         i64 = 34;
const TK_COMPTIME:      i64 = 35;
const TK_TRUE:          i64 = 36;
const TK_FALSE:         i64 = 37;
const TK_STATIC_ASSERT: i64 = 38;
const TK_PLUS:          i64 = 39;
const TK_MINUS:         i64 = 40;
const TK_STAR:          i64 = 41;
const TK_SLASH:         i64 = 42;
const TK_PERCENT:       i64 = 43;
const TK_EQEQ:          i64 = 44;
const TK_NOTEQ:         i64 = 45;
const TK_LT:            i64 = 46;
const TK_LTEQ:          i64 = 47;
const TK_GT:            i64 = 48;
const TK_GTEQ:          i64 = 49;
const TK_ANDAND:        i64 = 50;
const TK_AMP:           i64 = 51;
const TK_OROR:          i64 = 52;
const TK_BANG:          i64 = 53;
const TK_ASSIGN:        i64 = 54;
const TK_PLUSEQ:        i64 = 55;
const TK_MINUSEQ:       i64 = 56;
const TK_STAREQ:        i64 = 57;
const TK_SLASHEQ:       i64 = 58;
const TK_PERCENTEQ:     i64 = 59;
const TK_PIPE:          i64 = 60;
const TK_PIPEARROW:     i64 = 61;
const TK_ARROW:         i64 = 62;
const TK_FATARROW:      i64 = 63;
const TK_DOT:           i64 = 64;
const TK_DOTDOT:        i64 = 65;
const TK_DOTDOTEQ:      i64 = 66;
const TK_COMMA:         i64 = 67;
const TK_COLON:         i64 = 68;
const TK_SEMI:          i64 = 69;
const TK_LPAREN:        i64 = 70;
const TK_RPAREN:        i64 = 71;
const TK_LBRACKET:      i64 = 72;
const TK_RBRACKET:      i64 = 73;
const TK_LBRACE:        i64 = 74;
const TK_RBRACE:        i64 = 75;
const TK_QUESTION:      i64 = 76;
const TK_UNDERSCORE:    i64 = 77;

// ---- severities / contract states / fix confidence ----
const SEV_ERROR:    i64 = 0;
const SEV_WARNING:  i64 = 1;
const SEV_NOTE:     i64 = 2;
const CS_PROVEN:    i64 = 0;
const CS_DISPROVEN: i64 = 1;
const CS_UNKNOWN:   i64 = 2;
const CS_MALFORMED: i64 = 3;
const FIX_MACHINE:  i64 = 0;
const FIX_MAYBE:    i64 = 1;
const FIX_UNSAFE:   i64 = 2;

// ---- contract kinds (Rust ContractKind order) ----
const CK_REQUIRES:        i64 = 0;
const CK_ENSURES:         i64 = 1;
const CK_INVARIANT:       i64 = 2;
const CK_ALLOCATION_FREE: i64 = 3;
const CK_ALLOC_BUDGET:    i64 = 4;
const CK_STACK_BUDGET:    i64 = 5;
const CK_HANDLE_BUDGET:   i64 = 6;

// ---- assign ops / binops / unops (Rust order) ----
const AO_EQ:    i64 = 0;
const AO_ADDEQ: i64 = 1;
const AO_SUBEQ: i64 = 2;
const AO_MULEQ: i64 = 3;
const AO_DIVEQ: i64 = 4;
const AO_MODEQ: i64 = 5;
const BO_ADD:   i64 = 0;
const BO_SUB:   i64 = 1;
const BO_MUL:   i64 = 2;
const BO_DIV:   i64 = 3;
const BO_MOD:   i64 = 4;
const BO_EQ:    i64 = 5;
const BO_NOTEQ: i64 = 6;
const BO_LT:    i64 = 7;
const BO_LTEQ:  i64 = 8;
const BO_GT:    i64 = 9;
const BO_GTEQ:  i64 = 10;
const BO_AND:   i64 = 11;
const BO_OR:    i64 = 12;
const BO_PIPE:  i64 = 13;
const UO_NEG:   i64 = 0;
const UO_NOT:   i64 = 1;

// ---- expression kinds (Rust ExprKind order) ----
const EK_INTLIT:     i64 = 0;
const EK_FLOATLIT:   i64 = 1;
const EK_STRLIT:     i64 = 2;
const EK_CHARLIT:    i64 = 3;
const EK_BOOLLIT:    i64 = 4;
const EK_IDENT:      i64 = 5;
const EK_INTERP:     i64 = 6;
const EK_TUPLE:      i64 = 7;
const EK_ARRAY:      i64 = 8;
const EK_VECLIT:     i64 = 9;
const EK_LAMBDA:     i64 = 10;
const EK_IF:         i64 = 11;
const EK_MATCH:      i64 = 12;
const EK_WHILE:      i64 = 13;
const EK_FOR:        i64 = 14;
const EK_REGION:     i64 = 15;
const EK_UNSAFE:     i64 = 16;
const EK_COMPTIME:   i64 = 17;
const EK_BLOCK:      i64 = 18;
const EK_CALL:       i64 = 19;
const EK_INDEX:      i64 = 20;
const EK_SLICERANGE: i64 = 21;
const EK_MEMBER:     i64 = 22;
const EK_TRY:        i64 = 23;
const EK_WITH:       i64 = 24;
const EK_CONSTRUCT:  i64 = 25;
const EK_UNOP:       i64 = 26;
const EK_BINOP:      i64 = 27;
const EK_ASSIGN:     i64 = 28;

// ---- pattern kinds (Rust PatternKind order) ----
const PK_WILDCARD:      i64 = 0;
const PK_BINDER:        i64 = 1;
const PK_INTLIT:        i64 = 2;
const PK_FLOATLIT:      i64 = 3;
const PK_STRLIT:        i64 = 4;
const PK_CHARLIT:       i64 = 5;
const PK_BOOLLIT:       i64 = 6;
const PK_VARIANT:       i64 = 7;
const PK_STRUCTVARIANT: i64 = 8;
const PK_TUPLE:         i64 = 9;
const PK_ARRAY:         i64 = 10;
const PK_OR:            i64 = 11;
const PK_RANGE:         i64 = 12;

// ---- type kinds (Rust TypeKind order) ----
const TY_NAMED:   i64 = 0;
const TY_FN:      i64 = 1;
const TY_TUPLE:   i64 = 2;
const TY_SLICE:   i64 = 3;
const TY_ARRAY:   i64 = 4;
const TY_POINTER: i64 = 5;
const TY_INOUT:   i64 = 6;

// ---- statement kinds ----
const ST_BIND:     i64 = 0;
const ST_ASSIGN:   i64 = 1;
const ST_RETURN:   i64 = 2;
const ST_BREAK:    i64 = 3;
const ST_CONTINUE: i64 = 4;
const ST_EXPR:     i64 = 5;

// ---- declaration RHS kinds (Rust DeclRhs order) ----
const RHS_OPAQUE:    i64 = 0;
const RHS_STRUCT:    i64 = 1;
const RHS_ENUM:      i64 = 2;
const RHS_INTERFACE: i64 = 3;
const RHS_FUNCTION:  i64 = 4;
const RHS_EXTERN:    i64 = 5;
const RHS_VALUE:     i64 = 6;

struct Tok {
    kind:  i64  = 0,
    file:  i64  = 0,
    start: i64  = 0,
    end:   i64  = 0,
    nl:    bool = false,
    a:     i64  = -1,
    b:     i64  = 0,
    c:     i64  = 0,
}

// String-literal part (lexer raw parts and AST StrParts share this).
// Text: off/len in g_arena, is_expr=false, expr=-1.
// Interpolation (lexer): off/len = inner source copied to g_arena.
// Interpolation (AST): expr = Expr index.
// Linked-list node for child-index lists (Expr/Pat/Ty kids share
// cx.kids; heads are indices, next=-1 ends). Lists are built with
// scalar head/tail locals so nesting never corrupts a sibling range.
struct Kid {
    v:    i64 = 0,
    next: i64 = -1,
}

struct StrPart {
    is_expr: bool = false,
    off:     i64  = 0,
    len:     i64  = 0,
    file:    i64  = 0,
    start:   i64  = 0,
    end:     i64  = 0,
    expr:    i64  = -1,
    next:    i64  = -1,
}

struct CommentRec {
    file:   i64  = 0,
    start:  i64  = 0,
    end:    i64  = 0,
    off:    i64  = 0,
    len:    i64  = 0,
    is_doc: bool = false,
}

struct StrRef {
    off: i64 = 0,
    len: i64 = 0,
}

struct FixRec {
    file:     i64 = 0,
    start:    i64 = 0,
    end:      i64 = 0,
    repl_off: i64 = 0,
    repl_len: i64 = 0,
    conf:     i64 = 0,
}

struct RelRec {
    file:      i64 = 0,
    start:     i64 = 0,
    end:       i64 = 0,
    label_off: i64 = 0,
    label_len: i64 = 0,
}

struct Diag {
    sev:               i64  = 0,
    code_off:          i64  = 0,
    code_len:          i64  = 0,
    msg_off:           i64  = 0,
    msg_len:           i64  = 0,
    file:              i64  = -1,
    start:             i64  = 0,
    end:               i64  = 0,
    exp_off:           i64  = 0,
    exp_len:           i64  = 0,
    exp_has:           bool = false,
    found_off:         i64  = 0,
    found_len:         i64  = 0,
    found_has:         bool = false,
    contract_has:      bool = false,
    contract_kind_off: i64  = 0,
    contract_kind_len: i64  = 0,
    contract_expr_off: i64  = 0,
    contract_expr_len: i64  = 0,
    contract_state:    i64  = 2,
    fix0:              i64  = 0,
    fixn:              i64  = 0,
    rel0:              i64  = 0,
    reln:              i64  = 0,
    child0:            i64  = 0,
    childn:            i64  = 0,
}

struct Expr {
    id:    i64 = 0,
    file:  i64 = 0,
    start: i64 = 0,
    end:   i64 = 0,
    kind:  i64 = 0,
    a:     i64 = -1,
    b:     i64 = 0,
    c:     i64 = -1,
    d:     i64 = 0,
    e:     i64 = 0,
    kid0:  i64 = 0,
    kidn:  i64 = 0,
}

struct Block {
    file:       i64 = 0,
    start:      i64 = 0,
    end:        i64 = 0,
    stmt0:      i64 = 0,
    stmtn:      i64 = 0,
    final_expr: i64 = -1,
}

struct Stmt {
    next:  i64 = -1,
    kind:  i64 = 0,
    file:  i64 = 0,
    start: i64 = 0,
    end:   i64 = 0,
    a:     i64 = -1,
    b:     i64 = 0,
    c:     i64 = -1,
    d:     i64 = 0,
}

struct Param {
    name:   i64  = -1,
    nstart: i64  = 0,
    nend:   i64  = 0,
    inout:  bool = false,
    ty:     i64  = -1,
}

struct Pat {
    file:  i64 = 0,
    start: i64 = 0,
    end:   i64 = 0,
    kind:  i64 = 0,
    a:     i64 = -1,
    b:     i64 = 0,
    c:     i64 = 0,
    d:     i64 = 0,
    kid0:  i64 = 0,
    kidn:  i64 = 0,
}

// Struct-variant pattern field; Pat.kid0/kidn index this array for
// PK_STRUCTVARIANT (name span file = Pat.file).
struct PatFld {
    next:   i64 = -1,
    name:   i64 = -1,
    nstart: i64 = 0,
    nend:   i64 = 0,
    pat:    i64 = -1,
}

struct Ty {
    file:  i64 = 0,
    start: i64 = 0,
    end:   i64 = 0,
    kind:  i64 = 0,
    a:     i64 = -1,
    b:     i64 = 0,
    c:     i64 = 0,
    kid0:  i64 = 0,
    kidn:  i64 = 0,
}

struct FnPt {
    next: i64 = -1,
    name: i64 = -1,
    ty:   i64 = -1,
}

struct FieldInit {
    next:   i64 = -1,
    name:   i64 = -1,
    nstart: i64 = 0,
    nend:   i64 = 0,
    value:  i64 = -1,
}

struct CallArg {
    next:  i64  = -1,
    expr:  i64  = -1,
    inout: bool = false,
}

struct MatchArm {
    next:       i64 = -1,
    file:       i64 = 0,
    start:      i64 = 0,
    end:        i64 = 0,
    pattern:    i64 = -1,
    guard_expr: i64 = -1,
    expr:       i64 = -1,
}

struct Contract {
    kind:    i64  = 0,
    file:    i64  = 0,
    start:   i64  = 0,
    end:     i64  = 0,
    expr:    i64  = -1,
    msg_off: i64  = 0,
    msg_len: i64  = 0,
    msg_has: bool = false,
}

struct OpEntry {
    op_off:    i64 = 0,
    op_len:    i64 = 0,
    file:      i64 = 0,
    start:     i64 = 0,
    end:       i64 = 0,
    ty:        i64 = -1,
    impl_expr: i64 = -1,
}

struct FieldDecl {
    name:   i64 = -1,
    nstart: i64 = 0,
    nend:   i64 = 0,
    ty:     i64 = -1,
}

struct VariantDecl {
    name:    i64 = -1,
    nstart:  i64 = 0,
    nend:    i64 = 0,
    payload: i64 = 0,    // 0 unit, 1 tuple (a=kids head, b=count), 2 struct (a..b over fdecls)
    a:       i64 = 0,
    b:       i64 = 0,
}

struct MethodDecl {
    name:   i64 = -1,
    nstart: i64 = 0,
    nend:   i64 = 0,
    ty:     i64 = -1,
}

struct MethodImpl {
    name:       i64 = -1,
    nstart:     i64 = 0,
    nend:       i64 = 0,
    param0:     i64 = 0,
    paramn:     i64 = 0,
    ret:        i64 = -1,
    body_block: i64 = -1,
    body_expr:  i64 = -1,
}

struct TypeParam {
    name:  i64 = -1,
    start: i64 = 0,
    end:   i64 = 0,
    bound: i64 = -1,
}

struct FnSig {
    file:   i64 = 0,
    start:  i64 = 0,
    end:    i64 = 0,
    param0: i64 = 0,
    paramn: i64 = 0,
    ret:    i64 = -1,
}

struct ImpName {
    bound:  i64 = -1,
    orig:   i64 = -1,
    ostart: i64 = 0,
    oend:   i64 = 0,
}

struct ImportDecl {
    file:     i64 = 0,
    start:    i64 = 0,
    end:      i64 = 0,
    path_off: i64 = 0,
    path_len: i64 = 0,
    resolved: i64 = -1,
    name0:    i64 = 0,
    namen:    i64 = 0,
}

struct Decl {
    file:         i64  = 0,
    start:        i64  = 0,
    end:          i64  = 0,
    is_pub:       bool = false,
    thread_local: bool = false,
    name:         i64  = -1,
    nstart:       i64  = 0,
    nend:         i64  = 0,
    rhs:          i64  = 0,
    tp0:          i64  = 0,
    tpn:          i64  = 0,
    conf0:        i64  = 0,
    cfn:          i64  = 0,
    meth0:        i64  = 0,
    methn:        i64  = 0,
    a:            i64  = -1,
    b:            i64  = 0,
    c:            i64  = -1,
    d:            i64  = 0,
    e:            i64  = 0,
}

struct Item {
    kind:  i64 = 0,      // 0 import, 1 decl, 2 static_assert
    file:  i64 = 0,
    start: i64 = 0,
    end:   i64 = 0,
    a:     i64 = -1,
    b:     i64 = 0,
    c:     i64 = 0,
}

// ---- checker types (ty.rs Type) ----
// CTy.kid0/kidn: linked list over cx.kids for Fn params / Tuple elems /
// Nominal args. a/b payloads by kind (see ty.goose).
struct CTy {
    kind: i64 = 0,
    a:    i64 = -1,
    b:    i64 = 0,
    kid0: i64 = -1,
    kidn: i64 = 0,
}

struct NomField {
    name: i64 = -1,
    ty:   i64 = -1,
}

struct NomVariant {
    name:    i64 = -1,
    payload: i64 = 0,    // 0 unit, 1 tuple (a=kids head, b=count), 2 struct (a..b over nomfields)
    a:       i64 = -1,
    b:       i64 = 0,
}

struct NomMethod {
    name: i64 = -1,
    ty:   i64 = -1,
}

struct OpSig {
    op_off:     i64  = 0,
    op_len:     i64  = 0,
    par0:       i64  = -1,
    parn:       i64  = 0,
    ret:        i64  = -1,
    has_custom: bool = false,
    file:       i64  = 0,
    start:      i64  = 0,
    end:        i64  = 0,
}

struct RtOp {
    owner:  i64 = -1,
    op_off: i64 = 0,
    op_len: i64 = 0,
    par0:   i64 = -1,
    parn:   i64 = 0,
    ret:    i64 = -1,
}

struct ConfEnt {
    def_id: i64 = -1,
    arg0:   i64 = -1,
    argn:   i64 = 0,
}

// NominalKind: 0 opaque (a=repr ty, b..c opsigs range, d=has_contracts),
// 1 struct (a..b nomfields), 2 enum / 4 builtin-enum (a..b nomvariants),
// 3 interface (a..b nommethods), 5 imported. par0/parn: kids-head/count of
// param Symbols. conf0/confn: range over confs.
struct NomDef {
    name:         i64  = -1,
    par0:         i64  = -1,
    parn:         i64  = 0,
    kind:         i64  = 5,
    file:         i64  = 0,
    start:        i64  = 0,
    end:          i64  = 0,
    defined_here: bool = false,
    module_file:  i64  = -1,
    conf0:        i64  = 0,
    confn:        i64  = 0,
    a:            i64  = -1,
    b:            i64  = 0,
    c:            i64  = 0,
    d:            i64  = 0,
}

struct BoundEnt {
    param: i64 = -1,
    iface: i64 = -1,
    arg0:  i64 = -1,
    argn:  i64 = 0,
}

struct ValueSig {
    ty:  i64 = -1,
    gp0: i64 = 0,
    gpn: i64 = 0,
}

struct SiteRec {
    fn_off:   i64 = 0,
    fn_len:   i64 = 0,
    ty_off:   i64 = 0,
    ty_len:   i64 = 0,
    kind_off: i64 = 0,
    kind_len: i64 = 0,
    state:    i64 = 2,
    file:     i64 = 0,
    start:    i64 = 0,
    end:      i64 = 0,
    expr:     i64 = -1,
}

struct BinderRec {
    def:          i64  = 0,
    name:         i64  = -1,
    file:         i64  = 0,
    start:        i64  = 0,
    end:          i64  = 0,
    ty:           i64  = -1,
    mutable:      bool = false,
    is_param:     bool = false,
    param_inout:  bool = false,
    region_depth: i64  = 0,
    loop_depth:   i64  = 0,
    scope_depth:  i64  = 0,
}

struct UseRec {
    expr_id:      i64 = 0,
    def:          i64 = 0,
    file:         i64 = 0,
    start:        i64 = 0,
    end:          i64 = 0,
    kind:         i64 = 0,
    decision:     i64 = 2,
    loop_depth:   i64 = 0,
    region_depth: i64 = 0,
    br0:          i64 = -1,
    brn:          i64 = 0,
}

struct CapRec {
    lambda_id:    i64  = 0,
    file:         i64  = 0,
    start:        i64  = 0,
    end:          i64  = 0,
    cap0:         i64  = -1,
    capn:         i64  = 0,
    escapes:      bool = false,
    region_depth: i64  = 0,
}

// ---- MIR stores (mlir.rs MirProgram) ----
// All MIR strings are interned in g_arena via mstr_intern (mlir.goose)
// and referenced by StrRef index into mstrs.
struct MirTd {
    name: i64 = -1,
    kind: i64 = 0,
    a:    i64 = -1,
    b:    i64 = 0,
    kid0: i64 = -1,
    kidn: i64 = 0,
}

struct MField {
    name: i64 = -1,
    ty:   i64 = -1,
}

struct MVariant {
    name: i64 = -1,
    pay:  i64 = -1,
}

struct MParam {
    name: i64 = -1,
    ty:   i64 = -1,
    next: i64 = -1,
}

struct MirFnRec {
    module:     i64  = -1,
    cname:      i64  = -1,
    ret:        i64  = -1,
    par0:       i64  = -1,
    parn:       i64  = 0,
    body0:      i64  = -1,
    is_extern:  bool = false,
    is_pub:     bool = false,
    extern_sym: i64  = -1,
    comment:    i64  = -1,
}

struct MirGlob {
    module:       i64  = -1,
    cname:        i64  = -1,
    ty:           i64  = -1,
    init:         i64  = -1,
    thread_local: bool = false,
}

struct MirStmtRec {
    kind:     i64 = 0,
    next:     i64 = -1,
    ty_ref:   i64 = -1,
    name_ref: i64 = -1,
    a:        i64 = -1,
    b:        i64 = -1,
    c:        i64 = -1,
    kid0:     i64 = -1,
    kidn:     i64 = 0,
}

struct MirExprRec {
    ty:   i64 = -1,
    kind: i64 = 0,
    a:    i64 = -1,
    b:    i64 = 0,
    c:    i64 = -1,
    d:    i64 = -1,
    s:    i64 = -1,
    kid0: i64 = -1,
    kidn: i64 = 0,
}

struct MCallArg {
    inout: bool = false,
    expr:  i64  = -1,
    next:  i64  = -1,
}

struct MFInit {
    name: i64 = -1,
    expr: i64 = -1,
    next: i64 = -1,
}

struct MArm {
    cond0: i64 = -1,
    condn: i64 = 0,
    bind0: i64 = -1,
    body0: i64 = -1,
    next:  i64 = -1,
}

struct MStatic {
    stem: i64 = -1,
    expr: i64 = -1,
    msg:  i64 = -1,
}

struct ScopeVar {
    place_kind:  i64  = 0,
    ref1:        i64  = -1,
    ref2:        i64  = -1,
    ref3:        i64  = -1,
    tmpl_expr:   i64  = -1,
    ty:          i64  = -1,
    fresh_owned: bool = false,
    transferred: bool = false,
}

struct DCand {
    sym:   i64 = -1,
    cname: i64 = -1,
    ty:    i64 = -1,
}

struct WSubst {
    sym: i64 = -1,
    ty:  i64 = -1,
}

struct WCap {
    sym:        i64 = -1,
    ty:         i64 = -1,
    place_kind: i64 = 0,
    ref1:       i64 = -1,
    ref2:       i64 = -1,
    ref3:       i64 = -1,
    tmpl_expr:  i64 = -1,
}

struct WItem {
    kind:        i64 = 0,
    name_sym:    i64 = -1,
    cname:       i64 = -1,
    subst0:      i64 = 0,
    substn:      i64 = 0,
    bound0:      i64 = 0,
    boundn:      i64 = 0,
    def_id:      i64 = -1,
    op_ref:      i64 = -1,
    expr_idx:    i64 = -1,
    cap0:        i64 = 0,
    capn:        i64 = 0,
    fn_name_ref: i64 = -1,
    ctype_ref:   i64 = -1,
    ret_ref:     i64 = -1,
}

struct Fesc {
    sym:  i64 = -1,
    par0: i64 = -1,
    parn: i64 = 0,
}

struct MImpl {
    def_id: i64 = -1,
    name:   i64 = -1,
    sig:    i64 = -1,
    file:   i64 = 0,
    start:  i64 = 0,
    end:    i64 = 0,
}

root struct Cx {
    // sources (paths copied into g_arena; texts are slices of g_src_arena)
    src_poff: i64[>..]   = [],
    src_plen: i64[>..]   = [],
    srcs:     u8[:][>..] = [],
    // interner
    sym_off:  i64[>..] = [],
    sym_len:  i64[>..] = [],
    sym_dict: dictionary<u8[:], i64>,
    // lexer output
    toks:     Tok[>..]        = [],
    comments: CommentRec[>..] = [],
    parts:    StrPart[>..]    = [],
    // diagnostics
    diags:      Diag[>..]   = [],
    d_children: StrRef[>..] = [],
    d_fixes:    FixRec[>..] = [],
    d_related:  RelRec[>..] = [],
    // AST stores
    exprs:     Expr[>..]        = [],
    kids:      Kid[>..]         = [],
    blocks:    Block[>..]       = [],
    stmts:     Stmt[>..]        = [],
    params:    Param[>..]       = [],
    pats:      Pat[>..]         = [],
    patflds:   PatFld[>..]      = [],
    tys:       Ty[>..]          = [],
    fnpts:     FnPt[>..]        = [],
    finits:    FieldInit[>..]   = [],
    callargs:  CallArg[>..]     = [],
    arms:      MatchArm[>..]    = [],
    contracts: Contract[>..]    = [],
    ops:       OpEntry[>..]     = [],
    fdecls:    FieldDecl[>..]   = [],
    variants:  VariantDecl[>..] = [],
    mdecls:    MethodDecl[>..]  = [],
    methods:   MethodImpl[>..]  = [],
    tparams:   TypeParam[>..]   = [],
    sigs:      FnSig[>..]       = [],
    impnames:  ImpName[>..]     = [],
    imports:   ImportDecl[>..]  = [],
    decls:     Decl[>..]        = [],
    items:     Item[>..]        = [],
    // checker stores
    ctys:             CTy[>..]                  = [],
    nomdefs:          NomDef[>..]               = [],
    nomfields:        NomField[>..]             = [],
    nomvariants:      NomVariant[>..]           = [],
    nommethods:       NomMethod[>..]            = [],
    opsigs:           OpSig[>..]                = [],
    rtops:            RtOp[>..]                 = [],
    confs:            ConfEnt[>..]              = [],
    bounds:           BoundEnt[>..]             = [],
    values:           dictionary<i64, ValueSig> = dictionary<i64, ValueSig> {},
    mimpls:           MImpl[>..]                = [],
    expr_types:       dictionary<i64, i64>      = dictionary<i64, i64> {},
    type_names:       dictionary<i64, StrRef>   = dictionary<i64, StrRef> {},
    hl_next:          i64                       = 1073741824,
    binders:          BinderRec[>..]            = [],
    uses:             UseRec[>..]               = [],
    captures:         CapRec[>..]               = [],
    resolutions:      dictionary<i64, i64>      = dictionary<i64, i64> {},
    mstrs:            StrRef[>..]               = [],
    mstr_dict:        dictionary<u8[:], i64>    = dictionary<u8[:], i64> {},
    mtds:             MirTd[>..]                = [],
    mfields:          MField[>..]               = [],
    mvariants:        MVariant[>..]             = [],
    mfns:             MirFnRec[>..]             = [],
    mparams:          MParam[>..]               = [],
    mglobals:         MirGlob[>..]              = [],
    mstmts:           MirStmtRec[>..]           = [],
    mexprs:           MirExprRec[>..]           = [],
    mcargs:           MCallArg[>..]             = [],
    mfinits:          MFInit[>..]               = [],
    marms:            MArm[>..]                 = [],
    mstatics:         MStatic[>..]              = [],
    svars:            ScopeVar[>..]             = [],
    dcands:           DCand[>..]                = [],
    wsubst:           WSubst[>..]               = [],
    wcaps:            WCap[>..]                 = [],
    witems:           WItem[>..]                = [],
    fesc:             Fesc[>..]                 = [],
    mir_init_head:    i64                       = -1,
    mir_has_main:     bool                      = false,
    mir_main_name:    i64                       = -1,
    mir_main_module:  i64                       = -1,
    mir_modules_head: i64                       = -1,
    mir_modules_n:    i64                       = 0,
    subst_syms:       i64[>..]                  = [],
    subst_tys:        i64[>..]                  = [],
    sites:            SiteRec[>..]              = [],
    // def ids currently being laid out by layout_rec (cycle guard:
    // recursive nominal references are pointer-sized, mirroring the
    // pointer-wrapping codegen applies to recursive payloads)
    layout_stack:     i64[>..]                  = [],
}

// Root structs are owned by variables: callers write `var cx = Cx {};`
// and pass `cx` (a Cx&) to every phase. A fresh Cx per analysis; the
// two arenas are cleared together with it (see reset_cx).

fn cx_reset_arenas() {
    g_arena.clear();
    g_src_arena.clear();
}

// Append a copy of s to the string arena; returns (offset, len).
fn arena_put(s: u8[:]) -> i64, i64 {
    let off = g_arena.len;
    g_arena.append(s);
    return off, s.len;
}

fn arena_slice(off: i64, len: i64) -> u8[:] {
    return g_arena[off..off + len];
}

// Intern s and return its Symbol id (dense from 0, first-intern order).
fn sym_intern(cx: Cx&, s: u8[:]) -> i64 {
    let got = cx.sym_dict.get(s);
    if got { return got; }
    let sym = cx.sym_off.len;
    let off, len = arena_put(s);
    cx.sym_off.push(off);
    cx.sym_len.push(len);
    cx.sym_dict.insert(g_arena[off..off + len], sym);
    return sym;
}

fn sym_lookup(cx: Cx&, s: u8[:]) -> i64 {
    let got = cx.sym_dict.get(s);
    if got { return got; }
    return -1;
}

fn sym_text(cx: Cx&, sym: i64) -> u8[:] {
    if sym < 0 || sym >= cx.sym_off.len { return ""; }
    return g_arena[cx.sym_off[sym]..cx.sym_off[sym] + cx.sym_len[sym]];
}

// Append a source text (copied into the source arena) and its path;
// returns the new FileId.
fn src_add(cx: Cx&, path: u8[:], text: u8[:]) -> i64 {
    let poff, plen = arena_put(path);
    cx.src_poff.push(poff);
    cx.src_plen.push(plen);
    let start = g_src_arena.len;
    g_src_arena.append(text);
    cx.srcs.push(g_src_arena[start..start + text.len]);
    return cx.srcs.len - 1;
}

fn src_path(cx: Cx&, file: i64) -> u8[:] {
    if file < 0 || file >= cx.src_poff.len { return "<unknown>"; }
    return g_arena[cx.src_poff[file]..cx.src_poff[file] + cx.src_plen[file]];
}

// (line, col), both 1-based, col counted in bytes; offset clamps to EOF.
fn span_line_col(cx: Cx&, file: i64, offset_in: i64) -> i64, i64 {
    if file < 0 || file >= cx.srcs.len { return 0, 0; }
    let text = cx.srcs[file];
    var offset = offset_in;
    if offset > text.len { offset = text.len; }
    if offset < 0 { offset = 0; }
    var line = 1;
    var line_start = 0;
    var i = 0;
    while i < offset {
        if text[i] == '\n' {
            line += 1;
            line_start = i + 1;
        }
        i += 1;
    }
    return line, offset - line_start + 1;
}

// Byte offset of the start of 1-based line, or -1.
fn span_line_start(cx: Cx&, file: i64, line_in: i64) -> i64 {
    if line_in <= 0 { return -1; }
    if line_in == 1 { return 0; }
    if file < 0 || file >= cx.srcs.len { return -1; }
    let text = cx.srcs[file];
    var cur = 1;
    var i = 0;
    while i < text.len {
        if text[i] == '\n' {
            cur += 1;
            if cur == line_in { return i + 1; }
        }
        i += 1;
    }
    return -1;
}

// Text of a 1-based line without the trailing newline (and without a
// trailing '\r', matching Rust str::lines()). Empty slice if none.
fn src_line_text(cx: Cx&, file: i64, line: i64) -> u8[:] {
    let start = span_line_start(cx, file, line);
    if start < 0 { return ""; }
    let text = cx.srcs[file];
    var end = start;
    while end < text.len && text[end] != '\n' { end += 1; }
    if end > start && text[end - 1] == '\r' { end -= 1; }
    return text[start..end];
}
