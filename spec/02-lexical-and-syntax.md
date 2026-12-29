# 2. Lexical Structure & Syntax

Syntax decision: **Syntax A ("Abstraction form")** from `candidate-evaluation.md`,
ratified via the candidate corpus (spec/candidate-evaluation.md). This grammar is the contract the Rust lexer/
parser (task `rust-compiler-frontend`) is implemented against. Corpus: `corpus/a*.hapl`.

## 2.1 Lexical structure

- Source is UTF-8. Files use `.hapl` extension. A BOM, if present, is skipped.
- Comments: `#` to end of line. `##` begins a doc comment attached to the next declaration.
  Legacy `###…###` and `#d#…#d#` block comments are **removed**.
- Whitespace (space, tab, newline) separates tokens. Statement separation inside blocks
  is by newline or `;`; the formatter canonicalises to newline, no trailing semicolons
  except after `return`-style statements where the grammar requires separators.
- Identifiers: Unicode XID_Start (or `_`) followed by XID_Continue. Type names are
  conventionally `UpperCamelCase`, values `snake_case`; this is a lint, not a rule.
- Keywords (reserved, cannot be identifiers):
  `pub abstraction of opaque struct enum interface lambda extern from use as bind mut
   requires ensures invariant match if else while for in return break continue
   region unsafe inout comptime true false`
- Contextual keywords (usable as identifiers where unambiguous):
  `which with operators` — meaningful only in construction/update and after an
  `opaque` type declaration respectively.
- Integer literals: decimal (`0`, `1_000_000`), hex `0x…`, binary `0b…`. Values are
  arbitrary-precision at lex time; fitting to a concrete integer type is a
  checked conversion (overflow is a compile error for literals).
- Float literals: `1.5`, `1.0e-3`, `1_000.25`. Default float type is `Float64`.
- String literals: double-quoted, escapes `\n \r \t \" \\ \0 \u{XXXX}`. A string may
  contain interpolations `{ expr }` (no nesting of unescaped braces in the expr text
  beyond balanced pairs); `{{` and `}}` are literal braces. Interpolated expressions
  must have a `Display`-able type known via the core traits (07).
- Char literals: single-quoted single Unicode scalar `'a'`, `'\n'`, `'\u{1F600}'`.
  Type `Char` (a Unicode scalar value, UTF-8 encoded in memory).

## 2.2 Grammar (EBNF)

```ebnf
program        = { item } ;
item           = import_decl
               | declaration
               | static_assert ;
import_decl    = "from" string_lit "use" import_name { "," import_name } ;
import_name    = IDENT [ "as" IDENT ] ;
static_assert  = "static_assert" expr "," string_lit ;

declaration    = [ "pub" ] "abstraction" IDENT [ type_params ] "of" decl_rhs ;
type_params    = "[" type_param { "," type_param } "]" ;
type_param     = IDENT [ ":" type_expr ] ;        (* bound, e.g. T: Comparable[T] *)

decl_rhs       = opaque_rhs | struct_rhs | enum_rhs | interface_rhs
               | function_rhs | extern_rhs | value_rhs ;
opaque_rhs     = type_expr "opaque" { operators_block | type_contract } ;
                 (* operators/contracts may appear in either order; *)
operators_block= "operators" "{" { operator_entry } "}" ;
operator_entry = operator_token ":" type_expr [ "=" expr ] "," ;
                 (* bare signature ⇒ compiler-generated checked op + revalidation;
                    "=" lambda ⇒ custom implementation, defining module only *)
struct_rhs     = "struct" [ "repr" "(" "C" ")" ] "{" { field_decl } "}" { type_contract } ;
field_decl     = IDENT ":" type_expr "," ;
enum_rhs       = "enum" "{" { variant_decl } "}" { type_contract } ;
variant_decl   = IDENT [ "(" type_expr { "," type_expr } ")" ]
               | IDENT "struct" "{" { field_decl } "}" ;
interface_rhs  = "interface" "{" { iface_method } "}" ;
iface_method   = IDENT ":" type_expr "," ;        (* a lambda type *)
function_rhs   = function_sig [ contract_clause ] block
               | "(" params ")" "->" type_expr [ contract_clause ] block ;
                 (* second form is sugar for "lambda" "(" params ")" "->" T ;
                    formatter canonicalises to the lambda form *)
function_sig   = "lambda" "(" params ")" "->" type_expr ;
extern_rhs     = "extern" string_lit function_sig ;
value_rhs      = type_expr "=" expr ;
type_contract  = ( "requires" | "ensures" | "invariant" ) expr ;
contract_clause= { ( "requires" | "ensures" ) expr } ;   (* on functions *)

params         = [ param { "," param } ] ;
param          = IDENT [ ":" type_expr ] ;   (* inout is a type prefix: `x: inout T`; the parser alsoaccepts legacy `inout x: T` as sugar *)

type_expr      = fn_type | unary_type ;
fn_type        = "lambda" "(" [ type_param_or_type { "," type_param_or_type } ] ")" "->" type_expr ;
type_param_or_type = IDENT ":" type_expr | type_expr ;
unary_type     = "*const" unary_type | "*mut" unary_type | primary_type ;
primary_type   = primitive
               | IDENT [ "[" type_expr { "," type_expr } "]" ]   (* nominal / generic *)
               | "(" type_expr ")"                               (* grouping *)
               | "(" type_expr "," { type_expr "," } type_expr ")"  (* tuple *)
               | "[" type_expr "]"                               (* slice view *)
               | "[" type_expr ";" expr "]"                      (* fixed array *)
               | "inout" primary_type ;                          (* param types only *)
primitive      = "Bool" | "Char" | "String" | "Void" | "Nothing"
               | "Int8"|"Int16"|"Int32"|"Int64"
               | "UInt8"|"UInt16"|"UInt32"|"UInt64"
               | "ISize"|"UIntSize"|"Float32"|"Float64" ;
```

