"""
LanguageServerManager.py - Multi-Language Server Protocol (LSP) Engine & Process Profiler
Manages language server processes (C#, Python, Rust, Godot, Web), tracks real-time RAM/CPU footprint,
latency, throughput, and provides live profiling data to the Pod Studio debugger HUD.
"""

import os
import sys
import json
import time
import shutil
import socket
import gc
import subprocess
import threading
import queue
from pathlib import Path
from typing import Dict, Any, Optional, List

from PySide6.QtCore import QObject, Signal, Slot, QTimer, QThread


# ==============================================================================
# 1. CROSS-PLATFORM PROCESS MEMORY INSPECTOR
# ==============================================================================
if os.name == "nt":
    import ctypes
    from ctypes import wintypes

    class PROCESS_MEMORY_COUNTERS_EX(ctypes.Structure):
        _fields_ = [
            ("cb", wintypes.DWORD),
            ("PageFaultCount", wintypes.DWORD),
            ("PeakWorkingSetSize", ctypes.c_size_t),
            ("WorkingSetSize", ctypes.c_size_t),
            ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
            ("QuotaPagedPoolUsage", ctypes.c_size_t),
            ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
            ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
            ("PagefileUsage", ctypes.c_size_t),
            ("PeakPagefileUsage", ctypes.c_size_t),
            ("PrivateUsage", ctypes.c_size_t),
        ]

    def get_process_memory_mb(pid: int) -> float:
        if not pid or pid <= 0:
            return 0.0
        PROCESS_QUERY_INFORMATION = 0x0400
        PROCESS_VM_READ = 0x0010
        handle = ctypes.windll.kernel32.OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, False, pid)
        if not handle:
            return 0.0
        try:
            counters = PROCESS_MEMORY_COUNTERS_EX()
            counters.cb = ctypes.sizeof(PROCESS_MEMORY_COUNTERS_EX)
            if ctypes.windll.psapi.GetProcessMemoryInfo(handle, ctypes.byref(counters), counters.cb):
                return round(counters.WorkingSetSize / (1024 * 1024), 2)
            return 0.0
        except Exception:
            return 0.0
        finally:
            ctypes.windll.kernel32.CloseHandle(handle)
else:
    def get_process_memory_mb(pid: int) -> float:
        if not pid or pid <= 0:
            return 0.0
        try:
            stat_file = f"/proc/{pid}/statm"
            if os.path.exists(stat_file):
                with open(stat_file, "r") as f:
                    parts = f.read().split()
                    rss_pages = int(parts[1])
                    page_size_kb = os.sysconf("SC_PAGE_SIZE") / 1024
                    return round((rss_pages * page_size_kb) / 1024, 2)
        except Exception:
            pass
        return 0.0


# ==============================================================================
# 2. LSP THREAD WORKERS
# ==============================================================================
class SubprocessLSPReader(QThread):
    message_received = Signal(dict)
    error_occurred = Signal(str)

    def __init__(self, process):
        super().__init__()
        self.process = process
        self.running = True

    def run(self):
        while self.running and self.process and self.process.poll() is None:
            try:
                line = self.process.stdout.readline()
                if not line:
                    if self.process.poll() is not None:
                        break
                    continue

                line_str = line.decode("utf-8", errors="ignore").strip()
                if line_str.startswith("Content-Length:"):
                    try:
                        length = int(line_str.split("Content-Length:")[1].strip())
                    except ValueError:
                        continue

                    while True:
                        sep = self.process.stdout.readline()
                        if not sep or sep in (b"\r\n", b"\n", b""):
                            break

                    msg_bytes = self.process.stdout.read(length)
                    if msg_bytes:
                        try:
                            msg_obj = json.loads(msg_bytes.decode("utf-8"))
                            self.message_received.emit(msg_obj)
                        except Exception:
                            pass
            except Exception as e:
                self.error_occurred.emit(str(e))
                break

    def stop(self):
        self.running = False
        try:
            if self.process and self.process.stdout:
                self.process.stdout.close()
        except Exception:
            pass


