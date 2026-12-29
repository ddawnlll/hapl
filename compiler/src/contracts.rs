//! Contract analysis tiers 0–1 (spec §4, ADR-0003).
//!
//! Tier 0: malformed detection (impure calls, misplaced old/result,
//! potentially-trapping division/modulo, non-boolean clauses already
//! caught by the type checker).
//! Tier 1: constant propagation + interval/range analysis over machine
//! numerics (float intervals with a documented epsilon; integer constants
//! kept exact in `i128` where possible). Every clause site is classified
//! proven / disproven / unknown — unknown is **never** reported as proven.
//! Call-site `requires`, return-site `ensures`, and `make` type-invariant
//! sites are checked. Unknown ⇒ warning diagnostic (a runtime trap check
//! will be emitted by the backend under the default `check-unknown`
//! policy); disproven/malformed ⇒ error.

use crate::ast::*;
use crate::diagnostic::{ContractInfo, ContractState, Diagnostic, Severity};
use crate::interner::{Interner, Symbol};
use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq)]
pub struct Interval {
    pub lo: f64,
    pub hi: f64,
    pub ival: Option<i128>,
    pub fval: Option<f64>,
    /// Value is known ≠ `excluded` point (only 0-exclusion is used for
    /// division safety; general point exclusion stored for completeness).
    pub excluded: Option<f64>,
}

impl Interval {
    pub fn top() -> Self {
        Interval {
            lo: f64::NEG_INFINITY,
            hi: f64::INFINITY,
            ival: None,
            fval: None,
            excluded: None,
        }
    }

    pub fn int_const(v: i128) -> Self {
        Interval {
            lo: v as f64,
            hi: v as f64,
            ival: Some(v),
            fval: Some(v as f64),
            excluded: None,
        }
    }

    pub fn float_const(v: f64) -> Self {
        Interval {
            lo: v,
            hi: v,
            ival: None,
            fval: Some(v),
            excluded: None,
        }
    }

    pub fn range(lo: f64, hi: f64) -> Self {
        Interval {
            lo,
            hi,
            ival: None,
            fval: None,
            excluded: None,
        }
    }

    pub fn is_const(&self) -> bool {
        self.ival.is_some() || self.fval.is_some()
    }

    pub fn const_f64(&self) -> Option<f64> {
        self.fval.or_else(|| self.ival.map(|v| v as f64))
    }

    /// Proven nonzero: const ≠ 0, interval strictly one side of 0, or the
    /// only excluded point is 0 (interval may still straddle 0, but the
    /// value itself is never 0 — sufficient for division safety).
    pub fn proven_nonzero(&self) -> bool {
        if let Some(c) = self.const_f64() {
            return c != 0.0;
        }
        (self.lo > 0.0 || self.hi < 0.0) || self.excluded == Some(0.0)
    }
}

/// A classified contract site, consumed by MLIR lowering (task 6):
/// a clause is emitted as a runtime check unless every site is Proven.
#[derive(Debug, Clone)]
pub struct ClauseSite {
    /// Owning function name (for requires/ensures), empty for type clauses.
    pub fn_name: String,
    /// Owning type name (for invariant/make sites), empty for functions.
    pub type_name: String,
    pub kind: String,
    pub state: ContractState,
    pub clause_span: crate::span::Span,
    pub expr: Box<Expr>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Tri {
    True,
    False,
    Unknown,
}

/// Run an SMT solver (default `z3`, override with $Z3) on a script.
/// Returns trimmed stdout, or None on spawn failure / any error.
/// UNKNOWN is preserved by callers on None — never upgraded to proven.
fn run_smt_solver(script: &str) -> Option<String> {
    use std::io::Write;
    let solver = std::env::var("Z3")
        .ok()
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "z3".to_string());
    let mut child = std::process::Command::new(&solver)
        .args(["-smt2", "-in"])
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .spawn()
        .ok()?;
    {
        let mut stdin = child.stdin.take()?;
        stdin.write_all(script.as_bytes()).ok()?;
    }
    let out = child.wait_with_output().ok()?;
    if !out.status.success() && out.stdout.is_empty() {
        return None;
    }
    String::from_utf8(out.stdout).ok()
}

fn tri_state(t: Tri) -> ContractState {
    match t {
        Tri::True => ContractState::Proven,
        Tri::False => ContractState::Disproven,
        Tri::Unknown => ContractState::Unknown,
    }
}

type Env = HashMap<Symbol, Interval>;

/// Which site produced an SMT discharge attempt (key-role selection).
#[derive(Debug, Clone, Copy, PartialEq)]
enum SmtSite {
    Ensures,
    Call,
    Make,
}

/// Translation key for SMT variables: caller params, callee params, free
/// (result/self) — kept distinct even when interner symbols collide by name.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
enum SKey {
    Caller(u32),
    Callee(u32),
}

struct SmtTr {
    decls: Vec<String>,
    facts: Vec<String>,
    vars: HashMap<SKey, String>,
    kinds: HashMap<SKey, bool>, // true = Bool, false = Int
    len_vars: HashMap<String, String>,
    counter: usize,
    caller_intervals: HashMap<u32, Interval>,
    callee_intervals: HashMap<u32, Interval>,
}

type SmtRes<T> = Result<T, String>;

impl SmtTr {
    fn new(
        caller_intervals: HashMap<u32, Interval>,
        callee_intervals: HashMap<u32, Interval>,
    ) -> Self {
        SmtTr {
            decls: Vec::new(),
            facts: Vec::new(),
            vars: HashMap::new(),
            kinds: HashMap::new(),
            len_vars: HashMap::new(),
            counter: 0,
            caller_intervals,
            callee_intervals,
        }
    }

    fn fresh_name(&mut self) -> String {
        let n = self.counter;
        self.counter += 1;
        format!("v{n}")
    }

    fn interval_for(&self, key: SKey) -> Option<Interval> {
        match key {
            SKey::Caller(id) => self.caller_intervals.get(&id).cloned(),
            SKey::Callee(id) => self.callee_intervals.get(&id).cloned(),
        }
    }

    fn int_var(&mut self, key: SKey) -> SmtRes<String> {
        if let Some(name) = self.vars.get(&key) {
            if self.kinds.get(&key).copied().unwrap_or(false) {
                return Err("variable kind conflict".into());
            }
            return Ok(name.clone());
        }
        let name = self.fresh_name();
        self.decls.push(format!("(declare-const {name} Int)"));
        self.vars.insert(key, name.clone());
        self.kinds.insert(key, false);
        if let Some(iv) = self.interval_for(key) {
            self.add_interval_facts(&name, &iv)?;
        }
        Ok(name)
    }

    fn bool_var(&mut self, key: SKey) -> SmtRes<String> {
        if let Some(name) = self.vars.get(&key) {
            if !self.kinds.get(&key).copied().unwrap_or(false) {
                return Err("variable kind conflict".into());
            }
            return Ok(name.clone());
        }
        let name = self.fresh_name();
        self.decls.push(format!("(declare-const {name} Bool)"));
        self.vars.insert(key, name.clone());
        self.kinds.insert(key, true);
        Ok(name)
    }

    fn add_interval_facts(&mut self, name: &str, iv: &Interval) -> SmtRes<()> {
        let int_bound = |x: f64| -> SmtRes<Option<i128>> {
            if !x.is_finite() {
                return Ok(None);
            }
            if x.fract() != 0.0 {
                return Err("non-integer interval bound".into());
            }
            Ok(Some(x as i128))
        };
        if let Some(v) = iv.ival {
            self.facts.push(format!("(assert (= {name} {v}))"));
            return Ok(());
        }
        if let Some(lo) = int_bound(iv.lo)? {
            self.facts.push(format!("(assert (>= {name} {lo}))"));
        }
        if let Some(hi) = int_bound(iv.hi)? {
            self.facts.push(format!("(assert (<= {name} {hi}))"));
        }
        if let Some(ex) = iv.excluded {
            if ex.fract() == 0.0 && ex.is_finite() {
                self.facts
                    .push(format!("(assert (not (= {name} {})))", ex as i128));
            }
        }
        Ok(())
    }

