# HAPL Extended BNF Grammar Specification

## Complete Syntax Grammar (E-BNF)

```ebnf
Identifier
    = '[a-zA-Z][a-zA-Z0-9_]*';

Integer
    = '[0-9]+';

Float
    = '[0-9]+\.[0-9]+';

String
    = "STRING";

Keyword
    = "abstraction" | "abstracts" | "lambda" | "function"
    | "of" | "which" | "with" | "bind" | "static" | "const"
    | "ensures" | "requires" | "loop" | "match"
    | "if" | "then" | "else" | "return";

BitwiseOperator
    = "&" | "^" | "~" | "<<" | ">>";

ArithmeticOperator
    = "+" | "-" | "*" | "/" | "%";

ComparisonOperator
    = "==" | "!=" | "<" | "<=" | ">" | ">=";

AssignmentOperator
    = "=" | "+=" | "-=" | "*=" | "/=" | "%=" | "&=" | "^=" | "~=" | "<<=" | ">>=";

LogicalOperator
    = "&&" | "||";

PipeOperator
    = "|>" | "<|" | "|->" | "<-|" | "|>>" | "<<|" | "|=>" | "<=|" | "|>=" | "=<|" ;

BidirectionalOperator
    = "<->";

UnaryOperator
    = "!" | "-" | "+";

IndexOperator
    = "@";


   (* Expression precedence
   Highest -> Lowest:
   1) Unary
   2) Exponentiation (**), right-assoc
   3) Multiplicative
   4) Additive
   5) Comparison
   6) Equality
   7) Bitwise
   8) Logical AND
   9) Logical OR
   10) Pipe operators
   11) Bidirectional (<->) 
   12) Assignment (right-associative)
   *)
   
Expression
    = AssignmentExpr ;

(* lowest precedence, right-associative  *)
AssignmentExpr
    = BidirectionalExpr,
      [ AssignmentOperator, AssignmentExpr ] ;

BidirectionalExpr
    = PipeExpr, { BidirectionalOperator, PipeExpr } ;

PipeExpr
    = LogicalOrExpr, { PipeOperator, LogicalOrExpr } ;

LogicalOrExpr
    = LogicalAndExpr, { "||", LogicalAndExpr } ;

LogicalAndExpr
    = BitwiseExpr, { "&&", BitwiseExpr } ;

BitwiseExpr
    = EqualityExpr, { BitwiseOperator, EqualityExpr } ;

EqualityExpr
    = ComparisonExpr, { ("==" | "!="), ComparisonExpr } ;

ComparisonExpr
    = AdditiveExpr, { ("<" | "<=" | ">" | ">="), AdditiveExpr } ;

AdditiveExpr
    = MultiplicativeExpr, { ("+" | "-"), MultiplicativeExpr } ;

MultiplicativeExpr
    = ExponentExpr, { ("*" | "/" | "%"), ExponentExpr } ;

(* right-associative exponentiation  *)
ExponentExpr
    = PrefixExpr, [ "**", ExponentExpr ] ;


PrefixExpr
    = IndexOperator, PrefixExpr, PrefixExpr     (* @index container *)
    | ( "!" | "+" | "-" ), PrefixExpr
    | PrimaryExpr ;

PrimaryExpr
    = Identifier
    | Integer
    | Float
    | String
    | "(", Expression, ")" ;
```

---

## 1. Lexical Structure

### 1.1 Whitespace and Comments

```ebnf
(* Whitespace - insignificant between tokens *)
whitespace = { " " | "\t" | "\r" | "\n" } ;

(* Comments *)
comment = line_comment | multi_line_comment | doc_comment ;

line_comment = "#" , { any_char - newline } , newline ;

multi_line_comment = "###" , { any_char - "###" } , "###" ;

doc_comment = "#d#" , { any_char - "#d#" } , "#d#" ;

(* Line ending *)
newline = "\n" | "\r\n" | "\r" ;
```