class SubprocessLSPWriter(QThread):
    def __init__(self, process):
        super().__init__()
        self.process = process
        self.queue = queue.Queue()
        self.running = True

    def send(self, data: bytes):
        self.queue.put(data)

    def run(self):
        while self.running:
            try:
                data = self.queue.get(timeout=0.2)
                if data is None:
                    self.queue.task_done()
                    break
                if data and self.process and self.process.poll() is None:
                    self.process.stdin.write(data)
                    self.process.stdin.flush()
                self.queue.task_done()
            except queue.Empty:
                if self.process and self.process.poll() is not None:
                    break
            except Exception:
                break

    def stop(self):
        self.running = False
        try:
            if self.process and self.process.stdout:
                self.process.stdout.close()
        except Exception:
            pass
        try:
            self.queue.put_nowait(None)
        except Exception:
            pass


# ==============================================================================
# 3. LANGUAGE SERVER INSTANCE TRACKER
# ==============================================================================
class ServerInstance:
    def __init__(self, server_id: str, name: str, language: str, command: str = "", transport: str = "stdio"):
        self.id = server_id
        self.name = name
        self.language = language
        self.command = command
        self.transport = transport
        self.process: Optional[subprocess.Popen] = None
        self.socket: Optional[socket.socket] = None
        self.reader_thread: Optional[SubprocessLSPReader] = None
        self.writer_thread: Optional[SubprocessLSPWriter] = None
        self.status = "STOPPED"  # RUNNING, IDLE, STARTING, STOPPED, ERROR
        self.pid = 0
        self.memory_mb = 0.0
        self.requests_sent = 0
        self.responses_received = 0
        self.avg_latency_ms = 0.0
        self.start_time = 0.0
        self.pending_requests: Dict[int, float] = {}  # req_id -> timestamp sent
        self.msg_id_counter = 1


