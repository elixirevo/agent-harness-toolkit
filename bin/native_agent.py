#!/usr/bin/env python3
"""Minimal agentic loop for OpenAI-compatible endpoints (ollama, LM Studio,
llama.cpp server, vLLM). Stdlib only — no external dependencies.

Reads the task prompt from stdin, runs a tool-call loop (read_file / write_file /
edit_file / bash), and prints the model's final text answer to stdout.

Invoked by run-agent.sh as the `native` runner; the model must support
OpenAI-style function calling (`tools` / `tool_calls`).
"""
import argparse
import json
import os
import signal
import subprocess
import sys
import urllib.error
import urllib.request

# keep output stable regardless of the caller's locale
for _stream in (sys.stdout, sys.stderr):
    if hasattr(_stream, "reconfigure"):
        _stream.reconfigure(encoding="utf-8", errors="replace")

MAX_TOOL_OUTPUT = 8000   # chars per tool result fed back to the model
MAX_READ_LINES = 400

TOOLS = [
    {
        "type": "function",
        "function": {
            "name": "read_file",
            "description": (
                "Read a file from the repository. Returns numbered lines. "
                "Use offset/limit for large files."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "File path relative to the repository root"},
                    "offset": {"type": "integer", "description": "1-based line to start from (default 1)"},
                    "limit": {"type": "integer", "description": f"Max lines to return (default {MAX_READ_LINES})"},
                },
                "required": ["path"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "write_file",
            "description": "Create or fully overwrite a file in the repository.",
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "File path relative to the repository root"},
                    "content": {"type": "string", "description": "Full file content"},
                },
                "required": ["path", "content"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "edit_file",
            "description": (
                "Replace old_string with new_string in a file. old_string must "
                "match the file content exactly once. You must read_file the file "
                "first in this session."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "path": {"type": "string", "description": "File path relative to the repository root"},
                    "old_string": {"type": "string", "description": "Exact text to replace (must be unique in the file)"},
                    "new_string": {"type": "string", "description": "Replacement text"},
                },
                "required": ["path", "old_string", "new_string"],
            },
        },
    },
    {
        "type": "function",
        "function": {
            "name": "bash",
            "description": (
                "Run a shell command from the repository root. Returns stdout, "
                "stderr and the exit code. Use for searching (grep), running "
                "tests (make check), git, etc."
            ),
            "parameters": {
                "type": "object",
                "properties": {
                    "command": {"type": "string", "description": "Shell command to run"},
                    "timeout": {"type": "integer", "description": "Seconds before the command is killed (default 120)"},
                },
                "required": ["command"],
            },
        },
    },
]