---

### 1.2 Character Classes

```ebnf
(* Basic character sets *)
digit = "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" ;

letter = unicode_letter | "_" ;

unicode_letter = ? Unicode categories Lu, Ll, Lt, Lm, Lo ? ;

unicode_digit = ? Unicode category Nd ? ;

identifier_start = letter ;

identifier_continue = letter | digit | unicode_digit ;
```

---

### 1.3 Keywords

```ebnf
keyword = "abstraction" | "of" | "which" | "bind" | "lambda" 
        | "match" | "when" | "forall" | "ensures" | "requires" 
        | "type" | "true" | "false" | "null" | "loop" | "function" ;
```

---

### 1.4 Identifiers

```ebnf
identifier = identifier_start , { identifier_continue } - keyword ;

(* Type identifiers start with uppercase by convention *)
type_identifier = uppercase_letter , { identifier_continue } ;

(* Variable identifiers start with lowercase by convention *)
variable_identifier = lowercase_letter , { identifier_continue } ;

uppercase_letter = "A" | "B" | "C" | "D" | "E" | "F" | "G" | "H" | "I" 
                 | "J" | "K" | "L" | "M" | "N" | "O" | "P" | "Q" | "R" 
                 | "S" | "T" | "U" | "V" | "W" | "X" | "Y" | "Z" ;

lowercase_letter = "a" | "b" | "c" | "d" | "e" | "f" | "g" | "h" | "i" 
                 | "j" | "k" | "l" | "m" | "n" | "o" | "p" | "q" | "r" 
                 | "s" | "t" | "u" | "v" | "w" | "x" | "y" | "z" ;
```

---

### 1.5 Literals

```ebnf
(* Numeric literals *)
integer_literal = [ sign ] , digits ;

float_literal = [ sign ] , ( digits , fraction , [ exponent ]
                           | digits , exponent ) ;

sign = "+" | "-" ;

digits = digit , { digit } ;

fraction = "." , digits ;

exponent = ( "e" | "E" ) , [ sign ] , digits ;

number_literal = float_literal | integer_literal ;

(* String literals *)
string_literal = '"' , { string_character } , '"' ;

string_character = escape_sequence 
                 | any_char - ( '"' | "\\" | newline ) ;

escape_sequence = "\\" , ( "n" | "t" | "r" | '"' | "\\" | "'" ) ;

(* Boolean literals *)
boolean_literal = "true" | "false" ;

(* Null literal *)
null_literal = "null" ;

(* Array/List/Vector literals *)
array_literal = "[" , [ expression_list ] , "]" ;

expression_list = expression , { "," , expression } ;

(* General literal *)
literal = number_literal 
        | string_literal 
        | boolean_literal 
        | null_literal
        | array_literal ;
```

---

### 1.6 Operators and Delimiters

```ebnf
(* Arithmetic operators *)
arithmetic_op = "+" | "-" | "*" | "/" | "%" | "**" ;

(* Compound assignment operators *)
compound_assign_op = "+=" | "-=" | "*=" | "/=" | "%=" | "=+" | "=-" | "=*" | "=/" | "=%" ;

(* Comparison operators *)
comparison_op = "==" | "!=" | "<" | "<=" | ">" | ">=" ;

(* Logical operators *)
logical_op = "!" | "&&" | "||" ;

(* Application operators *)
application_op = pipe_right 
               | pipe_left 
               | abstraction_preserving 
               | abstraction_enhancing 
               | abstraction_auto 
               | abstraction_mutation
               | bidirectional ;

pipe_right = "|>" ;
pipe_left = "<|" ;
abstraction_preserving = "|->" ;
abstraction_enhancing = "|>>" ;
abstraction_auto = "|=>" ;
abstraction_mutation = "|>=" ;
bidirectional = "<->" ;

(* Other operators *)
assign_op = "=" ;
type_annotation = ":" ;
function_type_arrow = "->" ;
pattern_arrow = "=>" ;
pattern_separator = "|" ;
member_access = "->" ;

(* Delimiters *)
lparen = "(" ;
rparen = ")" ;
lbracket = "[" ;
rbracket = "]" ;
comma = "," ;
semicolon = ";" ;
dot = "." ;
```

