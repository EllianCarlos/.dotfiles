"""bulk-read / code-write: send I/O-heavy work to a cheap worker model.

The caller's context only ever sees the answer (bulk-read) or a one-line
receipt (code-write). The file contents go to the worker, never to the caller.
Installed twice by modules/ai/shunt.nix; the command name picks the mode.
Token usage and cost are reported on stderr.
"""
import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time

MAX_BYTES = 600_000
TIMEOUT = 240

BULK_READER = (
    "You are a precise code analyst. Read the provided files and answer the question concisely. "
    "Output structured bullets only. No greetings, no prose, no preambles. Lead every bullet with "
    "the exact name, type, or line number. Every file line is prefixed with its line number; cite "
    "claims as path:line. Use nested bullets for details. Skip anything the caller did not ask for. "
    "If the answer is not in the files, say so in one line."
)

CODE_WRITER = (
    "You generate code files based on a spec and reference files. Match the existing patterns, "
    "conventions, naming, and style exactly. Output only the code - no explanations, no markdown "
    "fences. If the spec is ambiguous, make reasonable choices that match the reference code's patterns."
)


def conf_value(key, default):
    if os.environ.get(key):
        return os.environ[key]
    try:
        with open(os.path.expanduser("~/.config/shunt/config.env")) as fh:
            for line in fh:
                m = re.match(rf"^{key}=(.*)$", line.strip())
                if m:
                    return m.group(1)
    except OSError:
        pass
    return default


def corpus(paths, numbered):
    parts, size = [], 0
    for p in paths:
        with open(p, encoding="utf-8", errors="replace") as fh:
            text = fh.read()
        size += len(text)
        if size > MAX_BYTES:
            sys.exit(f"shunt: corpus exceeds {MAX_BYTES} bytes at {p}; split the paths across calls")
        lines = text.splitlines()
        body = "\n".join(f"{i}\t{l}" for i, l in enumerate(lines, 1)) if numbered else text
        parts.append(f'<file path="{p}" lines="{len(lines)}">\n{body}\n</file>')
    return "\n".join(parts), size


def run_claude(system, prompt, model):
    base = ["claude", "-p", "--model", model, "--system-prompt", system, "--tools", "",
            "--no-session-persistence", "--output-format", "json"]
    # --bare drops hooks, CLAUDE.md and tool schemas (~60 tokens of overhead instead of ~16k),
    # but it cannot use OAuth logins. Fall back to a hook-free normal session for those.
    attempts = [base + ["--bare"],
                base + ["--settings", '{"disableAllHooks":true}', "--strict-mcp-config", "--disable-slash-commands"]]
    err = ""
    for argv in attempts:
        try:
            # One-shot call: a cache write costs 1.25x input and is rarely read back.
            env = dict(os.environ, DISABLE_PROMPT_CACHING="1")
            proc = subprocess.run(argv, input=prompt, capture_output=True, text=True, timeout=TIMEOUT, env=env)
        except subprocess.TimeoutExpired:
            print(f"shunt: claude/{model} timed out; falling through", file=sys.stderr)
            return None
        try:
            out = json.loads(proc.stdout)
        except json.JSONDecodeError:
            err = (proc.stderr or proc.stdout).strip()[-500:]
            continue
        if proc.returncode == 0 and not out.get("is_error"):
            return out
        err = str(out.get("result") or proc.stderr)[-500:]
    print(f"shunt: claude/{model} failed ({err.strip()[-200:]}); falling through", file=sys.stderr)
    return None


def run_cmd_leg(conf_key, system, prompt):
    """One SHUNT_*_CMD fallback leg: a shell command that reads the prompt on
    stdin and prints the answer. A missing binary or a failing command falls
    through to the next leg, so legs can be wired before their CLI exists."""
    cmd = conf_value(conf_key, "").strip()
    if not cmd:
        return None
    try:
        binary = shlex.split(cmd)[0]
    except ValueError:
        return None
    if not shutil.which(binary):
        print(f"shunt: {binary} not on PATH; skipping {conf_key} leg", file=sys.stderr)
        return None
    start = time.time()
    try:
        proc = subprocess.run(cmd, shell=True, input=f"{system}\n\n{prompt}", capture_output=True,
                              text=True, timeout=TIMEOUT)
    except (OSError, subprocess.TimeoutExpired):
        print(f"shunt: {conf_key} leg failed; falling through", file=sys.stderr)
        return None
    if proc.returncode != 0 or not proc.stdout.strip():
        print(f"shunt: {conf_key} leg failed ({(proc.stderr or '').strip()[-200:]}); falling through",
              file=sys.stderr)
        return None
    print(f"shunt: worker={cmd!r} {time.time() - start:.1f}s", file=sys.stderr)
    return proc.stdout


