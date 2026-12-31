// haplc Goose package root module. Sibling modules (cx, diag, lexer,
// parser, resolve, fmt, ...) are loaded through these imports.
import std;
import cx;
import diag;
import lexer;
import parser;
import loader;
import resolve;
import fmt;
import ty;
import check;
import hlir;
import contracts;
import memory;
import allocfree;
import stackuse;
import lint;
import mlir;
import cgen;
import spawn;
import lsp;