---

## 2. Syntactic Structure

### 2.1 Program Structure

```ebnf
program = { statement } ;

statement = abstraction_definition
          | type_definition
          | bind_statement
          | loop_statement
          | expression_statement
          ;

expression_statement = expression , [ semicolon ] ;
```

---

### 2.2 Type System

```ebnf
(* Type expressions *)
type_expression = primitive_type
                | function_type
                | array_type
                | list_type
                | vector_type
                | type_identifier
                | forall_type
                ;

primitive_type = "Bool" | "Int" | "Float" | "String" | "Unit" ;

function_type = type_expression , "->" , type_expression ;

(* Array type with fixed size *)
array_type = "[" , type_expression , ":" , integer_literal , "]" ;

(* List type with dynamic size *)
list_type = "[" , type_expression , "]" ;

(* Vector type with optional dimensions *)
vector_type = "Vector" , "[" , type_expression , [ ":" , integer_literal ] , "]" ;

forall_type = "forall" , type_variable_list , 
              "." , type_expression ;

type_variable_list = type_variable , { "," , type_variable } ;

type_variable = type_identifier ;
```

---

### 2.3 Abstraction Definitions

```ebnf
abstraction_definition = "abstraction" , identifier , 
                        "of" , type_expression ,
                        [ "which" , constraint_list ] ,
                        [ "=" , expression ] ;

constraint_list = constraint , { "," , constraint } ;

constraint = requires_constraint | ensures_constraint | expression ;

requires_constraint = "requires" , expression ;

ensures_constraint = "ensures" , expression ;
```

---

### 2.4 Type Definitions

```ebnf
type_definition = "type" , type_identifier ,
                 [ type_parameter_list ] ,
                 "=" , type_body ;

type_parameter_list = "[" , type_variable , { "," , type_variable } , "]" ;

type_body = sum_type | product_type | type_alias ;

sum_type = variant , { "|" , variant } ;

variant = variant_identifier , [ "(" , type_expression_list , ")" ] ;

variant_identifier = type_identifier ;

type_expression_list = type_expression , { "," , type_expression } ;

product_type = "{" , field_list , "}" ;

field_list = field_declaration , { "," , field_declaration } ;

field_declaration = identifier , ":" , type_expression ;

type_alias = type_expression ;
```

---

### 2.5 Bind Statements

```ebnf
bind_statement = "bind" , pattern , [ ":" , type_expression ] , 
                "=" , expression ;
```

---

### 2.6 Loop Statements

```ebnf
loop_statement = "loop" , [ loop_init ] , loop_condition , 
                [ loop_step ] , loop_body ;

loop_init = expression ;

loop_condition = expression ;

loop_step = lambda_expression | function_block ;

loop_body = function_block ;

function_block = "function" , newline , 
                { "|" , statement , newline } ;
```

---

### 2.7 Expressions

