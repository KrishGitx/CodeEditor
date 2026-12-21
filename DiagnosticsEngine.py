"""
DiagnosticsEngine.py - Lightweight syntax & structural diagnostics mixin for EditorBackend.
Extracted from main.py to keep application bootstrap separate from diagnostic scanners.
"""

import os
import re
import json
import ast
import subprocess
import tempfile
import shutil
import threading
from html.parser import HTMLParser
from PySide6.QtCore import Slot


class DiagnosticsMixin:
    """Provides check_diagnostics and fallback structural/bracket scanners for EditorBackend."""

    def _scan_bracket_problems(self, source_code, base_name, file_path):
        problems = []
        matching = {')': '(', ']': '[', '}': '{'}
        stack = []

        i = 0
        n = len(source_code)
        line = 1
        col = 1

        state = "NORMAL"
        prev_token = ""

        while i < n:
            c = source_code[i]
            c_next = source_code[i + 1] if i + 1 < n else ""

            cur_line = line
            cur_col = col

            if c == '\n':
                line += 1
                col = 1
            else:
                col += 1

            if state == "LINE_COMMENT":
                if c == '\n':
                    state = "NORMAL"
                i += 1
                continue

            if state == "BLOCK_COMMENT":
                if c == '*' and c_next == '/':
                    state = "NORMAL"
                    i += 2
                    col += 1
                    continue
                i += 1
                continue

            if state == "STRING_DOUBLE":
                if c == '\\':
                    i += 2
                    col += 1
                    continue
                if c == '"':
                    state = "NORMAL"
                i += 1
                continue

            if state == "STRING_SINGLE":
                if c == '\\':
                    i += 2
                    col += 1
                    continue
                if c == "'":
                    state = "NORMAL"
                i += 1
                continue

            if state == "STRING_BACKTICK":
                if c == '\\':
                    i += 2
                    col += 1
                    continue
                if c == '`':
                    state = "NORMAL"
                i += 1
                continue

            if state == "REGEX":
                if c == '\\':
                    i += 2
                    col += 1
                    continue
                if c == '[':
                    i += 1
                    while i < n and source_code[i] != ']':
                        if source_code[i] == '\\':
                            i += 2
                        else:
                            i += 1
                    continue
                if c == '/':
                    state = "NORMAL"
                i += 1
                continue

            # NORMAL STATE
            if c == '/' and c_next == '/':
                state = "LINE_COMMENT"
                i += 2
                col += 1
                continue

            if c == '/' and c_next == '*':
                state = "BLOCK_COMMENT"
                i += 2
                col += 1
                continue

            if c == '"':
                state = "STRING_DOUBLE"
                i += 1
                continue

            if c == "'":
                state = "STRING_SINGLE"
                i += 1
                continue

            if c == '`':
                state = "STRING_BACKTICK"
                i += 1
                continue

            if c == '/':
                if prev_token in '(=:[,!&|?{;~^+-*%<>':
                    state = "REGEX"
                    i += 1
                    continue

            if not c.isspace():
                prev_token = c

            if c in "({[":
                stack.append((c, cur_line, cur_col))
            elif c in ")}]":
                expected = matching[c]
                if stack and stack[-1][0] == expected:
                    stack.pop()
                else:
                    problems.append({
                        "file": base_name,
                        "filePath": file_path or "",
                        "line": cur_line,
                        "column": cur_col,
                        "length": 1,
                        "message": f"Unmatched '{c}'",
                        "severity": "error",
                        "source": "Syntax Linter"
                    })
            i += 1

        for unclosed_char, unclosed_line, unclosed_col in stack[-5:]:
            problems.append({
                "file": base_name,
                "filePath": file_path or "",
                "line": unclosed_line,
                "column": unclosed_col,
                "length": 1,
                "message": f"Unclosed '{unclosed_char}'",
                "severity": "error",
                "source": "Syntax Linter"
            })

        return problems

    def _scan_csharp_diagnostics(self, source_code: str, base_name: str, file_path: str) -> list:
        problems = []
        if not source_code:
            return problems

        lines = source_code.splitlines()

        dup_kw_pattern = re.compile(
            r'\b(using|public|private|protected|internal|static|class|struct|interface|void|int|float|double|string|bool|var|override|virtual|abstract|sealed|async|await)\s+(\1)\b'
        )
        html_tag_pattern = re.compile(r'</([A-Za-z0-9_]+)>')
        trailing_dot_pattern = re.compile(r'([A-Za-z0-9_>\]\)]+)\s*(\.)\s*(?:[;\r\n\)\}])')
        using_missing_semi = re.compile(r'^[ \t]*using\s+(?:static\s+)?[A-Za-z0-9_.]+(?<!;)\s*$')

        for line_idx, line in enumerate(lines):
            line_num = line_idx + 1
            stripped = line.strip()
            if stripped.startswith("//"):
                continue

            clean_line = re.sub(r'"(?:\\.|[^"\\])*"', lambda m: " " * len(m.group(0)), line)
            if "//" in clean_line:
                clean_line = clean_line[:clean_line.index("//")]

            # Duplicate keyword detection
            for m in dup_kw_pattern.finditer(clean_line):
                dup_word = m.group(2)
                start_col = m.start(2) + 1
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": line_num,
                    "column": start_col,
                    "length": len(dup_word),
                    "message": f"Syntax error: duplicate '{dup_word}' keyword",
                    "severity": "error",
                    "source": "C# Compiler"
                })

            # Unexpected HTML/XML tags in C#
            for m in html_tag_pattern.finditer(clean_line):
                tag_name = m.group(1)
                start_col = m.start(0) + 1
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": line_num,
                    "column": start_col,
                    "length": len(m.group(0)),
                    "message": f"Syntax error: unexpected XML/HTML closing tag '</{tag_name}>' in C# code",
                    "severity": "error",
                    "source": "C# Compiler"
                })

            # Trailing dot
            for m in trailing_dot_pattern.finditer(clean_line):
                dot_col = m.start(2) + 1
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": line_num,
                    "column": dot_col,
                    "length": 1,
                    "message": "Identifier expected after '.'",
                    "severity": "error",
                    "source": "C# Compiler"
                })

            # Missing semicolon on using statement
            if using_missing_semi.match(clean_line):
                col_end = len(clean_line.rstrip()) + 1
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": line_num,
                    "column": col_end,
                    "length": 1,
                    "message": "';' expected",
                    "severity": "error",
                    "source": "C# Compiler"
                })

            # Incomplete declaration left unfinished (e.g. 'void', 'public fsdf', 'private int x')
            m_inc = re.match(r'^([ \t]*)(?:(public|private|protected|internal|static|override|virtual|async|abstract|sealed|new)\s+(?:[A-Za-z_][A-Za-z0-9_<>\[\]\?]*\s*)*|(void)(?:\s+[A-Za-z_][A-Za-z0-9_]*)?)$', clean_line.rstrip())
            if m_inc and not clean_line.rstrip().endswith((";", "{", "}", ")", ",", ":", "[", "=>")):
                v_col = len(m_inc.group(1)) + 1
                v_len = len(clean_line.rstrip()) - len(m_inc.group(1))
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": line_num,
                    "column": v_col,
                    "length": max(3, v_len),
                    "message": "Syntax error: incomplete declaration (expected ';', '=', or '()')",
                    "severity": "error",
                    "source": "C# Syntax"
                })

        bracket_problems = self._scan_bracket_problems(source_code, base_name, file_path)
        problems.extend(bracket_problems)
        return problems

    def _run_cancellable_subprocess(self, cmd, source_code, timeout_sec=2.0, startupinfo=None, proc_holder=None, is_stale=None):
        if is_stale and is_stale():
            return None
        proc = subprocess.Popen(
            cmd,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            startupinfo=startupinfo
        )
        if proc_holder is not None:
            with proc_holder["lock"]:
                if is_stale and is_stale():
                    try:
                        proc.kill()
                    except Exception:
                        pass
                    return None
                proc_holder["proc"] = proc
        try:
            stdout_data, stderr_data = proc.communicate(input=source_code, timeout=timeout_sec)
            return proc.returncode, stdout_data or "", stderr_data or ""
        except subprocess.TimeoutExpired:
            try:
                proc.kill()
                proc.communicate(timeout=1.0)
            except Exception:
                pass
            raise
        finally:
            if proc_holder is not None:
                with proc_holder["lock"]:
                    if proc_holder.get("proc") is proc:
                        proc_holder["proc"] = None

    def _ensure_diag_state(self):
        if not hasattr(self, "_diag_state_lock"):
            self._diag_state_lock = threading.Lock()
            self._diag_req_seq = 0
            self._diag_proc_holder = {"lock": threading.Lock(), "proc": None}

    @Slot(str)
    @Slot(str, str)
    @Slot(str, str, str)
    def request_diagnostics(self, file_path, source_code="", lang_id=""):
        em = getattr(self, "extension_manager", None)
        if em and hasattr(em, "has_diagnostic_provider") and em.has_diagnostic_provider(file_path):
            return

        if not source_code and hasattr(self, "_get_backing_doc") and file_path:
            bdoc = self._get_backing_doc(file_path)
            if bdoc:
                source_code = bdoc.text

        self._ensure_diag_state()
        with self._diag_state_lock:
            self._diag_req_seq += 1
            my_seq = self._diag_req_seq

        holder = self._diag_proc_holder
        with holder["lock"]:
            old_proc = holder.get("proc")
            holder["proc"] = None
        if old_proc is not None:
            try:
                old_proc.kill()
            except Exception:
                pass

        if not source_code:
            self.diagnosticsUpdated.emit([])
            return

        def _is_stale():
            with self._diag_state_lock:
                return my_seq != self._diag_req_seq

        def _worker():
            try:
                problems = self._compute_diagnostics(
                    file_path, source_code, lang_id,
                    proc_holder=holder, is_stale=_is_stale
                )
                if not _is_stale():
                    self.diagnosticsUpdated.emit(problems)
            except Exception:
                pass

        threading.Thread(target=_worker, daemon=True).start()

    @Slot(str, str, str, result=list)
    def check_diagnostics(self, file_path, source_code, lang_id=""):
        em = getattr(self, "extension_manager", None)
        if em and hasattr(em, "has_diagnostic_provider") and em.has_diagnostic_provider(file_path):
            # Extension compiler/linter owns diagnostics for this file type; skip built-in scans
            return getattr(em, "_last_published_diagnostics", [])

        if not source_code:
            self.diagnosticsUpdated.emit([])
            return []

        problems = self._compute_diagnostics(file_path, source_code, lang_id)
        self.diagnosticsUpdated.emit(problems)
        return problems

    def _compute_diagnostics(self, file_path, source_code, lang_id="", proc_holder=None, is_stale=None):
        if not source_code:
            return []

        problems = []
        ext = file_path.split(".")[-1].lower() if file_path and "." in file_path else ""
        lang = (lang_id or "").lower()
        base_name = os.path.basename(file_path) if file_path else "untitled"

        # 1. Python Syntax & Indentation Check
        if lang == "python" or ext in ("py", "pyw"):
            try:
                compile(source_code, file_path or "<string>", "exec")
            except SyntaxError as e:
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": e.lineno or 1,
                    "column": e.offset or 1,
                    "message": e.msg or "Syntax Error",
                    "severity": "error",
                    "source": "Python Parser"
                })
            except Exception as e:
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": 1,
                    "column": 1,
                    "message": str(e),
                    "severity": "error",
                    "source": "Python Parser"
                })

        # 2. JSON Validation
        elif lang == "json" or ext == "json":
            try:
                json.loads(source_code)
            except json.JSONDecodeError as e:
                problems.append({
                    "file": base_name,
                    "filePath": file_path or "",
                    "line": e.lineno,
                    "column": e.colno,
                    "message": e.msg,
                    "severity": "error",
                    "source": "JSON Validator"
                })

        # 3. HTML / XML Validation (Robust Multi-Line HTML5 Parser)
        elif lang in ("html", "xml") or ext in ("html", "htm", "xml"):
            void_tags = {"area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr", "!doctype"}
            optional_close = {"p", "li", "td", "tr", "th", "dt", "dd", "option", "html", "body", "head"}

            class HTMLTagValidator(HTMLParser):
                def __init__(self):
                    super().__init__()
                    self.stack = []
                    self.tag_problems = []

                def handle_starttag(self, tag, attrs):
                    tag_l = tag.lower()
                    if tag_l not in void_tags:
                        line, col = self.getpos()
                        self.stack.append((tag_l, line, col + 1))

                def handle_endtag(self, tag):
                    tag_l = tag.lower()
                    if tag_l in void_tags:
                        return
                    line, col = self.getpos()
                    if not self.stack:
                        self.tag_problems.append({
                            "file": base_name,
                            "filePath": file_path or "",
                            "line": line,
                            "column": col + 1,
                            "message": f"Unexpected closing tag </{tag_l}>",
                            "severity": "error",
                            "source": "HTML Validator"
                        })
                        return

                    if self.stack[-1][0] == tag_l:
                        self.stack.pop()
                    else:
                        match_idx = -1
                        for idx in range(len(self.stack) - 1, -1, -1):
                            if self.stack[idx][0] == tag_l:
                                match_idx = idx
                                break
                        if match_idx != -1:
                            unclosed = self.stack[match_idx + 1:]
                            for u_tag, u_line, u_col in unclosed:
                                if u_tag not in optional_close:
                                    self.tag_problems.append({
                                        "file": base_name,
                                        "filePath": file_path or "",
                                        "line": u_line,
                                        "column": u_col,
                                        "message": f"Unclosed tag <{u_tag}>",
                                        "severity": "warning",
                                        "source": "HTML Validator"
                                    })
                            self.stack = self.stack[:match_idx]
                        else:
                            self.tag_problems.append({
                                "file": base_name,
                                "filePath": file_path or "",
                                "line": line,
                                "column": col + 1,
                                "message": f"Unexpected closing tag </{tag_l}>",
                                "severity": "error",
                                "source": "HTML Validator"
                            })

            validator = HTMLTagValidator()
            try:
                validator.feed(source_code)
                for u_tag, u_line, u_col in validator.stack:
                    if u_tag not in optional_close:
                        validator.tag_problems.append({
                            "file": base_name,
                            "filePath": file_path or "",
                            "line": u_line,
                            "column": u_col,
                            "message": f"Unclosed tag <{u_tag}>",
                            "severity": "warning",
                            "source": "HTML Validator"
                        })
                problems.extend(validator.tag_problems)
            except Exception:
                pass

        # 4. C & C++ Real-Time Compiler Diagnostics (g++ / gcc / clang)
        elif lang in ("cpp", "c", "c++") or ext in ("cpp", "cc", "cxx", "hpp", "h", "c"):
            is_cpp = (lang in ("cpp", "c++") or ext in ("cpp", "cc", "cxx", "hpp"))
            compiler = "g++" if is_cpp else "gcc"
            std_flag = "-std=c++17" if is_cpp else "-std=c11"
            lang_flag = "c++" if is_cpp else "c"

            compiler_checked = False
            startupinfo = None
            if hasattr(subprocess, "STARTUPINFO"):
                startupinfo = subprocess.STARTUPINFO()
                startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW

            cmd = [compiler, "-fsyntax-only", "-fno-diagnostics-color", std_flag]
            if file_path and os.path.exists(file_path):
                inc_dir = os.path.dirname(os.path.abspath(file_path))
                if inc_dir:
                    cmd.append(f"-I{inc_dir}")
            cmd.extend(["-x", lang_flag, "-"])

            try:
                res = self._run_cancellable_subprocess(
                    cmd, source_code, timeout_sec=2.0, startupinfo=startupinfo,
                    proc_holder=proc_holder, is_stale=is_stale
                )
                if res is None:
                    return []
                _, _, stderr = res
                compiler_checked = True
                # Parse g++/gcc diagnostics: <stdin>:line:col: error/warning: message
                for match in re.finditer(r'(?:<stdin>|[^:\r\n]+):(\d+):(\d+):\s*(error|warning|fatal error|note):\s*(.+)', stderr):
                    line_str, col_str, raw_sev, msg = match.groups()
                    sev = "error" if "error" in raw_sev else ("warning" if "warning" in raw_sev else "info")
                    if sev == "info":
                        continue  # Skip notes unless needed
                    problems.append({
                        "file": base_name,
                        "filePath": file_path or "",
                        "line": int(line_str),
                        "column": int(col_str),
                        "message": msg.strip(),
                        "severity": sev,
                        "source": f"{compiler.upper()} Compiler"
                    })
            except Exception:
                compiler_checked = False

            if not compiler_checked:
                problems.extend(self._scan_bracket_problems(source_code, base_name, file_path))

        # 5. JavaScript / TypeScript Validation (via Node.js)
        elif lang in ("javascript", "typescript") or ext in ("js", "ts", "jsx", "tsx", "mjs", "cjs"):
            node_checked = False
            startupinfo = None
            if hasattr(subprocess, "STARTUPINFO"):
                startupinfo = subprocess.STARTUPINFO()
                startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW

            try:
                res = self._run_cancellable_subprocess(
                    ["node", "--input-type=module", "--check"],
                    source_code, timeout_sec=2.0, startupinfo=startupinfo,
                    proc_holder=proc_holder, is_stale=is_stale
                )
                if res is None:
                    return []
                returncode, _, stderr = res
                node_checked = True
                if returncode != 0 and stderr:
                    m_line = re.search(r'\[stdin\]:(\d+)', stderr)
                    line_num = int(m_line.group(1)) if m_line else 1
                    m_col = re.search(r'\n([ \t]*)\^', stderr)
                    col_num = len(m_col.group(1)) + 1 if m_col else 1
                    m_msg = re.search(r'^(?:SyntaxError|TypeError|ReferenceError|Error):\s*(.+)', stderr, re.M)
                    msg = m_msg.group(0) if m_msg else "JavaScript Syntax Error"
                    problems.append({
                        "file": base_name,
                        "filePath": file_path or "",
                        "line": line_num,
                        "column": col_num,
                        "message": msg.strip(),
                        "severity": "error",
                        "source": "Node.js Engine"
                    })
            except Exception:
                node_checked = False

            if not node_checked or len(problems) == 0:
                problems.extend(self._scan_bracket_problems(source_code, base_name, file_path))

        # 6. C# Syntax & Structural Diagnostics (.cs, .csx)
        elif lang in ("csharp", "cs") or ext in ("cs", "csx"):
            problems.extend(self._scan_csharp_diagnostics(source_code, base_name, file_path))

        # 7. General Braces Mismatch Check for other languages (QML, CSS, Rust, Go, Java, etc.)
        else:
            problems.extend(self._scan_bracket_problems(source_code, base_name, file_path))

        return problems
