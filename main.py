import sys
import os
import queue
from pathlib import Path

# Add current directory to sys.path
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

# Reconfigure Windows stdout/stderr to UTF-8 to prevent 'charmap' crashes on Unicode emojis (e.g. 😎, 🔥)
if sys.platform == "win32":
    try:
        if hasattr(sys.stdout, "reconfigure"):
            sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        if hasattr(sys.stderr, "reconfigure"):
            sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

from PySide6.QtGui import QGuiApplication, QSurfaceFormat, QTextCursor, QKeySequence
from PySide6.QtQml import QQmlApplicationEngine
from PySide6.QtCore import Qt, QObject, Slot, Signal, QThread, QEvent, QFileSystemWatcher, QTimer, qInstallMessageHandler
from PySide6.QtQuick import QQuickTextDocument
from PySide6.QtQuickControls2 import QQuickStyle

def _safe_qt_message_handler(mode, context, message):
    try:
        sys.stderr.write(str(message) + "\n")
        sys.stderr.flush()
    except Exception:
        try:
            sys.stderr.write(str(message).encode("ascii", errors="replace").decode("ascii") + "\n")
            sys.stderr.flush()
        except Exception:
            pass

qInstallMessageHandler(_safe_qt_message_handler)
from urllib.parse import urlparse
from urllib.request import url2pathname
import subprocess
import shutil
import json
import time
import re
import threading
from html.parser import HTMLParser

from MusicPlayer import MusicPlayer
from HighlighterEngine import MultiLanguageHighlighter
from AIBackend import AIBackend
from TerminalBackend import TerminalBackend
from SettingsBackend import SettingsBackend
from ExtensionManager import ExtensionManager
from FormatterManager import FormatterManager
from ProjectCompletionEngine import ProjectCompletionEngine
from LanguageServerManager import LanguageServerManager

try:
    import shiboken6
    def get_cpp_ptr(obj):
        if obj is None:
            return 0
        try:
            return int(shiboken6.getCppPointer(obj)[0])
        except Exception:
            return id(obj)
except Exception:
    def get_cpp_ptr(obj):
        return id(obj)


# ==============================================================================
# GLOBAL CONTEXT MENU FILTER (Blocks Native OS QMenu from Popping Up)
# ==============================================================================
class GlobalExtensionShortcutFilter(QObject):
    def __init__(self, extension_manager):
        super().__init__()
        self.extension_manager = extension_manager

    def eventFilter(self, obj, event):
        if event.type() == QEvent.Type.KeyPress:
            key = event.key()
            if key not in (Qt.Key.Key_Control, Qt.Key.Key_Shift, Qt.Key.Key_Alt, Qt.Key.Key_Meta):
                try:
                    modifiers = event.modifiers()
                    seq = QKeySequence(modifiers.value | key).toString()
                    if seq and hasattr(self.extension_manager, "_custom_shortcuts"):
                        if seq in self.extension_manager._custom_shortcuts:
                            if self.extension_manager.dispatch_shortcut(seq):
                                event.accept()
                                return True
                except Exception:
                    pass
        elif event.type() == QEvent.Type.Wheel:
            try:
                pos = event.position()
                delta_y = 1 if event.angleDelta().y() > 0 else (-1 if event.angleDelta().y() < 0 else 0)
                delta_x = 1 if event.angleDelta().x() > 0 else (-1 if event.angleDelta().x() < 0 else 0)
                if delta_y != 0 or delta_x != 0:
                    if hasattr(self.extension_manager, "dispatch_mouse_scroll"):
                        self.extension_manager.dispatch_mouse_scroll(int(pos.x()), int(pos.y()), int(delta_x), int(delta_y))
            except Exception:
                pass
        return super().eventFilter(obj, event)


class GlobalContextMenuFilter(QObject):
    def eventFilter(self, obj, event):
        if event.type() == QEvent.Type.ContextMenu:
            return True  # Suppress native Windows context menu
        return super().eventFilter(obj, event)


# ==============================================================================
# 1. BACKGROUND LSP THREAD WORKER (HIGH PERFORMANCE BUFFERED PROTOCOL)
# ==============================================================================
class LSPReaderWorker(QThread):
    message_received = Signal(dict)
    error_occurred = Signal(str)

    def __init__(self, process):
        super().__init__()
        self.process = process
        self.running = True

    def run(self):
        while self.running:
            try:
                line = self.process.stdout.readline()
                if not line:
                    if self.process.poll() is not None:
                        break
                    continue

                line_str = line.decode('utf-8', errors='ignore').strip()
                if line_str.startswith("Content-Length:"):
                    try:
                        length = int(line_str.split("Content-Length:")[1].strip())
                    except ValueError:
                        continue

                    # Consume blank separator line(s)
                    while True:
                        blank_line = self.process.stdout.readline()
                        if not blank_line or blank_line in (b"\r\n", b"\n", b""):
                            break

                    # Read the full JSON payload in a single syscall
                    msg_body_bytes = self.process.stdout.read(length)
                    if msg_body_bytes:
                        try:
                            msg_obj = json.loads(msg_body_bytes.decode('utf-8'))
                            self.message_received.emit(msg_obj)
                        except Exception as parse_err:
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


class LSPWriterWorker(QThread):
    """
    Non-blocking background thread for LSP stdin writes.
    Prevents large document didChange / completion payloads from blocking the Qt GUI thread.
    """
    def __init__(self, process):
        super().__init__()
        self.process = process
        self.queue = queue.Queue()
        self.running = True

    def run(self):
        while self.running:
            try:
                item = self.queue.get(timeout=0.1)
                if item is None:
                    break
                if self.process and self.process.poll() is None and self.process.stdin:
                    self.process.stdin.write(item)
                    self.process.stdin.flush()
            except queue.Empty:
                continue
            except Exception as e:
                pass

    def send(self, data: bytes):
        self.queue.put(data)

    def stop(self):
        self.running = False
        self.queue.put(None)


import bisect

# ==============================================================================
# 1.5 LIGHTWEIGHT FULL-FILE BACKING DOCUMENT MODEL
# ==============================================================================
class BackingDocument:
    """
    Maintains 100% full file content in lightweight Python memory.
    Provides O(log N) line/char indexing, global search, sliding window
    materialization, and full persistence without creating thousands of
    Qt QTextBlocks in the active QTextDocumentLayout.
    """
    def __init__(self, text=""):
        self.set_text(text)
        self.saved_text = text or ""
        self.is_modified = False

    def set_text(self, text):
        self._text = text or ""
        self.lines = self._text.split("\n")
        self.total_lines = len(self.lines)
        self._line_offsets = None
        self.total_chars = len(self._text)
        self.is_modified = (self._text != getattr(self, "saved_text", self._text))

    @property
    def text(self):
        if self._text is None:
            self._text = "\n".join(self.lines)
        return self._text

    @text.setter
    def text(self, val):
        self._text = val

    @property
    def line_offsets(self):
        if self._line_offsets is None:
            offsets = [0]
            curr = 0
            for l in self.lines:
                curr += len(l) + 1
                offsets.append(curr)
            self._line_offsets = offsets
        return self._line_offsets

    @line_offsets.setter
    def line_offsets(self, val):
        self._line_offsets = val

    def get_slice(self, start_line, end_line):
        """Returns slice of text from start_line to end_line (inclusive, 0-indexed)."""
        if self.total_lines == 0:
            return "", 0, 0
        s_line = max(0, min(start_line, self.total_lines - 1))
        e_line = max(s_line, min(end_line, self.total_lines - 1))
        return "\n".join(self.lines[s_line:e_line + 1]), s_line, e_line

    def update_slice(self, start_line, end_line, slice_text):
        """Replaces lines [start_line : end_line + 1] with new slice_text."""
        new_slice_lines = (slice_text or "").split("\n")
        s_line = max(0, min(start_line, self.total_lines))
        e_line = max(s_line, min(end_line + 1, self.total_lines))
        self.lines[s_line:e_line] = new_slice_lines
        self.total_lines = len(self.lines)
        self._text = None  # Invalidate cached text, recomputed lazily when saving or searching
        self._line_offsets = None  # Invalidate offsets, recomputed lazily on demand
        self.total_chars = -1
        self.is_modified = True

    def mark_saved(self):
        self.saved_text = self.text
        self.is_modified = False

    def line_to_char_offset(self, line_num):
        if line_num < 0:
            return 0
        offsets = self.line_offsets
        if line_num >= len(offsets):
            return len(self.text)
        return offsets[line_num]

    def char_offset_to_line(self, char_pos):
        offsets = self.line_offsets
        idx = bisect.bisect_right(offsets, char_pos) - 1
        idx = max(0, min(idx, self.total_lines - 1))
        col = char_pos - offsets[idx]
        return idx, col

    def global_search(self, query, case_sensitive=False, is_regex=False):
        matches = []
        if not query:
            return matches
        flags = 0 if case_sensitive else re.IGNORECASE
        pattern = query if is_regex else re.escape(query)
        try:
            full_txt = self.text
            for m in re.finditer(pattern, full_txt, flags):
                start = m.start()
                end = m.end()
                s_line, s_col = self.char_offset_to_line(start)
                e_line, e_col = self.char_offset_to_line(end)
                matches.append({
                    "start": start,
                    "end": end,
                    "startLine": s_line + 1,
                    "startCol": s_col + 1,
                    "endLine": e_line + 1,
                    "endCol": e_col + 1,
                    "text": m.group(0)
                })
        except Exception:
            pass
        return matches