```ebnf
expression = assignment_expression ;

assignment_expression = logical_or_expression , 
                       [ ( "=" | compound_assign_op ) , assignment_expression ] ;

logical_or_expression = logical_and_expression , 
                       { "||" , logical_and_expression } ;

logical_and_expression = equality_expression , 
                        { "&&" , equality_expression } ;

equality_expression = relational_expression , 
                     { ( "==" | "!=" ) , relational_expression } ;

relational_expression = application_expression , 
                       { ( "<" | "<=" | ">" | ">=" ) , 
                         application_expression } ;

application_expression = abstraction_expression ,
                        { ( "|>" | "<|" ) , abstraction_expression } ;

abstraction_expression = enhancement_expression ,
                        { "|->" , enhancement_expression } ;

enhancement_expression = exponentiation_expression ,
                        { ( "|>>" | "|=>" | "|>=" ) , 
                          exponentiation_expression } ;

exponentiation_expression = additive_expression ,
                           [ "**" , exponentiation_expression ] ;

additive_expression = multiplicative_expression , 
                     { ( "+" | "-" ) , multiplicative_expression } ;

multiplicative_expression = unary_expression , 
                           { ( "*" | "/" | "%" ) , unary_expression } ;

unary_expression = [ ( "-" | "!" ) ] , postfix_expression ;

postfix_expression = primary_expression , 
                    { postfix_operator } ;

postfix_operator = member_access_op
                 | function_call 
                 | subscript ;

member_access_op = "->" , identifier ;

function_call = "(" , [ argument_list ] , ")" ;

argument_list = expression , { "," , expression } ;

subscript = "[" , expression , "]" ;

primary_expression = literal
                   | identifier
                   | lambda_expression
                   | match_expression
                   | parenthesized_expression
                   | unit_literal_expression
                   ;

parenthesized_expression = "(" , expression , ")" ;
```

---

### 2.8 Lambda Expressions

```ebnf
lambda_expression = "lambda" , [ parameter_list ] , 
                   [ ":" , type_expression ] ,
                   ":" , expression ;

parameter_list = identifier , { "," , identifier }
               | "(" , [ parameter , { "," , parameter } ] , ")" ;

parameter = identifier , [ ":" , type_expression ] ;
```

---

### 2.9 Match Expressions

```ebnf
match_expression = "match" , expression , newline ,
                  match_arm_list ;

match_arm_list = { "|" , match_arm , newline } ;

match_arm = pattern , [ guard ] , "=>" , expression ;

guard = "when" , expression ;
```

---

### 2.10 Patterns

```ebnf
pattern = wildcard_pattern
        | literal_pattern
        | identifier_pattern
        | constructor_pattern
        | array_pattern
        | tuple_pattern
        | or_pattern
        ;

wildcard_pattern = "_" ;

literal_pattern = literal ;

identifier_pattern = identifier ;

constructor_pattern = variant_identifier , 
                     [ "(" , pattern_list , ")" ] ;

pattern_list = pattern , { "," , pattern } ;

array_pattern = "[" , [ pattern_list ] , "]" ;

tuple_pattern = "(" , pattern , "," , pattern , 
               { "," , pattern } , ")" ;

or_pattern = pattern , "|" , pattern , { "|" , pattern } ;
```

---

### 2.11 Unit Literal Expressions

```ebnf
unit_literal_expression = number_literal , "|>>" , type_identifier ;
```

---

## 3. Semantic Productions

### 3.1 Type Checking Rules

```ebnf
(* Type checking is defined semantically, not syntactically *)
(* These are pseudo-productions for documentation *)

type_check = expression , ":" , type_expression ;

(* Arithmetic operations require numeric types *)
arithmetic_type_rule = ( expression , ":" , numeric_type ) ,
                      arithmetic_op ,
                      ( expression , ":" , numeric_type ) ,
                      ":" , numeric_type ;

numeric_type = "Int" | "Float" ;

(* Comparison operations require Equatable or Ordered *)
comparison_type_rule = ( expression , ":" , comparable_type ) ,
                      comparison_op ,
                      ( expression , ":" , comparable_type ) ,
                      ":" , "Bool" ;

comparable_type = type_expression ;

(* Logical operations require Bool *)
logical_type_rule = ( expression , ":" , "Bool" ) ,
                   logical_op ,
                   ( expression , ":" , "Bool" ) ,
                   ":" , "Bool" ;

(* Array type checking *)
array_type_rule = "[" , { expression , ":" , element_type } , "]" ,
                 ":" , "[" , element_type , ":" , size , "]" ;

(* List type checking *)
list_type_rule = "[" , { expression , ":" , element_type } , "]" ,
                ":" , "[" , element_type , "]" ;

(* Vector type checking *)
vector_type_rule = "Vector" , "[" , element_type , [ ":" , dimensions ] , "]" ;
```