    fn int_lit(raw: &str) -> SmtRes<String> {
        let cleaned: String = raw.chars().filter(|c| *c != '_').collect();
        let (neg, digits) = match cleaned.strip_prefix('-') {
            Some(r) => (true, r),
            None => (false, cleaned.as_str()),
        };
        let v: i128 = if let Some(hex) = digits
            .strip_prefix("0x")
            .or_else(|| digits.strip_prefix("0X"))
        {
            i128::from_str_radix(hex, 16).map_err(|_| "bad int literal".to_string())?
        } else if let Some(bin) = digits
            .strip_prefix("0b")
            .or_else(|| digits.strip_prefix("0B"))
        {
            i128::from_str_radix(bin, 2).map_err(|_| "bad int literal".to_string())?
        } else {
            digits
                .parse::<i128>()
                .map_err(|_| "bad int literal".to_string())?
        };
        if neg {
            if v == 0 {
                Ok("0".to_string())
            } else {
                Ok(format!("(- {})", v.unsigned_abs()))
            }
        } else {
            Ok(v.to_string())
        }
    }

    fn is_numeral(term: &str) -> bool {
        term.chars()
            .next()
            .map(|c| c.is_ascii_digit())
            .unwrap_or(false)
            || term.starts_with("(- ")
    }

    fn translate_int(
        &mut self,
        e: &Expr,
        interner: &Interner,
        keyfn: &dyn Fn(Symbol) -> SKey,
    ) -> SmtRes<String> {
        match &e.kind {
            ExprKind::IntLit(raw) => Self::int_lit(raw),
            ExprKind::FloatLit(_) => Err("float literal".into()),
            ExprKind::Ident(s) => self.int_var(keyfn(*s)),
            ExprKind::Unop {
                op: UnOp::Neg,
                expr,
            } => {
                let inner = self.translate_int(expr, interner, keyfn)?;
                Ok(format!("(- {inner})"))
            }
            ExprKind::BinOp { op, left, right } => {
                let l = self.translate_int(left, interner, keyfn)?;
                let r = self.translate_int(right, interner, keyfn)?;
                match op {
                    BinOp::Add => Ok(format!("(+ {l} {r})")),
                    BinOp::Sub => Ok(format!("(- {l} {r})")),
                    BinOp::Mul => {
                        if Self::is_numeral(&l) || Self::is_numeral(&r) {
                            Ok(format!("(* {l} {r})"))
                        } else {
                            Err("nonlinear multiplication".into())
                        }
                    }
                    _ => Err("unsupported arithmetic in SMT translation".into()),
                }
            }
            ExprKind::Member { base, name, .. } => {
                let mname = interner.resolve(*name).unwrap_or("");
                if mname == "raw" {
                    return self.translate_int(base, interner, keyfn);
                }
                if mname == "length" {
                    // length of a named collection variable: fresh Int >= 0
                    let base_name = match &base.kind {
                        ExprKind::Ident(s) => format!("{:?}", keyfn(*s)),
                        _ => return Err("length of non-variable".into()),
                    };
                    if let Some(v) = self.len_vars.get(&base_name) {
                        return Ok(v.clone());
                    }
                    let v = self.fresh_name();
                    self.decls.push(format!("(declare-const {v} Int)"));
                    self.facts.push(format!("(assert (>= {v} 0))"));
                    self.len_vars.insert(base_name, v.clone());
                    return Ok(v);
                }
                // old.<field>
                if let ExprKind::Ident(bs) = &base.kind {
                    if interner.resolve(*bs) == Some("old") {
                        return self.int_var(SKey::Caller(name.0));
                    }
                }
                Err("unsupported member in SMT translation".into())
            }
            ExprKind::Comptime(inner) => self.translate_int(inner, interner, keyfn),
            _ => Err("unsupported expression in SMT translation".into()),
        }
    }

    fn translate_bool(
        &mut self,
        e: &Expr,
        interner: &Interner,
        keyfn: &dyn Fn(Symbol) -> SKey,
    ) -> SmtRes<String> {
        match &e.kind {
            ExprKind::BoolLit(b) => Ok(b.to_string()),
            ExprKind::Ident(s) => self.bool_var(keyfn(*s)),
            ExprKind::Unop {
                op: UnOp::Not,
                expr,
            } => {
                let inner = self.translate_bool(expr, interner, keyfn)?;
                Ok(format!("(not {inner})"))
            }
            ExprKind::BinOp { op, left, right } => match op {
                BinOp::And => {
                    let l = self.translate_bool(left, interner, keyfn)?;
                    let r = self.translate_bool(right, interner, keyfn)?;
                    Ok(format!("(and {l} {r})"))
                }
                BinOp::Or => {
                    let l = self.translate_bool(left, interner, keyfn)?;
                    let r = self.translate_bool(right, interner, keyfn)?;
                    Ok(format!("(or {l} {r})"))
                }
                BinOp::Eq | BinOp::NotEq => {
                    // Try integer equality first, then boolean equality.
                    let int_eq = (|| -> SmtRes<String> {
                        let l = self.translate_int(left, interner, keyfn)?;
                        let r = self.translate_int(right, interner, keyfn)?;
                        Ok(if *op == BinOp::Eq {
                            format!("(= {l} {r})")
                        } else {
                            format!("(not (= {l} {r}))")
                        })
                    })();
                    match int_eq {
                        Ok(t) => Ok(t),
                        Err(_) => {
                            let l = self.translate_bool(left, interner, keyfn)?;
                            let r = self.translate_bool(right, interner, keyfn)?;
                            Ok(if *op == BinOp::Eq {
                                format!("(= {l} {r})")
                            } else {
                                format!("(not (= {l} {r}))")
                            })
                        }
                    }
                }
                BinOp::Lt | BinOp::LtEq | BinOp::Gt | BinOp::GtEq => {
                    let l = self.translate_int(left, interner, keyfn)?;
                    let r = self.translate_int(right, interner, keyfn)?;
                    let sym = match op {
                        BinOp::Lt => "<",
                        BinOp::LtEq => "<=",
                        BinOp::Gt => ">",
                        _ => ">=",
                    };
                    Ok(format!("({sym} {l} {r})"))
                }
                _ => Err("unsupported boolean operator in SMT translation".into()),
            },
            ExprKind::Member { base, name, .. } => {
                // old.<bool field>
                if let ExprKind::Ident(bs) = &base.kind {
                    if interner.resolve(*bs) == Some("old") {
                        return self.bool_var(SKey::Caller(name.0));
                    }
                }
                Err("unsupported member in SMT translation".into())
            }
            ExprKind::Comptime(inner) => self.translate_bool(inner, interner, keyfn),
            _ => Err("unsupported boolean expression in SMT translation".into()),
        }
    }
}

pub struct ContractPass<'a> {
    interner: &'a Interner,
    smt_enabled: bool,
    current_fn_requires: Vec<Contract>,
    decls_by_name: HashMap<Symbol, &'a Decl>,
    diagnostics: Vec<Diagnostic>,
    sites: Vec<ClauseSite>,
}

pub fn analyze_contracts(program: &Program, interner: &Interner) -> Vec<Diagnostic> {
    let mut pass = ContractPass {
        interner,
        smt_enabled: false,
        current_fn_requires: Vec::new(),
        decls_by_name: HashMap::new(),
        diagnostics: Vec::new(),
        sites: Vec::new(),
    };
    for item in &program.items {
        if let Item::Decl(d) = item {
            pass.decls_by_name.insert(d.name, d);
        }
    }
    pass.run(program);
    pass.diagnostics
}

/// Full analysis: diagnostics plus classified sites for codegen.
pub fn analyze_contracts_full(
    program: &Program,
    interner: &Interner,
) -> (Vec<Diagnostic>, Vec<ClauseSite>) {
    let mut pass = ContractPass {
        interner,
        smt_enabled: false,
        current_fn_requires: Vec::new(),
        decls_by_name: HashMap::new(),
        diagnostics: Vec::new(),
        sites: Vec::new(),
    };
    for item in &program.items {
        if let Item::Decl(d) = item {
            pass.decls_by_name.insert(d.name, d);
        }
    }
    pass.run(program);
    (pass.diagnostics, pass.sites)
}

