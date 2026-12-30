#!/usr/bin/env python3
"""AI-agent evaluation harness for HAPL (spec §12).

Measures compiler-side actionability that any agent (human or model)
benefits from, plus end-to-end solvability:

- Seeded-error repair tasks: baseline `haplc check --json` must produce
  the expected diagnostic code with an exact primary span (byte range
  derived from a needle substring in the broken file); `haplc fix
  --dry-run` applicability is recorded; a repair attempt (golden patch
  in --self-test mode, or an external agent command via $AGENT_CMD)
  must then pass `check` (and build+run for generation tasks).
- Generation tasks: stub must fail the expected-stdout check; the
  repaired program must build and print the expected stdout.
- Token/context metrics: diagnostic JSON bytes and `query context`
  bytes per task (rough token estimate = bytes/4), recorded raw.

Agent protocol ($AGENT_CMD): invoked as `$AGENT_CMD <workdir> <prompt.md>`
with the task files copied into <workdir>; it must edit files in place.
Without $AGENT_CMD the harness applies golden patches and labels the
results a golden ceiling (not model performance).

Usage:
  python3 agent_eval/run_eval.py [--self-test] [--haplc PATH]
                                 [--out-dir DIR] [--agent-cmd CMD]
Exit code 0 iff every task's repair attempt passes.
"""

import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile


def run(cmd, cwd=None, timeout=120):
    r = subprocess.run(cmd, cwd=cwd, stdout=subprocess.PIPE,
                       stderr=subprocess.PIPE, text=True, timeout=timeout)
    return r.returncode, r.stdout, r.stderr


def find_nth_span(text_bytes: bytes, needle: str, occurrence: int):
    nb = needle.encode()
    idx = -1
    for _ in range(occurrence):
        idx = text_bytes.find(nb, idx + 1)
        if idx < 0:
            return None
    return [idx, idx + len(nb)]


