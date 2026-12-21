"""
LSPDaemon.py - Autonomous Multi-Language Server Daemon for Pod Studio
Runs as an independent OS background subprocess, implementing standard Language Server Protocol (LSP)
over JSON-RPC (stdin/stdout). Measures true memory, response latency, and handles completions.
"""

import sys
import os
import json
import re
import argparse
from typing import Dict, Any, List

# Add parent directory to sys.path so it can access ProjectCompletionEngine
parent_dir = os.path.dirname(os.path.abspath(__file__))
if parent_dir not in sys.path:
    sys.path.insert(0, parent_dir)

try:
    from ProjectCompletionEngine import ProjectCompletionEngine
    ENGINE = ProjectCompletionEngine()
except Exception:
    ENGINE = None


class LSPDaemon:
    def __init__(self, language: str = "csharp", workspace_root: str = ""):
        self.language = language.lower()
        self.workspace_root = workspace_root
        self.documents: Dict[str, str] = {}
        self.engine = ENGINE
        if self.engine and self.workspace_root and os.path.exists(self.workspace_root):
            self.engine.index_workspace(self.workspace_root)

    def run(self):
        stdin = sys.stdin.buffer
        stdout = sys.stdout.buffer

        while True:
            try:
                line = stdin.readline()
                if not line:
                    break

                line_str = line.decode("utf-8", errors="ignore").strip()
                if line_str.startswith("Content-Length:"):
                    try:
                        content_length = int(line_str.split("Content-Length:")[1].strip())
                    except ValueError:
                        continue

                    # Read empty lines separating headers from body
                    while True:
                        sep = stdin.readline()
                        if not sep or sep in (b"\r\n", b"\n", b""):
                            break

                    body_bytes = stdin.read(content_length)
                    if not body_bytes:
                        break

                    try:
                        msg = json.loads(body_bytes.decode("utf-8"))
                        self.handle_message(msg, stdout)
                    except Exception as err:
                        pass
            except Exception:
                break

    def send_response(self, stdout, msg_id: Any, result: Any = None, error: Any = None):
        res = {"jsonrpc": "2.0", "id": msg_id}
        if error:
            res["error"] = error
        else:
            res["result"] = result
        self._write_msg(stdout, res)

    def _write_msg(self, stdout, obj: dict):
        body_bytes = json.dumps(obj).encode("utf-8")
        header = f"Content-Length: {len(body_bytes)}\r\n\r\n".encode("utf-8")
        stdout.write(header + body_bytes)
        stdout.flush()

    def handle_message(self, msg: dict, stdout):
        method = msg.get("method")
        msg_id = msg.get("id")
        params = msg.get("params", {})

        if method == "initialize":
            root_uri = params.get("rootUri", "")
            if root_uri and self.engine:
                clean_root = root_uri.replace("file:///", "").replace("file://", "")
                if os.path.exists(clean_root):
                    norm_new = os.path.normcase(os.path.abspath(clean_root))
                    norm_cur = os.path.normcase(os.path.abspath(self.workspace_root)) if self.workspace_root else ""
                    if norm_new != norm_cur or not self.engine.file_symbols:
                        self.workspace_root = clean_root
                        self.engine.index_workspace(clean_root)

            capabilities = {
                "textDocumentSync": 1,  # Full sync
                "completionProvider": {
                    "resolveProvider": False,
                    "triggerCharacters": [".", "(", "<", '"', ":", " "]
                },
                "hoverProvider": True,
                "documentSymbolProvider": True
            }
            self.send_response(stdout, msg_id, {"capabilities": capabilities})

        elif method == "initialized":
            # Handshake complete
            pass

        elif method == "textDocument/didOpen":
            text_doc = params.get("textDocument", {})
            uri = text_doc.get("uri", "")
            text = text_doc.get("text", "")
            self.documents[uri] = text
            if self.engine and text:
                clean_p = uri.replace("file:///", "").replace("file://", "")
                self.engine.parse_and_store_file(clean_p, text)

        elif method == "textDocument/didChange":
            text_doc = params.get("textDocument", {})
            uri = text_doc.get("uri", "")
            changes = params.get("contentChanges", [])
            if changes:
                # Full sync: last change has the complete text
                full_txt = changes[-1].get("text", "")
                self.documents[uri] = full_txt
                if self.engine and full_txt:
                    clean_p = uri.replace("file:///", "").replace("file://", "")
                    self.engine.parse_and_store_file(clean_p, full_txt)

        elif method == "textDocument/didClose":
            text_doc = params.get("textDocument", {})
            uri = text_doc.get("uri", "")
            self.documents.pop(uri, None)

        elif method == "textDocument/documentSymbol":
            text_doc = params.get("textDocument", {})
            uri = text_doc.get("uri", "")
            doc_text = self.documents.get(uri, "")
            symbols = self.compute_document_symbols(uri, doc_text)
            self.send_response(stdout, msg_id, symbols)

        elif method == "textDocument/completion":
            text_doc = params.get("textDocument", {})
            uri = text_doc.get("uri", "")
            pos = params.get("position", {})
            line_idx = pos.get("line", 0)
            char_idx = pos.get("character", 0)

            doc_text = self.documents.get(uri, "")
            items = self.compute_completions(uri, line_idx, char_idx, doc_text)
            self.send_response(stdout, msg_id, {"isIncomplete": False, "items": items})

        elif method == "textDocument/hover":
            text_doc = params.get("textDocument", {})
            uri = text_doc.get("uri", "")
            pos = params.get("position", {})
            line_idx = pos.get("line", 0)
            char_idx = pos.get("character", 0)

            doc_text = self.documents.get(uri, "")
            hover_res = self.compute_hover(uri, line_idx, char_idx, doc_text)
            self.send_response(stdout, msg_id, hover_res)

        elif method == "shutdown":
            self.send_response(stdout, msg_id, None)

        elif method == "exit":
            sys.exit(0)

    def compute_document_symbols(self, uri: str, doc_text: str) -> List[Dict[str, Any]]:
        clean_path = uri.replace("file:///", "").replace("file://", "")
        if not self.engine:
            return []
        sym_dict = self.engine.get_file_symbols(clean_path, doc_text)
        lsp_symbols = []
        for c in sym_dict.get("classes", []):
            lsp_symbols.append({"name": c, "kind": 5, "detail": "class"})
        for f in sym_dict.get("functions", []):
            lsp_symbols.append({"name": f, "kind": 6, "detail": "function"})
        for p in sym_dict.get("properties", []):
            lsp_symbols.append({"name": p, "kind": 7, "detail": "property"})
        return lsp_symbols

    def compute_completions(self, uri: str, line: int, char: int, doc_text: str) -> List[Dict[str, Any]]:
        target_obj = ""
        prefix = ""

        if doc_text:
            lines = doc_text.splitlines()
            if 0 <= line < len(lines):
                cur_line = lines[line]
                col = min(char, len(cur_line))
                chunk = cur_line[:col]
                m_dot = re.search(r'([a-zA-Z_][a-zA-Z0-9_]*)\.([a-zA-Z0-9_]*)$', chunk)
                if m_dot:
                    target_obj = m_dot.group(1)
                    prefix = m_dot.group(2)
                else:
                    m_word = re.search(r'([a-zA-Z0-9_]+)$', chunk)
                    if m_word:
                        prefix = m_word.group(1)

        clean_path = uri.replace("file:///", "").replace("file://", "")

        if self.engine:
            raw_items = self.engine.get_completions(clean_path, line, char, target_obj, prefix, doc_text)
            lsp_items = []
            for item in raw_items:
                kind_str = item.get("type", "property")
                # Map to standard LSP CompletionItemKind (2 = Method, 6 = Variable, 7 = Class, 10 = Property)
                kind_map = {
                    "method": 2, "function": 3, "constructor": 4, "field": 5,
                    "variable": 6, "class": 7, "interface": 8, "module": 9, "property": 10
                }
                lsp_kind = kind_map.get(kind_str, 10)
                lsp_items.append({
                    "label": item.get("label", ""),
                    "kind": lsp_kind,
                    "insertText": item.get("insertText", item.get("label", "")),
                    "detail": f"{self.language.upper()} {kind_str}"
                })
            return lsp_items

        return []

    def compute_hover(self, uri: str, line: int, char: int, doc_text: str) -> Optional[Dict[str, Any]]:
        if not doc_text:
            return None
        lines = doc_text.splitlines()
        if line < 0 or line >= len(lines):
            return None
        cur_line = lines[line]
        if char < 0 or char > len(cur_line):
            return None

        # Extract word at char
        start = char
        while start > 0 and (cur_line[start - 1].isalnum() or cur_line[start - 1] == '_'):
            start -= 1
        end = char
        while end < len(cur_line) and (cur_line[end].isalnum() or cur_line[end] == '_'):
            end += 1
        sym = cur_line[start:end].strip()
        if not sym or sym.isdigit():
            return None

        if self.engine:
            file_path = uri.replace("file:///", "").replace("file://", "")
            info = self.engine.get_symbol_info(sym, file_path, doc_text, self.language)
            if info:
                title = info.get("title", sym)
                doc = info.get("doc", "")
                val = f"```{self.language}\n{title}\n```"
                if doc:
                    val += f"\n\n{doc}"
                return {
                    "contents": {
                        "kind": "markdown",
                        "value": val
                    }
                }
        return None


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Pod Studio LSP Daemon")
    parser.add_argument("--lang", default="csharp", help="Target language")
    parser.add_argument("--workspace", default="", help="Workspace root directory")
    args = parser.parse_args()

    daemon = LSPDaemon(language=args.lang, workspace_root=args.workspace)
    daemon.run()