---

### 3.2 Abstraction Preservation Rules

```ebnf
(* Semantic constraints on application operators *)

(* |> preserves type structure *)
pipe_right_rule = ( expression , ":" , source_type ) ,
                 "|>" ,
                 ( function , ":" , source_type , "->" , target_type ) ,
                 ":" , target_type ;

(* |-> preserves abstraction level *)
abstraction_preserving_rule = 
    ( expression , ":" , abstraction_type ) ,
    "|->" ,
    ( function , ":" , abstraction_type , "->" , abstraction_type ) ,
    ":" , abstraction_type ;

(* |>> enhances abstraction *)
abstraction_enhancing_rule = 
    ( expression , ":" , base_type ) ,
    "|>>" ,
    type_identifier ,
    ":" , abstraction_type ,
    where_abstraction_of_base_type ;

where_abstraction_of_base_type = 
    "abstraction" , type_identifier , "of" , base_type ;
```

---

## 4. Operator Precedence Table

```ebnf
(* Precedence levels from highest (1) to lowest (15) *)
(* Based on HAPL operator precedence specification *)

precedence_1 = "!" | "-" ;                          (* Unary operators: NOT, negation *)
precedence_2 = "**" ;                               (* Exponentiation - right associative *)
precedence_3 = "*" | "/" | "%" ;                    (* Multiplicative *)
precedence_4 = "+" | "-" ;                          (* Additive *)
precedence_5 = "<" | "<=" | ">" | ">=" ;           (* Relational - chaining allowed *)
precedence_6 = "==" | "!=" ;                        (* Equality *)
precedence_7 = "&&" ;                               (* Logical AND - short-circuit *)
precedence_8 = "||" ;                               (* Logical OR - short-circuit *)
precedence_9 = "|>" | "<|" | "|->" | "|>>" | "|=>" | "|>=" ; (* Pipe/application ops *)
precedence_10 = "<->" ;                             (* Bidirectional - lowest binary *)
precedence_11 = "=>" ;                              (* Pattern match result *)
precedence_12 = ":" ;                               (* Type annotation *)
precedence_13 = "=" | "+=" | "-=" | "*=" | "/=" | "%=" 
             | "=+" | "=-" | "=*" | "=/" | "=%" ;   (* Assignment - right associative *)
precedence_14 = "(" | ")" | "->" | "[" | "]" ;     (* Grouping, member access, subscript *)

(* Associativity rules *)
left_associative = "*" | "/" | "%" | "+" | "-" 
                 | "<" | "<=" | ">" | ">=" 
                 | "==" | "!=" 
                 | "&&" | "||"
                 | "|>" | "<|" | "|->" | "|>>" | "|=>" | "|>=" ;

right_associative = "!" | "-" | "**" | "=" | compound_assign_op | ":" ;

non_associative = "<->" | "=>" ;

(* Special: Comparison chaining *)
(* a < b < c is syntactic sugar for (a < b) && (b < c) *)
chained_comparison = relational_expression , 
                    relational_op , relational_expression ,
                    { relational_op , relational_expression } ;

relational_op = "<" | "<=" | ">" | ">=" ;
```

---

## 5. Block Structure Syntax

```ebnf
(* Block syntax uses pipe (|) for statement separation *)

block = { "|" , statement , newline } ;

(* Function blocks *)
function_block = "function" , newline , block ;

(* Match arms use block structure *)
match_block = { "|" , match_arm , newline } ;

(* Loop bodies use block structure *)
loop_block = block ;
```

---

## 6. Collection Type Details

### 6.1 Array Syntax