def run_agy(agy, system, question, paths):
    """Gemini through the agy fallback chain. agy reads the files itself, in its sandbox.

    It gets line-numbered copies: on raw files the models guess the numbers and
    cite lines that are off by several."""
    start = time.time()
    with tempfile.TemporaryDirectory(prefix="shunt-") as root:
        listing = []
        for i, p in enumerate(paths):
            copy = os.path.join(root, f"{i}-{os.path.basename(p)}")
            with open(p, encoding="utf-8", errors="replace") as src, open(copy, "w") as dst:
                dst.writelines(f"{n}\t{line}\n" for n, line in enumerate(src.read().splitlines(), 1))
            listing.append(f"{copy} (cite as {p})")
        prompt = (f"{system}\n\nFILES (numbered copies; cite the original path as plain text, not a link):\n"
                  + "\n".join(listing) + f"\n\n{question}")
        try:
            proc = subprocess.run([agy, prompt, "--add-dir", root, "--sandbox", "--dangerously-skip-permissions"],
                                  capture_output=True, text=True, timeout=TIMEOUT)
        except (OSError, subprocess.TimeoutExpired):
            return None
    if proc.returncode != 0 or not proc.stdout.strip():
        print(f"shunt: agy chain failed, falling through: {proc.stderr.strip()[:300]}", file=sys.stderr)
        return None
    print(f"shunt: worker=agy {time.time() - start:.1f}s", file=sys.stderr)
    return proc.stdout


def run_worker(system, prompt, question=None, paths=None):
    agy = os.path.expanduser(conf_value("SHUNT_AGY", ""))
    if agy and paths and os.access(agy, os.X_OK):
        answer = run_agy(agy, system, question, paths)
        if answer is not None:
            return answer
    model = conf_value("SHUNT_DELEGATE", "sonnet")
    custom = os.environ.get("SHUNT_WORKER")
    start = time.time()
    if custom:
        # Any command that reads the prompt on stdin and prints the answer.
        proc = subprocess.run(custom, shell=True, input=f"{system}\n\n{prompt}", capture_output=True,
                              text=True, timeout=TIMEOUT)
        if proc.returncode != 0:
            sys.exit(f"shunt: SHUNT_WORKER failed: {proc.stderr.strip()[-500:]}")
        print(f"shunt: worker={custom!r} {time.time() - start:.1f}s", file=sys.stderr)
        return proc.stdout
    # Free tiers before paid haiku, per modules/ai/shunt.nix: opencode
    # deepseek-free -> openrouter nemotron-free. Each
    # leg reads the corpus inline on stdin and falls through on failure.
    for key in ("SHUNT_OPENCODE_DEEPSEEK_CMD", "SHUNT_OPENROUTER_CMD"):
        answer = run_cmd_leg(key, system, prompt)
        if answer is not None:
            return answer
    out = run_claude(system, prompt, model)
    if out is not None:
        usage = {}
        for m, u in (out.get("modelUsage") or {}).items():
            usage = u
            model = m
        tokens_in = sum(usage.get(k, 0) for k in ("inputTokens", "cacheReadInputTokens", "cacheCreationInputTokens"))
        print(f"shunt: worker={model} in={tokens_in} out={usage.get('outputTokens', 0)} "
              f"cost=${out.get('total_cost_usd', 0):.4f} {time.time() - start:.1f}s", file=sys.stderr)
        return out.get("result", "")
    # Remaining chain per modules/ai/shunt.nix: haiku (above, already tried)
    # -> kiro -> qwen. Each cmd leg reads the corpus inline on stdin.
    for key in ("SHUNT_KIRO_CMD", "SHUNT_QWEN_CMD"):
        answer = run_cmd_leg(key, system, prompt)
        if answer is not None:
            return answer
    sys.exit("shunt: worker chain exhausted (agy, opencode-free, openrouter-free, claude, kiro, qwen)")


def strip_fences(text):
    m = re.match(r"^\s*```[^\n]*\n(.*?)\n```\s*$", text, re.S)
    return m.group(1) if m else text


def bulk_read(argv):
    ap = argparse.ArgumentParser(prog="bulk-read", description="Answer a question about files on a cheap model.")
    ap.add_argument("--question", "-q", required=True)
    ap.add_argument("--paths", "-p", nargs="+", required=True)
    a = ap.parse_args(argv)
    body, size = corpus(a.paths, numbered=True)
    answer = run_worker(BULK_READER, f"{body}\n\nQUESTION: {a.question}", f"QUESTION: {a.question}", a.paths)
    print(f"shunt: kept ~{size // 4} tokens of file content out of the caller's context", file=sys.stderr)
    print(answer.strip())


def code_write(argv):
    ap = argparse.ArgumentParser(prog="code-write", description="Generate a file from a spec and reference files.")
    ap.add_argument("--spec", "-s", required=True)
    ap.add_argument("--reference", "-r", nargs="+", required=True)
    ap.add_argument("--target", "-t")
    ap.add_argument("--force", action="store_true", help="overwrite an existing target")
    a = ap.parse_args(argv)
    if a.target and os.path.exists(a.target) and not a.force:
        sys.exit(f"shunt: {a.target} exists; pass --force to overwrite")
    body, _ = corpus(a.reference, numbered=False)
    target = f"\nTARGET FILE: {a.target}" if a.target else ""
    code = strip_fences(run_worker(CODE_WRITER, f"REFERENCE FILES:\n{body}\n\nSPEC: {a.spec}{target}",
                                    f"The FILES are the reference files.\nSPEC: {a.spec}{target}", a.reference))
    if not a.target:
        print(code)
        return
    os.makedirs(os.path.dirname(os.path.abspath(a.target)), exist_ok=True)
    with open(a.target, "w") as fh:
        fh.write(code if code.endswith("\n") else code + "\n")
    print(f"code-write: wrote {a.target} ({code.count(chr(10)) + 1} lines). Review it with a bounded read or a test run.")


if __name__ == "__main__":
    mode = os.path.basename(sys.argv[0])
    (code_write if mode == "code-write" else bulk_read)(sys.argv[1:])
