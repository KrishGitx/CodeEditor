"""
AIBackend.py - Asynchronous & Synchronous AI engine for QML AI Workspace & Smart Install
Uses CustomApi.py (Playwright ChatGPT client) with intelligent local developer fallback.
"""

import sys
import os
import tempfile
import threading
import time
import re
from typing import Optional, Callable
from PySide6.QtCore import QObject, Signal, Slot, Property, QUrl
from PySide6.QtGui import QGuiApplication

_SUPPORTED_IMAGE_EXTS = (".png", ".jpg", ".jpeg", ".webp", ".gif", ".bmp")


def _is_ai_debug_enabled() -> bool:
    return (os.environ.get("POD_AI_DEBUG") or os.environ.get("DGX_AI_DEBUG", "")).strip().lower() in ("1", "true", "yes", "on")

# Reconfigure Windows stdout/stderr to UTF-8 to prevent 'charmap' crashes on Unicode emojis (e.g. 😎, 🔥)
if sys.platform == "win32":
    try:
        if hasattr(sys.stdout, "reconfigure"):
            sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        if hasattr(sys.stderr, "reconfigure"):
            sys.stderr.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass


def _safe_print(*args, **kwargs):
    try:
        print(*args, **kwargs)
    except Exception:
        try:
            safe_args = [str(a).encode("ascii", errors="replace").decode("ascii") for a in args]
            print(*safe_args, **kwargs)
        except Exception:
            pass

# Attempt to import CustomApi
try:
    from CustomApi import ChatGPTClient
    custom_api_available = True
except Exception as import_err:
    print("[AIBackend] CustomApi import notice:", import_err)
    custom_api_available = False


def clean_ai_text(text):
    if not text:
        return ""
    return re.sub(r'^\s*Chat\s*GPT\s*said:?\s*', '', text, flags=re.IGNORECASE)


class AIWorkerThread(threading.Thread):
    def __init__(self, prompt, callback_chunk, callback_done, callback_error, image_paths=None):
        super().__init__(daemon=True)
        self.prompt = prompt
        self.image_paths = [p for p in (image_paths or []) if p and os.path.isfile(p)]
        self.callback_chunk = callback_chunk
        self.callback_done = callback_done
        self.callback_error = callback_error
        self.cancelled = False
        self._cancel_event = threading.Event()

    def cancel(self):
        self.cancelled = True
        self._cancel_event.set()

    def run(self):
        try:
            # 1. Custom mock resolver hook (For test environments)
            if AIBackend._custom_resolver and callable(AIBackend._custom_resolver):
                try:
                    res = AIBackend._custom_resolver(self.prompt)
                    if self.cancelled:
                        return
                    if res:
                        self.callback_done(clean_ai_text(str(res)))
                        return
                    else:
                        raise RuntimeError("AI provider returned empty response.")
                except Exception as mock_err:
                    if not self.cancelled:
                        self.callback_error(f"AI mock provider error: {mock_err}")
                        return

            # 2. Live CustomApi.py ChatGPT client (Production path)
            if custom_api_available:
                response = None
                try:
                    client = ChatGPTClient(headless=True)
                    response = client.ask(
                        self.prompt,
                        chunk_callback=lambda c: self.callback_chunk(c) if not self.cancelled else None,
                        cancel_event=self._cancel_event,
                        image_paths=self.image_paths or None,
                    )
                except Exception as api_err:
                    _safe_print(f"[AIBackend] CustomApi query error: {api_err}")
                    if not self.cancelled:
                        self.callback_error(f"ChatGPT service error: {api_err}")
                        return

                if response and not self.cancelled:
                    try:
                        self.callback_done(clean_ai_text(response))
                    except Exception as done_err:
                        _safe_print(f"[AIBackend] Callback done error: {done_err}")
                    return
                elif not response and not self.cancelled:
                    self.callback_error("No response returned from ChatGPT service.")
                    return

            if self.cancelled:
                return

            # 3. Developer Offline Mock Engine (ONLY behind explicit developer flag DGX_DEV_MOCK_AI=1)
            if (os.environ.get("POD_DEV_MOCK_AI") or os.environ.get("DGX_DEV_MOCK_AI")) == "1":
                mock_response = (
                    "### POD Dev Mock Assistant\n\n"
                    "Developer mock mode is active (`POD_DEV_MOCK_AI=1`).\n\n"
                    "```text\n"
                    f"# Query received:\n{self.prompt[:160]}\n"
                    "```"
                )
                words = re.split(r'(\s+)', mock_response)
                accumulated = ""
                for word in words:
                    if self.cancelled:
                        return
                    accumulated += word
                    self.callback_chunk(word)
                    time.sleep(0.01)
                self.callback_done(accumulated)
                return

            # If CustomApi is unavailable and no dev mock flag is set, return a clear error
            if not self.cancelled:
                self.callback_error(
                    "ChatGPT AI assistant service is currently unavailable. "
                    "Please verify network connection and ChatGPT authentication."
                )

        except Exception as e:
            if not self.cancelled:
                self.callback_error(str(e))