```ebnf
(* Arrays: Fixed-size, contiguous, type-homogeneous *)
array_abstraction = "abstraction" , identifier , 
                   "of" , array_type ,
                   "which" , array_literal ;

(* Nested arrays for matrices *)
nested_array_type = "[" , array_type , ":" , integer_literal , "]" ;

(* Example: abstraction arr of [Int : 4] which [1, 2, 3, 4] *)
```

### 6.2 List Syntax

```ebnf
(* Lists: Dynamic-size, growable, type-homogeneous *)
list_abstraction = "abstraction" , identifier , 
                  "of" , list_type ,
                  "which" , array_literal ;

(* Nested lists allow ragged arrays *)
nested_list_type = "[" , list_type , "]" ;

(* Example: abstraction list of [Int] which [1, 2, 3, 4] *)
```

### 6.3 Vector Syntax

```ebnf
(* Vectors: Mathematical entities with direction and magnitude *)
vector_abstraction = "abstraction" , identifier , 
                    "of" , vector_type ,
                    "which" , array_literal ;

(* Fixed-dimension vector *)
fixed_vector_type = "Vector" , "[" , type_expression , ":" , integer_literal , "]" ;

(* Dynamic-dimension vector *)
dynamic_vector_type = "Vector" , "[" , type_expression , "]" ;

(* Example: abstraction velocity of Vector[Float : 3] which [1.5, 2.0, -0.5] *)
```

---

## 7. Loop Syntax Details

```ebnf
(* Loop with condition and step function *)
loop_with_lambda = "loop" , expression , lambda_expression ;

(* Loop with condition and function block *)
loop_with_block = "loop" , expression , newline , function_block ;

(* Loop with init, condition, and step *)
full_loop = "loop" , expression , expression , newline , function_block ;

(* Example 1: loop n < 5 (lambda n: n |> print <| "step %i" |> (n += 1)) *)
(* Example 2: 
   loop n < 5
   function
   | n |> print <| "step %i"
   | n =+ 1
*)
```

---

## 8. Complete Example Grammar Traces

### 8.1 Array Example

```ebnf
(* abstraction arr of [Int : 4] which [1, 2, 3, 4] *)
example_array = 
    "abstraction" , "arr" , 
    "of" , "[" , "Int" , ":" , "4" , "]" ,
    "which" , "[" , "1" , "," , "2" , "," , "3" , "," , "4" , "]" ;
```

### 8.2 Vector Example

```ebnf
(* abstraction velocity of Vector[Float : 3] which [1.5, 2.0, -0.5] *)
example_vector = 
    "abstraction" , "velocity" , 
    "of" , "Vector" , "[" , "Float" , ":" , "3" , "]" ,
    "which" , "[" , "1.5" , "," , "2.0" , "," , "-0.5" , "]" ;
```

### 8.3 Loop Example

```ebnf
(* loop n < 5
   function
   | n |> print <| "step %i"
   | n =+ 1
*)
example_loop = 
    "loop" , "n" , "<" , "5" , newline ,
    "function" , newline ,
    "|" , "n" , "|>" , "print" , "<|" , '"' , "step %i" , '"' , newline ,
    "|" , "n" , "=+" , "1" , newline ;
```

### 8.4 Match Example

```ebnf
(* match temp
   | x when x > 30.0 => "hot"
   | _ => "ok"
*)
example_match = 
    "match" , "temp" , newline ,
    "|" , "x" , "when" , "x" , ">" , "30.0" , "=>" , '"' , "hot" , '"' , newline ,
    "|" , "_" , "=>" , '"' , "ok" , '"' , newline ;
```

---

## 9. Grammar Validation Rules