/// Full analysis with optional Tier-3 SMT discharge of UNKNOWN sites.
pub fn analyze_contracts_full_with(
    program: &Program,
    interner: &Interner,
    smt_enabled: bool,
) -> (Vec<Diagnostic>, Vec<ClauseSite>) {
    let mut pass = ContractPass {
        interner,
        smt_enabled,
        current_fn_requires: Vec::new(),
        decls_by_name: HashMap::new(),
        diagnostics: Vec::new(),
        sites: Vec::new(),
    };
    for item in &program.items {
        if let Item::Decl(d) = item {
            pass.decls_by_name.insert(d.name, d);
        }
    }
    pass.run(program);
    (pass.diagnostics, pass.sites)
}

impl<'a> ContractPass<'a> {
    fn name(&self, s: Symbol) -> &str {
        self.interner.resolve(s).unwrap_or("<name>")
    }

    #[allow(clippy::too_many_arguments)]
    fn diag(
        &mut self,
        code: &'static str,
        msg: String,
        span: crate::span::Span,
        kind: &str,
        expr: &Expr,
        state: ContractState,
        warning: bool,
    ) {
        let mut d = Diagnostic::error(code, msg).with_span(span);
        if warning {
            d.severity = Severity::Warning;
        }
        d.contract = Some(ContractInfo {
            kind: kind.to_string(),
            expr: render_expr(expr, self.interner),
            state,
        });
        self.diagnostics.push(d);
    }

    fn run(&mut self, program: &Program) {
        // Tier 0: every clause in every declaration.
        for item in &program.items {
            if let Item::Decl(d) = item {
                self.tier0_decl(d);
            }
        }
        // Tier 1: ensures at return sites + call-site requires/make walks.
        for item in &program.items {
            match item {
                Item::Decl(d) => self.tier1_decl(d),
                Item::StaticAssert { expr, .. } => {
                    let mut env: Env = HashMap::new();
                    self.walk_expr(expr, &mut env);
                }
                Item::Import(_) => {}
            }
        }
    }

    // ---------- symbol helpers (name-based env) ----------
    // Envs are keyed by Symbol; clause/param names come from the same parse,
    // so symbol identity is consistent without needing fresh interning,
    // EXCEPT for synthetic keys "self"/"result"/"old" inserted below:
    // those are looked up by scanning param/decl names is fragile, so we
    // store them under symbols obtained by find-by-scan in `self.sym`.

    // ---------- Tier 0 ----------

    fn tier0_decl(&mut self, d: &Decl) {
        match &d.rhs {
            DeclRhs::Function { sig, contracts, .. } => {
                let env = self.fn_param_env(sig, Some(d));
                let req_env = env.clone();
                for c in contracts {
                    let clause_env = if c.kind == ContractKind::Ensures {
                        let mut e = env.clone();
                        self.apply_requires_facts(contracts, &mut e);
                        e
                    } else {
                        req_env.clone()
                    };
                    self.tier0_clause(c, &clause_env, ClauseCtx::Function);
                }
            }
            DeclRhs::Opaque { contracts, .. }
            | DeclRhs::Struct { contracts, .. }
            | DeclRhs::Enum { contracts, .. } => {
                let mut env: Env = HashMap::new();
                if let Some(s) = self.lookup_name("self") {
                    env.insert(s, Interval::top());
                }
                for c in contracts {
                    self.tier0_clause(c, &env, ClauseCtx::Type);
                }
            }
            DeclRhs::Interface { .. } | DeclRhs::Extern { .. } | DeclRhs::Value { .. } => {}
        }
    }

    fn lookup_name(&self, word: &str) -> Option<Symbol> {
        self.interner.lookup(word)
    }

    fn tier0_clause(&mut self, c: &Contract, env: &Env, ctx: ClauseCtx) {
        let mut malformed: Option<String> = None;
        self.tier0_walk(&c.expr, env, c.kind, ctx, &mut malformed);
        if let Some(why) = malformed {
            self.diag(
                "HAPL_CONTRACT_MALFORMED",
                format!("malformed {} clause: {why}", c.kind.as_str()),
                c.span,
                c.kind.as_str(),
                &c.expr,
                ContractState::Malformed,
                false,
            );
        }
    }