class ToolExecutor:
    def __init__(self, repo_root):
        self.repo_root = os.path.realpath(repo_root)
        self.read_files = set()

    def _resolve(self, path):
        """Confine file operations to the repository root."""
        full = os.path.realpath(os.path.join(self.repo_root, path))
        if full != self.repo_root and not full.startswith(self.repo_root + os.sep):
            raise ValueError(f"path escapes the repository root: {path}")
        return full

    def read_file(self, path, offset=1, limit=MAX_READ_LINES):
        full = self._resolve(path)
        if not os.path.isfile(full):
            return f"ERROR: file not found: {path}"
        offset = max(1, int(offset or 1))
        limit = max(1, min(int(limit or MAX_READ_LINES), MAX_READ_LINES))
        out = []
        with open(full, "r", encoding="utf-8", errors="replace") as f:
            for i, line in enumerate(f, start=1):
                if i < offset:
                    continue
                if i >= offset + limit:
                    out.append(f"... (truncated at line {i - 1}; use offset={i} to continue)")
                    break
                out.append(f"{i}\t{line.rstrip(chr(10))}")
        self.read_files.add(full)
        return "\n".join(out) if out else "(empty file)"

    def write_file(self, path, content):
        full = self._resolve(path)
        os.makedirs(os.path.dirname(full) or self.repo_root, exist_ok=True)
        with open(full, "w", encoding="utf-8") as f:
            f.write(content)
        self.read_files.add(full)  # writer knows the current content
        return f"OK: wrote {len(content)} chars to {path}"

    def edit_file(self, path, old_string, new_string):
        full = self._resolve(path)
        if full not in self.read_files:
            return f"ERROR: you must read_file {path} before editing it"
        if not os.path.isfile(full):
            return f"ERROR: file not found: {path}"
        with open(full, "r", encoding="utf-8", errors="replace") as f:
            content = f.read()
        n = content.count(old_string)
        if n == 0:
            return "ERROR: old_string not found in file — read the file again and match exactly"
        if n > 1:
            return f"ERROR: old_string matches {n} times — add surrounding context to make it unique"
        with open(full, "w", encoding="utf-8") as f:
            f.write(content.replace(old_string, new_string, 1))
        return f"OK: edited {path}"

    def bash(self, command, timeout=120):
        timeout = int(timeout or 120)
        # own session/process group so a timeout kills the whole pipeline,
        # not just the shell
        p = subprocess.Popen(
            command, shell=True, cwd=self.repo_root,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            text=True, start_new_session=True,
        )
        try:
            out, err = p.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(os.getpgid(p.pid), signal.SIGKILL)
            except (ProcessLookupError, PermissionError):
                pass
            p.communicate()
            return f"ERROR: command timed out after {timeout}s (process group killed)"
        return f"exit code: {p.returncode}\nstdout:\n{out or ''}\nstderr:\n{err or ''}"

    def execute(self, name, args):
        try:
            fn = getattr(self, name, None)
            if fn is None or name.startswith("_"):
                return f"ERROR: unknown tool: {name}"
            result = fn(**args)
        except TypeError as e:
            result = f"ERROR: bad arguments for {name}: {e}"
        except Exception as e:  # tool errors go back to the model, not to the user
            result = f"ERROR: {type(e).__name__}: {e}"
        if len(result) > MAX_TOOL_OUTPUT:
            result = (
                result[: MAX_TOOL_OUTPUT // 2]
                + f"\n... (output truncated, {len(result)} chars total) ...\n"
                + result[-MAX_TOOL_OUTPUT // 2 :]
            )
        return result


def chat(base_url, api_key, payload, request_timeout):
    url = base_url.rstrip("/") + "/chat/completions"
    headers = {"Content-Type": "application/json"}
    if api_key:
        headers["Authorization"] = f"Bearer {api_key}"
    req = urllib.request.Request(url, json.dumps(payload).encode(), headers=headers)
    last_err = None
    for attempt in (1, 2):  # one retry on transient failure (incl. 429/5xx)
        try:
            with urllib.request.urlopen(req, timeout=request_timeout) as resp:
                body = resp.read()
            try:
                return json.loads(body)
            except json.JSONDecodeError:
                raise SystemExit(
                    f"non-JSON response from {url}: {body[:300].decode(errors='replace')}"
                )
        except urllib.error.HTTPError as e:
            body = e.read().decode(errors="replace")[:2000]
            if e.code == 429 or e.code >= 500:
                last_err = f"HTTP {e.code}: {body[:200]}"
                continue
            raise SystemExit(f"API error {e.code} from {url}: {body}")
        except (urllib.error.URLError, TimeoutError, OSError) as e:
            last_err = e
    raise SystemExit(f"cannot reach {url}: {last_err}")


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--base-url", required=True, help="OpenAI-compatible base URL, e.g. http://localhost:11434/v1")
    ap.add_argument("--model", required=True)
    ap.add_argument("--api-key", default="")
    ap.add_argument("--max-turns", type=int, default=40)
    ap.add_argument("--system-file", default="")
    ap.add_argument("--repo-root", default=".")
    ap.add_argument("--request-timeout", type=int, default=300)
    args = ap.parse_args()

    prompt = sys.stdin.read()
    if not prompt.strip():
        raise SystemExit("no prompt on stdin")

    system = ""
    if args.system_file and os.path.isfile(args.system_file):
        with open(args.system_file, "r", encoding="utf-8", errors="replace") as f:
            system = f.read()

    executor = ToolExecutor(args.repo_root)
    messages = []
    if system:
        messages.append({"role": "system", "content": system})
    messages.append({"role": "user", "content": prompt})

    for turn in range(1, args.max_turns + 1):
        payload = {"model": args.model, "messages": messages, "tools": TOOLS, "tool_choice": "auto"}
        resp = chat(args.base_url, args.api_key, payload, args.request_timeout)
        try:
            msg = resp["choices"][0]["message"]
        except (KeyError, IndexError):
            raise SystemExit(f"unexpected API response shape: {json.dumps(resp)[:500]}")

        tool_calls = msg.get("tool_calls") or []
        if not tool_calls:
            finish = resp["choices"][0].get("finish_reason")
            if finish == "length":
                print("WARNING: final response was truncated (finish_reason=length)",
                      file=sys.stderr)
            print(msg.get("content") or "(model returned an empty final message)")
            return 0

        # normalize ids: servers may omit them or send null; parallel calls in one
        # turn must still get unique ids so results pair up correctly
        for idx, tc in enumerate(tool_calls):
            if not tc.get("id"):
                tc["id"] = f"call_{turn}_{idx}"
        messages.append({
            "role": "assistant",
            "content": msg.get("content") or "",
            "tool_calls": tool_calls,
        })
        for tc in tool_calls:
            fname = tc.get("function", {}).get("name", "")
            raw_args = tc.get("function", {}).get("arguments")
            try:
                if isinstance(raw_args, dict):   # some servers send an object, not a string
                    fargs = raw_args
                else:
                    fargs = json.loads(raw_args or "{}")
                if not isinstance(fargs, dict):
                    raise ValueError("arguments must be a JSON object")
            except (ValueError, TypeError) as e:
                result = f"ERROR: could not parse tool arguments: {e}"
            else:
                summary = json.dumps(fargs, ensure_ascii=False)[:160]
                print(f"[turn {turn}] {fname} {summary}", flush=True)
                result = executor.execute(fname, fargs)
            messages.append({
                "role": "tool",
                "tool_call_id": tc["id"],
                "content": result,
            })

    # Turn budget exhausted — force a final text answer (no tools offered).
    messages.append({
        "role": "user",
        "content": (
            "CRITICAL: Turn limit reached. Respond with TEXT ONLY — no tool calls. "
            "Summarize what you completed, what remains, and how to verify."
        ),
    })
    resp = chat(args.base_url, args.api_key,
                {"model": args.model, "messages": messages}, args.request_timeout)
    try:
        msg = resp["choices"][0]["message"]
    except (KeyError, IndexError, TypeError):
        msg = {}
    print(msg.get("content") or "(turn limit reached; model gave no final summary)")
    print(f"WARNING: turn limit ({args.max_turns}) reached before the model finished", file=sys.stderr)
    return 4


if __name__ == "__main__":
    sys.exit(main())