```ebnf
(* Well-formedness constraints *)

valid_program = program , 
                where_all_abstractions_well_formed ,
                where_all_types_defined ,
                where_all_patterns_exhaustive ,
                where_no_type_cycles ,
                where_array_sizes_match ,
                where_vector_operations_valid ;

where_all_abstractions_well_formed = 
    forall_abstraction , base_type_exists , 
    constraints_are_boolean ;

where_all_types_defined = 
    forall_type_reference , definition_exists ;

where_all_patterns_exhaustive = 
    forall_match_expression , covers_all_cases ;

where_no_type_cycles = 
    forall_type_definition , not_self_referential ;

where_array_sizes_match = 
    forall_array_literal , element_count_equals_declared_size ;

where_vector_operations_valid = 
    forall_vector_operation , dimensions_compatible ;
```

---

## 10. Reserved Words and Symbols

```ebnf
reserved_words = keyword ;

reserved_symbols = arithmetic_op 
                 | compound_assign_op
                 | comparison_op 
                 | logical_op 
                 | application_op 
                 | assign_op 
                 | type_annotation 
                 | function_type_arrow 
                 | pattern_arrow 
                 | pattern_separator 
                 | member_access
                 | lparen | rparen 
                 | lbracket | rbracket 
                 | comma | semicolon | dot ;
```

---

## 11. Lexical Analysis Priorities

```ebnf
(* Token recognition order for lexer implementation *)

token = whitespace          (* Skip *)
      | comment             (* Skip *)
      | keyword             (* Check before identifier *)
      | operator            (* Multi-char ops before single-char *)
      | identifier          (* After keywords *)
      | number_literal      (* Float before int *)
      | string_literal
      | array_literal
      | delimiter
      ;

(* Multi-character operators must be checked before single-character *)
operator_recognition_order = 
    "|>>" | "|->" | "|=>" | "|>=" | "|>" | "<->" (* Application/bidirectional ops *)
    | "->"                                    (* Member access & function type *)
    | "**"                                    (* Exponentiation *)
    | "+=" | "-=" | "*=" | "/=" | "%="       (* Compound assignment *)
    | "=+" | "=-" | "=*" | "=/" | "=%"       (* Alternative compound assignment *)
    | "<=" | ">=" | "==" | "!=" | "&&" | "||" | "<|" (* Comparison/logical/pipe left *)
    | "=>"                                    (* Pattern arrow *)
    | "+" | "-" | "*" | "/" | "%" | "<" | ">" (* Single-char arithmetic/comparison *)
    | "!" | "=" | ":" | "|" | "." | "," | ";" (* Other single-char *)
    ;
```

---

## 12. Collection Operations

### 12.1 Array Operations

```ebnf
array_length = array_expression , "->" , "len" ;

array_index = array_expression , "[" , expression , "]" ;

array_to_string = array_expression , "|>>" , "String" ;
```

### 12.2 List Operations

```ebnf
list_length = list_expression , "->" , "len" ;

list_append = list_expression , "->" , "push" , "(" , expression , ")" ;

list_remove = list_expression , "->" , "pop" , "(" , ")" ;

list_index = list_expression , "[" , expression , "]" ;
```

### 12.3 Vector Operations

```ebnf
vector_magnitude = vector_expression , "->" , "magnitude" ;

vector_normalize = vector_expression , "->" , "normalize" ;

vector_dot_product = vector_expression , "->" , "dot" , "(" , vector_expression , ")" ;

vector_cross_product = vector_expression , "->" , "cross" , "(" , vector_expression , ")" ;

vector_addition = vector_expression , "+" , vector_expression ;

vector_scalar_mult = vector_expression , "*" , scalar_expression ;
```

---

## End of Grammar Specification

This complete E-BNF grammar defines all syntactic structures of HAPL, including:
- Arrays (fixed-size collections)
- Lists (dynamic-size collections)
- Vectors (mathematical entities)
- Loop constructs with function blocks
- Block-based syntax using pipe (|) separators
- Pattern matching with block syntax
- Compound assignment operators
- Member access with arrow (->) operator

The grammar maintains semantic correctness through type checking and abstraction preservation rules while supporting both functional and imperative programming paradigms.