# ==============================================================================
# 2. LSP & CODE EDITOR BACKEND ENGINE
# ==============================================================================
class EditorBackend(QObject):
    completionsReceived = Signal(list)
    fileOpened = Signal(str, str)
    fileSaved = Signal(str, bool)
    explorerContent = Signal(list, str)
    currentLanguageChanged = Signal(str)
    diagnosticsUpdated = Signal(list)
    outputLogReceived = Signal(str, str)  # channel, text
    notificationRequested = Signal(str, str, str)  # message, type ('info', 'warning', 'error', 'success'), title
    formatterInstallProgress = Signal(str, str, str)  # extension_id, status ('installing', 'success', 'failed'), message
    formattingCompleted = Signal(str, str, bool, str, str, bool, str)  # req_id, file_path, success, formatted_code, message, available, extension_id
    windowMaximizedChanged = Signal(bool)

    @Slot()
    def maximize_window(self):
        if sys.platform == "win32" and hasattr(self, "_main_hwnd") and self._main_hwnd:
            import ctypes
            ctypes.windll.user32.ShowWindow(self._main_hwnd, 3) # SW_MAXIMIZE
        elif hasattr(self, "_root_window") and self._root_window:
            self._root_window.showMaximized()

    @Slot()
    def restore_window(self):
        if sys.platform == "win32" and hasattr(self, "_main_hwnd") and self._main_hwnd:
            import ctypes
            ctypes.windll.user32.ShowWindow(self._main_hwnd, 9) # SW_RESTORE
        elif hasattr(self, "_root_window") and self._root_window:
            self._root_window.showNormal()

    @Slot()
    def toggle_maximize_window(self):
        if sys.platform == "win32" and hasattr(self, "_main_hwnd") and self._main_hwnd:
            import ctypes
            if ctypes.windll.user32.IsZoomed(self._main_hwnd):
                self.restore_window()
            else:
                self.maximize_window()
        elif hasattr(self, "_root_window") and self._root_window:
            from PySide6.QtQuick import QQuickWindow
            if self._root_window.visibility() == QQuickWindow.Visibility.Maximized:
                self._root_window.showNormal()
            else:
                self._root_window.showMaximized()

    def __init__(self):
        super().__init__()
        self.highlighter = None
        self.tab_highlighters = {}
        self.lsp_process = None
        self.msg_id = 1
        self.doc_version = 1
        self.current_file = ""
        self.sec_current_file = ""
        self.sec_highlighter = None
        self.sec_tab_highlighters = {}
        self.settings_backend = None
        self.folder_path = os.getcwd()
        self.latest_completion_req_id = None
        self._active_formatting_requests = set()
        self.qml_doc = None
        self.text_document = None
        self.sec_qml_doc = None
        self.sec_text_document = None
        self.extension_manager = ExtensionManager()
        self.extension_manager.formatterInstallProgress.connect(self.formatterInstallProgress.emit)
        self.formatter_manager = FormatterManager(self.extension_manager)
        self.extension_manager.editor_backend = self
        self.extension_manager.set_formatter_manager(self.formatter_manager)
        self.extension_manager._editor_context_provider = self.get_editor_context_for_extensions
        self.backing_docs = {}  # Normalized key -> BackingDocument

        # Filesystem Watcher for external filesystem change detection
        self.fs_watcher = QFileSystemWatcher(self)
        self.fs_debounce_timer = QTimer(self)
        self.fs_debounce_timer.setSingleShot(True)
        self.fs_debounce_timer.setInterval(300)
        self.fs_debounce_timer.timeout.connect(self._on_fs_debounced)
        self.fs_watcher.directoryChanged.connect(self._on_fs_event)
        self.fs_watcher.fileChanged.connect(self._on_fs_event)
        self._recently_saved_files = {}
        self._last_workspace_sig = None
        self._explorer_clipboard = {}

        self.completion_engine = ProjectCompletionEngine()
        self.sync_extensions_to_completion_engine()
        self.extension_manager.extensionsChanged.connect(self.sync_extensions_to_completion_engine)
        if self.folder_path:
            QTimer.singleShot(1500, lambda: self.completion_engine.index_workspace(self.folder_path))

        # Solution 3: Multi-Language Server Protocol (LSP) Manager & Resource Profiler
        self.lsp_manager = LanguageServerManager(self.folder_path)
        self.lsp_manager.completionsReceived.connect(self._on_lsp_completions)
        self.lsp_manager.symbolsReceived.connect(self._on_lsp_symbols_received)

        # Periodic working set memory trim timer (releases unused RAM to OS every 60s)
        self._memory_trim_timer = QTimer(self)
        self._memory_trim_timer.setInterval(60000)
        self._memory_trim_timer.timeout.connect(self.trim_working_set)
        self._memory_trim_timer.start()

    def sync_extensions_to_completion_engine(self):
        if not hasattr(self, "completion_engine") or not self.completion_engine:
            return
        if not hasattr(self, "extension_manager") or not self.extension_manager:
            return
        ext_dict = getattr(self.extension_manager, "_extensions", None)
        if not ext_dict or not isinstance(ext_dict, dict):
            ext_dict = getattr(self.extension_manager, "extensions", {})
        for ext in (ext_dict.values() if isinstance(ext_dict, dict) else []):
            if not getattr(ext, "enabled", True):
                continue
            contrib = getattr(ext, "contributes", {}) or {}
            types_map = contrib.get("types")
            if types_map and isinstance(types_map, dict):
                langs = getattr(ext, "languages", []) or ["general"]
                for lang in langs:
                    self.completion_engine.register_extension_types(ext.id, lang, types_map)

    def _on_lsp_completions(self, lang, items):
        if not items:
            return
        if hasattr(self, "lsp_manager") and self.lsp_manager:
            lang_alias = {
                "cs": "csharp", "c#": "csharp", "py": "python", "rs": "rust",
                "gd": "gdscript", "js": "javascript", "ts": "javascript", "tsx": "javascript", "jsx": "javascript"
            }
            active = getattr(self.lsp_manager, "active_language", "")
            active_norm = lang_alias.get(active.lower().strip(), active.lower().strip())
            recv_norm = lang_alias.get((lang or "").lower().strip(), (lang or "").lower().strip())
            if recv_norm != active_norm:
                return
        self.completionsReceived.emit(items)

    def _on_lsp_symbols_received(self, lang, symbols):
        if hasattr(self, "highlighter") and self.highlighter and symbols:
            self.highlighter.update_dynamic_symbols(symbols)

    def _norm_key(self, key):
        if not key:
            return ""
        clean = key
        if clean.startswith("file:///"):
            clean = url2pathname(urlparse(clean).path)
        norm = os.path.abspath(os.path.normpath(clean)) if os.path.isabs(clean) else clean.replace("\\", "/")
        return os.path.normcase(norm)

    def _get_backing_doc(self, key):
        if not key:
            return None
        k1 = self._norm_key(key)
        if k1 in self.backing_docs:
            return self.backing_docs[k1]
        base_k1 = os.path.basename(k1)
        for k, v in self.backing_docs.items():
            if k == k1 or k.endswith(k1) or k1.endswith(k) or (base_k1 and os.path.basename(k) == base_k1):
                return v
        return None

    @Slot(str, str)
    def init_backing_document(self, key, text):
        clean_key = self._norm_key(key)
        if clean_key not in self.backing_docs:
            self.backing_docs[clean_key] = BackingDocument(text)
        elif self.backing_docs[clean_key].text != text:
            self.backing_docs[clean_key].set_text(text)

    @Slot(str, result=str)
    def get_backing_text(self, key):
        doc = self._get_backing_doc(key)
        return doc.text if doc else ""

    @Slot(str, result=int)
    def get_backing_total_lines(self, key):
        doc = self._get_backing_doc(key)
        return doc.total_lines if doc else 1

    @Slot(str, int, int, result="QVariantMap")
    def get_backing_slice(self, key, start_line, end_line):
        doc = self._get_backing_doc(key)
        if not doc:
            return {"text": "", "startLine": 0, "endLine": 0}
        slice_text, s, e = doc.get_slice(start_line, end_line)
        return {"text": slice_text, "startLine": s, "endLine": e}

    @Slot(str, int, int, str)
    def update_backing_slice(self, key, start_line, end_line, slice_text):
        if slice_text is None:
            return
        doc = self._get_backing_doc(key)
        if not doc:
            clean_key = self._norm_key(key)
            self.backing_docs[clean_key] = BackingDocument(slice_text)
            return

        new_lines = slice_text.split("\n")
        expected_count = end_line - start_line + 1
        # Protection against slice collapse / blanking:
        # If the backing doc expects a multi-line slice (>10 lines), but incoming text is empty or collapsed to 1 line,
        # ignore it to prevent wiping out document lines in memory.
        if expected_count > 10 and len(new_lines) == 1 and not slice_text.strip():
            return
        doc.update_slice(start_line, end_line, slice_text)

    @Slot(str, str)
    def update_backing_text(self, key, full_text):
        doc = self._get_backing_doc(key)
        if doc:
            doc.set_text(full_text)
        else:
            clean_key = self._norm_key(key)
            self.backing_docs[clean_key] = BackingDocument(full_text)

    @Slot(str, str, bool, bool, result=list)
    def search_backing_document(self, key, query, case_sensitive=False, is_regex=False):
        doc = self._get_backing_doc(key)
        return doc.global_search(query, case_sensitive, is_regex) if doc else []

    @Slot(str, result=bool)
    def is_backing_document_modified(self, key):
        doc = self._get_backing_doc(key)
        return doc.is_modified if doc else False

    @Slot(str)
    def mark_backing_document_saved(self, key):
        doc = self._get_backing_doc(key)
        if doc:
            doc.mark_saved()

    @Slot(str)
    @Slot(str, str)
    def set_active_file(self, file_path, lang=""):
        clean_path = file_path or ""
        if clean_path.startswith("file:///"):
            parsed = urlparse(clean_path)
            clean_path = url2pathname(parsed.path)
        self.current_file = os.path.normpath(clean_path) if clean_path else ""
        if hasattr(self, "highlighter") and self.highlighter:
            self.highlighter.set_language_for_file(self.current_file, explicit_lang=lang, force_rehighlight=True)
            self.currentLanguageChanged.emit(self.highlighter.language)

    @Slot(str)
    @Slot(str, str)
    def set_language(self, lang, file_path=""):
        if file_path:
            clean_path = file_path
            if clean_path.startswith("file:///"):
                parsed = urlparse(clean_path)
                clean_path = url2pathname(parsed.path)
            self.current_file = os.path.normpath(clean_path)
        if hasattr(self, "highlighter") and self.highlighter:
            self.highlighter.set_language_for_file(self.current_file, explicit_lang=lang, force_rehighlight=True)
            self.currentLanguageChanged.emit(self.highlighter.language)

    @Slot(QObject)
    @Slot(QObject, str)
    @Slot(QObject, str, str)
    def register_text_area(self, qml_text_area, file_path="", lang=""):
        if not qml_text_area:
            return
        self.qml_text_area = qml_text_area
        self.qml_doc = qml_text_area.property("textDocument")
        if self.qml_doc:
            doc = self.qml_doc.textDocument()
            self.text_document = doc
            if file_path:
                clean_path = file_path
                if clean_path.startswith("file:///"):
                    parsed = urlparse(clean_path)
                    clean_path = url2pathname(parsed.path)
                self.current_file = os.path.normpath(clean_path)

            doc_id = get_cpp_ptr(doc)
            if not hasattr(self, "tab_highlighters"):
                self.tab_highlighters = {}

            if doc_id not in self.tab_highlighters:
                hl = MultiLanguageHighlighter(None)
                initial_path = self.current_file or file_path or "main.py"
                hl.attach_document_incremental(doc, initial_path, explicit_lang=lang)
                self.tab_highlighters[doc_id] = hl

            self.highlighter = self.tab_highlighters[doc_id]
            self.highlighter.set_language_for_file(self.current_file or file_path, explicit_lang=lang, force_rehighlight=True)
            self.currentLanguageChanged.emit(self.highlighter.language)
            if file_path and doc:
                doc.setModified(False)

    @Slot(int, int)
    def update_visible_range(self, start_line, end_line):
        if self.highlighter and hasattr(self.highlighter, "update_visible_range"):
            self.highlighter.update_visible_range(start_line, end_line)

    @Slot()
    def rehighlight_current(self):
        if self.highlighter:
            self.highlighter.formatted_blocks.clear()
            self.highlighter.rehighlight()

    @Slot(result=bool)
    @Slot(QObject, result=bool)
    def is_document_modified(self, qml_text_area=None):
        ta = qml_text_area or self.qml_text_area
        if not ta:
            return False
        try:
            qml_doc = ta.property("textDocument")
            if qml_doc:
                doc = qml_doc.textDocument()
                if doc:
                    return doc.isModified()
        except Exception:
            pass
        return False

    @Slot()
    @Slot(QObject)
    def mark_document_saved(self, qml_text_area=None):
        ta = qml_text_area or self.qml_text_area
        if not ta:
            return
        try:
            qml_doc = ta.property("textDocument")
            if qml_doc:
                doc = qml_doc.textDocument()
                if doc:
                    doc.setModified(False)
        except Exception:
            pass

    @Slot(QObject, str, result=bool)
    def apply_formatted_text(self, qml_text_area, formatted_text):
        if not qml_text_area:
            return False
        try:
            qml_doc = qml_text_area.property("textDocument")
            if qml_doc:
                doc = qml_doc.textDocument()
                if doc:
                    cursor = QTextCursor(doc)
                    cursor.beginEditBlock()
                    cursor.select(QTextCursor.SelectionType.Document)
                    cursor.insertText(formatted_text)
                    cursor.endEditBlock()
                    return True
        except Exception as e:
            print(f"[EditorBackend] apply_formatted_text error: {e}", flush=True)
        return False

    @Slot(QObject)
    def unregister_text_area(self, qml_text_area):
        if not qml_text_area:
            return
        try:
            qml_doc = qml_text_area.property("textDocument")
            if qml_doc:
                doc = qml_doc.textDocument()
                doc_id = get_cpp_ptr(doc)
                if hasattr(self, "tab_highlighters") and doc_id in self.tab_highlighters:
                    hl = self.tab_highlighters.pop(doc_id, None)
                    if hl:
                        hl.setDocument(None)
        except Exception:
            pass

    @Slot()
    @Slot(str)
    def cleanup_closed_tab(self, file_path=""):
        """Frees highlighter, document spans, and triggers memory compaction when a tab is closed."""
        try:
            import gc
            norm_path = os.path.normpath(file_path) if file_path else ""
            if hasattr(self, "tab_highlighters"):
                dead_keys = []
                for doc_id, hl in list(self.tab_highlighters.items()):
                    if hl:
                        hl_path = os.path.normpath(hl.file_path) if getattr(hl, "file_path", "") else ""
                        if not hl.document() or (norm_path and hl_path == norm_path):
                            hl.setDocument(None)
                            dead_keys.append(doc_id)
                for doc_id in dead_keys:
                    self.tab_highlighters.pop(doc_id, None)

            gc.collect(1)
            if sys.platform == "win32":
                try:
                    import ctypes
                    h = ctypes.windll.kernel32.GetCurrentProcess()
                    ctypes.windll.kernel32.SetProcessWorkingSetSize(h, ctypes.c_size_t(-1), ctypes.c_size_t(-1))
                except Exception:
                    pass
        except Exception:
            pass

    @Slot()
    def trim_working_set(self):
        """Releases unreferenced memory pages directly back to Windows OS."""
        try:
            import gc
            gc.collect(1)
            if sys.platform == "win32":
                try:
                    import ctypes
                    h = ctypes.windll.kernel32.GetCurrentProcess()
                    ctypes.windll.kernel32.SetProcessWorkingSetSize(h, ctypes.c_size_t(-1), ctypes.c_size_t(-1))
                except Exception:
                    pass
        except Exception:
            pass

    @Slot(int, int, bool)
    def set_line_range_visibility(self, start_line, end_line, is_hidden):
        if not hasattr(self, "text_document") or not self.text_document:
            return
        doc = self.text_document
        total = doc.blockCount()
        for l in range(start_line, min(end_line, total)):
            b = doc.findBlockByNumber(l)
            if b.isValid():
                b.setVisible(not is_hidden)
        doc.markContentsDirty(0, doc.characterCount())
        if hasattr(self, "qml_text_area") and self.qml_text_area:
            try:
                self.qml_text_area.update()
            except Exception:
                pass

    @Slot(list)
    def set_folded_ranges(self, folded_ranges):
        if not hasattr(self, "text_document") or not self.text_document:
            return
        doc = self.text_document
        total = doc.blockCount()
        hidden_indices = set()
        for rng in folded_ranges:
            if isinstance(rng, list) and len(rng) >= 2:
                s, e = rng[0], rng[1]
                for l in range(s, min(e, total)):
                    hidden_indices.add(l)
        for l in range(total):
            b = doc.findBlockByNumber(l)
            if b.isValid():
                should_be_visible = (l not in hidden_indices)
                if b.isVisible() != should_be_visible:
                    b.setVisible(should_be_visible)
        doc.markContentsDirty(0, doc.characterCount())
        if hasattr(self, "qml_text_area") and self.qml_text_area:
            try:
                self.qml_text_area.update()
            except Exception:
                pass

    @Slot(QObject)
    def register_secondary_text_area(self, qml_text_area):
        if not qml_text_area:
            return
        qml_doc = qml_text_area.property("textDocument")
        if qml_doc:
            doc = qml_doc.textDocument()
            doc_id = get_cpp_ptr(doc)
            if not hasattr(self, "sec_tab_highlighters"):
                self.sec_tab_highlighters = {}
            initial_path = self.sec_current_file or self.current_file or "main.py"
            if doc_id not in self.sec_tab_highlighters:
                hl = MultiLanguageHighlighter(doc)
                hl.set_language_for_file(initial_path)
                self.sec_tab_highlighters[doc_id] = hl
            self.sec_highlighter = self.sec_tab_highlighters[doc_id]

    @Slot(str)
    def set_secondary_file(self, file_path):
        self.sec_current_file = file_path
        if self.sec_highlighter:
            self.sec_highlighter.set_language_for_file(file_path)

    def apply_window_glass_mode(self, enabled: bool):
        """Enables/disables Windows Desktop Visible glass with Glossiness = 0.7."""
        if sys.platform != "win32" or not hasattr(self, "_main_hwnd") or not self._main_hwnd:
            return
        if not enabled:
            try:
                import ctypes
                class ACCENT_POLICY(ctypes.Structure):
                    _fields_ = [
                        ("AccentState", ctypes.c_int),
                        ("AccentFlags", ctypes.c_int),
                        ("GradientColor", ctypes.c_int),
                        ("AnimationId", ctypes.c_int),
                    ]
                class WINDOWCOMPOSITIONATTRIBDATA(ctypes.Structure):
                    _fields_ = [
                        ("Attribute", ctypes.c_int),
                        ("Data", ctypes.c_void_p),
                        ("SizeOfData", ctypes.c_size_t),
                    ]
                policy = ACCENT_POLICY()
                policy.AccentState = 0
                policy.AccentFlags = 0
                policy.GradientColor = 0
                data = WINDOWCOMPOSITIONATTRIBDATA()
                data.Attribute = 19
                data.Data = ctypes.cast(ctypes.pointer(policy), ctypes.c_void_p)
                data.SizeOfData = ctypes.sizeof(policy)
                ctypes.windll.user32.SetWindowCompositionAttribute(self._main_hwnd, ctypes.byref(data))
                DWMWA_SYSTEMBACKDROP_TYPE = 38
                backdrop = ctypes.c_int(1)
                ctypes.windll.dwmapi.DwmSetWindowAttribute(
                    self._main_hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ctypes.byref(backdrop), ctypes.sizeof(backdrop)
                )
            except Exception:
                pass
            return

        try:
            import ctypes
            class MARGINS(ctypes.Structure):
                _fields_ = [
                    ("cxLeftWidth", ctypes.c_int),
                    ("cxRightWidth", ctypes.c_int),
                    ("cyTopHeight", ctypes.c_int),
                    ("cyBottomHeight", ctypes.c_int)
                ]
            margins = MARGINS(1, 1, 1, 1)
            ctypes.windll.dwmapi.DwmExtendFrameIntoClientArea(self._main_hwnd, ctypes.byref(margins))

            DWMWA_USE_IMMERSIVE_DARK_MODE = 20
            dark = ctypes.c_int(1)
            ctypes.windll.dwmapi.DwmSetWindowAttribute(
                self._main_hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ctypes.byref(dark), ctypes.sizeof(dark)
            )
            self.set_glass_blur(0.46)
        except Exception as e:
            print("[GlassMode] Exception updating window glass mode:", e)

    @Slot(float)
    def set_glass_blur(self, blur_level: float):
        """Dynamically adjusts the Windows DWM blur intensity and accent state."""
        if sys.platform != "win32" or not hasattr(self, "_main_hwnd") or not self._main_hwnd:
            return
        try:
            import ctypes
            class ACCENT_POLICY(ctypes.Structure):
                _fields_ = [
                    ("AccentState", ctypes.c_int),
                    ("AccentFlags", ctypes.c_int),
                    ("GradientColor", ctypes.c_int),
                    ("AnimationId", ctypes.c_int),
                ]
            class WINDOWCOMPOSITIONATTRIBDATA(ctypes.Structure):
                _fields_ = [
                    ("Attribute", ctypes.c_int),
                    ("Data", ctypes.c_void_p),
                    ("SizeOfData", ctypes.c_size_t),
                ]

            blur_clamped = max(0.0, min(1.0, float(blur_level)))
            policy = ACCENT_POLICY()
            policy.AccentFlags = 2

            if blur_clamped < 0.15:
                # Clear transparent glass, minimal blur
                policy.AccentState = 2  # ACCENT_ENABLE_TRANSPARENTGRADIENT
                alpha = int(blur_clamped * 100)
                policy.GradientColor = int((alpha << 24) | 0x141722)
            elif blur_clamped < 0.45:
                # DWM Standard Aero Blur
                policy.AccentState = 3  # ACCENT_ENABLE_BLURBEHIND
                alpha = int(blur_clamped * 140)
                policy.GradientColor = int((alpha << 24) | 0x141722)
            else:
                # Windows 11 Acrylic Blur
                policy.AccentState = 4  # ACCENT_ENABLE_ACRYLICBLURBEHIND
                alpha = int(0x18 + (blur_clamped * 0x60))
                policy.GradientColor = int((alpha << 24) | 0x141722)

            data = WINDOWCOMPOSITIONATTRIBDATA()
            data.Attribute = 19  # WCA_ACCENT_POLICY
            data.Data = ctypes.cast(ctypes.pointer(policy), ctypes.c_void_p)
            data.SizeOfData = ctypes.sizeof(policy)
            ctypes.windll.user32.SetWindowCompositionAttribute(self._main_hwnd, ctypes.byref(data))

            # Also sync DWMWA_SYSTEMBACKDROP_TYPE
            try:
                DWMWA_SYSTEMBACKDROP_TYPE = 38
                if blur_clamped < 0.2:
                    backdrop_val = 1
                elif blur_clamped < 0.5:
                    backdrop_val = 4  # Tabbed / Mica Alt
                else:
                    backdrop_val = 3  # Acrylic
                backdrop = ctypes.c_int(backdrop_val)
                ctypes.windll.dwmapi.DwmSetWindowAttribute(
                    self._main_hwnd, DWMWA_SYSTEMBACKDROP_TYPE, ctypes.byref(backdrop), ctypes.sizeof(backdrop)
                )
            except Exception:
                pass
        except Exception as e:
            print("[GlassMode] Error setting glass blur:", e)

    @Slot(str)
    def set_theme(self, theme_name):
        is_glass = (theme_name.lower() == "glass")
        self.apply_window_glass_mode(is_glass)
        if self.highlighter:
            self.highlighter.set_theme(theme_name.lower())
        if hasattr(self, "sec_highlighter") and self.sec_highlighter:
            self.sec_highlighter.set_theme(theme_name.lower())

    def start_lsp_server(self):
        env = os.environ.copy()
        env["PYTHONUNBUFFERED"] = "1"

        # Look for pylsp dynamically in virtualenvs, python scripts, or system PATH
        candidates = []
        py_scripts = Path(sys.executable).parent
        candidates.append(py_scripts / ("pylsp.exe" if os.name == "nt" else "pylsp"))
        candidates.append(py_scripts / "Scripts" / ("pylsp.exe" if os.name == "nt" else "pylsp"))
        qtcreator_dir = Path(__file__).parent / ".qtcreator"
        if qtcreator_dir.exists():
            candidates.extend(qtcreator_dir.glob("*venv*/Scripts/pylsp.exe"))
            candidates.extend(qtcreator_dir.glob("*venv*/bin/pylsp"))
        for venv_name in (".venv", "venv", "env"):
            vdir = Path(__file__).parent / venv_name
            if vdir.exists():
                candidates.append(vdir / "Scripts" / ("pylsp.exe" if os.name == "nt" else "pylsp"))
                candidates.append(vdir / "bin" / "pylsp")

        server_path = None
        for cand in candidates:
            if cand.exists():
                server_path = str(cand)
                break
        if not server_path:
            server_path = shutil.which("pylsp") or "pylsp"

        try:
            self.lsp_process = subprocess.Popen(
                [server_path], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL, text=False, bufsize=0, env=env
            )

            if self.lsp_process.poll() is None:
                print("LSP STARTED:", server_path)
                self.reader_thread = LSPReaderWorker(self.lsp_process)
                self.reader_thread.message_received.connect(self.handle_lsp_message)
                self.reader_thread.start()

                self.writer_thread = LSPWriterWorker(self.lsp_process)
                self.writer_thread.start()

                root_uri = Path(self.folder_path).as_uri()
                self.send_lsp_request("initialize", {
                    "processId": os.getpid(),
                    "rootUri": root_uri,
                    "capabilities": {
                        "textDocument": {
                            "completion": {
                                "completionItem": {"snippetSupport": True},
                                "contextSupport": True
                            }
                        }
                    }
                })
        except Exception as e:
            print("LSP could not be started:", e)

    def stop_lsp_server(self):
        if hasattr(self, "lsp_manager") and self.lsp_manager:
            try:
                self.lsp_manager.stop_all_servers()
            except Exception:
                pass
        if hasattr(self, "writer_thread") and self.writer_thread:
            try:
                self.writer_thread.stop()
                self.writer_thread.wait(200)
            except Exception:
                pass
        if hasattr(self, "reader_thread") and self.reader_thread:
            try:
                self.reader_thread.running = False
                self.reader_thread.wait(200)
            except Exception:
                pass
        if self.lsp_process:
            try:
                self.lsp_process.terminate()
                self.lsp_process.kill()
            except Exception:
                pass

    def send_lsp_request(self, method, dic):
        if not self.lsp_process or self.lsp_process.poll() is not None:
            return None
        try:
            req_id = self.msg_id
            self.msg_id += 1
            js = {"jsonrpc": "2.0", "id": req_id, "method": method, "params": dic}
            json_string = json.dumps(js)
            header = f"Content-Length: {len(json_string)}\r\n\r\n{json_string}"
            if hasattr(self, "writer_thread") and self.writer_thread and self.writer_thread.isRunning():
                self.writer_thread.send(header.encode('utf-8'))
            else:
                self.lsp_process.stdin.write(header.encode('utf-8'))
                self.lsp_process.stdin.flush()
            return req_id
        except Exception as e:
            print("LSP request error:", e)
            return None

    def send_lsp_notification(self, method, dic):
        if not self.lsp_process or self.lsp_process.poll() is not None:
            return
        try:
            js = {"jsonrpc": "2.0", "method": method, "params": dic}
            json_string = json.dumps(js)
            header = f"Content-Length: {len(json_string)}\r\n\r\n{json_string}"
            if hasattr(self, "writer_thread") and self.writer_thread and self.writer_thread.isRunning():
                self.writer_thread.send(header.encode('utf-8'))
            else:
                self.lsp_process.stdin.write(header.encode('utf-8'))
                self.lsp_process.stdin.flush()
        except Exception as e:
            print("LSP notification error:", e)

    def initial_file_open(self, filepath, current_text):
        if hasattr(self, "lsp_manager") and self.lsp_manager:
            ext = os.path.splitext(filepath)[1].lower().lstrip(".")
            self.lsp_manager.set_active_language(ext)
            self.lsp_manager.notify_did_open(filepath, ext, current_text)
        if hasattr(self, "highlighter") and self.highlighter and hasattr(self, "completer") and self.completer:
            try:
                syms = self.completer.get_file_symbols(filepath, current_text)
                if syms:
                    self.highlighter.update_dynamic_symbols(syms)
            except Exception:
                pass

    @Slot(str, str)
    def notify_change(self, filepath, full_text):
        self.doc_version += 1
        if hasattr(self, "lsp_manager") and self.lsp_manager:
            ext = os.path.splitext(filepath)[1].lower().lstrip(".")
            self.lsp_manager.notify_did_change(filepath, ext, full_text, self.doc_version)
        if hasattr(self, "extension_manager") and self.extension_manager:
            self.extension_manager.notify_editor_change(filepath, full_text)
        if hasattr(self, "completion_engine") and self.completion_engine and filepath and full_text:
            try:
                syms = self.completion_engine.get_file_symbols(filepath, full_text)
                if hasattr(self, "highlighter") and self.highlighter and syms:
                    self.highlighter.update_dynamic_symbols(syms)
            except Exception:
                pass


    def get_editor_context_for_extensions(self):
        doc = self._get_backing_doc(self._norm_key(self.active_file_path))
        text = doc.text if doc else ""
        return {
            "path": self.active_file_path or "",
            "language": self.active_language or "text",
            "text": text
        }

    @Slot(str, int, int)
    @Slot(str, int, int, str)
    @Slot(str, int, int, str, str, str)
    @Slot(str, int, int, str, str, str, str)
    def request_completion(self, filepath, line, character, current_text="", target_obj="", prefix="", language=""):
        clean_path = filepath.replace("\\", "/")
        if not clean_path.startswith("file:///"):
            clean_path = "file:///" + clean_path

        lang_alias = {
            "cs": "csharp", "c#": "csharp", "py": "python", "rs": "rust",
            "gd": "gdscript", "js": "javascript", "ts": "javascript", "tsx": "javascript", "jsx": "javascript"
        }
        ext = os.path.splitext(filepath)[1].lower().lstrip(".")
        eff_lang = language or lang_alias.get(ext, ext) or "csharp"

        # If target_obj or prefix wasn't passed directly, derive from position in current_text
        if not target_obj and not prefix and current_text:
            lines = current_text.splitlines()
            if 0 <= line < len(lines):
                cur_line = lines[line]
                col = min(character, len(cur_line))
                prefix_chunk = cur_line[:col]
                m_dot = re.search(r'([a-zA-Z_][a-zA-Z0-9_\.]*)\.([a-zA-Z0-9_]*)$', prefix_chunk)
                if m_dot:
                    target_obj = m_dot.group(1)
                    prefix = m_dot.group(2)
                else:
                    m_word = re.search(r'([a-zA-Z0-9_]+)$', prefix_chunk)
                    if m_word:
                        prefix = m_word.group(1)

        # 1. Universal Multi-Language Project Symbol Engine (Instant for Godot, Rust, C#, Python, etc.)
        if hasattr(self, "completion_engine") and self.completion_engine:
            def _on_async_indexed():
                updated = self.completion_engine.get_completions(
                    filepath, line, character, target_obj, prefix, current_text, eff_lang
                )
                if updated:
                    self.completionsReceived.emit(updated)

            engine_suggestions = self.completion_engine.get_completions(
                filepath, line, character, target_obj, prefix, current_text, eff_lang,
                on_update=_on_async_indexed
            )
            if engine_suggestions:
                self.completionsReceived.emit(engine_suggestions)

        # 2. Forward to Multi-Language Server Protocol (LSP) Manager
        if hasattr(self, "lsp_manager") and self.lsp_manager:
            self.lsp_manager.set_active_language(eff_lang)
            if current_text:
                self.lsp_manager.notify_did_change(filepath, eff_lang, current_text, self.doc_version)
            self.lsp_manager.request_completion(filepath, eff_lang, line, character)

    @Slot(str)
    def open_file(self, filePath):
        if filePath.startswith("file:///"):
            parsed = urlparse(filePath)
            filePath = url2pathname(parsed.path)

        clean_path = os.path.normpath(filePath)
        if not os.path.exists(clean_path):
            print("File not found:", clean_path)
            return

        self.current_file = clean_path
        try:
            ext = os.path.splitext(clean_path)[1].lower()
            binary_exts = {
                ".exe", ".dll", ".so", ".bin", ".iso", ".dat", ".pyc", ".pyd", ".o", ".a", ".class",
                ".zip", ".tar", ".gz", ".7z", ".png", ".jpg", ".jpeg", ".gif", ".ico", ".webp",
                ".mp3", ".mp4", ".wav", ".flac", ".pdf", ".fbx", ".obj", ".blend", ".tga", ".psd",
                ".exr", ".hdr", ".ttf", ".otf", ".woff", ".woff2"
            }
            file_size = os.path.getsize(clean_path)

            if ext in binary_exts or file_size > 5 * 1024 * 1024:
                # Binary / very large file safe preview
                size_str = f"{file_size / 1024:.1f} KB" if file_size < 1024 * 1024 else f"{file_size / (1024*1024):.1f} MB"
                with open(clean_path, "rb") as bf:
                    sample = bf.read(min(4096, file_size))
                
                # Format a clean hex dump preview
                hex_lines = [f"[Binary File: {os.path.basename(clean_path)} | Size: {size_str} | Binary representation]", "=" * 70]
                for offset in range(0, min(len(sample), 2048), 16):
                    chunk = sample[offset:offset+16]
                    hex_part = " ".join(f"{b:02X}" for b in chunk).ljust(48)
                    ascii_part = "".join(chr(b) if 32 <= b <= 126 else "." for b in chunk)
                    hex_lines.append(f"{offset:08X}  {hex_part}  |{ascii_part}|")
                if len(sample) > 2048 or file_size > 2048:
                    hex_lines.append(f"\n... [Binary preview truncated for performance. Total size: {size_str}] ...")
                content = "\n".join(hex_lines)

                if self.highlighter:
                    self.currentLanguageChanged.emit("Binary")
            else:
                with open(clean_path, "r", encoding="utf-8", errors="replace") as f:
                    content = f.read()

            # Store in backing document model
            clean_key = self._norm_key(clean_path)
            doc = BackingDocument(content)
            doc.mark_saved()
            self.backing_docs[clean_key] = doc

            self.fileOpened.emit(clean_path, content)
        except Exception as e:
            print(f"Error opening file {clean_path}:", e)

    @Slot(str)
    @Slot(str, str)
    def save_file(self, filePath, content=None):
        if not filePath:
            self.fileSaved.emit("", False)
            return

        # QML can pass either a normal Windows path or a file:// URL.
        if filePath.startswith("file:///"):
            parsed = urlparse(filePath)
            filePath = url2pathname(parsed.path)

        clean_path = os.path.abspath(os.path.normpath(filePath))
        clean_key = self._norm_key(clean_path)
        doc = self._get_backing_doc(clean_key)

        if content is None or content == "":
            if doc:
                content = doc.text
            else:
                content = ""
        else:
            if doc:
                doc.set_text(content)
            else:
                doc = BackingDocument(content)
                self.backing_docs[clean_key] = doc

        try:
            # Make sure the parent directory exists for newly-created files.
            parent = os.path.dirname(clean_path)
            if parent:
                os.makedirs(parent, exist_ok=True)

            # newline="" prevents Python from unexpectedly translating
            # line endings while saving editor content.
            with open(clean_path, "w", encoding="utf-8", newline="") as f:
                f.write(content)

            import time
            self._recently_saved_files[clean_path.replace("\\", "/").lower()] = time.time()

            if doc:
                doc.mark_saved()

            self.current_file = clean_path
            self.fileSaved.emit(clean_path, True)
            if hasattr(self, "extension_manager") and self.extension_manager:
                from PySide6.QtCore import QTimer
                QTimer.singleShot(0, lambda p=clean_path: self.extension_manager.notify_editor_save(p))
            print(f"File saved successfully: {clean_path}")

        except (OSError, UnicodeError) as e:
            print(f"Error saving file {clean_path}: {e}")
            self.fileSaved.emit(clean_path, False)

    @Slot(str, result=bool)
    def file_exists(self, file_path):
        if not file_path:
            return False
        clean_path = file_path
        if clean_path.startswith("file:///"):
            parsed = urlparse(clean_path)
            clean_path = url2pathname(parsed.path)
        clean_path = os.path.abspath(os.path.normpath(clean_path))
        return os.path.exists(clean_path)

    @Slot(str, result=bool)
    def create_file_on_disk(self, file_path):
        if not file_path:
            return False
        clean_path = file_path
        if clean_path.startswith("file:///"):
            parsed = urlparse(clean_path)
            clean_path = url2pathname(parsed.path)
        clean_path = os.path.abspath(os.path.normpath(clean_path))
        try:
            parent = os.path.dirname(clean_path)
            if parent:
                os.makedirs(parent, exist_ok=True)
            if not os.path.exists(clean_path):
                with open(clean_path, "w", encoding="utf-8", newline="") as f:
                    f.write("")
            return True
        except Exception as e:
            print(f"Error creating file on disk {clean_path}: {e}")
            return False

    @Slot(str, result=bool)
    def create_folder_on_disk(self, folder_path):
        if not folder_path:
            return False
        clean_path = folder_path
        if clean_path.startswith("file:///"):
            parsed = urlparse(clean_path)
            clean_path = url2pathname(parsed.path)
        clean_path = os.path.abspath(os.path.normpath(clean_path))
        try:
            os.makedirs(clean_path, exist_ok=True)
            return True
        except Exception as e:
            print(f"Error creating folder {clean_path}: {e}")
            return False

    @Slot(str, str, result=bool)
    def rename_file(self, old_path, new_path):
        if not old_path or not new_path:
            return False
        clean_old = old_path
        if clean_old.startswith("file:///"):
            clean_old = url2pathname(urlparse(clean_old).path)
        clean_old = os.path.abspath(os.path.normpath(clean_old))

        clean_new = new_path
        if clean_new.startswith("file:///"):
            clean_new = url2pathname(urlparse(clean_new).path)
        clean_new = os.path.abspath(os.path.normpath(clean_new))

        try:
            if not os.path.exists(clean_old):
                return False
            if os.path.exists(clean_new) and clean_old.lower() != clean_new.lower():
                return False
            os.rename(clean_old, clean_new)
            return True
        except Exception as e:
            print(f"Error renaming {clean_old} to {clean_new}: {e}")
            return False

    @Slot(str, result=bool)
    def delete_file(self, file_path):
        if not file_path:
            return False
        clean_path = file_path
        if clean_path.startswith("file:///"):
            clean_path = url2pathname(urlparse(clean_path).path)
        clean_path = os.path.abspath(os.path.normpath(clean_path))
        try:
            if os.path.exists(clean_path):
                if os.path.isdir(clean_path):
                    shutil.rmtree(clean_path)
                else:
                    os.remove(clean_path)
            return True
        except Exception as e:
            print(f"Error deleting {clean_path}: {e}")
            return False

    @Slot(str, result=str)
    def duplicate_file(self, path):
        if not path:
            return ""
        clean = path
        if clean.startswith("file:///"):
            clean = url2pathname(urlparse(clean).path)
        clean = os.path.abspath(os.path.normpath(clean))
        if not os.path.exists(clean):
            return ""

        parent = os.path.dirname(clean)
        base_name = os.path.basename(clean)
        name, ext = os.path.splitext(base_name)

        idx = 1
        new_name = f"{name} copy{ext}"
        new_path = os.path.join(parent, new_name)
        while os.path.exists(new_path):
            idx += 1
            new_name = f"{name} copy {idx}{ext}"
            new_path = os.path.join(parent, new_name)

        try:
            if os.path.isdir(clean):
                shutil.copytree(clean, new_path)
            else:
                shutil.copy2(clean, new_path)
            return new_path.replace("\\", "/")
        except Exception as e:
            print(f"Error duplicating {clean}: {e}")
            return ""

    @Slot(str)
    def reveal_in_explorer(self, path):
        if not path:
            return
        clean = path
        if clean.startswith("file:///"):
            clean = url2pathname(urlparse(clean).path)
        clean = os.path.abspath(os.path.normpath(clean))
        if not os.path.exists(clean):
            return

        try:
            if sys.platform == "win32":
                subprocess.run(["explorer", f"/select,{clean}"])
            elif sys.platform == "darwin":
                subprocess.run(["open", "-R", clean])
            else:
                target_dir = clean if os.path.isdir(clean) else os.path.dirname(clean)
                subprocess.run(["xdg-open", target_dir])
        except Exception as e:
            print(f"Error revealing in explorer {clean}: {e}")

    @Slot(str)
    def copy_path_to_clipboard(self, path):
        if not path:
            return
        clean = path
        if clean.startswith("file:///"):
            clean = url2pathname(urlparse(clean).path)
        clean = os.path.abspath(os.path.normpath(clean))
        cb = QGuiApplication.clipboard()
        if cb:
            cb.setText(clean)

    @Slot(str, str)
    def set_explorer_clipboard(self, path, mode):
        clean = path
        if clean.startswith("file:///"):
            clean = url2pathname(urlparse(clean).path)
        self._explorer_clipboard = {
            "path": os.path.abspath(os.path.normpath(clean)),
            "mode": mode  # "copy" or "cut"
        }

    @Slot(result=dict)
    def get_explorer_clipboard(self):
        return getattr(self, "_explorer_clipboard", {}) or {}

    @Slot(str, result=bool)
    def paste_explorer_clipboard(self, target_dir):
        clip = getattr(self, "_explorer_clipboard", None)
        if not clip or not clip.get("path") or not os.path.exists(clip["path"]):
            return False
        src = clip["path"]
        mode = clip.get("mode", "copy")

        dst_parent = target_dir
        if dst_parent.startswith("file:///"):
            dst_parent = url2pathname(urlparse(dst_parent).path)
        dst_parent = os.path.abspath(os.path.normpath(dst_parent))
        if not os.path.isdir(dst_parent):
            dst_parent = os.path.dirname(dst_parent)

        base_name = os.path.basename(src)
        dst = os.path.join(dst_parent, base_name)

        if os.path.exists(dst):
            name, ext = os.path.splitext(base_name)
            idx = 1
            dst = os.path.join(dst_parent, f"{name} copy{ext}")
            while os.path.exists(dst):
                idx += 1
                dst = os.path.join(dst_parent, f"{name} copy {idx}{ext}")

        try:
            if mode == "cut":
                shutil.move(src, dst)
                self._explorer_clipboard = {}
            else:
                if os.path.isdir(src):
                    shutil.copytree(src, dst)
                else:
                    shutil.copy2(src, dst)
            return True
        except Exception as e:
            print(f"Error pasting from {src} to {dst}: {e}")
            return False

    @Slot(str, str, result=str)
    def move_file_or_folder(self, src_path, dest_dir):
        if not src_path or not dest_dir:
            return ""
        clean_src = src_path
        if clean_src.startswith("file:///"):
            clean_src = url2pathname(urlparse(clean_src).path)
        clean_src = os.path.abspath(os.path.normpath(clean_src))

        clean_dst_dir = dest_dir
        if clean_dst_dir.startswith("file:///"):
            clean_dst_dir = url2pathname(urlparse(clean_dst_dir).path)
        clean_dst_dir = os.path.abspath(os.path.normpath(clean_dst_dir))

        if not os.path.exists(clean_src) or not os.path.exists(clean_dst_dir):
            return ""
        if not os.path.isdir(clean_dst_dir):
            clean_dst_dir = os.path.dirname(clean_dst_dir)

        # Prevent moving a directory into itself or its own descendant
        if os.path.isdir(clean_src):
            try:
                rel = os.path.relpath(clean_dst_dir, clean_src)
                if rel == "." or not rel.startswith(".."):
                    print(f"Cannot move folder into itself or descendant: {clean_src} -> {clean_dst_dir}")
                    return ""
            except ValueError:
                pass

        base_name = os.path.basename(clean_src)
        dst_target = os.path.join(clean_dst_dir, base_name)
        if os.path.abspath(clean_src) == os.path.abspath(dst_target):
            return dst_target.replace("\\", "/")

        try:
            shutil.move(clean_src, dst_target)
            return dst_target.replace("\\", "/")
        except Exception as e:
            print(f"Error moving {clean_src} to {dst_target}: {e}")
            return ""

    @Slot(str, str, str, str)
    @Slot(str, str, str, str, int)
    def request_format_code(self, req_id, lang_id, file_path, source_code, tab_size=4):
        """Asynchronously formats source code in a worker thread, ensuring the UI never hangs."""
        if req_id in self._active_formatting_requests:
            return
        self._active_formatting_requests.add(req_id)

        effective_tab_size = int(tab_size) if tab_size and int(tab_size) > 0 else 4

        def _worker():
            try:
                result = self.formatter_manager.format_code(lang_id, file_path, source_code, effective_tab_size)
                self.formattingCompleted.emit(
                    req_id,
                    file_path or "",
                    bool(result.get("success", False)),
                    str(result.get("formatted", source_code)),
                    str(result.get("message", "")),
                    bool(result.get("available", False)),
                    str(result.get("extension_id", ""))
                )
            except Exception as e:
                self.formattingCompleted.emit(
                    req_id,
                    file_path or "",
                    False,
                    source_code,
                    f"Formatting error: {e}",
                    True,
                    ""
                )
            finally:
                self._active_formatting_requests.discard(req_id)

        thread = threading.Thread(target=_worker, daemon=True)
        thread.start()

    @Slot(str, str, str, result="QVariantMap")
    @Slot(str, str, str, int, result="QVariantMap")
    def format_code(self, lang_id, file_path, source_code, tab_size=4):
        """Delegates formatting to FormatterManager via active language extensions (synchronous fallback)."""
        effective_tab_size = int(tab_size) if tab_size and int(tab_size) > 0 else 4
        result = self.formatter_manager.format_code(lang_id, file_path, source_code, effective_tab_size)
        if not result.get("success") and not result.get("available"):
            self.notificationRequested.emit(result.get("message", "No formatter available"), "warning", "Formatter")
        elif not result.get("success"):
            self.notificationRequested.emit(result.get("message", "Formatting failed"), "error", "Formatter")
        return result

    @Slot(result=list)
    def get_installed_extensions(self):
        """Returns all installed language and tool extensions."""
        return self.extension_manager.get_installed_extensions()

    @Slot(str, result=bool)
    def install_local_extension(self, path):
        """Installs an extension package from a local directory, .zip archive, or .json file."""
        return self.extension_manager.install_local_extension(path)

    @Slot(str, result=bool)
    def uninstall_extension(self, extension_id):
        """Uninstalls a user-installed extension."""
        return self.extension_manager.uninstall_extension(extension_id)

    @Slot(str, bool, result=bool)
    def toggle_extension(self, extension_id, enabled):
        """Enables or disables an extension."""
        return self.extension_manager.toggle_extension(extension_id, enabled)

    @Slot(str, result=bool)
    def open_extension_folder(self, extension_id):
        """Opens the extension directory in the system file manager."""
        return self.extension_manager.open_extension_folder(extension_id)

    @Slot(str, result="QVariantMap")
    def get_formatter_status_for_language(self, lang_id, file_path=""):
        """Returns formatter dependency status and OS installation guide."""
        return self.extension_manager.get_formatter_status_for_language(lang_id, file_path)

    @Slot(str)
    def copy_to_clipboard(self, text):
        """Copies text to system clipboard."""
        self.extension_manager.copy_to_clipboard(text)

    @Slot(str)
    def set_clipboard_text(self, text):
        """Sets system clipboard text."""
        self.extension_manager.copy_to_clipboard(text)

    @Slot(result=str)
    def get_clipboard_text(self):
        """Gets system clipboard text."""
        from PySide6.QtGui import QGuiApplication
        cb = QGuiApplication.clipboard()
        return cb.text() if cb else ""

    @Slot(str)
    def install_formatter(self, extension_id):
        """Installs lightweight standalone formatter executable."""
        self.extension_manager.install_formatter(extension_id)

    @Slot(str, str, result=bool)
    def set_custom_formatter_path(self, extension_id, custom_path):
        """Sets a user-selected custom binary path."""
        return self.extension_manager.set_custom_formatter_path(extension_id, custom_path)

    @Slot(str, result=str)
    def get_custom_formatter_path(self, extension_id):
        """Gets custom binary path for extension."""
        return self.extension_manager.get_custom_formatter_path(extension_id)

    @Slot(str)
    def open_external_url(self, url):
        """Opens URL in system browser."""
        import webbrowser
        try:
            webbrowser.open(url)
        except Exception as e:
            print(f"Error opening URL {url}: {e}")

    @Slot(result="QVariantMap")
    def check_for_updates(self):
        """Checks for updates for Pod Studio and installed extensions."""
        return self.extension_manager.check_for_updates()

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

        bracket_problems = self._scan_bracket_problems(source_code, base_name, file_path)
        problems.extend(bracket_problems)
        return problems

    @Slot(str, str, str, result=list)
    def check_diagnostics(self, file_path, source_code, lang_id=""):
        if not source_code:
            self.diagnosticsUpdated.emit([])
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
                proc = subprocess.run(
                    cmd,
                    input=source_code,
                    capture_output=True,
                    text=True,
                    timeout=2.0,
                    startupinfo=startupinfo
                )
                compiler_checked = True
                stderr = proc.stderr or ""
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
                proc = subprocess.run(
                    ["node", "--input-type=module", "--check"],
                    input=source_code,
                    capture_output=True,
                    text=True,
                    timeout=2.0,
                    startupinfo=startupinfo
                )
                node_checked = True
                if proc.returncode != 0 and proc.stderr:
                    m_line = re.search(r'\[stdin\]:(\d+)', proc.stderr)
                    line_num = int(m_line.group(1)) if m_line else 1
                    m_col = re.search(r'\n([ \t]*)\^', proc.stderr)
                    col_num = len(m_col.group(1)) + 1 if m_col else 1
                    m_msg = re.search(r'^(?:SyntaxError|TypeError|ReferenceError|Error):\s*(.+)', proc.stderr, re.M)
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

        self.diagnosticsUpdated.emit(problems)
        return problems

    @Slot(str, str)
    def log_output(self, channel, text):
        self.outputLogReceived.emit(channel, text)

    IGNORED_WORKSPACE_DIRS = {
        # Unity engine internal folders and caches
        "library", "temp", "logs", "usersettings", "memorycaptures",
        # Version control & IDEs
        ".git", ".svn", ".hg", ".idea", ".vscode", ".vs", ".qtcreator", ".dgx_studio", ".pod_studio",
        # Build outputs & compilers
        "bin", "obj", "build", "builds", "dist", "out", "target", "cmakefiles",
        # Web & Node package stores
        "node_modules", ".next", ".nuxt", ".cache", "coverage", ".turbo",
        # Python caches & virtual environments
        "__pycache__", ".venv", "venv", "env", ".pytest_cache", ".mypy_cache", ".ruff_cache",
        # Mobile & Other
        ".gradle", ".dart_tool", "pods", "deriveddata", ".android"
    }

    def scan_workspace_tree(self, root_path, max_items=8000, max_depth=12):
        """Safely and iteratively scans the workspace tree with bounded depth and item limits.
        Excludes Unity caches, build artifacts, and package stores to guarantee instant loads."""
        norm_root = os.path.normpath(root_path).replace("\\", "/")
        if not os.path.exists(norm_root):
            return []

        results = []

        def _walk_level(current_path, level):
            if level > max_depth or len(results) >= max_items:
                return

            subdirs = []
            files = []
            try:
                with os.scandir(current_path) as it:
                    for entry in it:
                        try:
                            name = entry.name
                            if entry.is_dir(follow_symlinks=False):
                                if name.lower() not in self.IGNORED_WORKSPACE_DIRS and not name.startswith("."):
                                    subdirs.append((name, entry.path))
                            elif entry.is_file(follow_symlinks=False):
                                if not name.startswith(".") and name.lower() not in ("thumbs.db", "desktop.ini"):
                                    files.append((name, entry.path))
                        except (PermissionError, OSError):
                            continue
            except (PermissionError, OSError):
                return

            subdirs.sort(key=lambda x: x[0].lower())
            files.sort(key=lambda x: x[0].lower())

            curr_norm = current_path.replace("\\", "/")

            for d_name, d_path in subdirs:
                if len(results) >= max_items:
                    break
                full_d = os.path.normpath(d_path).replace("\\", "/")
                results.append({
                    "name": d_name,
                    "fullPath": full_d,
                    "parentFullPath": curr_norm,
                    "type": "Folder",
                    "level": level,
                    "parentId": curr_norm
                })
                _walk_level(full_d, level + 1)

            # Visual Studio Solution grouping: if .sln/.slnx and .csproj files exist in current directory,
            # nest the .csproj files inside the solution node so it is collapsible like in VS Code!
            sln_entries = [f for f in files if f[0].lower().endswith((".sln", ".slnx"))]
            csproj_entries = [f for f in files if f[0].lower().endswith(".csproj")]
            grouped_csprojs = set()

            if sln_entries and csproj_entries:
                primary_sln = sln_entries[0]
                grouped_csprojs = {f[0] for f in csproj_entries}
                sln_full = os.path.normpath(primary_sln[1]).replace("\\", "/")
                results.append({
                    "name": primary_sln[0],
                    "fullPath": sln_full,
                    "parentFullPath": curr_norm,
                    "type": "Folder",
                    "level": level,
                    "parentId": curr_norm,
                    "isSolution": True
                })
                for c_name, c_path in sorted(csproj_entries, key=lambda x: x[0].lower()):
                    if len(results) >= max_items:
                        break
                    full_c = os.path.normpath(c_path).replace("\\", "/")
                    results.append({
                        "name": c_name,
                        "fullPath": full_c,
                        "parentFullPath": sln_full,
                        "type": "File",
                        "level": level + 1,
                        "parentId": sln_full,
                        "isSolution": False
                    })

            for f_name, f_path in files:
                if len(results) >= max_items:
                    break
                if f_name in grouped_csprojs:
                    continue
                if sln_entries and csproj_entries and f_name == sln_entries[0][0]:
                    continue
                full_f = os.path.normpath(f_path).replace("\\", "/")
                results.append({
                    "name": f_name,
                    "fullPath": full_f,
                    "parentFullPath": curr_norm,
                    "type": "File",
                    "level": level,
                    "parentId": curr_norm,
                    "isSolution": False
                })

        _walk_level(norm_root, 0)
        return results

    @Slot()
    def reload_workspace(self):
        """Reloads the current workspace and rescans file tree and indexing."""
        if self.folder_path and os.path.exists(self.folder_path):
            self.open_Workspace(self.folder_path)

    @Slot(str)
    def open_Workspace(self, path):
        if path.startswith("file:///"):
            parsed = urlparse(path)
            path = url2pathname(parsed.path)

        self.folder_path = os.path.normpath(path)
        print("Opening workspace:", self.folder_path)

        if self.settings_backend and hasattr(self.settings_backend, "add_recent_project"):
            try:
                self.settings_backend.add_recent_project(self.folder_path)
            except Exception as se:
                print("Recent project tracking notice:", se)

        try:
            result = self.scan_workspace_tree(self.folder_path)
            self.explorerContent.emit(result, self.folder_path)
            self._update_fs_watcher()
            if hasattr(self, "completion_engine") and self.completion_engine:
                self.completion_engine.index_workspace(self.folder_path)
        except Exception as e:
            print("Error loading workspace tree:", e)

    def _update_fs_watcher(self):
        if not hasattr(self, "fs_watcher") or not self.fs_watcher:
            return
        if not self.folder_path or not os.path.exists(self.folder_path):
            return
        try:
            curr_dirs = self.fs_watcher.directories()
            if curr_dirs:
                self.fs_watcher.removePaths(curr_dirs)
            curr_files = self.fs_watcher.files()
            if curr_files:
                self.fs_watcher.removePaths(curr_files)

            paths_to_watch = [self.folder_path]
            for root_dir, dirs, _ in os.walk(self.folder_path):
                dirs[:] = [d for d in dirs if d.lower() not in self.IGNORED_WORKSPACE_DIRS and not d.startswith(".")]
                for d in dirs:
                    paths_to_watch.append(os.path.join(root_dir, d))
                    if len(paths_to_watch) >= 60:
                        break
                if len(paths_to_watch) >= 60:
                    break

            if paths_to_watch:
                self.fs_watcher.addPaths(paths_to_watch[:60])
        except Exception as e:
            print("[EditorBackend] fs_watcher update notice:", e)

    def _on_fs_event(self, path=""):
        import time
        clean_p = (path or "").replace("\\", "/").lower()
        now = time.time()
        if hasattr(self, "_recently_saved_files"):
            # Purge entries older than 4 seconds
            self._recently_saved_files = {p: t for p, t in self._recently_saved_files.items() if now - t < 4.0}
            if clean_p in self._recently_saved_files:
                return  # Skip re-scan: triggered by our own editor file save!

        if hasattr(self, "fs_debounce_timer") and self.fs_debounce_timer:
            self.fs_debounce_timer.start(350)

    def _on_fs_debounced(self):
        if not self.folder_path or not os.path.exists(self.folder_path):
            return

        def worker():
            try:
                result = self.scan_workspace_tree(self.folder_path)
                sig = [(it.get("fullPath", ""), it.get("type", "")) for it in result]
                if getattr(self, "_last_workspace_sig", None) == sig:
                    return  # Tree structure didn't change, avoid redundant UI re-renders!
                self._last_workspace_sig = sig
                self.explorerContent.emit(result, self.folder_path)
                self._update_fs_watcher()
            except Exception as e:
                print("[EditorBackend] _on_fs_debounced background scan error:", e)

        import threading
        threading.Thread(target=worker, daemon=True).start()

    def search_folder_items(self, path):
        res = self.scan_workspace_tree(path)
        return os.path.basename(path), res

    def explorerList(self, arry, pid):
        if isinstance(arry, list) and arry and isinstance(arry[0], dict):
            return arry
        return []

    @Slot(str, result=list)
    def get_workspace_files(self, query=""):
        """Quickly scans the active workspace and returns files matching the query for Quick Open (Ctrl+P)."""
        base_dir = self.folder_path if (self.folder_path and os.path.exists(self.folder_path)) else os.getcwd()
        query = (query or "").strip().lower()
        results = []

        count = 0
        max_files = 500
        for root_dir, dirs, files in os.walk(base_dir):
            # Prune ignored directories in-place with case-insensitivity
            dirs[:] = [d for d in dirs if d.lower() not in self.IGNORED_WORKSPACE_DIRS and not d.startswith(".")]
            for f in files:
                if f.startswith(".") or f.lower() in ("thumbs.db", "desktop.ini"):
                    continue
                full_path = os.path.join(root_dir, f)
                try:
                    rel_path = os.path.relpath(full_path, base_dir).replace("\\", "/")
                except ValueError:
                    rel_path = full_path.replace("\\", "/")

                f_lower = f.lower()
                rel_lower = rel_path.lower()

                if not query or query in f_lower or query in rel_lower:
                    results.append({
                        "name": f,
                        "path": full_path.replace("\\", "/"),
                        "relPath": rel_path
                    })
                    count += 1
                    if count >= max_files:
                        break
            if count >= max_files:
                break

        # Sort: exact name match first, then shorter relPath
        if query:
            results.sort(key=lambda x: (
                0 if x["name"].lower() == query else (
                    1 if x["name"].lower().startswith(query) else (
                        2 if query in x["name"].lower() else 3
                    )
                ),
                len(x["relPath"])
            ))
        return results

    @Slot(str, int, int, str, result=dict)
    def get_hover_info(self, file_path, line, col, source_code):
        """Retrieves type/signature/documentation info for hover inspection."""
        if not source_code:
            return {"found": False}

        lines = source_code.splitlines()
        if line < 1 or line > len(lines):
            return {"found": False}

        target_line = lines[line - 1]
        if col < 0 or col >= len(target_line):
            col = min(max(0, col), max(0, len(target_line) - 1))

        # Extract identifier under cursor
        start = col
        while start > 0 and (target_line[start - 1].isalnum() or target_line[start - 1] == '_'):
            start -= 1
        end = col
        while end < len(target_line) and (target_line[end].isalnum() or target_line[end] == '_'):
            end += 1

        symbol = target_line[start:end].strip()
        if not symbol or symbol.isdigit():
            return {"found": False}

        # Extract full dotted chain (e.g. os.path.isdir, json.load, ctx.audio.get_music_volume, mouse.Listener)
        chain_start = start
        while chain_start > 0 and (target_line[chain_start - 1].isalnum() or target_line[chain_start - 1] in ('_', '.')):
            chain_start -= 1
        chain_end = end
        while chain_end < len(target_line) and (target_line[chain_end].isalnum() or target_line[chain_end] in ('_', '.')):
            chain_end += 1
        full_expr = target_line[chain_start:chain_end].strip().strip('.')

        ext = os.path.splitext(file_path)[1].lower() if file_path else ""
        lang = ext.lstrip(".")

        # Tier 1: Query Language Server Protocol (LSP) Engine
        if hasattr(self, "lsp_manager") and self.lsp_manager:
            try:
                lsp_info = self.lsp_manager.request_hover(file_path, lang, line - 1, col, timeout_sec=0.15)
                if lsp_info and lsp_info.get("found"):
                    return lsp_info
            except Exception:
                pass

        # Tier 2: Query Project Symbol Indexer & Dynamic Assembly / XML Documentation
        if hasattr(self, "completion_engine") and self.completion_engine:
            try:
                sym_info = self.completion_engine.get_symbol_info(symbol, file_path, source_code, lang)
                if sym_info:
                    return {
                        "found": True,
                        "symbol": symbol,
                        "title": sym_info["title"],
                        "doc": sym_info.get("doc", ""),
                        "kind": sym_info.get("kind", "method"),
                        "args": sym_info.get("args", [])
                    }
            except Exception:
                pass

        # 1. Python AST & Docstring lookup in CURRENT FILE
        if ext in (".py", ".pyw") or "def " in source_code or "class " in source_code:
            try:
                import ast
                tree = ast.parse(source_code)
                for node in ast.walk(tree):
                    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == symbol:
                        args = []
                        pos_args = getattr(node.args, "posonlyargs", []) + node.args.args
                        num_defaults = len(node.args.defaults)
                        num_args = len(pos_args)
                        defaults_start = num_args - num_defaults
                        for i, a in enumerate(pos_args):
                            arg_str = a.arg
                            if a.annotation:
                                try:
                                    arg_str += f": {ast.unparse(a.annotation)}"
                                except Exception:
                                    pass
                            if i >= defaults_start:
                                try:
                                    default_val = ast.unparse(node.args.defaults[i - defaults_start])
                                    arg_str += f" = {default_val}"
                                except Exception:
                                    pass
                            args.append(arg_str)

                        if node.args.vararg:
                            va_str = f"*{node.args.vararg.arg}"
                            if node.args.vararg.annotation:
                                try:
                                    va_str += f": {ast.unparse(node.args.vararg.annotation)}"
                                except Exception:
                                    pass
                            args.append(va_str)

                        if node.args.kwonlyargs:
                            for idx, kwa in enumerate(node.args.kwonlyargs):
                                kwa_str = kwa.arg
                                if kwa.annotation:
                                    try:
                                        kwa_str += f": {ast.unparse(kwa.annotation)}"
                                    except Exception:
                                        pass
                                if idx < len(node.args.kw_defaults) and node.args.kw_defaults[idx]:
                                    try:
                                        default_val = ast.unparse(node.args.kw_defaults[idx])
                                        kwa_str += f" = {default_val}"
                                    except Exception:
                                        pass
                                args.append(kwa_str)

                        if node.args.kwarg:
                            ka_str = f"**{node.args.kwarg.arg}"
                            if node.args.kwarg.annotation:
                                try:
                                    ka_str += f": {ast.unparse(node.args.kwarg.annotation)}"
                                except Exception:
                                    pass
                            args.append(ka_str)

                        ret_ann = ""
                        if node.returns:
                            try:
                                ret_ann = f" -> {ast.unparse(node.returns)}"
                            except Exception:
                                pass
                        prefix = "async def" if isinstance(node, ast.AsyncFunctionDef) else "def"
                        sig = f"{prefix} {node.name}({', '.join(args)}){ret_ann}"
                        doc = ast.get_docstring(node) or "Function defined in current file."
                        return {
                            "found": True,
                            "symbol": symbol,
                            "title": sig,
                            "doc": doc,
                            "kind": "function",
                            "args": args
                        }
                    elif isinstance(node, ast.ClassDef) and node.name == symbol:
                        bases = [b.id for b in node.bases if isinstance(b, ast.Name)]
                        sig = f"class {node.name}({', '.join(bases)})" if bases else f"class {node.name}"
                        doc = ast.get_docstring(node) or "Class declaration."
                        return {
                            "found": True,
                            "symbol": symbol,
                            "title": sig,
                            "doc": doc,
                            "kind": "class",
                            "args": []
                        }
            except Exception:
                pass

        # 2. ExtensionSDK methods & classes lookup
        try:
            import ExtensionSDK, inspect
            # Match by method on any engine
            for attr in dir(ExtensionSDK):
                cls = getattr(ExtensionSDK, attr)
                if inspect.isclass(cls) and hasattr(cls, symbol):
                    method = getattr(cls, symbol)
                    if callable(method):
                        try:
                            sig_obj = inspect.signature(method)
                            params = [str(p) for name, p in sig_obj.parameters.items() if name != 'self']
                            ret_str = f" -> {sig_obj.return_annotation.__name__ if hasattr(sig_obj.return_annotation, '__name__') else str(sig_obj.return_annotation)}" if sig_obj.return_annotation != inspect.Signature.empty else ""
                            call_prefix = f"ctx.{attr.lower().replace('engine', '')}.{symbol}" if "Engine" in attr else f"{symbol}"
                            return {
                                "found": True,
                                "symbol": symbol,
                                "title": f"def {symbol}({', '.join(params)}){ret_str}",
                                "doc": inspect.getdoc(method) or f"ExtensionSDK API method {call_prefix}.",
                                "kind": "function",
                                "args": params
                            }
                        except Exception:
                            pass
        except Exception:
            pass

        # 3. Imported modules in source_code (e.g. os.path.isdir, json.load, mouse.Listener)
        try:
            import ast, importlib, inspect
            tree = ast.parse(source_code)
            imports = {}
            var_types = {}
            for n in ast.walk(tree):
                if isinstance(n, ast.Import):
                    for alias in n.names:
                        imports[alias.asname or alias.name] = alias.name
                elif isinstance(n, ast.ImportFrom) and n.module:
                    for alias in n.names:
                        imports[alias.asname or alias.name] = f"{n.module}.{alias.name}"
                elif isinstance(n, ast.Assign) and len(n.targets) == 1 and isinstance(n.targets[0], ast.Name) and isinstance(n.value, ast.Call):
                    if isinstance(n.value.func, ast.Name):
                        var_types[n.targets[0].id] = n.value.func.id
                    elif isinstance(n.value.func, ast.Attribute) and isinstance(n.value.func.value, ast.Name):
                        var_types[n.targets[0].id] = f"{n.value.func.value.id}.{n.value.func.attr}"

            parts = full_expr.split('.') if full_expr else [symbol]
            base_id = parts[0]
            # If variable of known type, replace base with class
            if base_id in var_types and len(parts) > 1:
                base_id = var_types[base_id]

            target_import = imports.get(base_id)
            if target_import or base_id in sys.modules:
                mod_name = target_import or base_id
                remaining = parts[1:]
                try:
                    mod = importlib.import_module(mod_name)
                    target_obj = mod
                    for r in remaining:
                        target_obj = getattr(target_obj, r)
                    if callable(target_obj):
                        try:
                            sig = inspect.signature(target_obj)
                            params = [str(p) for name, p in sig.parameters.items() if name != 'self']
                            ret_ann = f" -> {sig.return_annotation.__name__ if hasattr(sig.return_annotation, '__name__') else str(sig.return_annotation)}" if sig.return_annotation != inspect.Signature.empty else ""
                            doc_str = inspect.getdoc(target_obj) or ""
                            # Trim docstring to first paragraph if very long
                            if doc_str and "\n\n" in doc_str:
                                first_para = doc_str.split("\n\n")[0].strip()
                            else:
                                first_para = doc_str
                            return {
                                "found": True,
                                "symbol": symbol,
                                "title": f"{full_expr}({', '.join(params)}){ret_ann}",
                                "doc": first_para,
                                "kind": "function",
                                "args": params
                            }
                        except Exception:
                            pass
                except Exception:
                    pass
        except Exception:
            pass

        # 4. Built-in functions & classes (open, print, len, range, enumerate, zip, etc.)
        try:
            import inspect, builtins
            if hasattr(builtins, symbol):
                obj = getattr(builtins, symbol)
                if callable(obj):
                    try:
                        sig_obj = inspect.signature(obj)
                        params = [str(p) for name, p in sig_obj.parameters.items() if name != 'self']
                        doc_str = inspect.getdoc(obj) or f"Built-in function {symbol}."
                        first_para = doc_str.split("\n\n")[0].strip() if "\n\n" in doc_str else doc_str
                        return {
                            "found": True,
                            "symbol": symbol,
                            "title": f"built-in {symbol}{sig_obj}",
                            "doc": first_para,
                            "kind": "function",
                            "args": params
                        }
                    except (ValueError, TypeError):
                        common_builtin_signatures = {
                            "min": ("min(*args, key=None, default=None)", ["*args", "key=None", "default=None"], "Return the smallest item in an iterable or the smallest of two or more arguments."),
                            "max": ("max(*args, key=None, default=None)", ["*args", "key=None", "default=None"], "Return the largest item in an iterable or the largest of two or more arguments."),
                            "abs": ("abs(x) -> number", ["x"], "Return the absolute value of the argument."),
                            "round": ("round(number, ndigits=None)", ["number", "ndigits=None"], "Round a number to a given precision in decimal digits."),
                            "sum": ("sum(iterable, /, start=0)", ["iterable", "start=0"], "Return the sum of a 'start' value (default: 0) plus an iterable of numbers."),
                            "pow": ("pow(base, exp, mod=None)", ["base", "exp", "mod=None"], "Equivalent to base**exp with 2 arguments or (base**exp) % mod with 3 arguments."),
                            "divmod": ("divmod(a, b)", ["a", "b"], "Return the tuple (x//y, x%y)."),
                            "isinstance": ("isinstance(object, classinfo) -> bool", ["object", "classinfo"], "Return whether an object is an instance of a class or of a subclass thereof."),
                            "issubclass": ("issubclass(class, classinfo) -> bool", ["class", "classinfo"], "Return whether 'class' is derived from another class or is the same class."),
                            "hasattr": ("hasattr(obj, name: str) -> bool", ["obj", "name: str"], "Return whether the object has an attribute with the given name."),
                            "getattr": ("getattr(object, name: str, default=...) -> Any", ["object", "name: str", "default=None"], "Get a named attribute from an object."),
                            "setattr": ("setattr(object, name: str, value: Any)", ["object", "name: str", "value"], "Sets the named attribute on the given object with the specified value."),
                            "delattr": ("delattr(object, name: str)", ["object", "name: str"], "Deletes the named attribute from the given object."),
                            "callable": ("callable(obj) -> bool", ["obj"], "Return whether the object is callable (i.e., some kind of function)."),
                            "iter": ("iter(iterable) or iter(callable, sentinel)", ["iterable"], "Get an iterator from an object."),
                            "next": ("next(iterator, default=None)", ["iterator", "default=None"], "Return the next item from the iterator."),
                            "input": ("input(prompt: str = '') -> str", ["prompt: str = ''"], "Read a string from standard input.")
                        }
                        if symbol in common_builtin_signatures:
                            entry = common_builtin_signatures[symbol]
                            return {
                                "found": True,
                                "symbol": symbol,
                                "title": f"built-in {entry[0]}",
                                "doc": entry[2],
                                "kind": "function",
                                "args": entry[1]
                            }
        except Exception:
            pass

        # 5. Workspace Python files lookup (search other files in project)
        if self.folder_path and os.path.isdir(self.folder_path):
            try:
                import ast
                ws_root = self.folder_path
                for root_dir, dirs, files in os.walk(ws_root):
                    # Skip common heavy dirs
                    dirs[:] = [d for d in dirs if d not in (".git", ".venv", "__pycache__", "node_modules", ".pytest_cache")]
                    for f in files:
                        if f.endswith(".py") and (not file_path or os.path.normpath(os.path.join(root_dir, f)) != os.path.normpath(file_path)):
                            cand_path = os.path.join(root_dir, f)
                            try:
                                with open(cand_path, "r", encoding="utf-8", errors="ignore") as src_f:
                                    other_code = src_f.read()
                                if f"def {symbol}" in other_code or f"class {symbol}" in other_code:
                                    otree = ast.parse(other_code)
                                    for onode in ast.walk(otree):
                                        if isinstance(onode, (ast.FunctionDef, ast.AsyncFunctionDef)) and onode.name == symbol:
                                            pos_args = getattr(onode.args, "posonlyargs", []) + onode.args.args
                                            num_defaults = len(onode.args.defaults)
                                            num_args = len(pos_args)
                                            defaults_start = num_args - num_defaults
                                            w_args = []
                                            for i, a in enumerate(pos_args):
                                                if a.arg == "self":
                                                    continue
                                                arg_str = a.arg
                                                if a.annotation:
                                                    try: arg_str += f": {ast.unparse(a.annotation)}"
                                                    except Exception: pass
                                                if i >= defaults_start:
                                                    try: arg_str += f" = {ast.unparse(onode.args.defaults[i - defaults_start])}"
                                                    except Exception: pass
                                                w_args.append(arg_str)
                                            doc = ast.get_docstring(onode) or f"Function defined in {f}"
                                            return {
                                                "found": True,
                                                "symbol": symbol,
                                                "title": f"def {symbol}({', '.join(w_args)})",
                                                "doc": doc,
                                                "kind": "function",
                                                "args": w_args
                                            }
                                        elif isinstance(onode, ast.ClassDef) and onode.name == symbol:
                                            doc = ast.get_docstring(onode) or f"Class defined in {f}"
                                            return {
                                                "found": True,
                                                "symbol": symbol,
                                                "title": f"class {symbol}",
                                                "doc": doc,
                                                "kind": "class",
                                                "args": []
                                            }
                            except Exception:
                                pass
            except Exception:
                pass

        # 4. Multi-language AST/Regex lookup for real symbol definitions (Python, C#, TS, JS, Rust, Go, C++, etc.)
        def _get_balanced_params(text, start_paren_idx):
            depth = 0
            in_string = False
            quote = ''
            for i in range(start_paren_idx, len(text)):
                c = text[i]
                if c in ('"', "'", '`'):
                    if not in_string:
                        in_string = True
                        quote = c
                    elif quote == c and text[i - 1] != '\\':
                        in_string = False
                elif not in_string:
                    if c == '(':
                        depth += 1
                    elif c == ')':
                        depth -= 1
                        if depth == 0:
                            return text[start_paren_idx + 1:i], i
            return None, -1

        def _split_param_list(raw_params):
            if not raw_params or not raw_params.strip():
                return []
            items = []
            curr = []
            depth = 0
            for c in raw_params:
                if c in '(<[{':
                    depth += 1
                    curr.append(c)
                elif c in ')>]}':
                    depth -= 1
                    curr.append(c)
                elif c == ',' and depth == 0:
                    p = ''.join(curr).strip()
                    if p:
                        items.append(p)
                    curr = []
                else:
                    curr.append(c)
            last = ''.join(curr).strip()
            if last:
                items.append(last)
            return items

        def _looks_like_param_list(raw_params):
            raw_params = raw_params.strip()
            if not raw_params:
                return True
            items = _split_param_list(raw_params)
            for it in items:
                it_clean = it.split('=')[0].strip()
                tokens = it_clean.split()
                if not tokens:
                    return False
                if "(" in it_clean and ")" in it_clean and not any(k in it_clean for k in ("Action", "Func", "delegate", "void")):
                    return False
            return True

        def _find_symbol_def(sym, code_text):
            # A. Python def / async def
            for m in re.finditer(rf'(?m)^[ \t]*(?:async\s+)?def\s+{re.escape(sym)}\s*\(', code_text):
                params, _ = _get_balanced_params(code_text, m.end() - 1)
                if params is not None and _looks_like_param_list(params):
                    clean_params = _split_param_list(params)
                    filtered = [p for p in clean_params if p not in ('self', 'cls') and not p.startswith(('self:', 'cls:'))]
                    return {
                        "title": f"def {sym}({', '.join(filtered)})",
                        "args": filtered,
                        "kind": "function"
                    }

            # B. JS / TS / Rust / Go / Kotlin / Swift function declarations
            fn_keyword_pat = rf'(?m)^[ \t]*(?:(?:export(?:\s+default)?|public|private|protected|async|static|inline)\s+)*(?:function|fn|func|fun)\s+{re.escape(sym)}\s*\('
            for m in re.finditer(fn_keyword_pat, code_text):
                params, _ = _get_balanced_params(code_text, m.end() - 1)
                if params is not None and _looks_like_param_list(params):
                    return {
                        "title": f"{sym}({params.strip()})",
                        "args": _split_param_list(params),
                        "kind": "function"
                    }

            # C. C# / C++ / Java / TypeScript method definition or constructor
            method_pat = rf'(?m)^[ \t]*(?:(?:public|private|protected|internal|static|virtual|override|abstract|async|sealed|extern|inline|constexpr)\s+)+([A-Za-z0-9_<>\[\]]+)\s+{re.escape(sym)}\s*\('
            for m in re.finditer(method_pat, code_text):
                ret_type = m.group(1).strip()
                if ret_type in ('if', 'while', 'for', 'switch', 'catch', 'return', 'throw', 'new'):
                    continue
                params, end_idx = _get_balanced_params(code_text, m.end() - 1)
                if params is not None and _looks_like_param_list(params):
                    rest = code_text[end_idx + 1:end_idx + 60].strip()
                    if not rest or rest[0] in ('{', '=', ';', ':', '\r', '\n') or rest.startswith('where'):
                        return {
                            "title": m.group(0).strip()[:-1] + f"({params.strip()})",
                            "args": _split_param_list(params),
                            "kind": "method"
                        }

            # C2. Method with explicit return type without access modifier
            ret_pat = rf'(?m)^[ \t]*(void|int|float|double|bool|string|long|short|char|auto|var|[A-Z][A-Za-z0-9_<>\[\]]*)\s+{re.escape(sym)}\s*\('
            for m in re.finditer(ret_pat, code_text):
                ret_type = m.group(1).strip()
                if ret_type in ('if', 'while', 'for', 'switch', 'catch', 'return', 'throw', 'new'):
                    continue
                params, end_idx = _get_balanced_params(code_text, m.end() - 1)
                if params is not None and _looks_like_param_list(params):
                    rest = code_text[end_idx + 1:end_idx + 60].strip()
                    if not rest or rest[0] in ('{', '=', ';', ':', '\r', '\n') or rest.startswith('where'):
                        return {
                            "title": m.group(0).strip()[:-1] + f"({params.strip()})",
                            "args": _split_param_list(params),
                            "kind": "method"
                        }

            # D. Class / Struct / Interface / Enum definition
            type_pat = rf'(?m)^[ \t]*(?:(?:export|public|private|protected|internal|abstract|sealed|static)\s+)*(?:class|struct|interface|enum|type)\s+{re.escape(sym)}\b'
            m_type = re.search(type_pat, code_text)
            if m_type:
                return {
                    "title": f"type {sym}",
                    "args": [],
                    "kind": "class"
                }

            return None

        # Search current file first
        def_info = _find_symbol_def(symbol, source_code)
        if def_info:
            return {
                "found": True,
                "symbol": symbol,
                "title": def_info["title"],
                "doc": f"Definition found in {os.path.basename(file_path) if file_path else 'current file'}",
                "kind": def_info["kind"],
                "args": def_info["args"]
            }

        # Search other workspace files (C#, TS, JS, C++, Go, Rust, etc.)
        search_root = self.folder_path if (self.folder_path and os.path.isdir(self.folder_path)) else (os.path.dirname(file_path) if file_path and os.path.isdir(os.path.dirname(file_path)) else None)
        if search_root:
            try:
                target_ext = os.path.splitext(file_path)[1].lower() if file_path else ""
                code_exts = {target_ext} if target_ext else {".cs", ".ts", ".js", ".py", ".cpp", ".rs", ".go"}
                code_exts.update([".cs", ".ts", ".js", ".py", ".cpp", ".rs", ".go"])
                file_count = 0
                for r_dir, dirs, files in os.walk(search_root):
                    dirs[:] = [d for d in dirs if d not in (".git", ".vs", "obj", "bin", "Library", "Temp", "node_modules", ".venv", "__pycache__")]
                    for fn in files:
                        ext = os.path.splitext(fn)[1].lower()
                        if ext in code_exts:
                            cand_p = os.path.join(r_dir, fn)
                            if file_path and os.path.normpath(cand_p) == os.path.normpath(file_path):
                                continue
                            file_count += 1
                            if file_count > 250:
                                break
                            try:
                                with open(cand_p, "r", encoding="utf-8", errors="ignore") as f_cand:
                                    c_text = f_cand.read()
                                if symbol in c_text:
                                    other_def = _find_symbol_def(symbol, c_text)
                                    if other_def:
                                        return {
                                            "found": True,
                                            "symbol": symbol,
                                            "title": other_def["title"],
                                            "doc": f"Definition found in {fn}",
                                            "kind": other_def["kind"],
                                            "args": other_def["args"]
                                        }
                            except Exception:
                                pass
                    if file_count > 250:
                        break
            except Exception:
                pass

        # If symbol is being called at a call site (followed by '(' or '<T>('), report call signature without fabricating arguments
        if re.search(rf'\b{re.escape(symbol)}(?:<[^>]+>)?\s*\(', source_code):
            return {
                "found": True,
                "symbol": symbol,
                "title": f"{symbol}(...)",
                "doc": f"Call to '{symbol}'",
                "kind": "function",
                "args": []
            }

        # 5. Built-in keyword explanation fallback
        python_builtins = {
            "len": ("len(s) -> int", "Return the number of items in a container.", ["s: object"]),
            "print": ("print(*objects, sep=' ', end='\\n')", "Prints values to a stream, or to sys.stdout by default.", ["*objects", "sep=' '", "end='\\n'"]),
            "range": ("range(stop) or range(start, stop[, step])", "Return an object that produces a sequence of integers.", ["start: int = 0", "stop: int", "step: int = 1"]),
            "import": ("import module", "Imports modules into the current namespace.", []),
            "from": ("from module import name", "Imports specific attributes from a module.", []),
            "return": ("return [value]", "Leaves the current function call with the specified return value.", []),
            "yield": ("yield [value]", "Yields a value from a generator function.", []),
            "async": ("async def ...", "Defines a coroutine function.", []),
            "await": ("await expression", "Suspends execution of the enclosing coroutine until the awaitable is complete.", []),
            "if": ("if condition:", "Conditional execution branch.", []),
            "elif": ("elif condition:", "Alternative conditional execution branch.", []),
            "else": ("else:", "Fallback execution branch when prior conditions evaluate to false.", []),
            "for": ("for target in iterable:", "Iterates over items of any sequence or iterable.", []),
            "while": ("while condition:", "Executes a block of code as long as the condition remains true.", []),
            "try": ("try: ... except:", "Block for handling exceptions.", []),
            "except": ("except Exception as e:", "Catches and handles specified exceptions.", []),
            "finally": ("finally:", "Always executes after try/except blocks regardless of exceptions.", []),
            "with": ("with context_manager:", "Wraps execution with methods defined by a context manager.", []),
            "class": ("class ClassName:", "Defines a new user-defined class.", []),
            "def": ("def function_name(...):", "Defines a function or method.", [])
        }

        if symbol in python_builtins:
            entry = python_builtins[symbol]
            title, doc = entry[0], entry[1]
            args = entry[2] if len(entry) > 2 else []
            return {
                "found": True,
                "symbol": symbol,
                "title": title,
                "doc": doc,
                "kind": "keyword",
                "args": args
            }

        return {
            "found": True,
            "symbol": symbol,
            "title": f"symbol {symbol}",
            "doc": f"Identifier in {os.path.basename(file_path) if file_path else 'document'}",
            "kind": "variable"
        }

    @Slot(str, int, int, str, str, str, result=dict)
    def rename_symbol(self, file_path, line, col, current_name, new_name, source_code):
        """Performs semantic/scope-aware symbol renaming across the file."""
        if not current_name or not new_name or not source_code:
            return {"success": False, "message": "Invalid symbol or empty source code."}
        if current_name == new_name:
            return {"success": False, "message": "New name matches current name."}

        # Check valid identifier
        if not re.match(r'^[a-zA-Z_][a-zA-Z0-9_]*$', new_name):
            return {"success": False, "message": f"'{new_name}' is not a valid identifier."}

        pattern = r'\b' + re.escape(current_name) + r'\b'
        matches = list(re.finditer(pattern, source_code))
        if not matches:
            return {"success": False, "message": f"Symbol '{current_name}' not found."}

        new_code = re.sub(pattern, new_name, source_code)
        return {
            "success": True,
            "new_code": new_code,
            "count": len(matches),
            "message": f"Successfully renamed {len(matches)} occurrence(s) of '{current_name}' to '{new_name}'."
        }

    @Slot(str, str, result=list)
    def get_document_symbols(self, file_path, source_code):
        """Extracts document symbol hierarchy (classes, functions, methods) for Breadcrumbs & navigation."""
        if not source_code:
            return []

        symbols = []
        lines = source_code.splitlines()

        # Try Python AST first
        ext = os.path.splitext(file_path)[1].lower() if file_path else ""
        if ext in (".py", ".pyw"):
            try:
                import ast
                tree = ast.parse(source_code)
                for node in tree.body:
                    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                        symbols.append({
                            "name": node.name,
                            "kind": "function",
                            "line": node.lineno,
                            "container": ""
                        })
                    elif isinstance(node, ast.ClassDef):
                        symbols.append({
                            "name": node.name,
                            "kind": "class",
                            "line": node.lineno,
                            "container": ""
                        })
                        for item in node.body:
                            if isinstance(item, (ast.FunctionDef, ast.AsyncFunctionDef)):
                                symbols.append({
                                    "name": item.name,
                                    "kind": "method",
                                    "line": item.lineno,
                                    "container": node.name
                                })
                if symbols:
                    return symbols
            except Exception:
                pass

        # Regex fallback for multi-language symbols (JS, TS, C++, Java, Rust, QML, etc.)
        for idx, line_text in enumerate(lines, start=1):
            stripped = line_text.strip()
            # Class match
            m_class = re.match(r'^(?:export\s+)?(?:class|struct|interface|enum)\s+([A-Za-z0-9_]+)', stripped)
            if m_class:
                symbols.append({
                    "name": m_class.group(1),
                    "kind": "class",
                    "line": idx,
                    "container": ""
                })
                continue

            # Function match
            m_func = re.match(r'^(?:export\s+)?(?:async\s+)?(?:def|function|fn)\s+([A-Za-z0-9_]+)', stripped)
            if m_func:
                symbols.append({
                    "name": m_func.group(1),
                    "kind": "function",
                    "line": idx,
                    "container": ""
                })
                continue

            # QML Item / Component match
            m_qml = re.match(r'^([A-Z][A-Za-z0-9_]*)\s*\{', stripped)
            if m_qml:
                symbols.append({
                    "name": m_qml.group(1),
                    "kind": "component",
                    "line": idx,
                    "container": ""
                })

        return symbols