class AIBackend(QObject):
    messageReceived = Signal(str, str, str)  # msg_id, role, content
    chunkReceived = Signal(str, str)        # msg_id, chunk
    statusChanged = Signal(str)             # 'idle', 'thinking', 'streaming', 'error'
    errorOccurred = Signal(str)
    userImagesAttached = Signal(str, list)  # msg_id, list of file:/// URLs

    _instance: Optional["AIBackend"] = None
    _custom_resolver: Optional[Callable[[str], str]] = None

    @classmethod
    def get_instance(cls) -> "AIBackend":
        if cls._instance is None:
            cls._instance = AIBackend()
        return cls._instance

    @classmethod
    def set_ai_provider(cls, provider_fn: Optional[Callable[[str], str]]):
        cls._custom_resolver = provider_fn

    def __init__(self):
        super().__init__()
        AIBackend._instance = self
        self.active_worker = None
        self.current_msg_id = 0

    @Property(bool, constant=True)
    def aiDebugEnabled(self) -> bool:
        return _is_ai_debug_enabled()

    @property
    def is_connected(self) -> bool:
        if AIBackend._custom_resolver is not None:
            return True
        if custom_api_available:
            try:
                client = getattr(ChatGPTClient, "_instance", None)
                return getattr(client, "is_connected", False) if client is not None else False
            except Exception:
                return False
        return False

    def ask(self, prompt: str) -> str:
        """
        Synchronously queries the centralized CustomApi / ChatGPT pipeline.
        Used by Smart Install and backend subsystems.
        """
        if not prompt or not prompt.strip():
            raise ValueError("Prompt cannot be empty.")

        # 1. Custom mock resolver hook (For test environments)
        if AIBackend._custom_resolver and callable(AIBackend._custom_resolver):
            print("[SmartInstall] CustomApi request sent")
            try:
                res = AIBackend._custom_resolver(prompt)
                if not res or not str(res).strip():
                    raise RuntimeError("Empty response returned from AI service.")
                print("[SmartInstall] CustomApi response received")
                return clean_ai_text(str(res).strip())
            except Exception as ex:
                print(f"[SmartInstall] CustomApi request failed: {ex}")
                raise

        # 2. Live CustomApi.py ChatGPTClient (Production path)
        if custom_api_available:
            print("[SmartInstall] CustomApi request sent")
            try:
                client = ChatGPTClient(headless=True)
                response = client.ask(prompt)
                if not response or not str(response).strip():
                    raise RuntimeError("No response returned from ChatGPT service.")
                print("[SmartInstall] CustomApi response received")
                return clean_ai_text(response)
            except Exception as ex:
                print(f"[SmartInstall] CustomApi request failed: {ex}")
                raise

        # 3. CustomApi unavailable (e.g. missing Playwright)
        err_msg = "CustomApi dependency unavailable (Playwright not installed or failed to import)."
        print(f"[SmartInstall] CustomApi request failed: {err_msg}")
        raise RuntimeError(err_msg)

    @Slot(result=bool)
    def clipboard_has_image(self) -> bool:
        try:
            cb = QGuiApplication.clipboard()
            if cb is None:
                return False
            md = cb.mimeData()
            if md is None:
                return False
            if md.hasImage():
                return True
            if md.hasUrls():
                for u in md.urls():
                    if u.isLocalFile() and u.toLocalFile().lower().endswith(_SUPPORTED_IMAGE_EXTS):
                        return True
        except Exception:
            pass
        return False

    @Slot(result=list)
    def paste_clipboard_images(self) -> list:
        """Saves clipboard image to a temp PNG or collects local image URLs."""
        paths = []
        try:
            cb = QGuiApplication.clipboard()
            if cb is None:
                return paths
            md = cb.mimeData()
            if md is None:
                return paths
            if md.hasUrls():
                for u in md.urls():
                    if u.isLocalFile():
                        lp = u.toLocalFile()
                        if os.path.isfile(lp) and lp.lower().endswith(_SUPPORTED_IMAGE_EXTS):
                            paths.append(lp)
                if paths:
                    return paths
            if md.hasImage():
                img = cb.image()
                if img is not None and not img.isNull():
                    out_dir = os.path.join(tempfile.gettempdir(), "pod_ai_images")
                    os.makedirs(out_dir, exist_ok=True)
                    out_path = os.path.join(out_dir, f"paste_{int(time.time() * 1000)}.png")
                    if img.save(out_path, "PNG"):
                        paths.append(out_path)
        except Exception as e:
            _safe_print(f"[AIBackend] Clipboard image paste error: {e}")
        return paths

    @Slot(str, result=str)
    def normalize_image_url(self, raw_url: str) -> str:
        """Converts a file:// URL or local path to a verified local image path, or ''."""
        raw = str(raw_url or "").strip()
        if not raw:
            return ""
        path = raw
        if raw.startswith("file://"):
            path = QUrl(raw).toLocalFile()
        if path and os.path.isfile(path) and path.lower().endswith(_SUPPORTED_IMAGE_EXTS):
            return os.path.normpath(path)
        return ""

    @Slot(str, result=str)
    def path_to_file_url(self, local_path: str) -> str:
        if not local_path:
            return ""
        return QUrl.fromLocalFile(local_path).toString()

    @Slot(str)
    @Slot(str, str)
    @Slot(str, str, list)
    def send_message(self, prompt, internal_instruction="", image_paths=None):
        valid_images = [
            p for p in (image_paths or [])
            if isinstance(p, str) and p and os.path.isfile(p)
        ]
        if (not prompt or not prompt.strip()) and not valid_images:
            return

        if self.active_worker and self.active_worker.is_alive():
            try:
                self.active_worker.cancel()
            except Exception:
                pass

        self.current_msg_id += 1
        msg_id_str = f"msg_{self.current_msg_id}"

        display_prompt = (prompt or "").strip()
        worker_prompt = (prompt or "").strip()

        # If internal_instruction was explicitly passed (e.g. from custom prompt), prepend it
        if internal_instruction and internal_instruction.strip():
            worker_prompt = f"{internal_instruction.strip()}\n\n{display_prompt}"

        # In the chat UI, show only the code selection if prompt is an automated selection bug fix prompt
        if ("Here is the code to fix:" in display_prompt or
            "Fix the bug in the following code." in display_prompt or
            "Review the provided code selection and fix any bugs that exist." in display_prompt):
            code_match = re.search(r'(```[\s\S]*?```)', display_prompt)
            if code_match:
                display_prompt = code_match.group(1).strip()

        # Stage 2 Diagnostic: Exact final prompt sent to AI
        if _is_ai_debug_enabled():
            p_first20 = worker_prompt[:20] if worker_prompt else ""
            p_last20 = worker_prompt[-20:] if len(worker_prompt or "") > 20 else worker_prompt or ""
            _safe_print("[AI_DIAGNOSTIC_STAGE_2] === EXACT FINAL PROMPT SENT TO AI ===")
            _safe_print(f"[AI_DIAGNOSTIC_STAGE_2] Length: {len(worker_prompt or '')}")
            _safe_print(f"[AI_DIAGNOSTIC_STAGE_2] First 20 chars: {repr(p_first20)}")
            _safe_print(f"[AI_DIAGNOSTIC_STAGE_2] Last 20 chars: {repr(p_last20)}")
            _safe_print(f"[AI_DIAGNOSTIC_STAGE_2] Full prompt (with whitespace visible): {repr(worker_prompt or '')}")

        # Emit user message for UI display - ONLY user visible prompt, NEVER internal instruction
        user_msg_id = f"user_{self.current_msg_id}"
        self.messageReceived.emit(user_msg_id, "user", display_prompt)
        if valid_images:
            self.userImagesAttached.emit(
                user_msg_id,
                [QUrl.fromLocalFile(p).toString() for p in valid_images],
            )
        self.statusChanged.emit("thinking")

        def on_chunk(chunk):
            self.statusChanged.emit("streaming")
            self.chunkReceived.emit(msg_id_str, chunk)

        def on_done(full_text):
            # Stage 3 Diagnostic: Complete raw AI response before parsing
            if _is_ai_debug_enabled():
                r_first20 = (full_text or "")[:20]
                r_last20 = (full_text or "")[-20:] if len(full_text or "") > 20 else (full_text or "")
                _safe_print("[AI_DIAGNOSTIC_STAGE_3] === COMPLETE RAW AI RESPONSE BEFORE PARSING ===")
                _safe_print(f"[AI_DIAGNOSTIC_STAGE_3] Length: {len(full_text or '')}")
                _safe_print(f"[AI_DIAGNOSTIC_STAGE_3] First 20 chars: {repr(r_first20)}")
                _safe_print(f"[AI_DIAGNOSTIC_STAGE_3] Last 20 chars: {repr(r_last20)}")
                _safe_print(f"[AI_DIAGNOSTIC_STAGE_3] Full raw response (with whitespace visible): {repr(full_text or '')}")

            cleaned = clean_ai_text(full_text)
            if cleaned and cleaned.strip():
                self.messageReceived.emit(msg_id_str, "assistant", cleaned)
                self.statusChanged.emit("idle")
            else:
                self.errorOccurred.emit("No response received from assistant.")
                self.statusChanged.emit("error")

        def on_error(err_msg):
            self.errorOccurred.emit(err_msg)
            self.statusChanged.emit("error")

        self.active_worker = AIWorkerThread(worker_prompt, on_chunk, on_done, on_error, image_paths=valid_images)
        self.active_worker.start()

    @Slot()
    def cancel(self):
        if self.active_worker:
            self.active_worker.cancel()
            self.statusChanged.emit("idle")

    @Slot()
    def clear_chat(self):
        self.cancel()
        if custom_api_available:
            try:
                inst = getattr(ChatGPTClient, "_instance", None)
                if inst is not None:
                    inst.reset(wait=False)
            except Exception as e:
                print(f"[AIBackend] Clear chat client reset notice: {e}")
        self.statusChanged.emit("idle")

    @Slot()
    def new_chat(self):
        self.clear_chat()

    @Slot()
    def prewarm(self):
        """Proactively warms the ChatGPT client in the background after IDE startup."""
        if AIBackend._custom_resolver is not None or not custom_api_available:
            return
        try:
            ChatGPTClient(headless=True)
        except Exception:
            pass

    @Slot()
    def shutdown(self):
        """Cleanly closes any initialized Playwright browser/session on app exit."""
        self.cancel()
        if custom_api_available:
            try:
                inst = getattr(ChatGPTClient, "_instance", None)
                if inst is not None:
                    inst.close()
            except Exception:
                pass