def check_json(haplc, path):
    code, out, err = run([haplc, "check", "--json", str(path)])
    try:
        doc = json.loads(out) if out.strip() else {"diagnostics": []}
    except json.JSONDecodeError:
        doc = {"diagnostics": []}
    return code, out, doc.get("diagnostics", [])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true",
                    help="use golden patches as the repair attempt")
    ap.add_argument("--haplc", default=os.environ.get("HAPLC", "haplc"))
    ap.add_argument("--out-dir", default=None)
    ap.add_argument("--agent-cmd", default=None)
    args = ap.parse_args()
    args.haplc = os.path.abspath(args.haplc)

    here = os.path.dirname(os.path.abspath(__file__))
    tasks_root = os.path.join(here, "tasks")
    out_dir = args.out_dir or os.path.join(here, "results")
    os.makedirs(out_dir, exist_ok=True)
    agent_cmd = args.agent_cmd or os.environ.get("AGENT_CMD")
    mode = "agent" if agent_cmd else "golden-ceiling"
    if not agent_cmd and not args.self_test:
        print("note: no --agent-cmd given; using golden patches (ceiling measurement)", file=sys.stderr)

    task_ids = sorted(d for d in os.listdir(tasks_root)
                      if os.path.isdir(os.path.join(tasks_root, d)))
    rows = []
    all_ok = True
    for tid in task_ids:
        tdir = os.path.join(tasks_root, tid)
        meta = json.load(open(os.path.join(tdir, "expected.json")))
        entry_rel = meta["entry"]
        work = tempfile.mkdtemp(prefix=f"hapl_eval_{tid}_")
        # copy task files (broken/stub + prompt) into workdir
        for name in os.listdir(tdir):
            src = os.path.join(tdir, name)
            if os.path.isfile(src):
                shutil.copy(src, os.path.join(work, name))
        filename = os.path.basename(entry_rel)
        entry_path = os.path.join(work, filename)
        src_bytes = open(entry_path, "rb").read()

        # baseline diagnosis
        code, out_json, diags = check_json(args.haplc, entry_path)
        errors = [d for d in diags if d.get("severity") == "error"]
        codes = [d.get("code") for d in errors]
        span_exact = None
        if meta.get("needle"):
            exp_span = find_nth_span(src_bytes, meta["needle"], meta.get("occurrence", 1))
            for d in errors:
                if d.get("code") == meta.get("code") and d.get("primary"):
                    span_exact = (d["primary"].get("bytes") == exp_span)
                    break
        # fix applicability (dry run)
        fix_code, fix_out, _ = run([args.haplc, "fix", "--dry-run", str(entry_path)])
        fix_applicable = '"replacement"' in fix_out and '"applied":false' in fix_out
        # context size (token proxy); broken files fail `query context`,
        # so fall back to `query symbols` output size there.
        _c, ctx_out, _e = run([args.haplc, "query", "context", str(entry_path)])
        if not ctx_out.strip():
            _c, ctx_out, _e = run([args.haplc, "query", "symbols", str(entry_path)])
        ctx_bytes = len(ctx_out.encode())

        # repair attempt
        steps = 0
        if agent_cmd:
            parts = agent_cmd.split()
            r = subprocess.run(parts + [work, os.path.join(work, "prompt.md")],
                               timeout=300, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            steps = 1
            _ = r
        else:
            golden_dir = os.path.join(tdir, "golden")
            for name in os.listdir(golden_dir):
                shutil.copy(os.path.join(golden_dir, name), os.path.join(work, name))
            steps = 1
            golden_entry = os.path.join(work, os.path.basename(meta.get("golden_entry", filename)))
            if os.path.exists(golden_entry):
                entry_path = golden_entry

        # verify repair
        code2, _o2, diags2 = check_json(args.haplc, entry_path)
        repaired = code2 == 0 and not any(d.get("severity") == "error" for d in diags2)
        stdout_ok = None
        if repaired and meta.get("expected_stdout") is not None:
            exe = os.path.join(work, "prog")
            bcode, _bo, _be = run([args.haplc, "build", str(entry_path), "--out", exe],
                                  cwd=work)
            if bcode == 0:
                _rc, rout, _re = run([exe])
                stdout_ok = (rout == meta["expected_stdout"])
                repaired = repaired and stdout_ok
            else:
                repaired = False
        all_ok = all_ok and repaired
        rows.append({
            "task": tid, "kind": meta.get("kind"), "baseline_codes": codes,
            "span_exact": span_exact, "fix_applicable": fix_applicable,
            "repaired": repaired, "stdout_ok": stdout_ok, "steps": steps,
            "diag_bytes": len(out_json.encode()), "context_bytes": ctx_bytes,
        })
        print(f"{tid}: baseline={codes} span_exact={span_exact} "
              f"fix_applicable={fix_applicable} repaired={repaired} "
              f"diag_bytes={len(out_json.encode())} context_bytes={ctx_bytes}")

    lines = [
        "# Agent evaluation results (raw)",
        "",
        f"- mode: {mode} ({'external agent via AGENT_CMD' if agent_cmd else 'golden patches — ceiling, not model performance'})",
        f"- haplc: {args.haplc}",
        "",
        "| task | kind | baseline codes | span exact | fix applicable | repaired | steps | diag bytes | context bytes | est. context tokens |",
        "|---|---|---|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        lines.append(
            f"| {r['task']} | {r['kind']} | {', '.join(r['baseline_codes'])} | {r['span_exact']} | "
            f"{r['fix_applicable']} | {r['repaired']} | {r['steps']} | {r['diag_bytes']} | {r['context_bytes']} | {r['context_bytes']//4} |"
        )
    lines.append("")
    lines.append("Token estimate = context_bytes/4 (rough proxy, recorded raw bytes are authoritative).")
    lines.append("Span exact compares the first expected-code diagnostic's primary byte span to the needle-derived span in the broken file.")
    out_path = os.path.join(out_dir, "results.md")
    open(out_path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
    print(f"results written to {out_path}")
    return 0 if all_ok else 1


if __name__ == "__main__":
    sys.exit(main())