Blocks, statements, expressions:

```ebnf
block          = "{" { statement } [ expr ] "}" ;   (* final expr = block value *)
statement      = bind_stmt | assign_stmt | return_stmt | break_stmt
               | continue_stmt | expr_stmt ;
bind_stmt      = "bind" [ "mut" ] pattern [ ":" type_expr ] "=" expr ;
assign_stmt    = expr assign_op expr ;   (* target checked: mut binding / inout *)
assign_op      = "=" | "+=" | "-=" | "*=" | "/=" | "%=" ;
return_stmt    = "return" [ expr ] ;
expr_stmt      = expr ;

expr           = assignment_expr ;
assignment_expr= pipe_expr [ assign_op assignment_expr ] ;
pipe_expr      = or_expr { "|>" or_expr } ;               (* left-assoc *)
or_expr        = and_expr { "||" and_expr } ;
and_expr       = equality_expr { "&&" equality_expr } ;
equality_expr  = comparison_expr { ("==" | "!=") comparison_expr } ;
comparison_expr= additive_expr { ("<" | "<=" | ">" | ">=") additive_expr } ;
additive_expr  = multiplicative_expr { ("+" | "-") multiplicative_expr } ;
multiplicative_expr = unary_expr { ("*" | "/" | "%") unary_expr } ;
unary_expr     = ("-" | "!") unary_expr | postfix_expr ;
postfix_expr   = primary_expr { postfix } ;
postfix        = "(" [ call_arg { "," call_arg } ] ")"     (* call *)
               | "[" expr "]"                             (* index *)
               | "[" expr ".." expr "]"                   (* slice range *)
               | "." IDENT                                (* member / .raw / .length *)
               | "." integer_literal                      (* tuple projection .0 .1 *)
               | "?"                                      (* Result/Optional propagate *)
               | "with" "{" field_inits "}" ;             (* partial update *)
call_arg       = "inout" expr | expr ;
primary_expr   = literal | IDENT
               | IDENT "which" "{" field_inits "}"        (* exhaustive construction *)
               | "(" expr ")" | tuple_lit | array_lit | vec_lit
               | lambda_expr | if_expr | match_expr ;
vec_lit        = "vec" "!" "[" [ expr { "," expr } ] "]"   (* Vec literal *)
               | while_expr | for_expr | region_expr | unsafe_expr
               | "comptime" unary_expr ;
lambda_expr    = "lambda" "(" params ")" [ "->" type_expr ] ( ":" expr | block ) ;
if_expr        = "if" expr block [ "else" ( if_expr | block ) ] ;
match_expr     = "match" expr "{" { match_arm } "}" ;
match_arm      = pattern [ "if" expr ] "=>" expr [ "," ] ;
while_expr     = "while" expr block ;
for_expr       = "for" pattern "in" expr block ;
region_expr    = "region" block ;
unsafe_expr    = "unsafe" block ;
field_inits    = IDENT ":" expr { "," IDENT ":" expr } [ "," ] ;
tuple_lit      = "(" expr "," { expr "," } expr ")" ;
array_lit      = "[" [ expr { "," expr } ] "]" ;

pattern        = literal | "_" | IDENT
               | IDENT "(" [ pattern { "," pattern } ] ")"          (* variant *)
               | IDENT "struct" "{" ... "}"                          (* struct variant: see 03 *)
               | "(" pattern "," { pattern "," } pattern ")"        (* tuple *)
               | "[" [ pattern { "," pattern } ] "]"                 (* array *)
               | pattern "|" pattern                                (* or-pattern *)
               | literal ".." [ "=" ] literal ;                      (* range, ints/chars *)
```

Notes:
- `=` inside a block is `assign_stmt` only when the target is a `mut` binding or an
  `inout` parameter projection; otherwise a compile error (`HAPL_ASSIGN_IMMUTABLE`).
- A `bind` pattern may be any pattern (destructuring binds `mut` whole-pattern only).
- Function declarations with a block body: the block's final expression must have the
  declared return type; falling off the end without `return` uses that expression.
- Token `=>` is match-arm only; `->` is result-type only; `|>` is the sole pipe.