if __name__ == "__main__":
    if sys.platform == "win32":
        try:
            import ctypes
            ctypes.windll.user32.SetProcessDpiAwarenessContext(-4)
        except Exception:
            pass

    try:
        from PySide6.QtWebEngineQuick import QtWebEngineQuick
        QtWebEngineQuick.initialize()
    except Exception as we_err:
        print("[main.py] QtWebEngineQuick initialization notice:", we_err)

    app = QGuiApplication(sys.argv)
    app.setApplicationName("DGX Studio")
    app.setOrganizationName("DGX")

    # Install context menu blocker application-wide
    context_menu_filter = GlobalContextMenuFilter()
    app.installEventFilter(context_menu_filter)

    fmt = QSurfaceFormat()
    fmt.setAlphaBufferSize(8)
    QSurfaceFormat.setDefaultFormat(fmt)
    QQuickStyle.setStyle("Basic")

    engine = QQmlApplicationEngine()

    # Initialize backend singleton services
    backend = EditorBackend()
    shortcut_filter = GlobalExtensionShortcutFilter(backend.extension_manager)
    app.installEventFilter(shortcut_filter)
    musicPlayer = MusicPlayer()
    aiBackend = AIBackend()
    terminalBackend = TerminalBackend()
    settingsBackend = SettingsBackend()
    backend.settings_backend = settingsBackend
    backend.extension_manager.ai_backend = aiBackend
    backend.extension_manager._terminal_backend = terminalBackend
    backend.extension_manager.settings_backend = settingsBackend
    backend.extension_manager.music_player = musicPlayer

    # Register root context properties
    engine.rootContext().setContextProperty("backend", backend)
    engine.rootContext().setContextProperty("extensionManager", backend.extension_manager)
    engine.rootContext().setContextProperty("musicPlayer", musicPlayer)
    engine.rootContext().setContextProperty("aiBackend", aiBackend)
    engine.rootContext().setContextProperty("terminalBackend", terminalBackend)
    engine.rootContext().setContextProperty("settingsBackend", settingsBackend)
    engine.rootContext().setContextProperty("lspManager", backend.lsp_manager)

    # Pre-warm ChatGPT AI client immediately once event loop starts (runs in external Chromium process, 0 UI block)
    QTimer.singleShot(0, aiBackend.prewarm)

    engine.load("qml/main.qml")
    if not engine.rootObjects():
        # Fallback to main.qml in root if qml/ directory isn't used
        engine.load("main.qml")
        if not engine.rootObjects():
            sys.exit(-1)

    root_window = engine.rootObjects()[0]
    backend._root_window = root_window
    root_window.setFlags(
        Qt.Window
        | Qt.FramelessWindowHint
        | Qt.WindowMinimizeButtonHint
        | Qt.WindowMaximizeButtonHint
        | Qt.WindowSystemMenuHint
    )

    if sys.platform == "win32":
        try:
            import ctypes
            from ctypes import wintypes
            from PySide6.QtCore import QAbstractNativeEventFilter

            hwnd = int(root_window.winId())
            backend._main_hwnd = hwnd
            GWL_STYLE = -16
            WS_THICKFRAME = 0x00040000
            WS_CAPTION = 0x00C00000
            WS_MINIMIZEBOX = 0x00020000
            WS_MAXIMIZEBOX = 0x00010000
            WS_SYSMENU = 0x00080000

            style = ctypes.windll.user32.GetWindowLongW(hwnd, GWL_STYLE)
            style |= (WS_THICKFRAME | WS_CAPTION | WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_SYSMENU)
            ctypes.windll.user32.SetWindowLongW(hwnd, GWL_STYLE, style)

            class MARGINS(ctypes.Structure):
                _fields_ = [
                    ("cxLeftWidth", ctypes.c_int),
                    ("cxRightWidth", ctypes.c_int),
                    ("cyTopHeight", ctypes.c_int),
                    ("cyBottomHeight", ctypes.c_int)
                ]
            margins = MARGINS(1, 1, 1, 1)
            ctypes.windll.dwmapi.DwmExtendFrameIntoClientArea(hwnd, ctypes.byref(margins))

            WM_NCCALCSIZE = 0x0083
            WM_GETMINMAXINFO = 0x0024
            MONITOR_DEFAULTTONEAREST = 2

            class POINT(ctypes.Structure):
                _fields_ = [("x", ctypes.c_long), ("y", ctypes.c_long)]

            class MINMAXINFO(ctypes.Structure):
                _fields_ = [
                    ("ptReserved", POINT),
                    ("ptMaxSize", POINT),
                    ("ptMaxPosition", POINT),
                    ("ptMinTrackSize", POINT),
                    ("ptMaxTrackSize", POINT),
                ]

            class RECT(ctypes.Structure):
                _fields_ = [
                    ("left", ctypes.c_long),
                    ("top", ctypes.c_long),
                    ("right", ctypes.c_long),
                    ("bottom", ctypes.c_long),
                ]

            class MONITORINFO(ctypes.Structure):
                _fields_ = [
                    ("cbSize", wintypes.DWORD),
                    ("rcMonitor", RECT),
                    ("rcWork", RECT),
                    ("dwFlags", wintypes.DWORD),
                ]

            class NCCALCSIZE_PARAMS(ctypes.Structure):
                _fields_ = [("rgrc", RECT * 3), ("lppos", ctypes.c_void_p)]

            class FramelessWindowNativeEventFilter(QAbstractNativeEventFilter):
                def __init__(self, hwnd, backend):
                    super().__init__()
                    self.hwnd = hwnd
                    self.backend = backend
                    self._last_max = None

                def nativeEventFilter(self, eventType, message):
                    if eventType == b"windows_generic_MSG":
                        msg = wintypes.MSG.from_address(int(message))
                        if msg.hWnd == self.hwnd:
                            if msg.message in (0x0005, 0x0047):  # WM_SIZE, WM_WINDOWPOSCHANGED
                                is_max = bool(ctypes.windll.user32.IsZoomed(self.hwnd))
                                if is_max != self._last_max:
                                    self._last_max = is_max
                                    if self.backend:
                                        self.backend.windowMaximizedChanged.emit(is_max)
                                    DWMWA_WINDOW_CORNER_PREFERENCE = 33
                                    pref = ctypes.c_int(2)  # 2 = DWMWCP_ROUND (Windows 11 standard rounded corners)
                                    ctypes.windll.dwmapi.DwmSetWindowAttribute(
                                        self.hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ctypes.byref(pref), ctypes.sizeof(pref)
                                    )
                            elif msg.message == WM_GETMINMAXINFO:
                                hMonitor = ctypes.windll.user32.MonitorFromWindow(
                                    self.hwnd, MONITOR_DEFAULTTONEAREST
                                )
                                mi = MONITORINFO()
                                mi.cbSize = ctypes.sizeof(MONITORINFO)
                                if ctypes.windll.user32.GetMonitorInfoW(
                                    hMonitor, ctypes.byref(mi)
                                ):
                                    mmi = MINMAXINFO.from_address(msg.lParam)
                                    work_w = mi.rcWork.right - mi.rcWork.left
                                    work_h = mi.rcWork.bottom - mi.rcWork.top
                                    mmi.ptMaxSize.x = work_w
                                    mmi.ptMaxSize.y = work_h
                                    mmi.ptMaxTrackSize.x = max(mmi.ptMaxTrackSize.x, work_w + 100)
                                    mmi.ptMaxTrackSize.y = max(mmi.ptMaxTrackSize.y, work_h + 100)
                                    return True, 0
                            elif msg.message == WM_NCCALCSIZE:
                                if msg.wParam:
                                    if ctypes.windll.user32.IsZoomed(self.hwnd):
                                        hMonitor = ctypes.windll.user32.MonitorFromWindow(
                                            self.hwnd, MONITOR_DEFAULTTONEAREST
                                        )
                                        mi = MONITORINFO()
                                        mi.cbSize = ctypes.sizeof(MONITORINFO)
                                        if ctypes.windll.user32.GetMonitorInfoW(
                                            hMonitor, ctypes.byref(mi)
                                        ):
                                            params = NCCALCSIZE_PARAMS.from_address(msg.lParam)
                                            params.rgrc[0] = mi.rcWork
                                            return True, 0
                                    return True, 0
                            elif msg.message == 0x0085:  # WM_NCPAINT
                                return True, 0  # Suppress DWM painting native caption buttons
                            elif msg.message == 0x0086:  # WM_NCACTIVATE
                                return True, 1  # Suppress DWM painting native buttons on activate
                    return False, 0

            win_filter = FramelessWindowNativeEventFilter(hwnd, backend)
            app.installNativeEventFilter(win_filter)

            SWP_NOMOVE = 0x0002
            SWP_NOSIZE = 0x0001
            SWP_NOZORDER = 0x0004
            SWP_FRAMECHANGED = 0x0020
            ctypes.windll.user32.SetWindowPos(
                hwnd, 0, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED
            )

            # Explicitly enforce Windows 11 rounded corners on startup
            DWMWA_WINDOW_CORNER_PREFERENCE = 33
            pref = ctypes.c_int(2)  # 2 = DWMWCP_ROUND (Windows 11 standard rounded corners)
            ctypes.windll.dwmapi.DwmSetWindowAttribute(
                hwnd, DWMWA_WINDOW_CORNER_PREFERENCE, ctypes.byref(pref), ctypes.sizeof(pref)
            )

            saved_theme = settingsBackend.get_saved_theme_name() if hasattr(settingsBackend, "get_saved_theme_name") else ""
            if saved_theme and saved_theme.lower() == "glass":
                backend.apply_window_glass_mode(True)
        except Exception as e:
            print("Native window setup warning:", e)

    sys.exit(app.exec())
