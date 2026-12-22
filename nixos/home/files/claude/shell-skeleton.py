"""Print the parts of a shell command line that the shell runs as commands.

ssh-identity-guard.sh greps this skeleton instead of the raw text, so the word ssh or git inside a quoted
string, a comment or a heredoc that only feeds a program (a Python edit script, a PR body, a Nix
expression) is not taken for a call. Kept as commands: unquoted text, a quoted word with no space or
shell metacharacter (so "ssh" host still counts), the quoted argument of sh/bash -c, eval, watch,
nix-shell --run and rsync -e, every $(...) and `...` inside double quotes, and a heredoc fed to a shell.
Every other quoted string becomes Q and every other heredoc body is dropped. Read stdin, write stdout;
on a parse error the caller falls back to the raw text.
"""

import os
import re
import sys

SHELLS = {"bash", "sh", "zsh", "fish", "dash", "ksh", "su", "flock"}
WRAPPERS = {"sudo", "timeout", "env", "nohup", "exec", "command", "xargs", "time", "rtk", "nice"}
PLAIN = re.compile(r"[\w@%+=:,./~$-]*")


def head_of(words):
    """The command a simple command runs: its first word after assignments, wrappers and numbers."""
    for w in words:
        b = os.path.basename(w)
        if re.match(r"^\w+=", w) or b in WRAPPERS or w.isdigit() or w.startswith("-"):
            continue
        return b
    return ""


def runs_quoted(words):
    """Whether the next quoted word is itself a command line."""
    h, prev = head_of(words), (words[-1] if words else "")
    if h in ("eval", "watch"):
        return True
    if prev == "-c" and h in SHELLS:
        return True
    if prev in ("--run", "--command") and h in ("nix-shell", "nix"):
        return True
    return prev in ("-e", "--rsh") and h == "rsync"


def subs(text):
    """The $(...) and `...` command substitutions inside a double-quoted string."""
    found, i = [], 0
    while i < len(text):
        if text.startswith("$(", i):
            depth, j = 1, i + 2
            while j < len(text) and depth:
                depth += {"(": 1, ")": -1}.get(text[j], 0)
                j += 1
            found.append(text[i + 2 : j - 1])
            i = j
        elif text[i] == "`":
            j = text.find("`", i + 1)
            j = len(text) if j < 0 else j
            found.append(text[i + 1 : j])
            i = j + 1
        elif text[i] == "\\":
            i += 2
        else:
            i += 1
    return found


def skeleton(s):
    out, extra, words, cur, pending = [], [], [], "", []
    i, n = 0, len(s)

    def end_word():
        nonlocal cur
        if cur:
            words.append(cur)
            out.append(cur)
            cur = ""

    while i < n:
        c = s[i]
        if c in "'\"":
            if c == "'":
                j = s.find("'", i + 1)
                if j < 0:
                    raise ValueError("unterminated '")
                body = s[i + 1 : j]
            else:
                j = i + 1
                while j < n and s[j] != '"':
                    j += 2 if s[j] == "\\" else 1
                if j >= n:
                    raise ValueError('unterminated "')
                body = s[i + 1 : j]
                extra.extend(skeleton(x) for x in subs(body))
            if runs_quoted(words + ([cur] if cur else [])):
                extra.append(skeleton(body))
                cur += "Q"
            elif PLAIN.fullmatch(body):
                cur += body
            else:
                cur += "Q"
            i = j + 1
        elif c == "\\":
            if i + 1 < n and s[i + 1] == "\n":
                end_word()
                out.append(" ")
            else:
                cur += "_"
            i += 2
        elif c == "#" and not cur:
            while i < n and s[i] != "\n":
                i += 1
        elif s.startswith("<<<", i):
            end_word()
            out.append("<<<")
            i += 3
        elif s.startswith("<<", i):
            end_word()
            m = re.match(r"<<(-?)[ \t]*(['\"]?)([^\s'\";&|()<>]+)\2", s[i:])
            if not m:
                raise ValueError("bad heredoc")
            pending.append((m.group(3), m.group(1) == "-", head_of(words) in SHELLS | {"eval"}))
            out.append("<<H")
            i += m.end()
        elif c == "\n":
            end_word()
            out.append("\n")
            words = []
            i += 1
            for delim, tabs, keep in pending:
                body = []
                while i < n:
                    j = s.find("\n", i)
                    j = n if j < 0 else j
                    line = s[i:j]
                    i = j + 1
                    if (line.lstrip("\t") if tabs else line) == delim:
                        break
                    body.append(line)
                if keep:
                    extra.append(skeleton("\n".join(body)))
            pending = []
        elif c in ";&|()`":
            end_word()
            out.append(c)
            words = []
            i += 1
        elif c in " \t":
            end_word()
            out.append(c)
            i += 1
        else:
            cur += c
            i += 1
    end_word()
    text = "".join(out)
    # Lookups that make no connection.
    text = re.sub(r"\bcommand[ \t]+-[vV]\b", ":", text)
    text = re.sub(r"(^|[^\w-])ssh([ \t]+-[GVQ]\b)", r"\1ssh-query\2", text)
    return "\n".join([text, *extra])


if __name__ == "__main__":
    try:
        sys.stdout.write(skeleton(sys.stdin.read()))
    except (ValueError, RecursionError):
        sys.exit(1)