# ==============================================================================
# 4. MAIN LANGUAGE SERVER MANAGER & PROFILER BACKEND
# ==============================================================================
class LanguageServerManager(QObject):
    profilerStatsUpdated = Signal(dict)
    completionsReceived = Signal(str, list)  # language, items
    symbolsReceived = Signal(str, dict)      # language, { types: [...], functions: [...], properties: [...] }
    logReceived = Signal(str, str, str)      # server_id, level, message

    def __init__(self, workspace_path: str = ""):
        super().__init__()
        self.workspace_path = workspace_path
        self.ide_pid = os.getpid()
        self.active_language = ""  # Set lazily on first file open — no default language
        self.servers: Dict[str, ServerInstance] = {}
        self.activity_log: List[Dict[str, Any]] = []
        self.sync_requests: Dict[int, List[Any]] = {}
        self._sync_lock = threading.Lock()
        self._symbol_debounce_timers: Dict[str, threading.Timer] = {}
        self._symbol_timer_lock = threading.Lock()

        # Servers are loaded from extension.json contributions via _load_servers_from_extensions()
        # Called from main.py after ExtensionManager is ready.
        pass

        # Profiler Update Timer (Every 3.0 seconds — reduced polling overhead: PERF-006)
        self.profiler_timer = QTimer(self)
        self.profiler_timer.setInterval(3000)
        self.profiler_timer.timeout.connect(self._on_profiler_tick)
        self.profiler_timer.start()

    def _load_servers_from_extensions(self, extension_manager) -> None:
        """Reads LSP server definitions from extension.json contributions."""
        exts = (
            extension_manager.get_all_extensions()
            if hasattr(extension_manager, "get_all_extensions")
            else list(getattr(extension_manager, "_extensions", {}).values())
        )
        for ext in exts:
            lsp = getattr(ext, "lsp", None) or (ext.manifest.get("lsp") if hasattr(ext, "manifest") else None)
            if not lsp:
                continue
            for lang in (lsp.get("languages") or getattr(ext, "languages", []) or []):
                transport = lsp.get("transport", "stdio")
                if transport == "tcp":
                    port = lsp.get("defaultPort", 6005)
                    command = f"{lsp.get('command', '127.0.0.1')}:{port}"
                else:
                    command = lsp.get("command", "")
                    args = lsp.get("args", [])
                    if args:
                        command = command + " " + " ".join(args)
                if lang not in self.servers:
                    self.servers[lang] = ServerInstance(
                        server_id=lang,
                        name=f"{lang.title()} Language Server",
                        language=lang,
                        command=command,
                        transport=transport
                    )

    def set_workspace_path(self, path: str):
        self.workspace_path = path

    def set_active_language(self, lang: str):
        clean_lang = (lang or "csharp").lower().strip()
        lang_alias = {
            "cs": "csharp", "c#": "csharp", "py": "python", "rs": "rust",
            "gd": "gdscript", "js": "javascript", "ts": "javascript", "tsx": "javascript", "jsx": "javascript"
        }
        self.active_language = lang_alias.get(clean_lang, clean_lang)
        # Auto-ensure server for active language is running
        self.start_server_for_language(self.active_language)

    @Slot(str)
    def start_server_for_language(self, language: str):
        if not language or not language.strip():
            return  # No language yet — do not start anything
        clean_lang = language.lower().strip()
        server = self.servers.get(clean_lang)
        if not server:
            # Fallback alias check
            for s_id, s_inst in self.servers.items():
                if s_inst.language == clean_lang:
                    server = s_inst
                    break
        if not server:
            return

        if server.status == "RUNNING" and server.process and server.process.poll() is None:
            return

        self._spawn_server(server)

    def _spawn_server(self, server: ServerInstance):
        server.status = "STARTING"
        self._add_log(server.id, "info", f"Starting {server.name}...")

        # 1. Check for standalone native binary first
        binary_cmd = shutil.which(server.command) if not server.command.endswith(".py") else None

        cmd_list = []
        if binary_cmd:
            cmd_list = [binary_cmd]
        elif server.command.startswith("LSPDaemon.py") or not binary_cmd:
            # Launch self-contained autonomous Python daemon
            daemon_script = str(Path(__file__).parent / "LSPDaemon.py")
            cmd_list = [sys.executable, daemon_script, "--lang", server.language]
            if self.workspace_path:
                cmd_list.extend(["--workspace", self.workspace_path])

        try:
            env = os.environ.copy()
            env["PYTHONUNBUFFERED"] = "1"
            parent_dir = str(Path(__file__).parent.resolve())
            env["PYTHONPATH"] = parent_dir + os.pathsep + env.get("PYTHONPATH", "")
            proc = subprocess.Popen(
                cmd_list,
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                bufsize=0,
                env=env
            )
            server.process = proc
            server.pid = proc.pid
            server.status = "RUNNING"
            server.start_time = time.time()
            server.memory_mb = get_process_memory_mb(proc.pid)

            # Start background reader and writer threads
            reader = SubprocessLSPReader(proc)
            reader.message_received.connect(lambda msg, s=server: self._handle_message(s, msg))
            reader.start()
            server.reader_thread = reader

            writer = SubprocessLSPWriter(proc)
            writer.start()
            server.writer_thread = writer

            # Send standard LSP initialize
            root_uri = Path(self.workspace_path or os.getcwd()).as_uri()
            self._send_request(server, "initialize", {
                "processId": os.getpid(),
                "rootUri": root_uri,
                "capabilities": {
                    "textDocument": {
                        "synchronization": {
                            "dynamicRegistration": False,
                            "willSave": False,
                            "didSave": True
                        },
                        "completion": {
                            "completionItem": {
                                "snippetSupport": True,
                                "documentationFormat": ["plaintext"],
                                "deprecatedSupport": True,
                                "insertReplaceSupport": True
                            },
                            "contextSupport": True
                        },
                        "hover": {
                            "contentFormat": ["plaintext"]
                        },
                        "signatureHelp": {
                            "signatureInformation": {
                                "documentationFormat": ["plaintext"]
                            }
                        },
                        "definition":          {"dynamicRegistration": False},
                        "references":          {"dynamicRegistration": False},
                        "documentHighlight":   {"dynamicRegistration": False},
                        "documentSymbol":      {"dynamicRegistration": False},
                        "formatting":          {"dynamicRegistration": False},
                        "rename":              {"dynamicRegistration": False},
                        "publishDiagnostics":  {"relatedInformation": False}
                    },
                    "workspace": {
                        "applyEdit": False,
                        "symbol":    {"dynamicRegistration": False}
                    }
                }
            })
            self._add_log(server.id, "success", f"{server.name} active (PID: {server.pid})")
        except Exception as e:
            server.status = "ERROR"
            self._add_log(server.id, "error", f"Failed to start {server.name}: {e}")

    def _send_request(self, server: ServerInstance, method: str, params: dict, wait_event: Optional[threading.Event] = None) -> Optional[int]:
        if not server.process or server.process.poll() is not None:
            return None
        try:
            req_id = server.msg_id_counter
            server.msg_id_counter += 1
            server.pending_requests[req_id] = time.time()
            if wait_event:
                with self._sync_lock:
                    self.sync_requests[req_id] = [wait_event, None]
            server.requests_sent += 1

            payload = {"jsonrpc": "2.0", "id": req_id, "method": method, "params": params}
            body = json.dumps(payload)
            header = f"Content-Length: {len(body)}\r\n\r\n{body}".encode("utf-8")

            if server.writer_thread and server.writer_thread.isRunning():
                server.writer_thread.send(header)
            else:
                server.process.stdin.write(header)
                server.process.stdin.flush()
            return req_id
        except Exception as e:
            self._add_log(server.id, "error", f"Send error: {e}")
            return None

    def _send_notification(self, server: ServerInstance, method: str, params: dict):
        if not server.process or server.process.poll() is not None:
            return
        try:
            payload = {"jsonrpc": "2.0", "method": method, "params": params}
            body = json.dumps(payload)
            header = f"Content-Length: {len(body)}\r\n\r\n{body}".encode("utf-8")
            if server.writer_thread and server.writer_thread.isRunning():
                server.writer_thread.send(header)
            else:
                server.process.stdin.write(header)
                server.process.stdin.flush()
        except Exception:
            pass

    def _handle_message(self, server: ServerInstance, msg: dict):
        msg_id = msg.get("id")
        if msg_id in server.pending_requests:
            sent_time = server.pending_requests.pop(msg_id)
            latency = (time.time() - sent_time) * 1000.0
            server.responses_received += 1
            # Moving average latency
            server.avg_latency_ms = round(
                latency if server.avg_latency_ms == 0 else (server.avg_latency_ms * 0.7 + latency * 0.3),
                1
            )

        with self._sync_lock:
            pair = self.sync_requests.pop(msg_id, None)
        if pair is not None:
            pair[1] = msg.get("result")
            pair[0].set()

        if msg_id == 1:
            self._send_notification(server, "initialized", {})
            return

        if "result" in msg:
            res = msg.get("result")
            # 1. Document symbols response
            if isinstance(res, list) and res and isinstance(res[0], dict) and "name" in res[0]:
                dyn_types = []
                dyn_funcs = []
                dyn_props = []
                for it in res:
                    n = it.get("name")
                    if not n:
                        continue
                    k = it.get("kind", 0)
                    d = it.get("detail", "")
                    if k == 5 or d in ("class", "interface", "type"):
                        dyn_types.append(n)
                    elif k in (2, 3, 6) or d in ("function", "method"):
                        dyn_funcs.append(n)
                    elif k in (7, 8, 10, 13) or d in ("property", "field", "variable"):
                        dyn_props.append(n)
                self.symbolsReceived.emit(server.language, {
                    "types": dyn_types,
                    "functions": dyn_funcs,
                    "properties": dyn_props
                })
                return

            # 2. Completions response
            items = []
            if isinstance(res, dict):
                items = res.get("items") or []
            elif isinstance(res, list):
                items = res

            if items:
                clean_items = []
                for it in items[:40]:
                    clean_items.append({
                        "label": it.get("label", ""),
                        "insertText": it.get("insertText", it.get("label", "")),
                        "type": self._kind_to_str(it.get("kind", 10))
                    })
                self.completionsReceived.emit(server.language, clean_items)

    def _kind_to_str(self, kind_num: int) -> str:
        mapping = {
            1: "text", 2: "method", 3: "function", 4: "constructor", 5: "field",
            6: "variable", 7: "class", 8: "interface", 9: "module", 10: "property"
        }
        return mapping.get(kind_num, "property")

    def notify_did_open(self, file_path: str, language: str, text: str):
        clean_lang = language.lower()
        server = self.servers.get(clean_lang)
        if server and server.status == "RUNNING":
            clean_uri = Path(file_path).as_uri() if not file_path.startswith("file://") else file_path
            self._send_notification(server, "textDocument/didOpen", {
                "textDocument": {
                    "uri": clean_uri,
                    "languageId": clean_lang,
                    "version": 1,
                    "text": text
                }
            })
            self._send_request(server, "textDocument/documentSymbol", {
                "textDocument": {"uri": clean_uri}
            })

    def notify_did_change(self, file_path: str, language: str, text: str, version: int):
        clean_lang = language.lower()
        server = self.servers.get(clean_lang)
        if server and server.status == "RUNNING":
            clean_uri = Path(file_path).as_uri() if not file_path.startswith("file://") else file_path
            self._send_notification(server, "textDocument/didChange", {
                "textDocument": {"uri": clean_uri, "version": version},
                "contentChanges": [{"text": text}]
            })
            # Debounce documentSymbol requests so rapid edits don't double-parse in LSPDaemon
            with self._symbol_timer_lock:
                old_t = self._symbol_debounce_timers.pop(clean_uri, None)
                if old_t is not None:
                    try:
                        old_t.cancel()
                    except Exception:
                        pass

                def _send_sym():
                    if server.status == "RUNNING":
                        self._send_request(server, "textDocument/documentSymbol", {
                            "textDocument": {"uri": clean_uri}
                        })

                t = threading.Timer(0.6, _send_sym)
                t.daemon = True
                self._symbol_debounce_timers[clean_uri] = t
                t.start()

    def request_completion(self, file_path: str, language: str, line: int, char: int):
        clean_lang = (language or "").lower().strip()
        lang_alias = {
            "cs": "csharp", "c#": "csharp", "py": "python", "rs": "rust",
            "gd": "gdscript", "js": "javascript", "ts": "javascript", "tsx": "javascript", "jsx": "javascript"
        }
        target_lang = lang_alias.get(clean_lang, clean_lang)
        server = self.servers.get(target_lang)
        if server and server.status == "RUNNING":
            clean_uri = Path(file_path).as_uri() if not file_path.startswith("file://") else file_path
            self._send_request(server, "textDocument/completion", {
                "textDocument": {"uri": clean_uri},
                "position": {"line": line, "character": char}
            })

    def request_hover(self, file_path: str, language: str, line: int, char: int, timeout_sec: float = 0.2) -> Optional[dict]:
        clean_lang = (language or "").lower().strip()
        lang_alias = {
            "cs": "csharp", "c#": "csharp", "py": "python", "rs": "rust",
            "gd": "gdscript", "js": "javascript", "ts": "javascript", "tsx": "javascript", "jsx": "javascript"
        }
        target_lang = lang_alias.get(clean_lang, clean_lang)
        server = self.servers.get(target_lang)
        if not server:
            return None

        if server.status != "RUNNING" or not server.process or server.process.poll() is not None:
            threading.Thread(target=self._spawn_server, args=(server,), daemon=True).start()
            return None

        clean_uri = Path(file_path).as_uri() if not file_path.startswith("file://") else file_path
        ev = threading.Event()
        req_id = self._send_request(server, "textDocument/hover", {
            "textDocument": {"uri": clean_uri},
            "position": {"line": line, "character": char}
        }, wait_event=ev)

        if not req_id:
            return None

        if ev.wait(timeout_sec):
            raw_res = None
            with self._sync_lock:
                pair = self.sync_requests.pop(req_id, None)
            if pair is not None:
                raw_res = pair[1]
            return self._parse_lsp_hover(raw_res)
        else:
            with self._sync_lock:
                self.sync_requests.pop(req_id, None)
            return None

    def _parse_lsp_hover(self, result: Any) -> Optional[dict]:
        if not result or not isinstance(result, dict):
            return None
        raw_contents = result.get("contents")
        if not raw_contents:
            return None

        text_chunks = []
        if isinstance(raw_contents, str):
            text_chunks.append(raw_contents)
        elif isinstance(raw_contents, dict):
            if "value" in raw_contents:
                text_chunks.append(raw_contents["value"])
        elif isinstance(raw_contents, list):
            for item in raw_contents:
                if isinstance(item, str):
                    text_chunks.append(item)
                elif isinstance(item, dict) and "value" in item:
                    text_chunks.append(item["value"])

        full_text = "\n\n".join(text_chunks).strip()
        if not full_text:
            return None

        # Extract code signature inside markdown fences if present
        code_match = re.search(r'```(?:[a-zA-Z0-9_#+-]+)?\r?\n(.*?)```', full_text, re.DOTALL)
        if code_match:
            signature = code_match.group(1).strip()
            doc = full_text.replace(code_match.group(0), "").strip()
        else:
            lines = full_text.splitlines()
            signature = lines[0].strip() if lines else full_text
            doc = "\n".join(lines[1:]).strip() if len(lines) > 1 else ""

        # Extract parameters from inside parentheses in signature
        args = []
        p_match = re.search(r'\((.*)\)', signature, re.DOTALL)
        if p_match:
            raw_p = p_match.group(1).strip()
            if raw_p:
                curr = []
                depth = 0
                for c in raw_p:
                    if c in '(<[{':
                        depth += 1
                        curr.append(c)
                    elif c in ')>]}':
                        depth -= 1
                        curr.append(c)
                    elif c == ',' and depth == 0:
                        p = ''.join(curr).strip()
                        if p:
                            args.append(p)
                        curr = []
                    else:
                        curr.append(c)
                last = ''.join(curr).strip()
                if last:
                    args.append(last)

        kind = "function"
        if "class " in signature or "struct " in signature or "interface " in signature:
            kind = "class"
        elif "enum " in signature:
            kind = "enum"
        elif "(" in signature and ")" in signature:
            kind = "method"

        sym = signature.split('(')[0].split()[-1] if '(' in signature else signature.split()[-1]

        return {
            "found": True,
            "symbol": sym.strip(),
            "title": signature,
            "doc": doc or "Definition provided by Language Server.",
            "kind": kind,
            "args": args
        }

    @Slot(str)
    def restart_server(self, server_id: str):
        server = self.servers.get(server_id)
        if server:
            self._stop_server_instance(server)
            self._spawn_server(server)

    @Slot(str)
    def stop_server(self, server_id: str):
        server = self.servers.get(server_id)
        if server:
            self._stop_server_instance(server)

    def stop_all_servers(self):
        try:
            if hasattr(self, "profiler_timer") and self.profiler_timer:
                self.profiler_timer.stop()
        except Exception:
            pass
        with self._symbol_timer_lock:
            for t in self._symbol_debounce_timers.values():
                try:
                    t.cancel()
                except Exception:
                    pass
            self._symbol_debounce_timers.clear()
        for server in list(self.servers.values()):
            self._stop_server_instance(server)

    def _stop_server_instance(self, server: ServerInstance):
        if server.writer_thread:
            server.writer_thread.stop()
            server.writer_thread.wait(300)
            server.writer_thread = None
        proc = server.process
        server.process = None
        if server.reader_thread:
            server.reader_thread.stop()
        if proc:
            for stream in (getattr(proc, "stdin", None), getattr(proc, "stdout", None), getattr(proc, "stderr", None)):
                if stream is not None:
                    try:
                        stream.close()
                    except Exception:
                        pass
            try:
                proc.terminate()
                proc.kill()
                proc.wait(timeout=0.5)
            except Exception:
                pass
        if server.reader_thread:
            server.reader_thread.wait(300)
            server.reader_thread = None
        server.status = "STOPPED"
        server.pid = 0
        server.memory_mb = 0.0
        server.pending_requests.clear()
        self._add_log(server.id, "info", f"{server.name} stopped.")

    @Slot(result=float)
    def force_gc_collect(self) -> float:
        before = get_process_memory_mb(self.ide_pid)
        gc.collect()
        after = get_process_memory_mb(self.ide_pid)
        freed = max(0.0, round(before - after, 2))
        self._add_log("ide", "info", f"Garbage Collection freed {freed} MB")
        return freed

    def _on_profiler_tick(self):
        ide_ram = get_process_memory_mb(self.ide_pid)
        total_lsp_ram = 0.0
        now = time.time()

        for server in self.servers.values():
            if server.pending_requests:
                stale_ids = [rid for rid, ts in list(server.pending_requests.items()) if now - ts > 30.0]
                for rid in stale_ids:
                    server.pending_requests.pop(rid, None)
                    with self._sync_lock:
                        self.sync_requests.pop(rid, None)

            if server.process and server.process.poll() is None:
                mem = get_process_memory_mb(server.pid)
                server.memory_mb = mem
                total_lsp_ram += mem
                if server.status != "RUNNING":
                    server.status = "RUNNING"
            else:
                server.memory_mb = 0.0
                if server.status not in ("STOPPED", "ERROR"):
                    server.status = "STOPPED"

        stats = self._build_profiler_stats(ide_ram=ide_ram)
        self.profilerStatsUpdated.emit(stats)

    def _build_profiler_stats(self, ide_ram: Optional[float] = None) -> Dict[str, Any]:
        if ide_ram is None:
            ide_ram = get_process_memory_mb(self.ide_pid)
        total_lsp_ram = 0.0
        servers_list = []

        for server in self.servers.values():
            total_lsp_ram += server.memory_mb
            uptime_sec = int(time.time() - server.start_time) if server.status == "RUNNING" else 0
            mins, secs = divmod(uptime_sec, 60)
            uptime_str = f"{mins:02d}:{secs:02d}"

            servers_list.append({
                "id": server.id,
                "name": server.name,
                "language": server.language,
                "status": server.status,
                "pid": server.pid,
                "memoryMb": server.memory_mb,
                "requestsSent": server.requests_sent,
                "responsesReceived": server.responses_received,
                "avgLatencyMs": server.avg_latency_ms,
                "uptime": uptime_str,
                "transport": server.transport,
                "command": server.command
            })

        active_srv = self.servers.get(self.active_language)
        active_name = active_srv.name if active_srv else "Idle"
        active_ram = active_srv.memory_mb if active_srv else 0.0

        return {
            "idePid": self.ide_pid,
            "ideRamMb": ide_ram,
            "lspRamMb": round(total_lsp_ram, 2),
            "totalRamMb": round(ide_ram + total_lsp_ram, 2),
            "activeLanguage": self.active_language,
            "activeServerName": active_name,
            "activeServerRam": active_ram,
            "servers": servers_list,
            "recentLogs": self.activity_log[-8:]
        }

    @Slot(result="QVariantMap")
    def get_profiler_stats(self) -> Dict[str, Any]:
        return self._build_profiler_stats()

    def _add_log(self, source: str, level: str, message: str):
        t_str = time.strftime("%H:%M:%S")
        entry = {"time": t_str, "source": source, "level": level, "message": message}
        self.activity_log.append(entry)
        if len(self.activity_log) > 50:
            self.activity_log.pop(0)
        self.logReceived.emit(source, level, message)