    fn tier0_walk(
        &self,
        e: &Expr,
        env: &Env,
        kind: ContractKind,
        ctx: ClauseCtx,
        malformed: &mut Option<String>,
    ) {
        if malformed.is_some() {
            return;
        }
        match &e.kind {
            ExprKind::Call { callee, args } => {
                // only Type.make(...) calls are allowed in contracts (v1)
                let is_make = matches!(&callee.kind,
                    ExprKind::Member { base, name, .. }
                    if self.name(*name) == "make" && matches!(base.kind, ExprKind::Ident(_)));
                if !is_make {
                    *malformed = Some("function calls are not allowed in contract clauses (contracts must be pure and total; only Type.make is permitted in v1)".into());
                    return;
                }
                self.tier0_walk(callee, env, kind, ctx, malformed);
                for a in args {
                    self.tier0_walk(&a.expr, env, kind, ctx, malformed);
                }
            }
            ExprKind::Assign { .. } => {
                *malformed = Some("assignment is not allowed in contract clauses".into());
            }
            ExprKind::Ident(sym) => {
                let n = self.name(*sym);
                if n == "old" && kind != ContractKind::Ensures {
                    *malformed = Some("'old' is only available in 'ensures' clauses".into());
                } else if n == "result" && (kind != ContractKind::Ensures || ctx == ClauseCtx::Type)
                {
                    *malformed =
                        Some("'result' is only available in function 'ensures' clauses".into());
                }
            }
            ExprKind::BinOp { op, left, right } => {
                if matches!(op, BinOp::Div | BinOp::Mod) {
                    let div = self.eval_interval(right, env);
                    if !div.proven_nonzero() {
                        *malformed = Some("division/modulo by a value that is not provably nonzero in a contract clause".into());
                        return;
                    }
                }
                self.tier0_walk(left, env, kind, ctx, malformed);
                self.tier0_walk(right, env, kind, ctx, malformed);
            }
            ExprKind::Unop { expr, .. } => self.tier0_walk(expr, env, kind, ctx, malformed),
            ExprKind::Member { base, .. } => self.tier0_walk(base, env, kind, ctx, malformed),
            ExprKind::SliceRange { base, lo, hi } => {
                self.tier0_walk(base, env, kind, ctx, malformed);
                self.tier0_walk(lo, env, kind, ctx, malformed);
                self.tier0_walk(hi, env, kind, ctx, malformed);
            }
            ExprKind::Index { base, index } => {
                self.tier0_walk(base, env, kind, ctx, malformed);
                self.tier0_walk(index, env, kind, ctx, malformed);
            }
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                self.tier0_walk(cond, env, kind, ctx, malformed);
                self.tier0_block(then_block, env, kind, ctx, malformed);
                if let Some(el) = else_expr {
                    self.tier0_walk(el, env, kind, ctx, malformed);
                }
            }
            ExprKind::Match { scrutinee, arms } => {
                self.tier0_walk(scrutinee, env, kind, ctx, malformed);
                for a in arms {
                    if let Some(g) = &a.guard {
                        self.tier0_walk(g, env, kind, ctx, malformed);
                    }
                    self.tier0_walk(&a.expr, env, kind, ctx, malformed);
                }
            }
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let StrPartKind::Expr(inner) = &p.kind {
                        self.tier0_walk(inner, env, kind, ctx, malformed);
                    }
                }
            }
            ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
                for x in es {
                    self.tier0_walk(x, env, kind, ctx, malformed);
                }
            }
            ExprKind::With { base, fields } => {
                self.tier0_walk(base, env, kind, ctx, malformed);
                for f in fields {
                    self.tier0_walk(&f.value, env, kind, ctx, malformed);
                }
            }
            ExprKind::Construct { fields, .. } => {
                for f in fields {
                    self.tier0_walk(&f.value, env, kind, ctx, malformed);
                }
            }
            ExprKind::Try(inner) | ExprKind::Comptime(inner) => {
                self.tier0_walk(inner, env, kind, ctx, malformed)
            }
            _ => {}
        }
    }

    fn tier0_block(
        &self,
        b: &Block,
        env: &Env,
        kind: ContractKind,
        ctx: ClauseCtx,
        malformed: &mut Option<String>,
    ) {
        for s in &b.stmts {
            match s {
                Stmt::Expr(e) => self.tier0_walk(e, env, kind, ctx, malformed),
                Stmt::Bind { value, .. } => self.tier0_walk(value, env, kind, ctx, malformed),
                Stmt::Assign { target, value, .. } => {
                    self.tier0_walk(target, env, kind, ctx, malformed);
                    self.tier0_walk(value, env, kind, ctx, malformed);
                }
                Stmt::Return { value: Some(v), .. } => {
                    self.tier0_walk(v, env, kind, ctx, malformed);
                }
                Stmt::Return { .. } => {}
                _ => {}
            }
        }
        if let Some(e) = &b.final_expr {
            self.tier0_walk(e, env, kind, ctx, malformed);
        }
    }

    // ---------- environments ----------

    fn fn_param_env(&self, sig: &FnSig, _decl: Option<&Decl>) -> Env {
        let mut env: Env = HashMap::new();
        for p in &sig.params {
            let iv = match &p.ty {
                Some(te) => self.param_interval(te),
                None => Interval::top(),
            };
            env.insert(p.name, iv);
        }
        env
    }

    fn param_interval(&self, te: &TypeExpr) -> Interval {
        match &te.kind {
            TypeKind::Named { name, args, .. } => {
                let n = self.name(*name);
                match n {
                    "Int8" => Interval::range(-128.0, 127.0),
                    "Int16" => Interval::range(-32768.0, 32767.0),
                    "Int32" => Interval::range(-2147483648.0, 2147483647.0),
                    "Int64" | "ISize" => {
                        Interval::range(-9.223372036854776e18, 9.223372036854776e18)
                    }
                    "UInt8" => Interval::range(0.0, 255.0),
                    "UInt16" => Interval::range(0.0, 65535.0),
                    "UInt32" => Interval::range(0.0, 4294967295.0),
                    "UInt64" | "UIntSize" => Interval::range(0.0, 1.8446744073709552e19),
                    "Float32" | "Float64" => Interval::top(),
                    _ => {
                        // nominal opaque: apply its type invariant bounds on the raw repr
                        if let Some(decl) = self.decls_by_name.get(name) {
                            if let DeclRhs::Opaque {
                                repr, contracts, ..
                            } = &decl.rhs
                            {
                                let mut iv = self.param_interval(repr);
                                let self_sym = self.find_name_in_program("self").unwrap_or(*name);
                                for c in contracts {
                                    if matches!(
                                        c.kind,
                                        ContractKind::Ensures | ContractKind::Invariant
                                    ) {
                                        let (lo, hi, excl) =
                                            self.bounds_from_pred(&c.expr, self_sym);
                                        if lo > iv.lo {
                                            iv.lo = lo;
                                        }
                                        if hi < iv.hi {
                                            iv.hi = hi;
                                        }
                                        if excl.is_some() {
                                            iv.excluded = excl;
                                        }
                                        iv.ival = None;
                                        iv.fval = None;
                                    }
                                }
                                let _ = args;
                                return iv;
                            }
                        }
                        Interval::top()
                    }
                }
            }
            TypeKind::Slice(_) | TypeKind::Array { .. } => Interval::top(),
            _ => Interval::top(),
        }
    }

    fn find_name_in_program(&self, word: &str) -> Option<Symbol> {
        // "self" may not be a parsed identifier anywhere; envs keyed by the
        // *predicate's* variable symbol are handled in bounds_from_pred by
        // comparing names directly, so this is only a fallback.
        self.lookup_name(word)
    }

    /// Extract interval bounds for `var` from a predicate of comparisons
    /// against constants, combined with `&&`.
    fn bounds_from_pred(&self, e: &Expr, var: Symbol) -> (f64, f64, Option<f64>) {
        let mut lo = f64::NEG_INFINITY;
        let mut hi = f64::INFINITY;
        let mut excl: Option<f64> = None;
        self.bounds_walk(e, var, &mut lo, &mut hi, &mut excl);
        (lo, hi, excl)
    }

    fn bounds_walk(
        &self,
        e: &Expr,
        var: Symbol,
        lo: &mut f64,
        hi: &mut f64,
        excl: &mut Option<f64>,
    ) {
        match &e.kind {
            ExprKind::BinOp {
                op: BinOp::And,
                left,
                right,
            } => {
                self.bounds_walk(left, var, lo, hi, excl);
                self.bounds_walk(right, var, lo, hi, excl);
            }
            ExprKind::BinOp { op, left, right } => {
                // var <op> const  |  const <op> var
                let (var_side, c, flipped) = match (&left.kind, const_number(right)) {
                    (ExprKind::Ident(s), Some(c)) if *s == var => (true, c, false),
                    _ => match (&right.kind, const_number(left)) {
                        (ExprKind::Ident(s), Some(c)) if *s == var => (true, c, true),
                        _ => return,
                    },
                };
                let _ = var_side;
                let eff = |o: BinOp| -> BinOp {
                    if flipped {
                        match o {
                            BinOp::Lt => BinOp::Gt,
                            BinOp::LtEq => BinOp::GtEq,
                            BinOp::Gt => BinOp::Lt,
                            BinOp::GtEq => BinOp::LtEq,
                            other => other,
                        }
                    } else {
                        o
                    }
                };
                match eff(*op) {
                    BinOp::Gt => *lo = lo.max(c),
                    BinOp::GtEq => *lo = lo.max(c),
                    BinOp::Lt => *hi = hi.min(c),
                    BinOp::LtEq => *hi = hi.min(c),
                    BinOp::Eq => {
                        *lo = lo.max(c);
                        *hi = hi.min(c);
                    }
                    BinOp::NotEq => *excl = Some(c),
                    _ => {}
                }
                // strictness is ignored (conservative tightening by the
                // constant itself is unsound for strict bounds by <1ulp on
                // floats; for integers Gt c means >= c+1 — we keep >= c,
                // which is a sound over-approximation, i.e. may only turn
                // a proven into unknown, never the reverse).
            }
            _ => {}
        }
    }

    fn apply_requires_facts(&self, contracts: &[Contract], env: &mut Env) {
        for c in contracts {
            if c.kind != ContractKind::Requires {
                continue;
            }
            // for each known var, tighten by this predicate
            let vars: Vec<Symbol> = env.keys().copied().collect();
            for v in vars {
                let (lo, hi, excl) = self.bounds_from_pred(&c.expr, v);
                let iv = env.get_mut(&v).unwrap();
                if lo > iv.lo {
                    iv.lo = lo;
                }
                if hi < iv.hi {
                    iv.hi = hi;
                }
                if excl.is_some() {
                    iv.excluded = excl;
                }
            }
        }
    }

    // ---------- interval evaluation ----------

    fn eval_interval(&self, e: &Expr, env: &Env) -> Interval {
        match &e.kind {
            ExprKind::IntLit(raw) => {
                let cleaned: String = raw.chars().filter(|c| *c != '_').collect();
                match cleaned.parse::<i128>() {
                    Ok(v) => Interval::int_const(v),
                    Err(_) => Interval::top(),
                }
            }
            ExprKind::FloatLit(raw) => {
                let cleaned: String = raw.chars().filter(|c| *c != '_').collect();
                match cleaned.parse::<f64>() {
                    Ok(v) => Interval::float_const(v),
                    Err(_) => Interval::top(),
                }
            }
            ExprKind::Ident(sym) => env.get(sym).cloned().unwrap_or_else(Interval::top),
            ExprKind::Unop {
                op: UnOp::Neg,
                expr,
            } => {
                let v = self.eval_interval(expr, env);
                Interval {
                    lo: -v.hi,
                    hi: -v.lo,
                    ival: v.ival.map(|x| -x),
                    fval: v.fval.map(|x| -x),
                    excluded: v.excluded.map(|x| -x),
                }
            }
            ExprKind::BinOp { op, left, right } => {
                let l = self.eval_interval(left, env);
                let r = self.eval_interval(right, env);
                interval_binop(*op, &l, &r)
            }
            ExprKind::Member { base, name, .. } => {
                let n = self.name(*name);
                if n == "length" {
                    return Interval::range(0.0, f64::INFINITY);
                }
                if let ExprKind::Ident(b) = &base.kind {
                    if self.name(*b) == "old" {
                        // old.<field>: find field symbol env entry by name
                        for (sym, iv) in env.iter() {
                            if self.name(*sym) == n {
                                return iv.clone();
                            }
                        }
                        return Interval::top();
                    }
                }
                // .raw and other members: approximate by base interval for
                // .raw (values are stored in repr units by our seeding),
                // otherwise top.
                if n == "raw" {
                    return self.eval_interval(base, env);
                }
                Interval::top()
            }
            ExprKind::Call { callee, args } => {
                // Type.make(x) has the interval of x (raw units)
                if let ExprKind::Member { name, .. } = &callee.kind {
                    if self.name(*name) == "make" {
                        if let Some(a) = args.first() {
                            return self.eval_interval(&a.expr, env);
                        }
                    }
                }
                Interval::top()
            }
            ExprKind::Comptime(inner) | ExprKind::Try(inner) => self.eval_interval(inner, env),
            _ => Interval::top(),
        }
    }

    fn eval3(&self, e: &Expr, env: &Env) -> Tri {
        match &e.kind {
            ExprKind::BoolLit(b) => {
                if *b {
                    Tri::True
                } else {
                    Tri::False
                }
            }
            ExprKind::Unop {
                op: UnOp::Not,
                expr,
            } => match self.eval3(expr, env) {
                Tri::True => Tri::False,
                Tri::False => Tri::True,
                Tri::Unknown => Tri::Unknown,
            },
            ExprKind::BinOp {
                op: BinOp::And,
                left,
                right,
            } => match (self.eval3(left, env), self.eval3(right, env)) {
                (Tri::False, _) | (_, Tri::False) => Tri::False,
                (Tri::True, Tri::True) => Tri::True,
                _ => Tri::Unknown,
            },
            ExprKind::BinOp {
                op: BinOp::Or,
                left,
                right,
            } => match (self.eval3(left, env), self.eval3(right, env)) {
                (Tri::True, _) | (_, Tri::True) => Tri::True,
                (Tri::False, Tri::False) => Tri::False,
                _ => Tri::Unknown,
            },
            ExprKind::BinOp { op, left, right }
                if matches!(
                    op,
                    BinOp::Eq | BinOp::NotEq | BinOp::Lt | BinOp::LtEq | BinOp::Gt | BinOp::GtEq
                ) =>
            {
                let l = self.eval_interval(left, env);
                let r = self.eval_interval(right, env);
                tri_compare(*op, &l, &r)
            }
            ExprKind::Ident(_) => Tri::Unknown,
            ExprKind::Member { .. } => Tri::Unknown,
            ExprKind::Call { .. } => Tri::Unknown,
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => match self.eval3(cond, env) {
                Tri::True => match &then_block.final_expr {
                    Some(fe) => self.eval3(fe, env),
                    None => Tri::Unknown,
                },
                Tri::False => match else_expr {
                    Some(el) => self.eval3(el, env),
                    None => Tri::Unknown,
                },
                Tri::Unknown => Tri::Unknown,
            },
            _ => Tri::Unknown,
        }
    }

    // ---------- Tier 1 ----------

    fn tier1_decl(&mut self, d: &Decl) {
        match &d.rhs {
            DeclRhs::Function {
                sig,
                contracts,
                body,
            } => {
                self.check_ensures_sites(d, sig, contracts, body);
                let mut env = self.fn_param_env(sig, Some(d));
                let prev_requires = std::mem::replace(
                    &mut self.current_fn_requires,
                    contracts
                        .iter()
                        .filter(|c| c.kind == ContractKind::Requires)
                        .cloned()
                        .collect(),
                );
                self.walk_block(body, &mut env);
                self.current_fn_requires = prev_requires;
            }
            DeclRhs::Value { value, .. } => {
                let mut env: Env = HashMap::new();
                self.walk_expr(value, &mut env);
            }
            DeclRhs::Opaque { operators, .. } => {
                for op in operators {
                    if let Some(impl_e) = &op.implementation {
                        let mut env: Env = HashMap::new();
                        if let ExprKind::Lambda { params, .. } = &impl_e.kind {
                            for p in params {
                                let iv = match &p.ty {
                                    Some(te) => self.param_interval(te),
                                    None => Interval::top(),
                                };
                                env.insert(p.name, iv);
                            }
                        }
                        self.walk_expr(impl_e, &mut env);
                    }
                }
            }
            DeclRhs::Struct { .. }
            | DeclRhs::Enum { .. }
            | DeclRhs::Interface { .. }
            | DeclRhs::Extern { .. } => {}
        }
    }

    fn check_ensures_sites(
        &mut self,
        _d: &Decl,
        sig: &FnSig,
        contracts: &[Contract],
        body: &Block,
    ) {
        let ensures: Vec<&Contract> = contracts
            .iter()
            .filter(|c| c.kind == ContractKind::Ensures)
            .collect();
        if ensures.is_empty() {
            return;
        }
        let base_env = self.fn_param_env(sig, None);
        let mut sites: Vec<(crate::span::Span, Option<Interval>)> = Vec::new();
        collect_return_intervals(self, body, &base_env, &mut sites);
        if sites.is_empty() {
            sites.push((body.span, None));
        }
        for c in ensures {
            let mut any_unknown = false;
            let mut any_disproven = false;
            let mut first_unknown_span = c.span;
            for (span, result_iv) in &sites {
                let mut env = base_env.clone();
                self.apply_requires_facts(contracts, &mut env);
                // `result` / `old` are referenced by name in eval helpers;
                // store result interval under every param-adjacent key we can:
                // use the clause's own `result` ident symbol if present in env
                // by inserting under a found symbol via lookup in the clause.
                if let Some(riv) = result_iv {
                    if let Some(rs) = self.find_ident_in(c, "result") {
                        env.insert(rs, riv.clone());
                    }
                }
                match self.eval3(&c.expr, &env) {
                    Tri::True => {}
                    Tri::False => {
                        any_disproven = true;
                        first_unknown_span = *span;
                    }
                    Tri::Unknown => {
                        let discharged = if self.smt_enabled {
                            self.try_smt_ensures(&c.expr, &env, contracts)
                        } else {
                            None
                        };
                        match discharged {
                            Some(Tri::True) => {}
                            Some(Tri::False) => {
                                any_disproven = true;
                                first_unknown_span = *span;
                            }
                            _ => {
                                any_unknown = true;
                                first_unknown_span = *span;
                            }
                        }
                    }
                }
            }
            let agg_state = if any_disproven {
                ContractState::Disproven
            } else if any_unknown {
                ContractState::Unknown
            } else {
                ContractState::Proven
            };
            self.sites.push(ClauseSite {
                fn_name: self.name(_d.name).to_string(),
                type_name: String::new(),
                kind: "ensures".to_string(),
                state: agg_state,
                clause_span: c.span,
                expr: c.expr.clone(),
            });
            if any_disproven {
                self.diag(
                    "HAPL_CONTRACT_DISPROVEN",
                    format!(
                        "'ensures' clause of '{}' is disproven at a return site",
                        self.name(_d.name)
                    ),
                    first_unknown_span,
                    "ensures",
                    &c.expr,
                    ContractState::Disproven,
                    false,
                );
            } else if any_unknown {
                self.diag(
                    "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK",
                    format!("'ensures' clause of '{}' could not be proven statically; a runtime check will be emitted (policy: check-unknown)", self.name(_d.name)),
                    first_unknown_span,
                    "ensures",
                    &c.expr,
                    ContractState::Unknown,
                    true,
                );
            }
        }
    }

    fn find_ident_in(&self, c: &Contract, word: &str) -> Option<Symbol> {
        fn go(e: &Expr, word: &str, pass: &ContractPass) -> Option<Symbol> {
            match &e.kind {
                ExprKind::Ident(s) if pass.name(*s) == word => Some(*s),
                ExprKind::BinOp { left, right, .. } => {
                    go(left, word, pass).or_else(|| go(right, word, pass))
                }
                ExprKind::Unop { expr, .. } => go(expr, word, pass),
                ExprKind::Member { base, .. } => go(base, word, pass),
                ExprKind::Call { callee, args } => go(callee, word, pass)
                    .or_else(|| args.iter().find_map(|a| go(&a.expr, word, pass))),
                _ => None,
            }
        }
        go(&c.expr, word, self)
    }

    fn walk_block(&mut self, block: &Block, env: &mut Env) {
        for stmt in &block.stmts {
            match stmt {
                Stmt::Bind { pattern, value, .. } => {
                    self.walk_expr(value, env);
                    let iv = self.eval_interval(value, env);
                    let mut binders = Vec::new();
                    pattern_binders(pattern, &mut binders);
                    for (s, _) in binders {
                        env.insert(s, iv.clone());
                    }
                }
                Stmt::Assign {
                    target, value, op, ..
                } => {
                    self.walk_expr(target, env);
                    self.walk_expr(value, env);
                    if *op == AssignOp::Eq {
                        if let ExprKind::Ident(s) = &target.kind {
                            let iv = self.eval_interval(value, env);
                            env.insert(*s, iv);
                        }
                    }
                }
                Stmt::Return { value, .. } => {
                    if let Some(v) = value {
                        self.walk_expr(v, env);
                    }
                }
                Stmt::Expr(e) => self.walk_expr(e, env),
                Stmt::Break { .. } | Stmt::Continue { .. } => {}
            }
        }
        if let Some(e) = &block.final_expr {
            self.walk_expr(e, env);
        }
    }

    fn walk_block_scoped(&mut self, block: &Block, env: &Env) {
        let mut inner = env.clone();
        self.walk_block(block, &mut inner);
    }

    fn walk_expr(&mut self, e: &Expr, env: &mut Env) {
        match &e.kind {
            ExprKind::Call { callee, args } => {
                self.walk_expr(callee, env);
                for a in args {
                    self.walk_expr(&a.expr, env);
                }
                self.classify_call(e, callee, args, env);
            }
            ExprKind::BinOp { left, right, .. } => {
                self.walk_expr(left, env);
                self.walk_expr(right, env);
            }
            ExprKind::Unop { expr, .. } => self.walk_expr(expr, env),
            ExprKind::Member { base, .. } => self.walk_expr(base, env),
            ExprKind::Index { base, index } => {
                self.walk_expr(base, env);
                self.walk_expr(index, env);
            }
            ExprKind::SliceRange { base, lo, hi } => {
                self.walk_expr(base, env);
                self.walk_expr(lo, env);
                self.walk_expr(hi, env);
            }
            ExprKind::Interp(parts) => {
                for p in parts {
                    if let StrPartKind::Expr(inner) = &p.kind {
                        self.walk_expr(inner, env);
                    }
                }
            }
            ExprKind::Tuple(es) | ExprKind::Array(es) | ExprKind::VecLit(es) => {
                for x in es.clone() {
                    self.walk_expr(&x, env);
                }
            }
            ExprKind::Lambda { params, body, .. } => {
                let mut inner = env.clone();
                for p in params {
                    let iv = match &p.ty {
                        Some(te) => self.param_interval(te),
                        None => Interval::top(),
                    };
                    inner.insert(p.name, iv);
                }
                match body {
                    LambdaBody::Expr(be) => self.walk_expr(be, &mut inner),
                    LambdaBody::Block(b) => self.walk_block(b, &mut inner),
                }
            }
            ExprKind::If {
                cond,
                then_block,
                else_expr,
            } => {
                self.walk_expr(cond, env);
                self.walk_block_scoped(then_block, env);
                if let Some(el) = else_expr {
                    self.walk_expr(el, env);
                }
            }
            ExprKind::Match { scrutinee, arms } => {
                self.walk_expr(scrutinee, env);
                for arm in arms.clone() {
                    if let Some(g) = &arm.guard {
                        let mut inner = env.clone();
                        self.walk_expr(g, &mut inner);
                    }
                    let mut inner = env.clone();
                    self.walk_expr(&arm.expr, &mut inner);
                }
            }
            ExprKind::While { cond, body } => {
                self.walk_expr(cond, env);
                self.walk_block_scoped(body, env);
            }
            ExprKind::For { iter, body, .. } => {
                self.walk_expr(iter, env);
                self.walk_block_scoped(body, env);
            }
            ExprKind::Region(b) | ExprKind::Unsafe(b) | ExprKind::Block(b) => {
                self.walk_block_scoped(b, env);
            }
            ExprKind::Comptime(inner) | ExprKind::Try(inner) => self.walk_expr(inner, env),
            ExprKind::With { base, fields } => {
                self.walk_expr(base, env);
                for f in fields {
                    self.walk_expr(&f.value, env);
                }
            }
            ExprKind::Construct { fields, .. } => {
                for f in fields {
                    self.walk_expr(&f.value, env);
                }
            }
            ExprKind::Assign { target, value, .. } => {
                self.walk_expr(target, env);
                self.walk_expr(value, env);
            }
            _ => {}
        }
    }

    /// Tier-3 SMT discharge attempt for one UNKNOWN clause site.
    /// `callee_params`: (param symbol, arg interval, arg expr) — arg exprs
    /// are asserted equal to fresh callee variables. `extra` clauses are
    /// caller `requires` used as facts. Returns None (UNKNOWN preserved)
    /// on any translation bail, solver absence, timeout, or error.
    fn try_smt(
        &self,
        clause: &Expr,
        env: &Env,
        callee_params: &[(Symbol, Interval, Option<Expr>)],
        extra: &[Contract],
        site: SmtSite,
    ) -> Option<Tri> {
        let mut caller_intervals: HashMap<u32, Interval> = HashMap::new();
        for (s, iv) in env.iter() {
            caller_intervals.insert(s.0, iv.clone());
        }
        let mut callee_intervals: HashMap<u32, Interval> = HashMap::new();
        for (s, iv, _) in callee_params {
            callee_intervals.insert(s.0, iv.clone());
        }
        let callee_ids: std::collections::HashSet<u32> =
            callee_params.iter().map(|(s, _, _)| s.0).collect();
        let keyfn = |s: Symbol| -> SKey {
            match site {
                SmtSite::Call | SmtSite::Make => {
                    if callee_ids.contains(&s.0) {
                        SKey::Callee(s.0)
                    } else {
                        SKey::Caller(s.0)
                    }
                }
                SmtSite::Ensures => SKey::Caller(s.0),
            }
        };
        let caller_keyfn = |s: Symbol| SKey::Caller(s.0);
        let mut tr = SmtTr::new(caller_intervals, callee_intervals);
        let script = (|| -> Option<String> {
            for (sym, iv, argexpr) in callee_params {
                let cvar = tr.int_var(SKey::Callee(sym.0)).ok()?;
                let _ = iv;
                if let Some(ae) = argexpr {
                    let cterm = tr.translate_int(ae, self.interner, &caller_keyfn).ok()?;
                    tr.facts.push(format!("(assert (= {cvar} {cterm}))"));
                }
            }
            for c in extra {
                if c.kind != ContractKind::Requires {
                    continue;
                }
                let ct = tr
                    .translate_bool(&c.expr, self.interner, &caller_keyfn)
                    .ok()?;
                tr.facts.push(format!("(assert {ct})"));
            }
            let clause_term = tr.translate_bool(clause, self.interner, &keyfn).ok()?;
            let mut script = String::from("(set-logic QF_LIA)\n(set-option :timeout 5000)\n");
            for d in &tr.decls {
                script.push_str(d);
                script.push('\n');
            }
            for f in &tr.facts {
                script.push_str(f);
                script.push('\n');
            }
            script.push_str(&format!("(assert (not {clause_term}))\n(check-sat)\n"));
            Some(script)
        })()?;
        let out = run_smt_solver(&script)?;
        match out.trim() {
            "unsat" => Some(Tri::True),
            "sat" => Some(Tri::False),
            _ => None,
        }
    }

    fn try_smt_ensures(&self, clause: &Expr, env: &Env, contracts: &[Contract]) -> Option<Tri> {
        let extra: Vec<Contract> = contracts
            .iter()
            .filter(|c| c.kind == ContractKind::Requires)
            .cloned()
            .collect();
        self.try_smt(clause, env, &[], &extra, SmtSite::Ensures)
    }

    fn classify_call(&mut self, call: &Expr, callee: &Expr, args: &[CallArg], env: &Env) {
        // Type.make(x): check type invariant clauses with self := arg interval
        if let ExprKind::Member { base, name, .. } = &callee.kind {
            if self.name(*name) == "make" {
                if let ExprKind::Ident(tsym) = &base.kind {
                    if let Some(decl) = self.decls_by_name.get(tsym) {
                        if let DeclRhs::Opaque { contracts, .. } = &decl.rhs {
                            if let Some(a0) = args.first() {
                                let arg_iv = self.eval_interval(&a0.expr, env);
                                for c in contracts.iter().filter(|c| {
                                    matches!(
                                        c.kind,
                                        ContractKind::Ensures | ContractKind::Invariant
                                    )
                                }) {
                                    let mut cenv: Env = HashMap::new();
                                    if let Some(ss) = self.find_ident_in(c, "self") {
                                        cenv.insert(ss, arg_iv.clone());
                                    }
                                    let tri = {
                                        let t0 = self.eval3(&c.expr, &cenv);
                                        if t0 == Tri::Unknown && self.smt_enabled {
                                            let cp = vec![(
                                                self.find_ident_in(c, "self")
                                                    .unwrap_or(crate::interner::Symbol(0)),
                                                arg_iv.clone(),
                                                Some(a0.expr.as_ref().clone()),
                                            )];
                                            self.try_smt(
                                                &c.expr,
                                                &cenv,
                                                &cp,
                                                &Vec::new(),
                                                SmtSite::Make,
                                            )
                                            .unwrap_or(Tri::Unknown)
                                        } else {
                                            t0
                                        }
                                    };
                                    self.sites.push(ClauseSite {
                                        fn_name: String::new(),
                                        type_name: self.name(*tsym).to_string(),
                                        kind: c.kind.as_str().to_string(),
                                        state: tri_state(tri),
                                        clause_span: c.span,
                                        expr: c.expr.clone(),
                                    });
                                    match tri {
                                        Tri::True => {}
                                        Tri::False => self.diag(
                                            "HAPL_CONTRACT_DISPROVEN",
                                            format!("type invariant of '{}' is disproven at this construction", self.name(*tsym)),
                                            call.span,
                                            c.kind.as_str(),
                                            &c.expr,
                                            ContractState::Disproven,
                                            false,
                                        ),
                                        Tri::Unknown => self.diag(
                                            "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK",
                                            format!("type invariant of '{}' could not be proven here; a runtime check will be emitted (policy: check-unknown)", self.name(*tsym)),
                                            call.span,
                                            c.kind.as_str(),
                                            &c.expr,
                                            ContractState::Unknown,
                                            true,
                                        ),
                                    }
                                }
                            }
                        }
                    }
                }
                return;
            }
        }
        // Function call: check `requires` clauses with param := arg intervals
        if let ExprKind::Ident(fsym) = &callee.kind {
            if let Some(decl) = self.decls_by_name.get(fsym) {
                if let DeclRhs::Function { sig, contracts, .. } = &decl.rhs {
                    let requires: Vec<&Contract> = contracts
                        .iter()
                        .filter(|c| c.kind == ContractKind::Requires)
                        .collect();
                    if requires.is_empty() {
                        return;
                    }
                    let mut cenv: Env = HashMap::new();
                    for (i, p) in sig.params.iter().enumerate() {
                        let iv = args
                            .get(i)
                            .map(|a| self.eval_interval(&a.expr, env))
                            .unwrap_or_else(Interval::top);
                        cenv.insert(p.name, iv);
                    }
                    for c in requires {
                        let tri = {
                            let t0 = self.eval3(&c.expr, &cenv);
                            if t0 == Tri::Unknown && self.smt_enabled {
                                let cp: Vec<(Symbol, Interval, Option<Expr>)> = sig
                                    .params
                                    .iter()
                                    .enumerate()
                                    .map(|(i, prm)| {
                                        (
                                            prm.name,
                                            cenv.get(&prm.name)
                                                .cloned()
                                                .unwrap_or_else(Interval::top),
                                            args.get(i).map(|a| a.expr.as_ref().clone()),
                                        )
                                    })
                                    .collect();
                                let extra = self.current_fn_requires.clone();
                                self.try_smt(&c.expr, &cenv, &cp, &extra, SmtSite::Call)
                                    .unwrap_or(Tri::Unknown)
                            } else {
                                t0
                            }
                        };
                        self.sites.push(ClauseSite {
                            fn_name: self.name(*fsym).to_string(),
                            type_name: String::new(),
                            kind: "requires".to_string(),
                            state: tri_state(tri),
                            clause_span: c.span,
                            expr: c.expr.clone(),
                        });
                        match tri {
                            Tri::True => {}
                            Tri::False => self.diag(
                                "HAPL_CONTRACT_DISPROVEN",
                                format!("'requires' clause of '{}' is disproven at this call", self.name(*fsym)),
                                call.span,
                                "requires",
                                &c.expr,
                                ContractState::Disproven,
                                false,
                            ),
                            Tri::Unknown => self.diag(
                                "HAPL_CONTRACT_UNKNOWN_RUNTIME_CHECK",
                                format!("'requires' clause of '{}' could not be proven at this call; a runtime check will be emitted (policy: check-unknown)", self.name(*fsym)),
                                call.span,
                                "requires",
                                &c.expr,
                                ContractState::Unknown,
                                true,
                            ),
                        }
                    }
                }
            }
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum ClauseCtx {
    Function,
    Type,
}

fn collect_return_intervals(
    pass: &ContractPass,
    block: &Block,
    env: &Env,
    out: &mut Vec<(crate::span::Span, Option<Interval>)>,
) {
    let mut local = env.clone();
    for stmt in &block.stmts {
        match stmt {
            Stmt::Return { span, value } => {
                let iv = value.as_ref().map(|v| pass.eval_interval(v, &local));
                out.push((*span, iv));
            }
            Stmt::Bind { pattern, value, .. } => {
                let iv = pass.eval_interval(value, &local);
                let mut binders = Vec::new();
                pattern_binders(pattern, &mut binders);
                for (s, _) in binders {
                    local.insert(s, iv.clone());
                }
            }
            Stmt::Expr(e) => collect_returns_in_expr(pass, e, &local, out),
            _ => {}
        }
    }
    if let Some(fe) = &block.final_expr {
        let iv = pass.eval_interval(fe, &local);
        out.push((fe.span, Some(iv)));
        collect_returns_in_expr(pass, fe, &local, out);
    }
}

fn collect_returns_in_expr(
    pass: &ContractPass,
    e: &Expr,
    env: &Env,
    out: &mut Vec<(crate::span::Span, Option<Interval>)>,
) {
    match &e.kind {
        ExprKind::If {
            then_block,
            else_expr,
            ..
        } => {
            collect_return_intervals(pass, then_block, env, out);
            if let Some(el) = else_expr {
                collect_returns_in_expr(pass, el, env, out);
            }
        }
        ExprKind::Match { arms, .. } => {
            for a in arms {
                collect_returns_in_expr(pass, &a.expr, env, out);
            }
        }
        ExprKind::Block(b) => collect_return_intervals(pass, b, env, out),
        ExprKind::Region(b) | ExprKind::Unsafe(b) => collect_return_intervals(pass, b, env, out),
        _ => {}
    }
}

fn const_number(e: &Expr) -> Option<f64> {
    match &e.kind {
        ExprKind::IntLit(raw) => {
            let c: String = raw.chars().filter(|ch| *ch != '_').collect();
            c.parse::<i128>().ok().map(|v| v as f64)
        }
        ExprKind::FloatLit(raw) => {
            let c: String = raw.chars().filter(|ch| *ch != '_').collect();
            c.parse::<f64>().ok()
        }
        ExprKind::Unop {
            op: UnOp::Neg,
            expr,
        } => const_number(expr).map(|v| -v),
        _ => None,
    }
}

fn interval_binop(op: BinOp, l: &Interval, r: &Interval) -> Interval {
    // exact integer constant propagation
    if let (Some(a), Some(b)) = (l.ival, r.ival) {
        let v = match op {
            BinOp::Add => a.checked_add(b),
            BinOp::Sub => a.checked_sub(b),
            BinOp::Mul => a.checked_mul(b),
            BinOp::Div => {
                if b == 0 {
                    None
                } else {
                    a.checked_div(b)
                }
            }
            BinOp::Mod => {
                if b == 0 {
                    None
                } else {
                    a.checked_rem(b)
                }
            }
            _ => None,
        };
        if let Some(v) = v {
            return Interval::int_const(v);
        }
    }
    if let (Some(a), Some(b)) = (l.const_f64(), r.const_f64()) {
        let v = match op {
            BinOp::Add => Some(a + b),
            BinOp::Sub => Some(a - b),
            BinOp::Mul => Some(a * b),
            BinOp::Div => {
                if b == 0.0 {
                    None
                } else {
                    Some(a / b)
                }
            }
            BinOp::Mod => {
                if b == 0.0 {
                    None
                } else {
                    Some(a % b)
                }
            }
            _ => None,
        };
        if let Some(v) = v {
            if v.is_finite() {
                return Interval::float_const(v);
            }
        }
    }
    match op {
        BinOp::Add => Interval::range(l.lo + r.lo, l.hi + r.hi),
        BinOp::Sub => Interval::range(l.lo - r.hi, l.hi - r.lo),
        BinOp::Mul => {
            if (l.lo == 0.0 && l.hi == 0.0) || (r.lo == 0.0 && r.hi == 0.0) {
                return Interval::float_const(0.0);
            }
            let vals = [l.lo * r.lo, l.lo * r.hi, l.hi * r.lo, l.hi * r.hi];
            let lo = vals.iter().cloned().fold(f64::INFINITY, f64::min);
            let hi = vals.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
            if lo.is_nan() || hi.is_nan() {
                Interval::top()
            } else {
                Interval::range(lo, hi)
            }
        }
        BinOp::Div => {
            if !r.proven_nonzero() || r.lo == f64::NEG_INFINITY || r.hi == f64::INFINITY {
                return Interval::top();
            }
            let vals = [l.lo / r.lo, l.lo / r.hi, l.hi / r.lo, l.hi / r.hi];
            let lo = vals.iter().cloned().fold(f64::INFINITY, f64::min);
            let hi = vals.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
            if lo.is_nan() || hi.is_nan() {
                Interval::top()
            } else {
                Interval::range(lo, hi)
            }
        }
        BinOp::Mod => Interval::top(),
        _ => Interval::top(),
    }
}

fn tri_compare(op: BinOp, l: &Interval, r: &Interval) -> Tri {
    const EPS: f64 = 1e-9;
    // exact constants first (with float epsilon for equality on non-int consts)
    if let (Some(a), Some(b)) = (l.const_f64(), r.const_f64()) {
        let both_int = l.ival.is_some() && r.ival.is_some();
        let eq = if both_int {
            a == b
        } else {
            (a - b).abs() <= EPS * (1.0 + a.abs() + b.abs())
        };
        return match op {
            BinOp::Eq => {
                if eq {
                    Tri::True
                } else {
                    Tri::False
                }
            }
            BinOp::NotEq => {
                if eq {
                    Tri::False
                } else {
                    Tri::True
                }
            }
            BinOp::Lt => {
                if a < b && !eq {
                    Tri::True
                } else if a >= b {
                    Tri::False
                } else {
                    Tri::Unknown
                }
            }
            BinOp::LtEq => {
                if a < b || eq {
                    Tri::True
                } else {
                    Tri::False
                }
            }
            BinOp::Gt => {
                if a > b && !eq {
                    Tri::True
                } else if a <= b {
                    Tri::False
                } else {
                    Tri::Unknown
                }
            }
            BinOp::GtEq => {
                if a > b || eq {
                    Tri::True
                } else {
                    Tri::False
                }
            }
            _ => Tri::Unknown,
        };
    }
    // interval disjointness / ordering
    match op {
        BinOp::Lt => {
            if l.hi < r.lo {
                Tri::True
            } else if l.lo >= r.hi {
                Tri::False
            } else {
                Tri::Unknown
            }
        }
        BinOp::LtEq => {
            if l.hi <= r.lo {
                Tri::True
            } else if l.lo > r.hi {
                Tri::False
            } else {
                Tri::Unknown
            }
        }
        BinOp::Gt => {
            if l.lo > r.hi {
                Tri::True
            } else if l.hi <= r.lo {
                Tri::False
            } else {
                Tri::Unknown
            }
        }
        BinOp::GtEq => {
            if l.lo >= r.hi {
                Tri::True
            } else if l.hi < r.lo {
                Tri::False
            } else {
                Tri::Unknown
            }
        }
        BinOp::Eq => {
            if l.hi < r.lo || r.hi < l.lo {
                Tri::False
            } else {
                Tri::Unknown
            }
        }
        BinOp::NotEq => {
            if l.lo == l.hi && r.lo == r.hi && l.lo == r.lo {
                Tri::False
            } else if l.hi < r.lo || r.hi < l.lo {
                Tri::True
            } else {
                Tri::Unknown
            }
        }
        _ => Tri::Unknown,
    }
}

/// Compact source-like rendering of a contract expression for diagnostics.
pub fn render_expr(e: &Expr, interner: &Interner) -> String {
    match &e.kind {
        ExprKind::Ident(s) => interner.resolve(*s).unwrap_or("<name>").to_string(),
        ExprKind::IntLit(r) | ExprKind::FloatLit(r) | ExprKind::CharLit(r) => r.clone(),
        ExprKind::StrLit(s) => format!("\"{s}\""),
        ExprKind::BoolLit(b) => b.to_string(),
        ExprKind::BinOp { op, left, right } => {
            format!(
                "({} {} {})",
                render_expr(left, interner),
                binop_str(*op),
                render_expr(right, interner)
            )
        }
        ExprKind::Unop { op, expr } => {
            let p = match op {
                UnOp::Neg => "-",
                UnOp::Not => "!",
            };
            format!("{p}{}", render_expr(expr, interner))
        }
        ExprKind::Member { base, name, .. } => {
            format!(
                "{}.{}",
                render_expr(base, interner),
                interner.resolve(*name).unwrap_or("?")
            )
        }
        ExprKind::Call { callee, args } => {
            let parts: Vec<String> = args
                .iter()
                .map(|a| render_expr(&a.expr, interner))
                .collect();
            format!("{}({})", render_expr(callee, interner), parts.join(", "))
        }
        ExprKind::Interp(_) => "\"…\"".to_string(),
        ExprKind::Try(inner) => format!("{}?", render_expr(inner, interner)),
        _ => "<expr>".to_string(),
    }
}

fn binop_str(op: BinOp) -> &'static str {
    match op {
        BinOp::Add => "+",
        BinOp::Sub => "-",
        BinOp::Mul => "*",
        BinOp::Div => "/",
        BinOp::Mod => "%",
        BinOp::Eq => "==",
        BinOp::NotEq => "!=",
        BinOp::Lt => "<",
        BinOp::LtEq => "<=",
        BinOp::Gt => ">",
        BinOp::GtEq => ">=",
        BinOp::And => "&&",
        BinOp::Or => "||",
        BinOp::Pipe => "|>",
    }
}
