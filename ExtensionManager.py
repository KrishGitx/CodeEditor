"""[]

ExtensionManager.py - Modular Extension Architecture for POD Studio

Manages extension discovery, manifest loading, local installation, permissions inspection,

contributed features (commands, runners, formatters, file icons, radial actions, tool dependencies),

lifecycle activation, and Smart Install system for developer tools.

"""



import os

import sys

import time

import json

import shutil

import zipfile

import subprocess

import threading

import glob

import re

import platform

import importlib.util

import datetime

import urllib.request

import urllib.error

import hashlib

import inspect

from typing import Dict, List, Optional, Any, Callable, Tuple

from PySide6.QtCore import QObject, Signal, Slot, Property, QUrl, Qt, QCoreApplication, QThread

from PySide6.QtGui import QGuiApplication, QKeySequence

from ExtensionSDK import PODExtensionContext, DGXExtensionContext, _active_contexts
from ToolResolver import (
    get_current_os,
    _sanitize_secrets,
    _log_si,
    resolve_python_tool,
    resolve_dotnet_global_tool,
    refresh_system_path,
    locate_executable,
)
from SmartInstallEngine import (
    SmartInstallMixin,
    collect_runtime_environment_info,
    get_official_manual_fallback,
    make_command_non_interactive,
    set_test_installer_in_progress,
    is_installer_in_progress,
    wait_for_installer_lock,
    set_test_portable_download_hook,
    get_managed_tools_dir,
    install_portable_runtime,
)











# PODExtensionContext imported from ExtensionSDK with full UI, Audio, Settings, and Particle capabilities





class Extension:

    def __init__(self, manifest: dict, path: str, user_dir: str = "", custom_path: str = ""):

        self.manifest: dict = manifest

        self.id: str = manifest.get("id", manifest.get("name", "unknown"))

        self.name: str = manifest.get("name", self.id)

        self.displayName: str = manifest.get("displayName", self.name)

        self.version: str = manifest.get("version", "1.0.0")

        self.description: str = manifest.get("description", "")

        self.author: str = manifest.get("author", manifest.get("publisher", "POD Community"))

        self.publisher: str = manifest.get("publisher", self.author)

        self.main: str = manifest.get("main", "")

        self.icon: str = manifest.get("icon", "")

        self.permissions: List[str] = manifest.get("permissions", [])

        self.activationEvents: List[str] = manifest.get("activationEvents", ["*"])

        self.contributes: dict = manifest.get("contributes", {})



        # Language / Extension Mappings
        raw_langs = manifest.get("languages", self.contributes.get("languages", []))
        self.languages: List[str] = []
        for l in raw_langs:
            if isinstance(l, str):
                self.languages.append(l.lower())
            elif isinstance(l, dict) and "id" in l:
                self.languages.append(str(l["id"]).lower())

        raw_exts = manifest.get("extensions", self.contributes.get("extensions", []))
        self.extensions: List[str] = []
        for e in raw_exts:
            if isinstance(e, str):
                self.extensions.append(e.lower() if e.startswith(".") else f".{e.lower()}")
            elif isinstance(e, dict) and "extensions" in e:
                for sub_e in e.get("extensions", []):
                    if isinstance(sub_e, str):
                        self.extensions.append(sub_e.lower() if sub_e.startswith(".") else f".{sub_e.lower()}")



        # Formatter & LSP declarations

        self.formatter: Optional[dict] = manifest.get("formatter")
        self.diagnostics: Optional[dict] = manifest.get("diagnostics")

        if not self.formatter and "formatters" in self.contributes and self.contributes["formatters"]:

            self.formatter = self.contributes["formatters"][0]



        self.lsp: Optional[dict] = manifest.get("lsp")



        self.path: str = path

        self.user_dir: str = user_dir

        self.custom_path: str = custom_path

        self.enabled: bool = True

        self.activated: bool = False

        self.module_instance: Any = None
        self._fmt_status_cache: Optional[dict] = None
        self._fmt_status_ts: float = 0.0



    def matches_language(self, lang_id: str, file_path: str = "") -> bool:

        if not self.enabled:

            return False

        clean_lang = (lang_id or "").lower().strip()

        lang_aliases = {

            "py": "python", "pyw": "python",

            "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "javascriptreact",

            "ts": "typescript", "tsx": "typescriptreact",

            "c++": "cpp", "cxx": "cpp", "cc": "cpp",

            "cs": "csharp",

            "rs": "rust",

            "golang": "go",

            "htm": "html",

            "yml": "yaml"

        }

        clean_lang = lang_aliases.get(clean_lang, clean_lang)

        if clean_lang and clean_lang in self.languages:

            return True

        if file_path:

            ext = os.path.splitext(file_path)[1].lower()

            if ext and ext in self.extensions:

                return True

        return False



    def supports_language_for_formatting(self, lang_id: str, file_path: str = "") -> bool:

        """

        Strictly verifies whether this extension's formatter provider explicitly supports

        the given language or file extension. Never allows cross-language fallbacks.

        """

        if not self.enabled or not self.formatter:

            return False

        clean_lang = (lang_id or "").lower().strip()

        ext = os.path.splitext(file_path)[1].lower() if file_path else ""



        lang_aliases = {

            "py": "python", "pyw": "python",

            "js": "javascript", "mjs": "javascript", "cjs": "javascript", "jsx": "javascriptreact",

            "ts": "typescript", "tsx": "typescriptreact",

            "c++": "cpp", "cxx": "cpp", "cc": "cpp",

            "cs": "csharp",

            "rs": "rust",

            "golang": "go",

            "htm": "html",

            "yml": "yaml"

        }

        clean_lang = lang_aliases.get(clean_lang, clean_lang)



        fmt_spec = self.formatter if isinstance(self.formatter, dict) else {}

        supported_langs = [l.lower() for l in fmt_spec.get("supportedLanguages", [])]



        if supported_langs:

            if clean_lang and clean_lang in supported_langs:

                return True

            ext_to_lang = {

                ".c": "c", ".h": "c",

                ".cpp": "cpp", ".cc": "cpp", ".cxx": "cpp", ".hpp": "cpp", ".cu": "cuda",

                ".py": "python", ".pyw": "python",

                ".js": "javascript", ".mjs": "javascript", ".cjs": "javascript", ".jsx": "javascriptreact",

                ".ts": "typescript", ".tsx": "typescriptreact",

                ".html": "html", ".htm": "html",

                ".css": "css", ".scss": "scss", ".less": "less",

                ".json": "json", ".yaml": "yaml", ".yml": "yaml",

                ".rs": "rust",

                ".go": "go",

                ".qml": "qml",

                ".cs": "csharp",

                ".java": "java",

                ".sql": "sql"

            }

            mapped_lang = ext_to_lang.get(ext, "")

            if mapped_lang and mapped_lang in supported_langs:

                return True

            return False



        # Fallback to extension language definitions ONLY if explicit formatter spec omitted

        if clean_lang and clean_lang in self.languages:

            return True

        if ext and ext in self.extensions:

            return True

        return False



    def get_executable_path(self) -> Optional[str]:

        if not self.formatter:

            return None

        fmt = self.formatter

        fmt_type = fmt.get("type", "cli") if isinstance(fmt, dict) else "cli"

        if fmt_type == "json":

            return "Built-in (Python Standard Library)"

        if fmt_type == "python":

            priority = (fmt.get("priority", []) if isinstance(fmt, dict) else []) or self.manifest.get("tools", []) or ["autopep8", "black", "ruff"]

            for tool_mod in priority:

                try:

                    if importlib.util.find_spec(tool_mod) is not None:

                        if tool_mod == "autopep8":

                            import autopep8

                            return getattr(autopep8, "__file__", "Python autopep8 module")

                        return f"Python {tool_mod} module"

                except Exception:

                    pass

            for t in priority:

                p = locate_executable(t, self.custom_path)

                if p:

                    return p

            return None



        cmd = (fmt.get("command") if isinstance(fmt, dict) else fmt) or (fmt.get("executable") if isinstance(fmt, dict) else "") or ""

        return locate_executable(cmd, self.custom_path)



    def invalidate_formatter_cache(self):
        self._fmt_status_cache = None
        self._fmt_status_ts = 0.0

    def check_formatter_status(self, force_refresh: bool = False) -> dict:
        if (
            not force_refresh
            and self._fmt_status_cache is not None
            and (time.monotonic() - self._fmt_status_ts) < 15.0
        ):
            return dict(self._fmt_status_cache)
        res = self._check_formatter_status_uncached()
        self._fmt_status_cache = dict(res)
        self._fmt_status_ts = time.monotonic()
        return res

    def _check_formatter_status_uncached(self) -> dict:

        if not self.formatter:

            return {

                "hasFormatter": False,

                "provider": "",

                "type": "",

                "executable": "",

                "isInstalled": False,

                "detectedPath": "",

                "installCommand": "",

                "installInstructions": "",

                "docsUrl": "",

                "currentOs": get_current_os()

            }



        fmt = self.formatter

        if isinstance(fmt, str):

            fmt_type = "cli"

            provider = fmt

            executable = fmt

            install_guide = {}

        elif isinstance(fmt, dict):

            fmt_type = fmt.get("type", "cli")

            provider = fmt.get("provider", "")

            executable = fmt.get("executable") or fmt.get("command") or provider

            install_guide = fmt.get("installGuide", {})

        else:

            fmt_type = "cli"

            provider = ""

            executable = ""

            install_guide = {}

        cur_os = get_current_os()



        is_installed = False

        detected_path = ""



        if fmt_type == "json":

            is_installed = True

            detected_path = "Built-in (Python Standard Library)"

        elif fmt_type == "python":

            priority = (fmt.get("priority", []) if isinstance(fmt, dict) else []) or self.manifest.get("tools", []) or ["autopep8", "black", "ruff"]

            for tool_mod in priority:
                try:
                    spec = importlib.util.find_spec(tool_mod)
                    if spec is not None:
                        is_installed = True
                        if tool_mod == "autopep8":
                            detected_path = spec.origin or "Python autopep8 module"
                        else:
                            detected_path = f"Python {tool_mod} module"
                        break
                except Exception:
                    pass

            if not is_installed:

                for t in priority:

                    p = locate_executable(t, self.custom_path)

                    if p:

                        is_installed = True

                        detected_path = p

                        break

        elif fmt_type == "cli":

            p = self.get_executable_path()

            if p:

                is_installed = True

                detected_path = p



        install_cmd = install_guide.get("lightweight", "") or install_guide.get(cur_os, "") or install_guide.get("all", "")

        install_inst = install_guide.get("instructions", "")

        docs_url = install_guide.get("docsUrl", "")

        has_lightweight = bool(install_guide.get("lightweight") or install_cmd or (isinstance(fmt, dict) and fmt.get("hasLightweightInstaller")))



        return {

            "hasFormatter": True,

            "provider": provider,

            "type": fmt_type,

            "executable": executable,

            "isInstalled": is_installed,

            "detectedPath": detected_path,

            "installCommand": install_cmd,

            "installInstructions": install_inst,

            "docsUrl": docs_url,

            "currentOs": cur_os,

            "hasLightweightInstaller": has_lightweight

        }



    def _resolve_icon_url(self) -> str:
        ic = str(self.icon or "").strip()
        if not ic:
            return ""
        if ic.startswith(("http://", "https://", "file://", "qrc:/")):
            return ic
        if "/" in ic or "\\" in ic or "." in ic:
            candidate = os.path.normpath(os.path.join(self.path, ic))
            if os.path.isfile(candidate):
                return QUrl.fromLocalFile(candidate).toString()
        return ""

    def to_dict(self) -> dict:
        now_t = time.time()
        cache = getattr(self, "_fmt_status_cache", None)
        if cache and cache[0] == self.custom_path and (now_t - cache[1]) < 30.0:
            fmt_status = cache[2]
        else:
            fmt_status = self.check_formatter_status()
            self._fmt_status_cache = (self.custom_path, now_t, fmt_status)

        is_user = bool(self.user_dir and os.path.normpath(self.path).startswith(os.path.normpath(self.user_dir)))

        return {

            "id": self.id,

            "name": self.name,

            "displayName": self.displayName,

            "version": self.version,

            "description": self.description,

            "shortDescription": (self.description.split("\n", 1)[0].strip() if self.description else ""),

            "author": self.author,

            "publisher": self.publisher,

            "main": self.main,

            "icon": self.icon,

            "iconUrl": self._resolve_icon_url(),

            "permissions": self.permissions,

            "activationEvents": self.activationEvents,

            "contributes": self.contributes,

            "languages": self.languages,

            "extensions": self.extensions,

            "path": self.path,

            "location": self.path,

            "enabled": self.enabled,

            "activated": self.activated,

            "isBuiltIn": not is_user,

            "isUserInstalled": is_user,

            "hasFormatter": fmt_status["hasFormatter"],

            "formatter": fmt_status["provider"],

            "formatterProvider": fmt_status["provider"],

            "executable": fmt_status["executable"],

            "formatterDependency": fmt_status["executable"],

            "formatterInstalled": fmt_status["isInstalled"],

            "formatterDetectedPath": fmt_status["detectedPath"],

            "installCommand": fmt_status["installCommand"],

            "installInstructions": fmt_status["installInstructions"],

            "docsUrl": fmt_status["docsUrl"],

            "currentOs": fmt_status["currentOs"],

            "hasLightweightInstaller": fmt_status.get("hasLightweightInstaller", True)

        }







# =============================================================================

# SMART AI ENGINE & RECOVERY ARCHITECTURE INTEGRATION

# =============================================================================

from smart_engine import (

    SmartEngine,

    RecoverySession,

    SmartAction,

    CommandRecord,

    SmartSafetyGuard,

    ActionRegistry,

    SMART_AI_SYSTEM_PROMPT,

    build_smart_prompt,

    parse_smart_response,

    validate_ai_plan_response

)





class ExtensionManager(SmartInstallMixin, QObject):

    extensionsChanged = Signal()
    installedExtensionsReady = Signal(list)

    extensionInstalled = Signal(str)  # extension_id

    extensionUninstalled = Signal(str)  # extension_id

    updateCheckCompleted = Signal(dict)

    formatterInstallProgress = Signal(str, str, str)  # extension_id, status, message

    smartInstallAnalysisStarted = Signal(str)  # tool_name / operation

    smartInstallResolved = Signal("QVariantMap")  # resolved proposal

    smartInstallAnalysisFailed = Signal(str, str)  # tool_name, reason

    smartInstallProgress = Signal(str, str, str)  # tool_name, status ("installing"|"success"|"failed"), message

    smartInstallCompleted = Signal(str, bool, str, str)  # tool_name, success, message, retry_action

    smartInstallPostInstallVerified = Signal(str, str, str, str, str, str)  # tool_name, status ("success"|"fix_available"|"manual_installation_required"|"failed"), message, retry_action, file_path, lang_id

    smartInstallFixProposed = Signal(str, str, str, str, str, str, int)  # tool_name, fix_command, fix_explanation, retry_action, file_path, verify_command, fix_attempt_count

    originalOperationRetried = Signal(str, bool, str)  # tool_name, success, error_message

    smartFixAvailable = Signal("QVariantMap")  # structured Smart Fix proposal for background error recovery

    recoveryPlanUpdated = Signal("QVariantMap")  # structured session data, current batch, total steps, status

    recoveryCommandStarted = Signal(str, str, str)  # session_id, command_id, command

    recoveryCommandCompleted = Signal(str, str, int, str)  # session_id, command_id, exit_code, formatted_output

    recoverySessionEnded = Signal(str, bool, str)  # session_id, success, final_report

    extensionMessageEmitted = Signal(str, str, str)  # extension_id, message, level

    commandExecuted = Signal(str, str)  # command_id, result_message



    # Pure-Python Extension UI & Engine Signals

    floatingWidgetsChanged = Signal()

    customTabsChanged = Signal()

    activePopupChanged = Signal()

    customSettingsChanged = Signal()
    customShortcutsChanged = Signal()

    particleEmitRequested = Signal(str, int, int, int, int)  # type, x, y, count, duration

    widgetAnimationRequested = Signal(str, str, int, str)  # widget_id, props_json, duration, easing

    audioPlayRequested = Signal(str, float)  # source, volume
    _reqReloadExtensions = Signal()

    notificationRequested = Signal(str, str, str, str, str, list)  # ext_id, title, msg, icon, sound, actions

    # File & Folder Icon Themes Signal
    iconThemeChanged = Signal()

    # Open VSX / VS Code Extension Registry Signals
    openVsxSearchCompleted = Signal(list)
    openVsxInstallProgress = Signal(str, str, str)  # extId, status, message



    _custom_ai_resolver: Optional[Callable[[str], str]] = None



    @classmethod

    def set_ai_provider(cls, provider_fn: Optional[Callable[[str], str]]):

        cls._custom_ai_resolver = provider_fn

        try:

            from AIBackend import AIBackend

            AIBackend.set_ai_provider(provider_fn)

        except Exception:

            pass



    def __init__(self, base_dir: Optional[str] = None):

        super().__init__()

        self.base_dir = base_dir or os.path.dirname(os.path.abspath(__file__))

        self.built_in_dir = os.path.join(self.base_dir, "extensions")

        self._migrate_legacy_dgx_dir()

        self.user_extensions_dir = os.path.join(os.path.expanduser("~"), ".pod", "extensions")

        self.state_file = os.path.join(os.path.expanduser("~"), ".pod", "disabled_extensions.json")

        self.custom_paths_file = os.path.join(os.path.expanduser("~"), ".pod", "custom_formatter_paths.json")

        self.tool_runtimes_file = os.path.join(os.path.expanduser("~"), ".pod", "tool_runtimes.json")

        self.custom_runners_file = os.path.join(os.path.expanduser("~"), ".pod", "custom_runners.json")



        os.makedirs(self.built_in_dir, exist_ok=True)

        os.makedirs(self.user_extensions_dir, exist_ok=True)



        self._disabled_ids = self._load_disabled_state()

        self._custom_paths = self._load_custom_paths()

        self._tool_runtime_configs = self._load_tool_runtimes()

        self._custom_runners = self._load_custom_runners()



        # Pure-Python Extension UI Engine Registries

        self._floating_widgets: Dict[str, dict] = {}

        self._custom_tabs: Dict[str, dict] = {}

        self._active_popup: Optional[dict] = None

        self._custom_settings: Dict[str, dict] = {}

        self._custom_shortcuts: Dict[str, dict] = {}
        self._mouse_scroll_listeners: Dict[str, list] = {}
        self._mouse_click_listeners: Dict[str, list] = {}

        self._editor_change_listeners: Dict[str, List[Callable]] = {}

        self._editor_save_listeners: Dict[str, List[Callable]] = {}

        self._theme_listeners: Dict[str, List[Callable]] = {}

        self._active_audio_players = []
        self.audioPlayRequested.connect(self._play_audio_clip_on_main, Qt.QueuedConnection)
        self._reqReloadExtensions.connect(self.reload_extensions, Qt.QueuedConnection)
        self._tracked_subprocesses = set()
        self._tracked_subproc_lock = threading.Lock()

        self._diag_debounce_timer = None
        self._diag_lock = threading.Lock()
        self._diag_seq = 0
        self._active_diag_proc = None

        self._editor_context_provider: Optional[Callable] = None

        self.extension_settings_file = os.path.join(os.path.expanduser("~"), ".pod", "extension_settings.json")

        self._load_saved_custom_settings()
        self._ensure_sdk_installed()

        self._installing_formatters = set()
        self._loaded_manifests: Dict[str, Tuple[str, dict]] = {}

        self._installing_tools = set()

        self._extensions: Dict[str, Extension] = {}



        # Contributed registries

        self._contributed_commands: Dict[str, dict] = {}

        self._contributed_runners: Dict[str, dict] = {}

        self._contributed_file_icons: List[dict] = []

        self._contributed_icon_themes: Dict[str, dict] = {}
        self._icon_theme_config_file = os.path.join(os.path.expanduser("~"), ".pod", "icon_theme_config.json")
        self._active_icon_theme_id: str = "none"
        self._active_icon_cache: dict = {}

        self._contributed_radial_actions: List[dict] = []

        self._contributed_tool_dependencies: Dict[str, dict] = {}



        self.editor_backend = None

        self.ai_backend = None

        self.music_player = None

        self._formatter_manager = None

        self._attempted_fix_commands: Dict[str, List[str]] = {}

        self._active_run_ids: Dict[str, str] = {}

        self._recent_failure_fingerprints: Dict[str, float] = {}

        self._smart_engine = SmartEngine(extension_manager=self)

        self._recovery_sessions = self._smart_engine._sessions

        self._active_recovery_session_id: Optional[str] = None



        self.reload_extensions()



    def set_formatter_manager(self, formatter_manager) -> None:

        """Injects the FormatterManager instance into the extension manager."""

        self._formatter_manager = formatter_manager



    def _get_run_id(self, tool_name: str, fallback_prefix: str = "si") -> str:

        if not hasattr(self, "_active_run_ids") or not isinstance(self._active_run_ids, dict):

            self._active_run_ids = {}

        return self._active_run_ids.get(tool_name) or f"{fallback_prefix}_{tool_name}_{int(time.time()*1000)%1000000}"



    def _set_run_id(self, tool_name: str, run_id: str):

        if not hasattr(self, "_active_run_ids") or not isinstance(self._active_run_ids, dict):

            self._active_run_ids = {}

        self._active_run_ids[tool_name] = run_id



    @property

    def formatter_manager(self):

        """Returns the configured FormatterManager or attempts fallback via editor_backend."""

        if self._formatter_manager is not None:

            return self._formatter_manager

        if self.editor_backend is not None and hasattr(self.editor_backend, "formatter_manager"):

            return self.editor_backend.formatter_manager

        return None




    @staticmethod
    def _remap_legacy_id(val: str) -> str:
        if isinstance(val, str):
            if val.startswith("dgx."):
                return "pod." + val[4:]
            if val.startswith("dgx:"):
                return "pod:" + val[4:]
        return val

    @classmethod
    def _remap_legacy_json(cls, obj):
        if isinstance(obj, list):
            return [cls._remap_legacy_id(x) if isinstance(x, str) else cls._remap_legacy_json(x) for x in obj]
        if isinstance(obj, dict):
            return {
                (cls._remap_legacy_id(k) if isinstance(k, str) else k): cls._remap_legacy_json(v)
                for k, v in obj.items()
            }
        return obj

    def _migrate_legacy_dgx_dir(self):
        legacy_dir = os.path.join(os.path.expanduser("~"), ".dgx")
        target_dir = os.path.join(os.path.expanduser("~"), ".pod")
        if not os.path.isdir(legacy_dir) or os.path.exists(target_dir):
            return
        try:
            shutil.copytree(legacy_dir, target_dir)
            for fname in (
                "disabled_extensions.json",
                "extension_settings.json",
                "custom_formatter_paths.json",
                "tool_runtimes.json",
            ):
                fpath = os.path.join(target_dir, fname)
                if os.path.isfile(fpath):
                    try:
                        with open(fpath, "r", encoding="utf-8") as fh:
                            data = json.load(fh)
                        with open(fpath, "w", encoding="utf-8") as fh:
                            json.dump(self._remap_legacy_json(data), fh, indent=2)
                    except Exception as ex_f:
                        print(f"[ExtensionManager] Notice migrating {fname}: {ex_f}")
            old_pth = os.path.join(target_dir, "sdk", "dgx_studio_sdk.pth")
            new_pth = os.path.join(target_dir, "sdk", "pod_studio_sdk.pth")
            if os.path.isfile(old_pth) and not os.path.exists(new_pth):
                os.replace(old_pth, new_pth)
            print("[ExtensionManager] Migrated legacy ~/.dgx -> ~/.pod (original ~/.dgx kept intact).")
        except Exception as ex:
            print(f"[ExtensionManager] Notice migrating legacy ~/.dgx: {ex}")

    def _load_disabled_state(self) -> set:

        if os.path.isfile(self.state_file):

            try:

                with open(self.state_file, "r", encoding="utf-8") as f:

                    data = json.load(f)

                    if isinstance(data, list):

                        return set(data)

            except Exception as e:

                print(f"[ExtensionManager] Notice reading {self.state_file}: {e}")

        return set()



    def _save_disabled_state(self):

        try:

            with open(self.state_file, "w", encoding="utf-8") as f:

                json.dump(list(self._disabled_ids), f, indent=2)

        except Exception as e:

            print(f"[ExtensionManager] Notice saving {self.state_file}: {e}")



    def _load_custom_paths(self) -> dict:

        if os.path.isfile(self.custom_paths_file):

            try:

                with open(self.custom_paths_file, "r", encoding="utf-8") as f:

                    data = json.load(f)

                    if isinstance(data, dict):

                        return data

            except Exception as e:

                print(f"[ExtensionManager] Notice reading {self.custom_paths_file}: {e}")

        return {}



    def _save_custom_paths(self):

        try:

            with open(self.custom_paths_file, "w", encoding="utf-8") as f:

                json.dump(self._custom_paths, f, indent=2)

        except Exception as e:

            print(f"[ExtensionManager] Notice saving {self.custom_paths_file}: {e}")



    def _load_tool_runtimes(self) -> dict:

        if hasattr(self, "tool_runtimes_file") and os.path.isfile(self.tool_runtimes_file):

            try:

                with open(self.tool_runtimes_file, "r", encoding="utf-8") as f:

                    data = json.load(f)

                    if isinstance(data, dict):

                        return data

            except Exception as e:

                print(f"[ExtensionManager] Notice reading {self.tool_runtimes_file}: {e}")

        return {}



    def _save_tool_runtimes(self):

        if not hasattr(self, "tool_runtimes_file"):

            return

        try:

            with open(self.tool_runtimes_file, "w", encoding="utf-8") as f:

                json.dump(self._tool_runtime_configs, f, indent=2)

        except Exception as e:

            print(f"[ExtensionManager] Notice saving {self.tool_runtimes_file}: {e}")



    def _load_custom_runners(self) -> dict:

        if hasattr(self, "custom_runners_file") and os.path.isfile(self.custom_runners_file):

            try:

                with open(self.custom_runners_file, "r", encoding="utf-8") as f:

                    data = json.load(f)

                    if isinstance(data, dict):

                        return data

            except Exception as e:

                print(f"[ExtensionManager] Notice reading {self.custom_runners_file}: {e}")

        return {}



    def _save_custom_runners(self):

        if not hasattr(self, "custom_runners_file"):

            return

        try:

            with open(self.custom_runners_file, "w", encoding="utf-8") as f:

                json.dump(self._custom_runners, f, indent=2)

        except Exception as e:

            print(f"[ExtensionManager] Notice saving {self.custom_runners_file}: {e}")



    def get_tool_runtime_config(self, tool_name: str) -> Optional[Dict[str, Any]]:

        if not tool_name or not hasattr(self, "_tool_runtime_configs"):

            return None

        return self._tool_runtime_configs.get(tool_name) or self._tool_runtime_configs.get(tool_name.lower())



    def set_tool_runtime_config(self, tool_name: str, config: Dict[str, Any]):

        if not tool_name:

            return

        if not hasattr(self, "_tool_runtime_configs"):

            self._tool_runtime_configs = {}

        self._tool_runtime_configs[tool_name] = config

        self._tool_runtime_configs[tool_name.lower()] = config

        self._save_tool_runtimes()



    def get_java_runtime_config(self) -> Optional[Dict[str, Any]]:

        return self.get_tool_runtime_config("java") or self.get_tool_runtime_config("google-java-format")



    def set_java_runtime_config(self, config: Dict[str, Any]):

        self.set_tool_runtime_config("java", config)

        self.set_tool_runtime_config("google-java-format", config)



    def ensure_tool_runtime_compatibility(self, tool_name: str, language: str = "") -> Tuple[bool, str]:
        """Runtime compatibility is handled dynamically by Smart Install AI commands."""
        return True, "Compatible"



    @Slot()
    def reload_extensions(self):
        """Scans both built-in and user extension directories for manifests and registers contributions."""
        # Deactivate any active extensions before clearing so threads, timers, hooks, and listeners don't leak
        for ext_id, ext in list(self._extensions.items()):
            if getattr(ext, "activated", False) or ext_id in _active_contexts:
                try:
                    self.deactivate_extension(ext_id)
                except Exception as e:
                    print(f"[ExtensionManager] Notice deactivating '{ext_id}' during reload: {e}")

        self._extensions.clear()

        self._contributed_commands.clear()

        self._contributed_runners.clear()

        self._contributed_file_icons.clear()

        self._contributed_icon_themes.clear()

        self._contributed_radial_actions.clear()

        self._contributed_tool_dependencies.clear()
        self._loaded_manifests.clear()



        # 1. Load built-in extensions

        self._load_from_directory(self.built_in_dir, is_user=False)



        # 2. Load user-installed extensions

        self._load_from_directory(self.user_extensions_dir, is_user=True)



        # Apply disabled state and custom paths

        for ext_id, ext in self._extensions.items():

            ext.enabled = (ext_id not in self._disabled_ids)

            ext.custom_path = self._custom_paths.get(ext_id, "")



            if ext.enabled:

                self._register_declarative_contributes(ext)

                if ext.main and not ext.activated:

                    self.activate_extension(ext.id)



        # 3. Merge dynamically registered custom runners (e.g. from Smart Install)

        if hasattr(self, "_custom_runners"):

            for r_ext, r_spec in self._custom_runners.items():

                self._contributed_runners[r_ext] = r_spec



        self._load_active_icon_theme()

        print(f"[ExtensionManager] Loaded {len(self._extensions)} extensions: {list(self._extensions.keys())}")

        self.refresh_marketplace_catalog()

        self.extensionsChanged.emit()



    def _load_from_directory(self, root_dir: str, is_user: bool):

        if not os.path.isdir(root_dir):

            return

        for item in os.listdir(root_dir):

            ext_path = os.path.join(root_dir, item)

            manifest_file = os.path.join(ext_path, "extension.json")

            if os.path.isfile(manifest_file):

                try:

                    with open(manifest_file, "r", encoding="utf-8") as f:

                        manifest = json.load(f)

                    ext_id = manifest.get("id", manifest.get("name", item))

                    if ext_id:
                        # Filter out Node.js-only VS Code extensions that lack declarative Studio support
                        if manifest.get("is_vscode_extension"):
                            contribs = manifest.get("contributes", {})
                            has_supported = bool(
                                contribs.get("themes") or 
                                contribs.get("grammars") or 
                                contribs.get("languages") or 
                                contribs.get("iconThemes") or 
                                contribs.get("fileIconThemes") or 
                                contribs.get("snippets") or 
                                contribs.get("formatters")
                            )
                            if not has_supported:
                                print(f"[ExtensionManager] Skipping Node.js extension '{ext_id}' from loading (requires VS Code Node.js extension host).")
                                continue

                        if is_user and ext_id in self._extensions:
                            existing_ver = str(getattr(self._extensions[ext_id], "version", "0.0.0"))
                            new_ver = str(manifest.get("version", "0.0.0"))
                            try:
                                from packaging.version import Version
                                if Version(new_ver) < Version(existing_ver):
                                    continue
                            except Exception:
                                pass

                        custom_p = self._custom_paths.get(ext_id, "")
                        self._loaded_manifests[ext_id] = (item, manifest)
                        self._extensions[ext_id] = Extension(

                            manifest, ext_path,

                            self.user_extensions_dir if is_user else "",

                            custom_path=custom_p

                        )

                except Exception as e:

                    print(f"[ExtensionManager] Notice loading manifest at {manifest_file}: {e}")



    def _register_declarative_contributes(self, ext: Extension):

        contribs = ext.contributes

        if not contribs or not isinstance(contribs, dict):

            return



        # Commands

        for cmd in contribs.get("commands", []):

            if isinstance(cmd, dict) and "command" in cmd:

                cid = cmd["command"]

                self._contributed_commands[cid] = {

                    "command": cid,

                    "title": cmd.get("title", cid),

                    "category": cmd.get("category", ext.displayName),

                    "extension_id": ext.id,

                    "callback": None

                }



        # Runners

        for r in contribs.get("runners", []):

            if isinstance(r, dict) and "extension" in r:

                r_ext = r["extension"].lower().lstrip(".")

                self._contributed_runners[r_ext] = {

                    "extension": r_ext,

                    "command": r.get("command", ""),

                    "name": r.get("name", f"{ext.name} Runner"),

                    "extension_id": ext.id

                }



        # File Icons

        for fi in contribs.get("fileIcons", []):

            if isinstance(fi, dict):

                item = dict(fi)

                item["extension_id"] = ext.id

                self._contributed_file_icons.append(item)



        # Radial Actions

        for ra in contribs.get("radialActions", []):

            if isinstance(ra, dict):

                item = dict(ra)

                item["extension_id"] = ext.id

                self._contributed_radial_actions.append(item)



        # Tool Dependencies

        for td in contribs.get("toolDependencies", []):

            if isinstance(td, dict) and "name" in td:

                self._contributed_tool_dependencies[td["name"]] = {

                    "name": td["name"],

                    "executable": td.get("executable", td["name"]),

                    "installGuide": td.get("installGuide", {}),

                    "extension_id": ext.id

                }

        # Icon Themes (VS Code / Studio file & folder icon themes)
        if contribs.get("iconThemes") or contribs.get("fileIconThemes"):
            self._register_contributed_icon_themes(ext.path, contribs, ext.id)

    def _register_contributed_icon_themes(self, ext_path: str, contributes: dict, ext_id: str = ""):
        themes = contributes.get("iconThemes") or contributes.get("fileIconThemes") or []
        if not themes or not isinstance(themes, list):
            return
        for it in themes:
            if not isinstance(it, dict):
                continue
            theme_id = it.get("id", "")
            rel_path = it.get("path", "")
            label = it.get("label", ext_id or theme_id)
            if not theme_id or not rel_path:
                continue
            theme_file = os.path.normpath(os.path.join(ext_path, rel_path))
            if os.path.isfile(theme_file):
                self._contributed_icon_themes[theme_id] = {
                    "id": theme_id,
                    "label": label,
                    "path": theme_file,
                    "base_dir": os.path.dirname(theme_file),
                    "extension_id": ext_id
                }
                print(f"[ExtensionManager] Contributed icon theme '{theme_id}' ({label}) registered from {theme_file}")

    def _load_active_icon_theme(self):
        saved_id = None
        if os.path.exists(self._icon_theme_config_file):
            try:
                with open(self._icon_theme_config_file, "r", encoding="utf-8") as f:
                    cfg = json.load(f)
                    saved_id = cfg.get("activeThemeId")
            except Exception:
                pass

        if saved_id == "none":
            self._active_icon_theme_id = "none"
            self._active_icon_cache = {}
            return

        if saved_id and saved_id in self._contributed_icon_themes:
            target = saved_id
        elif self._contributed_icon_themes:
            target = next(iter(self._contributed_icon_themes.keys()))
        else:
            target = "none"

        self._load_icon_theme_by_id(target)

    def _sanitize_svg_path(self, path: str) -> str:
        if not path or not path.lower().endswith(".svg") or not os.path.exists(path):
            return path
        try:
            with open(path, "r", encoding="utf-8", errors="ignore") as f:
                content = f.read()
            if "display-p3" not in content:
                return path

            cache_dir = os.path.join(os.path.expanduser("~"), ".pod", "cache", "sanitized_icons")
            os.makedirs(cache_dir, exist_ok=True)
            import hashlib
            h = hashlib.sha256(path.encode("utf-8")).hexdigest()[:16]
            cached_path = os.path.join(cache_dir, f"{h}_{os.path.basename(path)}")
            if os.path.exists(cached_path) and os.path.getmtime(cached_path) >= os.path.getmtime(path):
                return cached_path

            def _conv_p3(m):
                try:
                    r = float(m.group(1))
                    g = float(m.group(2))
                    b = float(m.group(3))
                    a = float(m.group(4)) if m.group(4) else 1.0
                    cr = max(0, min(255, int(round(r * 255))))
                    cg = max(0, min(255, int(round(g * 255))))
                    cb = max(0, min(255, int(round(b * 255))))
                    if a < 1.0:
                        ca = max(0, min(255, int(round(a * 255))))
                        return f"#{cr:02x}{cg:02x}{cb:02x}{ca:02x}"
                    return f"#{cr:02x}{cg:02x}{cb:02x}"
                except Exception:
                    return m.group(0)

            sanitized = re.sub(
                r'color\(display-p3\s+([\d.]+)\s+([\d.]+)\s+([\d.]+)(?:\s*/\s*([\d.]+))?\)',
                _conv_p3,
                content
            )
            with open(cached_path, "w", encoding="utf-8") as f:
                f.write(sanitized)
            return cached_path
        except Exception as e:
            return path

    def _load_icon_theme_by_id(self, theme_id: str):
        if theme_id == "none" or theme_id not in self._contributed_icon_themes:
            self._active_icon_theme_id = "none"
            self._active_icon_cache = {}
            return
        theme_info = self._contributed_icon_themes[theme_id]
        theme_path = theme_info["path"]
        base_dir = theme_info["base_dir"]
        try:
            with open(theme_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            icon_defs = data.get("iconDefinitions", {})
            resolved_defs = {}
            for k, v in icon_defs.items():
                if isinstance(v, dict) and "iconPath" in v:
                    full_p = os.path.normpath(os.path.join(base_dir, v["iconPath"])).replace("\\", "/")
                    sanitized_p = self._sanitize_svg_path(full_p)
                    resolved_defs[k] = QUrl.fromLocalFile(sanitized_p).toString()

            self._active_icon_cache = {
                "id": theme_id,
                "icon_defs": resolved_defs,
                "file_names": {k.lower(): v for k, v in data.get("fileNames", {}).items()},
                "file_extensions": {k.lower().lstrip('.'): v for k, v in data.get("fileExtensions", {}).items()},
                "folder_names": {k.lower(): v for k, v in data.get("folderNames", {}).items()},
                "folder_names_expanded": {k.lower(): v for k, v in data.get("folderNamesExpanded", {}).items()},
                "file": data.get("file"),
                "folder": data.get("folder"),
                "folder_expanded": data.get("folderExpanded", data.get("folder")),
                "hides_explorer_arrows": data.get("hidesExplorerArrows", False)
            }
            self._active_icon_theme_id = theme_id
            print(f"[ExtensionManager] Loaded icon theme '{theme_id}' with {len(resolved_defs)} icons.")
        except Exception as e:
            print(f"[ExtensionManager] Error loading icon theme {theme_id}: {e}")
            self._active_icon_theme_id = "none"
            self._active_icon_cache = {}

    @Slot(result=str)
    def get_active_icon_theme(self) -> str:
        return self._active_icon_theme_id

    @Slot(str, result=bool)
    def set_active_icon_theme(self, theme_id: str) -> bool:
        if theme_id != "none" and theme_id not in self._contributed_icon_themes:
            return False
        self._load_icon_theme_by_id(theme_id)
        try:
            os.makedirs(os.path.dirname(self._icon_theme_config_file), exist_ok=True)
            with open(self._icon_theme_config_file, "w", encoding="utf-8") as f:
                json.dump({"activeThemeId": theme_id}, f, indent=2)
        except Exception as e:
            print(f"[ExtensionManager] Error saving icon theme config: {e}")
        self.iconThemeChanged.emit()
        return True

    @Slot(result=list)
    def get_available_icon_themes(self) -> list:
        themes = [{"id": "none", "label": "Minimalist (Built-in)", "extension_id": ""}]
        for tid, info in self._contributed_icon_themes.items():
            themes.append({
                "id": tid,
                "label": info.get("label", tid),
                "extension_id": info.get("extension_id", "")
            })
        return themes

    @Slot(str, result=str)
    def get_file_icon(self, file_name: str) -> str:
        if not self._active_icon_cache or self._active_icon_theme_id == "none":
            return ""
        if not file_name:
            return ""
        base = os.path.basename(file_name).lower()
        file_names = self._active_icon_cache.get("file_names", {})
        ext_map = self._active_icon_cache.get("file_extensions", {})
        icon_defs = self._active_icon_cache.get("icon_defs", {})

        # 1. Exact filename match (e.g. package.json, dockerfile)
        if base in file_names:
            def_id = file_names[base]
            if def_id in icon_defs:
                return icon_defs[def_id]

        # 2. Multi-dot extension (e.g. spec.ts, test.js)
        parts = base.split(".")
        if len(parts) > 2:
            compound_ext = ".".join(parts[1:])
            if compound_ext in ext_map and ext_map[compound_ext] in icon_defs:
                return icon_defs[ext_map[compound_ext]]

        # 3. Standard single extension
        if len(parts) > 1:
            ext = parts[-1]
            if ext in ext_map and ext_map[ext] in icon_defs:
                return icon_defs[ext_map[ext]]

        # 4. Default file icon
        def_file = self._active_icon_cache.get("file")
        if def_file and def_file in icon_defs:
            return icon_defs[def_file]

        return ""

    @Slot(str, bool, result=str)
    def get_folder_icon(self, folder_name: str, is_collapsed: bool) -> str:
        if not self._active_icon_cache or self._active_icon_theme_id == "none":
            return ""
        if not folder_name:
            return ""
        f_lower = os.path.basename(folder_name).lower().strip()
        folder_names = self._active_icon_cache.get("folder_names", {})
        folder_open_names = self._active_icon_cache.get("folder_names_expanded", {})
        icon_defs = self._active_icon_cache.get("icon_defs", {})

        if not is_collapsed:
            if f_lower in folder_open_names and folder_open_names[f_lower] in icon_defs:
                return icon_defs[folder_open_names[f_lower]]
            if f_lower in folder_names and folder_names[f_lower] in icon_defs:
                return icon_defs[folder_names[f_lower]]
            def_open = self._active_icon_cache.get("folder_expanded")
            if def_open and def_open in icon_defs:
                return icon_defs[def_open]
        else:
            if f_lower in folder_names and folder_names[f_lower] in icon_defs:
                return icon_defs[folder_names[f_lower]]
            def_folder = self._active_icon_cache.get("folder")
            if def_folder and def_folder in icon_defs:
                return icon_defs[def_folder]

        return ""

    def _ensure_sdk_installed(self):
        """Ensures ExtensionSDK is installed into active Python site-packages and ~/.pod/sdk when changed."""
        try:
            import site
            import shutil
            src_sdk = os.path.join(self.base_dir, "ExtensionSDK.py")
            if not os.path.isfile(src_sdk):
                return

            src_stat = os.stat(src_sdk)
            src_sig = (src_stat.st_size, int(src_stat.st_mtime))
            expected_pth = self.base_dir + "\n"

            sdk_dirs = [
                os.path.join(os.path.expanduser("~"), ".pod", "sdk")
            ]
            try:
                sdk_dirs.extend(site.getsitepackages())
            except Exception:
                pass
            try:
                sdk_dirs.append(site.getusersitepackages())
            except Exception:
                pass

            for d in sdk_dirs:
                try:
                    os.makedirs(d, exist_ok=True)
                    dest = os.path.join(d, "ExtensionSDK.py")
                    need_copy = True
                    if os.path.isfile(dest):
                        try:
                            dst_stat = os.stat(dest)
                            if (dst_stat.st_size, int(dst_stat.st_mtime)) == src_sig:
                                need_copy = False
                        except Exception:
                            pass
                    if need_copy:
                        shutil.copy2(src_sdk, dest)

                    pth = os.path.join(d, "pod_studio_sdk.pth")
                    need_pth = True
                    if os.path.isfile(pth):
                        try:
                            with open(pth, "r", encoding="utf-8") as rf:
                                if rf.read() == expected_pth:
                                    need_pth = False
                        except Exception:
                            pass
                    if need_pth:
                        with open(pth, "w", encoding="utf-8") as f:
                            f.write(expected_pth)
                except Exception:
                    pass

            if self.base_dir not in sys.path:
                sys.path.insert(0, self.base_dir)
            user_sdk_dir = os.path.join(os.path.expanduser("~"), ".pod", "sdk")
            if user_sdk_dir not in sys.path:
                sys.path.insert(0, user_sdk_dir)
        except Exception as e:
            print(f"[ExtensionManager] Notice ensuring SDK installed: {e}")

    @Slot(str, result=str)
    def create_custom_extension(self, name: str = "") -> str:
        """Scaffolds a new user extension with a folder, extension.json, and main.py snippet. Returns path to main.py."""
        clean_name = name.strip() if name and name.strip() else ""
        if not clean_name:
            base_name = "my_custom_extension"
            clean_name = base_name
            idx = 1
            while os.path.exists(os.path.join(self.user_extensions_dir, clean_name)):
                clean_name = f"{base_name}_{idx}"
                idx += 1

        ext_dir = os.path.join(self.user_extensions_dir, clean_name)
        os.makedirs(ext_dir, exist_ok=True)

        manifest = {
            "id": f"user.{clean_name}",
            "name": clean_name.replace("_", " ").title(),
            "version": "1.0.0",
            "author": "User",
            "description": f"Custom pure-Python extension: {clean_name}",
            "main": "main.py",
            "categories": ["User Extensions"]
        }

        manifest_file = os.path.join(ext_dir, "extension.json")
        with open(manifest_file, "w", encoding="utf-8") as f:
            json.dump(manifest, f, indent=2)

        main_py = os.path.join(ext_dir, "main.py")
        snippet = f'''"""
{clean_name} - POD Studio Custom Extension
"""
import os
import sys
from ExtensionSDK import PODExtensionContext

_ctx: PODExtensionContext = None

def activate(ctx: PODExtensionContext):
    global _ctx
    _ctx = ctx
    print(f"[{clean_name}] Extension activated!")

    # Show a welcoming Studio notification
    ctx.notifications.show("{clean_name.replace('_', ' ').title()}", "Extension activated successfully!")

    # Register a global Studio keyboard shortcut (e.g. Ctrl+Alt+E)
    ctx.shortcuts.register("Ctrl+Alt+E", on_shortcut_triggered, "Toggle {clean_name}")

def on_shortcut_triggered():
    if _ctx:
        curr_vol = _ctx.audio.get_music_volume()
        _ctx.notifications.show("Action", f"Shortcut pressed! Current audio volume: {{curr_vol}}%")
'''
        with open(main_py, "w", encoding="utf-8") as f:
            f.write(snippet)

        # Rescan extensions so Studio loads it immediately
        self.reload_extensions()
        print(f"[ExtensionManager] Created new custom extension '{clean_name}' at {ext_dir}")
        return main_py.replace("\\", "/")



    @Slot(str, result=bool)

    def activate_extension(self, extension_id: str) -> bool:

        ext = self.get_extension(extension_id)

        if not ext or not ext.enabled or not ext.main:

            return False



        entry_path = os.path.join(ext.path, ext.main)

        if not os.path.isfile(entry_path):

            return False



        try:

            spec = importlib.util.spec_from_file_location(f"pod_ext_{ext.id.replace('.', '_')}", entry_path)

            if spec and spec.loader:

                module = importlib.util.module_from_spec(spec)

                sys.modules[spec.name] = module

                spec.loader.exec_module(module)

                ext.module_instance = module

                ext.module = module
                ext.activated = True



                # Call activate(context) if implemented
                if hasattr(module, "activate"):
                    ctx = PODExtensionContext(ext.id, self)
                    module.activate(ctx)

                print(f"[ExtensionManager] Activated extension '{ext.id}' successfully.")
                return True

        except BaseException as e:
            import traceback
            tb_str = traceback.format_exc()
            print(f"[ExtensionManager] Error activating extension '{ext.id}':\n{tb_str}")
            if hasattr(self, "_terminal_backend") and self._terminal_backend:
                err_text = f"\r\n\x1b[31;1m[Extension Error] Failed to load/run '{ext.displayName or ext.name or ext.id}':\x1b[0m\r\n\x1b[33m{tb_str}\x1b[0m\r\n"
                self._terminal_backend.outputReceived.emit(err_text)
                self._terminal_backend.sessionOutputReceived.emit(0, err_text)
            self.show_notification(ext.id, "Extension Error", f"Extension '{ext.displayName or ext.name or ext.id}' failed to load: {e}", "alert", None, [])
            if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "notificationRequested"):
                self.editor_backend.notificationRequested.emit(f"Extension '{ext.displayName or ext.name or ext.id}' error: {e}", "error", "Extension")
            return False



    def register_extension_command(self, ext_id: str, command_id: str, callback: Callable):

        if command_id in self._contributed_commands:

            self._contributed_commands[command_id]["callback"] = callback

        else:

            self._contributed_commands[command_id] = {

                "command": command_id,

                "title": command_id,

                "category": ext_id,

                "extension_id": ext_id,

                "callback": callback

            }



    def register_extension_formatter(self, ext_id: str, lang: str, spec: dict):

        ext = self.get_extension(ext_id)

        if ext:

            ext.formatter = spec



    @Slot(str, str, "QVariantMap")

    def register_extension_runner(self, ext_id: str, ext: str, spec: dict):

        clean_ext = ext.lower().lstrip(".")

        cmd = spec.get("command", "")

        # Prevent interactive REPL hang: SQLite treats raw filename argument as database, not SQL script

        if clean_ext == "sql" and "sqlite3" in cmd.lower() and "|" not in cmd and ".read" not in cmd and "-init" not in cmd:

            cmd = 'Get-Content "${filePath}" | sqlite3 -header -column'

        runner_entry = {

            "extension": clean_ext,

            "command": cmd,

            "name": spec.get("name", f"{ext_id} Runner"),

            "extension_id": ext_id

        }

        self._contributed_runners[clean_ext] = runner_entry

        if not hasattr(self, "_custom_runners"):

            self._custom_runners = {}

        self._custom_runners[clean_ext] = runner_entry

        self._save_custom_runners()



    def register_extension_file_icon(self, ext_id: str, ext: str, spec: dict):

        item = dict(spec)

        item["extension"] = ext

        item["extension_id"] = ext_id

        self._contributed_file_icons.append(item)



    def register_extension_radial_action(self, ext_id: str, action_spec: dict):

        item = dict(action_spec)

        item["extension_id"] = ext_id

        self._contributed_radial_actions.append(item)



    def register_extension_tool_dependency(self, ext_id: str, name: str, spec: dict):

        self._contributed_tool_dependencies[name] = {

            "name": name,

            "executable": spec.get("executable", name),

            "installGuide": spec.get("installGuide", {}),

            "extension_id": ext_id

        }



    def invalidate_formatter_caches(self):
        for ext in self._extensions.values():
            if hasattr(ext, "invalidate_formatter_cache"):
                ext.invalidate_formatter_cache()

    @Slot(result=list)
    def get_installed_extensions(self) -> List[dict]:
        return [ext.to_dict() for ext in self._extensions.values()]

    @Slot()
    def refresh_installed_extensions_async(self):
        exts_snapshot = list(self._extensions.values())

        def _worker():
            try:
                items = [ext.to_dict() for ext in exts_snapshot]
                self.installedExtensionsReady.emit(items)
            except Exception as e:
                print(f"[ExtensionManager] Async extension refresh error: {e}")

        threading.Thread(target=_worker, daemon=True).start()

    @Slot(str)
    def search_open_vsx(self, query: str = ""):
        """
        Searches the Open VSX registry for VS Code compatible extensions.
        Runs asynchronously in a background thread to prevent any UI freeze.
        """
        def _worker():
            q = (query or "").strip()
            results = []
            
            popular_vscode_exts = [
                {
                    "id": "ms-python.python",
                    "name": "Python",
                    "displayName": "Python",
                    "version": "2024.0.0",
                    "author": "Microsoft",
                    "publisher": "ms-python",
                    "description": "Rich support for the Python language: linting, debugging, code formatting, and IntelliSense.",
                    "downloadUrl": "https://open-vsx.org/api/ms-python/python/latest/file/ms-python.python.vsix",
                    "icon": "sparkles",
                    "category": "Programming Languages"
                },
                {
                    "id": "ms-vscode.cpptools",
                    "name": "C/C++",
                    "displayName": "C/C++",
                    "version": "1.19.0",
                    "author": "Microsoft",
                    "publisher": "ms-vscode",
                    "description": "C/C++ IntelliSense, debugging, and code navigation support for GCC, Clang, and MSVC.",
                    "downloadUrl": "https://open-vsx.org/api/ms-vscode/cpptools/latest/file/ms-vscode.cpptools.vsix",
                    "icon": "code",
                    "category": "Programming Languages"
                },
                {
                    "id": "ms-dotnettools.csharp",
                    "name": "C#",
                    "displayName": "C#",
                    "version": "2.15.0",
                    "author": "Microsoft",
                    "publisher": "ms-dotnettools",
                    "description": "Official C# editing support for .NET, Unity, and Godot C# with Roslyn language services.",
                    "downloadUrl": "https://open-vsx.org/api/ms-dotnettools/csharp/latest/file/ms-dotnettools.csharp.vsix",
                    "icon": "file-code",
                    "category": "Programming Languages"
                },
                {
                    "id": "rust-lang.rust-analyzer",
                    "name": "rust-analyzer",
                    "displayName": "rust-analyzer",
                    "version": "0.3.0",
                    "author": "The Rust Project Developers",
                    "publisher": "rust-lang",
                    "description": "High performance Rust language server providing completion, jump to definition, and cargo integration.",
                    "downloadUrl": "https://open-vsx.org/api/rust-lang/rust-analyzer/latest/file/rust-lang.rust-analyzer.vsix",
                    "icon": "cpu",
                    "category": "Programming Languages"
                },
                {
                    "id": "esbenp.prettier-vscode",
                    "name": "Prettier - Code formatter",
                    "displayName": "Prettier",
                    "version": "10.4.0",
                    "author": "Prettier",
                    "publisher": "esbenp",
                    "description": "Universal opinionated code formatter for JavaScript, TypeScript, JSX, JSON, CSS, and HTML.",
                    "downloadUrl": "https://open-vsx.org/api/esbenp/prettier-vscode/latest/file/esbenp.prettier-vscode.vsix",
                    "icon": "brush",
                    "category": "Formatters"
                },
                {
                    "id": "dbaeumer.vscode-eslint",
                    "name": "ESLint",
                    "displayName": "ESLint",
                    "version": "2.4.0",
                    "author": "Microsoft",
                    "publisher": "dbaeumer",
                    "description": "Integrates ESLint into Studio to identify syntax problems and enforce code standards.",
                    "downloadUrl": "https://open-vsx.org/api/dbaeumer/vscode-eslint/latest/file/dbaeumer.vscode-eslint.vsix",
                    "icon": "alert-circle",
                    "category": "Linters"
                },
                {
                    "id": "visualstudiotoolsforunity.vstu",
                    "name": "Unity Tools",
                    "displayName": "Unity Tools",
                    "version": "1.0.0",
                    "author": "Microsoft",
                    "publisher": "visualstudiotoolsforunity",
                    "description": "Rich Unity Engine development support, documentation integration, and MonoBehaviour snippets.",
                    "downloadUrl": "https://open-vsx.org/api/visualstudiotoolsforunity/vstu/latest/file/visualstudiotoolsforunity.vstu.vsix",
                    "icon": "box",
                    "category": "Frameworks"
                },
                {
                    "id": "geequlim.godot-tools",
                    "name": "Godot Tools",
                    "displayName": "Godot Tools",
                    "version": "2.0.0",
                    "author": "Geequlim",
                    "publisher": "geequlim",
                    "description": "Complete GDScript and Godot Engine integration with scene preview, debugger, and inspector.",
                    "downloadUrl": "https://open-vsx.org/api/geequlim/godot-tools/latest/file/geequlim.godot-tools.vsix",
                    "icon": "play",
                    "category": "Frameworks"
                },
                {
                    "id": "pkief.material-icon-theme",
                    "name": "Material Icon Theme",
                    "displayName": "Material Icon Theme",
                    "version": "5.0.0",
                    "author": "Philipp Kief",
                    "publisher": "pkief",
                    "description": "Material Design file and folder icons for 200+ file extensions and frameworks.",
                    "downloadUrl": "https://open-vsx.org/api/pkief/material-icon-theme/latest/file/pkief.material-icon-theme.vsix",
                    "icon": "folder",
                    "category": "Themes"
                },
                {
                    "id": "zhuangtongfa.material-theme",
                    "name": "One Dark Pro",
                    "displayName": "One Dark Pro",
                    "version": "3.18.0",
                    "author": "binaryify",
                    "publisher": "zhuangtongfa",
                    "description": "Atom's iconic One Dark theme, highly optimized for syntax clarity.",
                    "downloadUrl": "https://open-vsx.org/api/zhuangtongfa/material-theme/latest/file/zhuangtongfa.material-theme.vsix",
                    "icon": "moon",
                    "category": "Themes"
                }
            ]

            if not q:
                self.openVsxSearchCompleted.emit(popular_vscode_exts)
                return

            try:
                import urllib.parse
                url = f"https://open-vsx.org/api/-/search?query={urllib.parse.quote(q)}&size=30"
                req = urllib.request.Request(url, headers={"User-Agent": "POD-Studio/1.0"})
                with urllib.request.urlopen(req, timeout=5) as resp:
                    data = json.loads(resp.read().decode("utf-8"))
                    extensions = data.get("extensions", [])
                    for item in extensions:
                        files = item.get("files", {})
                        download_url = files.get("download") or f"https://open-vsx.org/api/{item.get('namespace')}/{item.get('name')}/{item.get('version')}/file/{item.get('namespace')}.{item.get('name')}-{item.get('version')}.vsix"
                        results.append({
                            "id": f"{item.get('namespace')}.{item.get('name')}",
                            "name": item.get("displayName") or item.get("name"),
                            "displayName": item.get("displayName") or item.get("name"),
                            "version": item.get("version", "1.0.0"),
                            "author": item.get("namespace"),
                            "publisher": item.get("namespace"),
                            "description": item.get("description", "VS Code extension from Open VSX"),
                            "downloadUrl": download_url,
                            "icon": "package",
                            "category": "VS Code Extension"
                        })
            except Exception as e:
                q_lower = q.lower()
                results = [
                    x for x in popular_vscode_exts
                    if q_lower in x["id"].lower() or q_lower in x["name"].lower() or q_lower in x["description"].lower()
                ]

            self.openVsxSearchCompleted.emit(results if results else popular_vscode_exts)

        threading.Thread(target=_worker, daemon=True).start()

    @Slot(str, str, str)
    def install_from_open_vsx(self, download_url: str, ext_id: str, ext_name: str = ""):
        """
        Downloads and installs a VS Code .vsix package from Open VSX registry.
        """
        def _worker():
            self.openVsxInstallProgress.emit(ext_id, "downloading", f"Downloading {ext_name or ext_id}...")
            try:
                import tempfile
                temp_dir = tempfile.mkdtemp(prefix="pod_vsx_")
                vsix_path = os.path.join(temp_dir, f"{ext_id}.vsix")
                req = urllib.request.Request(download_url, headers={"User-Agent": "POD-Studio/1.0"})
                with urllib.request.urlopen(req, timeout=30) as resp, open(vsix_path, "wb") as out_f:
                    shutil.copyfileobj(resp, out_f)

                self.openVsxInstallProgress.emit(ext_id, "installing", f"Installing {ext_name or ext_id}...")
                success, msg = self.install_local_extension(vsix_path)
                try:
                    shutil.rmtree(temp_dir, ignore_errors=True)
                except Exception:
                    pass
                if success:
                    self.openVsxInstallProgress.emit(ext_id, "done", f"Successfully installed {ext_name or ext_id}!")
                else:
                    self.openVsxInstallProgress.emit(ext_id, "error", f"Installation failed: {msg}")
            except Exception as err:
                self.openVsxInstallProgress.emit(ext_id, "error", f"Error downloading extension: {err}")

        threading.Thread(target=_worker, daemon=True).start()



    def get_extension(self, extension_id: str) -> Optional[Extension]:

        if not extension_id:

            return None

        if extension_id in self._extensions:

            return self._extensions[extension_id]

        if extension_id.startswith("dgx.") and f"pod.{extension_id[4:]}" in self._extensions:
            return self._extensions[f"pod.{extension_id[4:]}"]
        if extension_id.startswith("pod.") and f"dgx.{extension_id[4:]}" in self._extensions:
            return self._extensions[f"dgx.{extension_id[4:]}"]
        if f"pod.{extension_id}" in self._extensions:

            return self._extensions[f"pod.{extension_id}"]

        for ext in self._extensions.values():

            if ext.id.lower() == extension_id.lower() or ext.name.lower() == extension_id.lower():

                return ext

        return None



    def get_extension_for_language(self, lang_id: str, file_path: str = "", for_formatting: bool = False) -> Optional[Extension]:

        for ext in self._extensions.values():

            if for_formatting:

                if ext.supports_language_for_formatting(lang_id, file_path):

                    return ext

            else:

                if ext.matches_language(lang_id, file_path):

                    return ext

        return None



    @Slot(str, result="QVariantMap")

    def get_runner_for_extension(self, ext: str) -> dict:

        clean = (ext or "").lower().lstrip(".")

        if clean in self._contributed_runners:

            return self._contributed_runners[clean]

        return {}



    @Slot(result=list)

    def get_custom_file_icons(self) -> list:

        return list(self._contributed_file_icons)



    @Slot(result=list)

    def get_contributed_commands(self) -> list:

        return [

            {"command": v["command"], "title": v.get("title", v["command"]), "category": v.get("category", "")}

            for v in self._contributed_commands.values()

        ]



    @Slot(result=list)

    def get_contributed_radial_actions(self) -> list:

        return list(self._contributed_radial_actions)



    @Slot(str, result="QVariantMap")

    def get_tool_dependency(self, tool_name: str) -> dict:

        return self._contributed_tool_dependencies.get(tool_name, {})



    @Slot(str, result="QVariantMap")

    def execute_command(self, command_id: str) -> dict:

        if command_id not in self._contributed_commands:

            return {"success": False, "message": f"Command '{command_id}' not found."}

        info = self._contributed_commands[command_id]

        cb = info.get("callback")

        if callable(cb):

            try:

                res = cb()

                msg = str(res) if res is not None else f"Executed {command_id}"

                self.commandExecuted.emit(command_id, msg)

                return {"success": True, "message": msg}

            except Exception as e:

                return {"success": False, "message": f"Error executing {command_id}: {e}"}

        else:

            msg = f"Triggered command: {info.get('title', command_id)}"

            self.commandExecuted.emit(command_id, msg)

            return {"success": True, "message": msg}



    def get_active_editor_context(self) -> dict:

        if self.editor_backend and hasattr(self.editor_backend, "get_editor_context"):

            return self.editor_backend.get_editor_context()

        return {}



    # =========================================================================

    # PERMISSIONS & SECURITY INSPECTION

    # =========================================================================

    @Slot(str, result="QVariantMap")

    def inspect_extension_package(self, source_path: str) -> dict:

        """

        Inspects an extension folder, zip archive (.zip/.podext/.dgxext), or manifest file before installation.

        Returns parsed manifest, requested permissions, descriptions, and security risk level.

        """

        if not source_path:

            return {"valid": False, "message": "No path provided."}



        clean = source_path

        if clean.startswith("file:///"):

            clean = clean[8:]

            if sys.platform.startswith("win") and clean.startswith("/"):

                clean = clean[1:]

        clean = os.path.abspath(os.path.normpath(clean))



        if not os.path.exists(clean):

            return {"valid": False, "message": f"Path does not exist: {clean}"}



        manifest = None

        pkg_type = "folder"



        try:

            if os.path.isdir(clean):

                manifest_file = os.path.join(clean, "extension.json")

                if not os.path.isfile(manifest_file):

                    return {"valid": False, "message": "Missing extension.json in directory."}

                with open(manifest_file, "r", encoding="utf-8") as f:

                    manifest = json.load(f)

                pkg_type = "folder"

            elif os.path.isfile(clean) and clean.lower().endswith((".zip", ".podext", ".dgxext", ".vsix")):

                with zipfile.ZipFile(clean, 'r') as z:

                    for name in z.namelist():

                        if name.endswith("extension.json"):

                            with z.open(name) as f:

                                manifest = json.loads(f.read().decode('utf-8'))

                            break

                pkg_type = "package"

            elif os.path.isfile(clean) and clean.lower().endswith(".json"):

                with open(clean, "r", encoding="utf-8") as f:

                    manifest = json.load(f)

                pkg_type = "manifest"



            if not manifest or not isinstance(manifest, dict):

                return {"valid": False, "message": "Invalid or unreadable extension.json manifest."}



            ext_id = manifest.get("id", manifest.get("name", ""))

            if not ext_id:

                return {"valid": False, "message": "Manifest missing required 'id' or 'name' field."}



            permissions = manifest.get("permissions", [])

            permission_descriptions = {

                "workspace": "Read and write files within the open workspace project.",

                "terminal": "Execute automated commands and scripts in terminal sessions.",

                "process": "Spawn background helper processes and developer tools.",

                "network": "Make network requests to download tools and packages.",

                "ai": "Interact with the configured AI provider to analyze code snippets.",

                "editor": "Read active editor selections and apply automated code formatting."

            }



            perm_details = []

            for p in permissions:

                perm_details.append({

                    "name": p,

                    "description": permission_descriptions.get(p.lower(), f"Access capability '{p}'.")

                })



            security_level = "Standard"

            if "terminal" in permissions or "process" in permissions:

                security_level = "Elevated (Process/Terminal Access)"

            if len(permissions) == 0:

                security_level = "Safe (No elevated permissions)"



            return {

                "valid": True,

                "id": ext_id,

                "name": manifest.get("name", ext_id),

                "displayName": manifest.get("displayName", manifest.get("name", ext_id)),

                "version": manifest.get("version", "1.0.0"),

                "author": manifest.get("author", manifest.get("publisher", "POD Community")),

                "publisher": manifest.get("publisher", manifest.get("author", "POD Community")),

                "description": manifest.get("description", "POD Studio extension package."),

                "permissions": permissions,

                "permissionDetails": perm_details,

                "securityLevel": security_level,

                "packageType": pkg_type,

                "path": clean,

                "contributes": manifest.get("contributes", {}),

                "message": "Valid extension manifest ready for installation."

            }

        except Exception as e:

            return {"valid": False, "message": f"Inspection error: {e}"}



    @Slot(str, result=bool)

    def install_local_extension(self, source_path: str) -> bool:

        """Installs an extension from a local directory, .podext, .dgxext, .zip archive, or .json manifest."""

        if not source_path:

            return False



        clean_path = source_path

        if clean_path.startswith("file:///"):

            clean_path = clean_path[8:]

            if sys.platform.startswith("win") and clean_path.startswith("/"):

                clean_path = clean_path[1:]

        clean_path = os.path.abspath(os.path.normpath(clean_path))



        if not os.path.exists(clean_path):

            print(f"[ExtensionManager] Path not found: {clean_path}")

            return False



        try:

            # 1. Directory containing extension.json

            if os.path.isdir(clean_path):

                manifest_file = os.path.join(clean_path, "extension.json")

                if not os.path.isfile(manifest_file):

                    print(f"[ExtensionManager] Invalid extension folder (missing extension.json): {clean_path}")

                    return False

                with open(manifest_file, "r", encoding="utf-8") as f:

                    manifest = json.load(f)

                ext_id = manifest.get("id", manifest.get("name"))

                if not ext_id:

                    return False

                target_dir = os.path.join(self.user_extensions_dir, ext_id.replace(".", "_"))

                if os.path.exists(target_dir):

                    shutil.rmtree(target_dir)

                shutil.copytree(clean_path, target_dir)

                self.reload_extensions()

                self.extensionInstalled.emit(ext_id)

                print(f"[ExtensionManager] Successfully installed extension '{ext_id}' into {target_dir}")

                return True



            # 2. Direct extension.json file

            elif os.path.isfile(clean_path) and clean_path.lower().endswith(".json"):

                with open(clean_path, "r", encoding="utf-8") as f:

                    manifest = json.load(f)

                ext_id = manifest.get("id", manifest.get("name"))

                if not ext_id:

                    return False

                target_dir = os.path.join(self.user_extensions_dir, ext_id.replace(".", "_"))

                os.makedirs(target_dir, exist_ok=True)

                shutil.copyfile(clean_path, os.path.join(target_dir, "extension.json"))

                self.reload_extensions()

                self.extensionInstalled.emit(ext_id)

                return True



            # 3. Zip package (.zip / .dgxext / .vsix)

            elif os.path.isfile(clean_path) and (clean_path.lower().endswith(".zip") or clean_path.lower().endswith(".podext") or clean_path.lower().endswith(".dgxext") or clean_path.lower().endswith(".vsix")):

                with zipfile.ZipFile(clean_path, 'r') as z:

                    temp_extract = os.path.join(self.user_extensions_dir, "_temp_extract")

                    if os.path.exists(temp_extract):

                        shutil.rmtree(temp_extract, ignore_errors=True)

                    z.extractall(temp_extract)



                    found_manifest = None
                    source_dir = None
                    is_vscode_package = False

                    # First check for extension.json, or fallback to VS Code package.json
                    for r, _, files in os.walk(temp_extract):
                        if "extension.json" in files:
                            found_manifest = os.path.join(r, "extension.json")
                            source_dir = r
                            is_vscode_package = False
                            break
                        elif "package.json" in files and not found_manifest:
                            found_manifest = os.path.join(r, "package.json")
                            source_dir = r
                            is_vscode_package = True

                    if not found_manifest or not source_dir:
                        shutil.rmtree(temp_extract, ignore_errors=True)
                        return False

                    with open(found_manifest, "r", encoding="utf-8") as f:
                        manifest = json.load(f)

                    if is_vscode_package:
                        # Automatically convert VS Code package.json into POD extension.json
                        pub = manifest.get("publisher", "vscode")
                        raw_name = manifest.get("name", "ext")
                        ext_id = manifest.get("id") or f"{pub}.{raw_name}"
                        disp_name = manifest.get("displayName") or manifest.get("name") or ext_id
                        converted_manifest = {
                            "id": ext_id,
                            "name": disp_name,
                            "version": manifest.get("version", "1.0.0"),
                            "author": pub,
                            "description": manifest.get("description", "Imported from VS Code VSIX"),
                            "contributes": manifest.get("contributes", {}),
                            "categories": manifest.get("categories", ["VS Code Extensions"]),
                            "is_vscode_extension": True
                        }
                        manifest = converted_manifest
                        with open(os.path.join(source_dir, "extension.json"), "w", encoding="utf-8") as mf:
                            json.dump(manifest, mf, indent=2)
                    else:
                        ext_id = manifest.get("id", manifest.get("name"))

                    if not ext_id:

                        shutil.rmtree(temp_extract, ignore_errors=True)

                        return False



                    target_dir = os.path.join(self.user_extensions_dir, ext_id.replace(".", "_"))

                    if os.path.exists(target_dir):

                        shutil.rmtree(target_dir)

                    shutil.move(source_dir, target_dir)

                    shutil.rmtree(temp_extract, ignore_errors=True)

                    contribs = manifest.get("contributes", {})
                    if contribs.get("iconThemes") or contribs.get("fileIconThemes"):
                        self._register_contributed_icon_themes(target_dir, contribs, ext_id)
                        new_themes = contribs.get("iconThemes") or contribs.get("fileIconThemes")
                        if new_themes and isinstance(new_themes, list) and "id" in new_themes[0]:
                            self.set_active_icon_theme(new_themes[0]["id"])

                    self.reload_extensions()

                    self.extensionInstalled.emit(ext_id)

                    print(f"[ExtensionManager] Successfully installed package extension '{ext_id}' into {target_dir}")

                    return True



        except Exception as e:

            print(f"[ExtensionManager] Install error: {e}")

            return False

        return False



    @Slot(str, result=bool)

    def uninstall_extension(self, extension_id: str) -> bool:

        ext = self.get_extension(extension_id)

        if not ext:

            return False

        if ext.path.startswith(self.user_extensions_dir):

            try:

                shutil.rmtree(ext.path)

                self.reload_extensions()

                self.extensionUninstalled.emit(extension_id)

                print(f"[ExtensionManager] Uninstalled user extension: {extension_id}")

                return True

            except Exception as e:

                print(f"[ExtensionManager] Uninstall error: {e}")

                return False

        else:

            return self.toggle_extension(extension_id, False)



    @Slot(str, bool, result=bool)

    @Slot(str, result=bool)
    def deactivate_extension(self, extension_id: str) -> bool:
        ext = self.get_extension(extension_id)
        if not ext:
            return False

        # 1. Call Python deactivate(ctx) if module has it
        ctx = _active_contexts.get(extension_id)
        if ext.module_instance and hasattr(ext.module_instance, "deactivate"):
            try:
                ext.module_instance.deactivate(ctx)
            except Exception as e:
                print(f"[ExtensionManager] Notice deactivating extension '{extension_id}': {e}")

        # 2. Remove floating widgets registered by this extension
        to_del_fw = [wid for wid, w in self._floating_widgets.items() if w.get("extension_id") == extension_id]
        for wid in to_del_fw:
            del self._floating_widgets[wid]
        if to_del_fw:
            self.floatingWidgetsChanged.emit()

        # 3. Remove custom tabs registered by this extension
        to_del_tabs = [tid for tid, t in self._custom_tabs.items() if t.get("extension_id") == extension_id]
        for tid in to_del_tabs:
            del self._custom_tabs[tid]
        if to_del_tabs:
            self.customTabsChanged.emit()

        # 4. Close active popup if from this extension
        if self._active_popup and self._active_popup.get("extension_id") == extension_id:
            self._active_popup = {}
            self.activePopupChanged.emit()

        # 5. Remove custom settings registered by this extension
        to_del_settings = [skey for skey, s in self._custom_settings.items() if s.get("extension_id") == extension_id]
        for skey in to_del_settings:
            del self._custom_settings[skey]
        if to_del_settings:
            self.customSettingsChanged.emit()

        # 6. Remove custom shortcuts registered by this extension
        to_del_sc = [k for k, sc in self._custom_shortcuts.items() if sc.get("extension_id") == extension_id]
        for k in to_del_sc:
            del self._custom_shortcuts[k]
        if to_del_sc:
            self.customShortcutsChanged.emit()

        # 7. Remove from active contexts
        if extension_id in _active_contexts:
            ctx_obj = _active_contexts[extension_id]
            if hasattr(ctx_obj, "mouse") and hasattr(ctx_obj.mouse, "cleanup"):
                try:
                    ctx_obj.mouse.cleanup()
                except Exception:
                    pass
            if hasattr(ctx_obj, "timers") and hasattr(ctx_obj.timers, "cleanup"):
                try:
                    ctx_obj.timers.cleanup()
                except Exception:
                    pass
            del _active_contexts[extension_id]

        self._mouse_scroll_listeners.pop(extension_id, None)
        self._mouse_click_listeners.pop(extension_id, None)
        self._editor_change_listeners.pop(extension_id, None)
        self._editor_save_listeners.pop(extension_id, None)
        self._theme_listeners.pop(extension_id, None)

        ext.activated = False
        print(f"[ExtensionManager] Deactivated extension '{extension_id}' successfully.")
        return True

    @Slot(str, bool, result=bool)
    def toggle_extension(self, extension_id: str, enabled: bool) -> bool:
        ext = self.get_extension(extension_id)
        if not ext:
            return False
        ext.enabled = enabled
        if enabled:
            self._disabled_ids.discard(ext.id)
        else:
            self._disabled_ids.add(ext.id)
        self._save_disabled_state()

        if not enabled:
            self.deactivate_extension(ext.id)
        else:
            self.activate_extension(ext.id)

        self.extensionsChanged.emit()
        print(f"[ExtensionManager] Extension '{ext.id}' enabled set to {enabled}")
        return True



    @Slot(str, result=bool)

    def open_extension_folder(self, extension_id: str) -> bool:

        ext = self.get_extension(extension_id)

        if not ext or not os.path.exists(ext.path):

            return False

        try:

            if sys.platform.startswith("win"):

                os.startfile(ext.path)

            elif sys.platform.startswith("darwin"):

                subprocess.run(["open", ext.path])

            else:

                subprocess.run(["xdg-open", ext.path])

            return True

        except Exception as e:

            print(f"[ExtensionManager] Error opening folder {ext.path}: {e}")

            return False






    def refresh_marketplace_catalog(self) -> Dict[str, Dict[str, Any]]:
        """
        Dynamically discovers and populates the marketplace catalog from extension manifests
        in built-in and user extension directories, merging them with default marketplace entries.
        """
        global POD_MARKETPLACE_EXTENSIONS
        catalog = dict(POD_MARKETPLACE_EXTENSIONS)

        # Reuse manifests already loaded by _load_from_directory() to avoid double disk reads (MEM-005)
        cached_manifests = getattr(self, "_loaded_manifests", None)
        entries_to_process = []
        if cached_manifests:
            for ext_id, (item, manifest) in cached_manifests.items():
                entries_to_process.append((ext_id, item, manifest))
        else:
            dirs_to_scan = [getattr(self, "built_in_dir", None), getattr(self, "user_extensions_dir", None)]
            for base in dirs_to_scan:
                if not base or not os.path.isdir(base):
                    continue
                for item in os.listdir(base):
                    ext_dir = os.path.join(base, item)
                    manifest_file = os.path.join(ext_dir, "extension.json")
                    if os.path.isfile(manifest_file):
                        try:
                            with open(manifest_file, "r", encoding="utf-8") as f:
                                manifest = json.load(f)
                            ext_id = manifest.get("id", manifest.get("name", item))
                            if ext_id:
                                entries_to_process.append((ext_id, item, manifest))
                        except Exception as e:
                            print(f"[ExtensionManager] Notice scanning marketplace entry at {manifest_file}: {e}")

        for ext_id, item, manifest in entries_to_process:
            try:
                contribs = manifest.get("contributes", {})
                raw_langs = manifest.get("languages", contribs.get("languages", []))
                langs = [l.lower() if isinstance(l, str) else str(l.get("id", "")).lower() for l in raw_langs]
                raw_exts = manifest.get("extensions", contribs.get("extensions", []))
                exts = []
                for e in raw_exts:
                    if isinstance(e, str):
                        exts.append(e.lower())
                    elif isinstance(e, dict):
                        for sub_e in e.get("extensions", []):
                            if isinstance(sub_e, str):
                                exts.append(sub_e.lower())

                tools = list(manifest.get("tools", []))
                fmt = manifest.get("formatter", {})
                if isinstance(fmt, dict):
                    for p in fmt.get("priority", []):
                        if p not in tools:
                            tools.append(p)
                    exe = fmt.get("executable") or fmt.get("command")
                    if exe and exe not in tools:
                        tools.append(exe)
                for td in contribs.get("toolDependencies", []):
                    if isinstance(td, dict) and td.get("name") and td["name"] not in tools:
                        tools.append(td["name"])

                existing = catalog.get(ext_id, {})
                catalog[ext_id] = {
                    "id": ext_id,
                    "name": manifest.get("displayName", manifest.get("name", item)),
                    "version": manifest.get("version", existing.get("version", "1.0.0")),
                    "description": manifest.get("description", existing.get("description", "")),
                    "author": manifest.get("author", manifest.get("publisher", existing.get("author", "POD Studio"))),
                    "languages": langs or existing.get("languages", []),
                    "extensions": exts or existing.get("extensions", []),
                    "tools": tools or existing.get("tools", []),
                    "supported_os": manifest.get("supported_os", existing.get("supported_os", ["windows", "macos", "linux"])),
                    "supported_arch": manifest.get("supported_arch", existing.get("supported_arch", ["x86_64", "arm64", "amd64", "x86", "aarch64"])),
                    "folder": item,
                }
            except Exception as e:
                print(f"[ExtensionManager] Notice building marketplace entry for {ext_id}: {e}")

        POD_MARKETPLACE_EXTENSIONS.update(catalog)

        return POD_MARKETPLACE_EXTENSIONS



    @Slot(result=list)

    def get_marketplace_extensions(self) -> list:

        """Returns the list of POD Studio marketplace catalog extensions."""

        self.refresh_marketplace_catalog()

        return list(POD_MARKETPLACE_EXTENSIONS.values())





# =============================================================================





    # =========================================================================

    # PURE-PYTHON EXTENSION UI ENGINE & SUBSYSTEM BRIDGE

    # =========================================================================



    def _load_saved_custom_settings(self):

        if os.path.isfile(self.extension_settings_file):

            try:

                with open(self.extension_settings_file, "r", encoding="utf-8") as f:

                    saved = json.load(f)

                    if isinstance(saved, dict):

                        for k, v in saved.items():

                            if k in self._custom_settings:

                                self._custom_settings[k]["value"] = v

            except Exception as e:

                print(f"[ExtensionManager] Notice loading extension settings: {e}")



    def _save_custom_settings_to_disk(self):

        try:

            os.makedirs(os.path.dirname(self.extension_settings_file), exist_ok=True)

            export_data = {k: s.get("value") for k, s in self._custom_settings.items()}

            with open(self.extension_settings_file, "w", encoding="utf-8") as f:

                json.dump(export_data, f, indent=2)

        except Exception as e:

            print(f"[ExtensionManager] Error saving extension settings: {e}")



    @Property("QVariantList", notify=floatingWidgetsChanged)

    def floatingWidgets(self):

        return list(self._floating_widgets.values())



    @Property("QVariantList", notify=customTabsChanged)

    def customTabs(self):

        return list(self._custom_tabs.values())



    @Property("QVariantMap", notify=activePopupChanged)

    def activePopup(self):

        return self._active_popup or {}



    @Property("QVariantList", notify=customSettingsChanged)

    def customSettings(self):

        return list(self._custom_settings.values())

    @Property("QVariantList", notify=customShortcutsChanged)
    def registeredShortcuts(self):
        return list(self._custom_shortcuts.keys())




    def sync_floating_widget(self, ext_id: str, widget_dict: dict):

        wid = widget_dict.get("id")

        if not wid:

            return

        widget_dict["extension_id"] = ext_id

        self._floating_widgets[wid] = widget_dict

        self.floatingWidgetsChanged.emit()



    def animate_floating_widget(self, widget_id: str, properties: dict, duration_ms: int, easing: str):

        self.widgetAnimationRequested.emit(widget_id, json.dumps(properties), duration_ms, easing)



    def remove_floating_widget(self, widget_id: str):

        if widget_id in self._floating_widgets:

            del self._floating_widgets[widget_id]

            self.floatingWidgetsChanged.emit()



    def show_extension_popup(self, *args, **kwargs):
        if len(args) == 2:
            ext_id, popup_dict = args
            popup_dict['extension_id'] = ext_id
        elif len(args) == 1:
            popup_dict = args[0]
        else:
            popup_dict = kwargs.get('popup_dict', {})
        self._active_popup = popup_dict
        self.activePopupChanged.emit()



    def close_extension_popup(self, popup_id: Optional[str] = None):

        if not popup_id or (self._active_popup and self._active_popup.get("id") == popup_id):

            self._active_popup = None

            self.activePopupChanged.emit()



    def show_extension_tab(self, *args, **kwargs):
        if len(args) == 2:
            ext_id, tab_dict = args
            tab_dict['extension_id'] = ext_id
        elif len(args) == 1:
            tab_dict = args[0]
        else:
            tab_dict = kwargs.get('tab_dict', {})
        tid = tab_dict.get('id')
        if not tid:
            return
        self._custom_tabs[tid] = tab_dict
        self.customTabsChanged.emit()



    def close_extension_tab(self, tab_id: str):

        if tab_id in self._custom_tabs:

            del self._custom_tabs[tab_id]

            self.customTabsChanged.emit()



    def update_extension_component(self, component_id: str, component_dict: dict):

        # Update inside active popup if present

        if self._active_popup and self._active_popup.get("content"):

            if self._update_component_in_tree(self._active_popup["content"], component_id, component_dict):

                self.activePopupChanged.emit()

                return



        # Update inside floating widgets

        for wid, w in self._floating_widgets.items():

            if w.get("content") and self._update_component_in_tree(w["content"], component_id, component_dict):

                self.floatingWidgetsChanged.emit()

                return



        # Update inside custom tabs

        for tid, t in self._custom_tabs.items():

            if t.get("content") and self._update_component_in_tree(t["content"], component_id, component_dict):

                self.customTabsChanged.emit()

                return



    def _update_component_in_tree(self, node: dict, target_id: str, new_data: dict) -> bool:

        if not isinstance(node, dict):

            return False

        if node.get("id") == target_id:

            node.update(new_data)

            return True

        for child in node.get("children", []):

            if self._update_component_in_tree(child, target_id, new_data):

                return True

        return False



    def register_extension_setting(self, ext_id: str, setting_spec: dict):

        k = f"{ext_id}:{setting_spec.get('key')}"

        setting_spec["id"] = k

        self._custom_settings[k] = setting_spec

        self.customSettingsChanged.emit()



    def get_extension_setting(self, ext_id: str, key: str, default: Any = None) -> Any:

        k = f"{ext_id}:{key}"

        if k in self._custom_settings:

            return self._custom_settings[k].get("value", default)

        return default



    def set_extension_setting(self, ext_id: str, key: str, value: Any):

        k = f"{ext_id}:{key}"

        if k in self._custom_settings:

            self._custom_settings[k]["value"] = value

            self._save_custom_settings_to_disk()

            self.customSettingsChanged.emit()



    def register_extension_shortcut(self, ext_id: str, key: str, callback: Callable, description: str = ""):
        clean_key = QKeySequence(key.strip()).toString() if key else key.strip()
        self._custom_shortcuts[clean_key] = {
            "key": clean_key,
            "callback": callback,
            "description": description,
            "extension_id": ext_id
        }
        self.customShortcutsChanged.emit()

    @Slot(str, result=bool)
    def dispatch_shortcut(self, key_sequence: str) -> bool:
        clean_key = QKeySequence(key_sequence.strip()).toString() if key_sequence else key_sequence.strip()
        sc = self._custom_shortcuts.get(clean_key) or self._custom_shortcuts.get(key_sequence.strip())
        if sc and callable(sc.get("callback")):
            try:
                sc["callback"]()
                return True
            except Exception as e:
                print(f"[ExtensionManager] Error dispatching shortcut '{clean_key}': {e}")
        return False

    @Slot(str, result=bool)
    def dispatchShortcut(self, key_sequence: str) -> bool:
        return self.dispatch_shortcut(key_sequence)

    def register_mouse_scroll_listener(self, ext_id: str, callback: Callable):
        if ext_id not in self._mouse_scroll_listeners:
            self._mouse_scroll_listeners[ext_id] = []
        try:
            arity = len(inspect.signature(callback).parameters)
        except Exception:
            arity = 4
        self._mouse_scroll_listeners[ext_id].append((callback, arity))

    def register_mouse_click_listener(self, ext_id: str, callback: Callable):
        if ext_id not in self._mouse_click_listeners:
            self._mouse_click_listeners[ext_id] = []
        self._mouse_click_listeners[ext_id].append(callback)

    def dispatch_mouse_scroll(self, x: int, y: int, dx: int, dy: int):
        for ext_id, cbs in list(self._mouse_scroll_listeners.items()):
            ext = self.get_extension(ext_id)
            if ext and not ext.enabled:
                continue
            for entry in list(cbs):
                cb, num_params = entry if isinstance(entry, tuple) else (entry, 4)
                try:
                    if num_params >= 4:
                        cb(x, y, dx, dy)
                    elif num_params == 2:
                        cb(dx, dy)
                    elif num_params == 1:
                        cb(dy)
                    else:
                        cb(x, y, dx, dy)
                except Exception as e:
                    print(f"[ExtensionManager] Mouse scroll listener error for '{ext_id}': {e}")

    def dispatch_mouse_click(self, x: int, y: int, button: str):
        for ext_id, cbs in list(self._mouse_click_listeners.items()):
            ext = self.get_extension(ext_id)
            if ext and not ext.enabled:
                continue
            for cb in list(cbs):
                try:
                    cb(x, y, button)
                except Exception as e:
                    print(f"[ExtensionManager] Mouse click listener error for '{ext_id}': {e}")




    @Slot(str, str, str, str, "QVariant")

    @Slot(str, str, str, str)

    def triggerUiAction(self, widget_type: str, widget_id: str, component_id: str, action_name: str, payload=None):

        # Called by QML when user clicks, types, drags, or triggers events.

        # 1. Floating Widget click or drag

        if widget_type == "floating":

            for ctx_inst in _active_contexts.values():

                w = ctx_inst._floating_widgets.get(widget_id)

                if w:

                    if action_name == "click" and callable(w._click_handler):

                        w._click_handler()

                    elif action_name == "drag_end" and callable(w._drag_handler):

                        w._drag_handler(payload)

                    break



        # 2. Popup close or actions

        elif widget_type == "popup" and action_name == "close":

            self.closeActivePopup()



        # 3. Tab close or actions

        elif widget_type == "tab" and action_name == "close":

            self.closeCustomTab(widget_id)



        # 4. Component events (buttons, inputs, sliders)

        if component_id:

            for ctx_inst in _active_contexts.values():

                comp = self._find_component_in_context(ctx_inst, component_id)

                if comp:

                    comp.trigger_event(action_name, payload)

                    break



    def _find_component_in_context(self, ctx, component_id: str):

        # Search popup

        for p in ctx._popups.values():

            if p._content:

                c = self._search_component_tree(p._content, component_id)

                if c: return c

        # Search floating widgets

        for w in ctx._floating_widgets.values():

            if w._content:

                c = self._search_component_tree(w._content, component_id)

                if c: return c

        # Search tabs

        for t in ctx._tabs.values():

            if t._content:

                c = self._search_component_tree(t._content, component_id)

                if c: return c

        return None



    def _search_component_tree(self, node, target_id: str):

        if not node:

            return None

        if getattr(node, "id", None) == target_id:

            return node

        if hasattr(node, "children"):

            for ch in node.children:

                res = self._search_component_tree(ch, target_id)

                if res: return res

        return None



    @Slot(str, int, int)

    def updateFloatingPosition(self, widget_id: str, x: int, y: int):

        if widget_id in self._floating_widgets:

            self._floating_widgets[widget_id]["x"] = x

            self._floating_widgets[widget_id]["y"] = y

            self.floatingWidgetsChanged.emit()



    @Slot(str)

    def closeCustomTab(self, tab_id: str):

        self.close_extension_tab(tab_id)



    @Slot()

    def closeActivePopup(self):

        self.close_extension_popup()



    @Slot(str, str, "QVariant")

    def setCustomSetting(self, ext_id: str, key: str, value: Any):

        self.set_extension_setting(ext_id, key, value)


    # --------------------------------------------------------------------------
    # IDE Terminal Integration for Extensions
    # --------------------------------------------------------------------------
    def send_terminal_command(self, command: str) -> bool:
        if hasattr(self, "_terminal_backend") and self._terminal_backend:
            try:
                self._terminal_backend.send_command(command)
                return True
            except Exception as e:
                print(f"[ExtensionManager] Terminal send error: {e}")
        return False

    def clear_terminal(self):
        if hasattr(self, "_terminal_backend") and self._terminal_backend:
            try:
                self._terminal_backend.clear()
            except Exception:
                pass

    def interrupt_terminal(self):
        if hasattr(self, "_terminal_backend") and self._terminal_backend:
            try:
                self._terminal_backend.send_interrupt()
            except Exception:
                pass

    def get_terminal_cwd(self) -> str:
        if hasattr(self, "_terminal_backend") and self._terminal_backend:
            try:
                return self._terminal_backend.get_cwd() or os.getcwd()
            except Exception:
                pass
        return os.getcwd()


    def play_audio_clip(self, source: str, volume: float = 1.0):
        if not source or not os.path.isfile(source):
            return
        vol = max(0.0, min(1.0, float(volume)))
        app = QCoreApplication.instance()
        if app is not None and QThread.currentThread() != self.thread():
            self.audioPlayRequested.emit(source, vol)
        else:
            self._play_audio_clip_on_main(source, vol)

    @Slot(str, float)
    def _play_audio_clip_on_main(self, source: str, volume: float = 1.0):
        if not source or not os.path.isfile(source):
            return
        try:
            # Cap active audio player pool to avoid unbounded native multimedia objects
            while len(self._active_audio_players) >= 16:
                old = self._active_audio_players.pop(0)
                self._dispose_audio_entry(old)

            if source.lower().endswith(".wav"):
                from PySide6.QtMultimedia import QSoundEffect
                effect = QSoundEffect(self)
                effect.setSource(QUrl.fromLocalFile(source))
                effect.setVolume(max(0.0, min(1.0, float(volume))))
                started = [False]

                def _on_playing_changed():
                    if effect.isPlaying():
                        started[0] = True
                    elif started[0]:
                        self._remove_audio_entry(effect)

                def _on_status_changed():
                    if effect.status() == QSoundEffect.Status.Error:
                        self._remove_audio_entry(effect)

                effect.playingChanged.connect(_on_playing_changed)
                effect.statusChanged.connect(_on_status_changed)
                self._active_audio_players.append(effect)
                effect.play()
            else:
                from PySide6.QtMultimedia import QMediaPlayer, QAudioOutput
                player = QMediaPlayer(self)
                audio_out = QAudioOutput(self)
                audio_out.setVolume(max(0.0, min(1.0, float(volume))))
                player.setAudioOutput(audio_out)
                player.setSource(QUrl.fromLocalFile(source))
                entry = (player, audio_out)
                started = [False]

                def _on_state_changed(state):
                    if state == QMediaPlayer.PlaybackState.PlayingState:
                        started[0] = True
                    elif state == QMediaPlayer.PlaybackState.StoppedState and started[0]:
                        self._remove_audio_entry(entry)

                def _on_error(*_args):
                    self._remove_audio_entry(entry)

                player.playbackStateChanged.connect(_on_state_changed)
                player.errorOccurred.connect(_on_error)
                self._active_audio_players.append(entry)
                player.play()
        except Exception as e:
            print(f"[ExtensionManager] Audio playback notice: {e}")

    def _dispose_audio_entry(self, entry):
        try:
            if isinstance(entry, tuple):
                player, audio_out = entry
                if player:
                    player.stop()
                    player.deleteLater()
                if audio_out:
                    audio_out.deleteLater()
            elif entry:
                entry.stop()
                entry.deleteLater()
        except Exception:
            pass

    def _remove_audio_entry(self, entry):
        try:
            if entry in self._active_audio_players:
                self._active_audio_players.remove(entry)
        except ValueError:
            pass
        self._dispose_audio_entry(entry)

    @staticmethod
    def _kill_process_tree(proc):
        if proc is None:
            return
        try:
            if proc.poll() is None:
                if sys.platform == "win32":
                    creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
                    subprocess.run(
                        ["taskkill", "/T", "/F", "/PID", str(proc.pid)],
                        capture_output=True,
                        timeout=3.0,
                        creationflags=creationflags,
                    )
                else:
                    proc.kill()
        except Exception:
            try:
                proc.kill()
            except Exception:
                pass

    def shutdown_all(self):
        """Deactivates all extensions, cancels diagnostic subprocesses, and frees audio players on shutdown."""
        with self._diag_lock:
            self._diag_seq += 1
            if self._diag_debounce_timer is not None:
                try:
                    self._diag_debounce_timer.cancel()
                except Exception:
                    pass
                self._diag_debounce_timer = None
            proc = self._active_diag_proc
            self._active_diag_proc = None
        if proc is not None:
            self._kill_process_tree(proc)

        with self._tracked_subproc_lock:
            tracked = list(self._tracked_subprocesses)
            self._tracked_subprocesses.clear()
        for tp in tracked:
            self._kill_process_tree(tp)

        for ext_id in list(self._extensions.keys()):
            ext = self._extensions.get(ext_id)
            if (ext and getattr(ext, "activated", False)) or ext_id in _active_contexts:
                try:
                    self.deactivate_extension(ext_id)
                except Exception:
                    pass

        for ctx_obj in list(_active_contexts.values()):
            try:
                if hasattr(ctx_obj, "mouse") and hasattr(ctx_obj.mouse, "cleanup"):
                    ctx_obj.mouse.cleanup()
                if hasattr(ctx_obj, "timers") and hasattr(ctx_obj.timers, "cleanup"):
                    ctx_obj.timers.cleanup()
            except Exception:
                pass
        _active_contexts.clear()

        for entry in list(self._active_audio_players):
            self._dispose_audio_entry(entry)
        self._active_audio_players.clear()



    def play_tone(self, frequency: int, duration_ms: int):

        pass



    @Slot(result=float)
    def get_music_volume(self) -> float:
        """Returns the current Studio music player volume between 0.0 and 1.0 (or 0-100)."""
        if hasattr(self, "music_player") and self.music_player:
            vol = getattr(self.music_player, "_volume", 0.8)
            return float(vol)
        return 0.8

    @Slot(float, result=bool)
    def set_music_volume(self, volume: float) -> bool:
        """Sets the Studio music player volume. Accepts 0.0-1.0 or 0-100."""
        if hasattr(self, "music_player") and self.music_player:
            val = float(volume)
            if val > 1.0:
                val = val / 100.0
            val = max(0.0, min(1.0, val))
            self.music_player.set_volume(val)
            return True
        return False



    def emit_particles(self, particle_type: str, x: int, y: int, count: int, duration_ms: int):

        self.particleEmitRequested.emit(particle_type, x, y, count, duration_ms)



    def open_file_dialog(self, title: str, filters: list) -> str:

        try:

            from PySide6.QtWidgets import QFileDialog, QApplication

            if QApplication.instance():

                fn, _ = QFileDialog.getOpenFileName(None, title, "", ";;".join(filters))

                return fn

        except Exception:

            pass

        return ""



    def save_file_dialog(self, title: str, default_name: str) -> str:

        try:

            from PySide6.QtWidgets import QFileDialog, QApplication

            if QApplication.instance():

                fn, _ = QFileDialog.getSaveFileName(None, title, default_name)

                return fn

        except Exception:

            pass

        return ""



    def pick_folder_dialog(self, title: str) -> str:

        try:

            from PySide6.QtWidgets import QFileDialog, QApplication

            if QApplication.instance():

                d = QFileDialog.getExistingDirectory(None, title)

                return d

        except Exception:

            pass

        return ""



    def confirm_dialog(self, title: str, message: str) -> bool:

        try:

            from PySide6.QtWidgets import QMessageBox, QApplication

            if QApplication.instance():

                res = QMessageBox.question(None, title, message)

                return res == QMessageBox.Yes

        except Exception:

            pass

        return True



    def show_notification(self, ext_id: str, title: str, message: str, icon: str, sound: Optional[str], actions: list):

        self.notificationRequested.emit(ext_id, title, message, icon, sound or "", actions)

        self.extensionMessageEmitted.emit(ext_id, f"{title}: {message}", "info")



    def run_subprocess(self, cmd, on_output: Optional[Callable] = None, on_exit: Optional[Callable] = None):
        def worker():
            proc = None
            try:
                creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0) if sys.platform == "win32" else 0
                proc = subprocess.Popen(
                    cmd,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    bufsize=1,
                    creationflags=creationflags,
                )
                with self._tracked_subproc_lock:
                    self._tracked_subprocesses.add(proc)
                for line in proc.stdout:
                    if callable(on_output):
                        on_output(line.rstrip())
                proc.wait()
                if callable(on_exit):
                    on_exit(proc.returncode)
            except Exception as e:
                if callable(on_output):
                    on_output(f"Error: {e}")
                if callable(on_exit):
                    on_exit(1)
            finally:
                if proc is not None:
                    with self._tracked_subproc_lock:
                        self._tracked_subprocesses.discard(proc)
                    try:
                        if proc.stdout:
                            proc.stdout.close()
                    except Exception:
                        pass

        th = threading.Thread(target=worker, daemon=True)
        th.start()

        return th



    def get_active_editor_text(self) -> str:

        if callable(self._editor_context_provider):

            return self._editor_context_provider().get("text", "")

        return ""



    def get_active_editor_selection(self) -> str:

        if callable(self._editor_context_provider):

            return self._editor_context_provider().get("selection", "")

        return ""



    def insert_active_editor_text(self, text: str):

        if callable(self._editor_context_provider):

            ctx = self._editor_context_provider()

            if "insert_fn" in ctx and callable(ctx["insert_fn"]):

                ctx["insert_fn"](text)



    def register_editor_change_listener(self, ext_id: str, callback: Callable):
        self._editor_change_listeners.setdefault(ext_id, []).append(callback)

    def register_editor_save_listener(self, ext_id: str, callback: Callable):
        self._editor_save_listeners.setdefault(ext_id, []).append(callback)

    def register_theme_listener(self, ext_id: str, callback: Callable):
        self._theme_listeners.setdefault(ext_id, []).append(callback)

    def notify_editor_change(self, filepath: str, text: str):
        for ext_id, cbs in list(self._editor_change_listeners.items()):
            ext = self.get_extension(ext_id)
            if ext and not ext.enabled:
                continue
            for cb in list(cbs):
                try:
                    cb({"path": filepath, "text": text})
                except Exception as e:
                    print(f"[ExtensionManager] Editor change listener error: {e}")

        # Debounced live extension diagnostics (1.2s idle after typing)
        if filepath and self.has_diagnostic_provider(filepath) and os.path.isfile(filepath):
            with self._diag_lock:
                self._diag_seq += 1
                prev_timer = getattr(self, "_diag_debounce_timer", None)
                if prev_timer is not None:
                    try:
                        prev_timer.cancel()
                    except Exception:
                        pass
                old_proc = self._active_diag_proc
                self._active_diag_proc = None
            if old_proc is not None:
                self._kill_process_tree(old_proc)
            # Restored 1.2s typing debounce so external builds (e.g. dotnet build) don't thrash (FRZ-005)
            debounce_sec = 1.2
            t = threading.Timer(debounce_sec, self._run_extension_diagnostics, args=(filepath, text))
            t.daemon = True
            with self._diag_lock:
                self._diag_debounce_timer = t
            t.start()



    def find_extension_for_file(self, filepath: str):
        if not filepath:
            return None
        curr = os.path.abspath(filepath)
        if os.path.isfile(curr):
            curr = os.path.dirname(curr)
        for _ in range(5):
            manifest = os.path.join(curr, "extension.json")
            if os.path.isfile(manifest):
                try:
                    with open(manifest, "r", encoding="utf-8") as f:
                        data = json.load(f)
                    ext_id = data.get("id") or os.path.basename(curr)
                    return ext_id, curr
                except Exception:
                    pass
            parent = os.path.dirname(curr)
            if parent == curr:
                break
            curr = parent
        for ext in self._extensions.values():
            if ext.path and os.path.abspath(filepath).startswith(os.path.abspath(ext.path)):
                return ext.id, ext.path
        return None

    def reload_extension_by_id(self, ext_id: str, ext_dir: str = None) -> bool:
        ext = self.get_extension(ext_id)
        if ext and ext.activated:
            self.deactivate_extension(ext_id)

        mod_name = f"pod_ext_{ext_id.replace('.', '_')}"
        if mod_name in sys.modules:
            del sys.modules[mod_name]

        # Invalidate any cached submodules
        for k in list(sys.modules.keys()):
            if k.startswith(f"{mod_name}."):
                del sys.modules[k]

        if not ext_dir and ext:
            ext_dir = ext.path

        if ext_dir and os.path.isdir(ext_dir):
            manifest_file = os.path.join(ext_dir, "extension.json")
            if os.path.isfile(manifest_file):
                try:
                    with open(manifest_file, "r", encoding="utf-8") as f:
                        data = json.load(f)
                    user_dir = self.user_extensions_dir if (ext and getattr(ext, "is_user_installed", True)) else self.user_extensions_dir
                    custom_p = self._custom_paths.get(ext_id, "")
                    new_ext = Extension(data, ext_dir, user_dir, custom_path=custom_p)
                    new_ext.enabled = (ext_id not in self._disabled_ids)
                    self._extensions[ext_id] = new_ext
                    if new_ext.enabled:
                        self._register_declarative_contributes(new_ext)
                except Exception as e:
                    print(f"[ExtensionManager] Notice reloading manifest at {manifest_file}: {e}")

        success = self.activate_extension(ext_id)
        self.extensionsChanged.emit()
        name = (self._extensions.get(ext_id).displayName if ext_id in self._extensions else ext_id)
        if success:
            print(f"[ExtensionManager] Extension '{name}' auto-reloaded successfully.")
            self.show_notification(ext_id, "Extension Reloaded", f"Extension '{name}' reloaded successfully.", "check", None, [])
            if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "notificationRequested"):
                self.editor_backend.notificationRequested.emit(f"Extension '{name}' reloaded successfully.", "success", "Extension")
            if hasattr(self, "_terminal_backend") and self._terminal_backend:
                msg_text = f"\r\n\x1b[32;1m[Extension Reloaded]\x1b[0m Extension \x1b[36m'{name}'\x1b[0m reloaded and active.\r\n"
                self._terminal_backend.outputReceived.emit(msg_text)
                self._terminal_backend.sessionOutputReceived.emit(0, msg_text)
        else:
            print(f"[ExtensionManager] Notice: extension '{name}' could not be re-activated.")
            if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "notificationRequested"):
                self.editor_backend.notificationRequested.emit(f"Extension '{name}' reload failed.", "error", "Extension")
        return success

    @Slot(str, result=bool)
    def check_and_reload_extension_file(self, filepath: str) -> bool:
        """Checks if filepath belongs to an extension. If so, reloads/activates it and returns True."""
        if not filepath:
            return False
        try:
            ext_info = self.find_extension_for_file(filepath)
            if ext_info:
                ext_id, ext_dir = ext_info
                name = (self._extensions.get(ext_id).displayName if ext_id in self._extensions else ext_id)
                print(f"[ExtensionManager] Running/Reloading extension '{name}' ({ext_id}) from file: {filepath}")
                self.reload_extension_by_id(ext_id, ext_dir)
                return True
        except BaseException as e:
            import traceback
            tb_str = traceback.format_exc()
            print(f"[ExtensionManager] Error reloading extension for file '{filepath}':\n{tb_str}")
            if hasattr(self, "_terminal_backend") and self._terminal_backend:
                err_text = f"\r\n\x1b[31;1m[Extension Error] Failed to reload extension:\x1b[0m\r\n\x1b[33m{tb_str}\x1b[0m\r\n"
                self._terminal_backend.outputReceived.emit(err_text)
                self._terminal_backend.sessionOutputReceived.emit(0, err_text)
            if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "notificationRequested"):
                self.editor_backend.notificationRequested.emit(f"Extension error: {e}", "error", "Extension")
            return True
        return False

    def notify_editor_save(self, filepath: str):
        prev_timer = getattr(self, "_diag_debounce_timer", None)
        if prev_timer is not None:
            try:
                prev_timer.cancel()
            except Exception:
                pass
            self._diag_debounce_timer = None
        # 1. Hot-reload extension automatically if saved file belongs to an extension
        try:
            ext_info = self.find_extension_for_file(filepath)
            if ext_info:
                ext_id, ext_dir = ext_info
                print(f"[ExtensionManager] Extension file saved: {filepath} -> auto-reloading '{ext_id}'")
                self.reload_extension_by_id(ext_id, ext_dir)
        except BaseException as e:
            import traceback
            tb_str = traceback.format_exc()
            print(f"[ExtensionManager] Error during extension auto-reload on save:\n{tb_str}")
            if hasattr(self, "_terminal_backend") and self._terminal_backend:
                err_text = f"\r\n\x1b[31;1m[Extension Reload Error]\x1b[0m\r\n\x1b[33m{tb_str}\x1b[0m\r\n"
                self._terminal_backend.outputReceived.emit(err_text)
                self._terminal_backend.sessionOutputReceived.emit(0, err_text)
            if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "notificationRequested"):
                self.editor_backend.notificationRequested.emit(f"Extension reload error: {e}", "error", "Extension")

        # 2. Notify registered editor save listeners
        for ext_id, cbs in list(self._editor_save_listeners.items()):
            ext = self.get_extension(ext_id)
            if ext and not ext.enabled:
                continue
            for cb in list(cbs):
                try:
                    cb(filepath)
                except Exception as e:
                    print(f"[ExtensionManager] Editor save listener error: {e}")

        # 3. Dynamically run declarative diagnostics from matching installed extension (or suggest install)
        self.check_project_extension_for_file(filepath)
        self._run_extension_diagnostics(filepath)

    def check_project_extension_for_file(self, filepath: str):
        """Dynamically checks if an installed/enabled extension supports the file/project; if not, suggests installing from marketplace."""
        if not filepath:
            return
        ext_lower = os.path.splitext(filepath)[1].lower()
        if not ext_lower:
            return

        # 1. Check all currently installed & enabled extensions dynamically
        ext_dict = getattr(self, "_extensions", None) or getattr(self, "extensions", {}) or {}
        for ext_obj in ext_dict.values():
            if not getattr(ext_obj, "enabled", True):
                continue
            supported = [e.lower() for e in (getattr(ext_obj, "extensions", []) or [])]
            if ext_lower in supported:
                return

        # 2. Check marketplace catalog dynamically for a matching extension
        if not hasattr(self, "_prompted_missing_exts"):
            self._prompted_missing_exts = set()

        for cat_id, cat_meta in POD_MARKETPLACE_EXTENSIONS.items():
            cat_exts = [e.lower() for e in (cat_meta.get("extensions") or [])]
            if ext_lower in cat_exts:
                if cat_id in self._prompted_missing_exts:
                    return
                self._prompted_missing_exts.add(cat_id)
                ext_name = cat_meta.get("name", cat_id)
                if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "notificationRequested"):
                    self.editor_backend.notificationRequested.emit(
                        f"Install '{ext_name}' in Extensions for {ext_lower} diagnostics & language support.",
                        "info",
                        "Recommended Extension"
                    )
                return

    @Slot(str)
    def check_workspace_recommendations(self, workspace_path: str):
        """Declaratively recommends uninstalled/disabled catalog extensions matching workspaceContains markers."""
        if not workspace_path or not os.path.isdir(workspace_path):
            return
        import glob as _glob
        if not hasattr(self, "_prompted_workspace_recs"):
            self._prompted_workspace_recs = set()
        ext_dict = getattr(self, "_extensions", None) or getattr(self, "extensions", {}) or {}
        for cat_id, cat_meta in POD_MARKETPLACE_EXTENSIONS.items():
            markers = cat_meta.get("workspaceContains") or []
            if not markers:
                continue
            ext_obj = ext_dict.get(cat_id)
            if ext_obj and getattr(ext_obj, "enabled", True):
                continue
            if cat_id in self._prompted_workspace_recs:
                continue
            matched = False
            for marker in markers:
                m_str = str(marker).strip()
                if not m_str:
                    continue
                if any(ch in m_str for ch in ("*", "?")):
                    if _glob.glob(os.path.join(workspace_path, m_str)):
                        matched = True
                        break
                elif os.path.exists(os.path.join(workspace_path, m_str)):
                    matched = True
                    break
            if matched:
                self._prompted_workspace_recs.add(cat_id)
                ext_name = cat_meta.get("name", cat_id)
                if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "notificationRequested"):
                    self.editor_backend.notificationRequested.emit(
                        f"Recommended extension for this workspace: '{ext_name}' ({cat_id}).",
                        "info",
                        "Recommended Extension"
                    )

    @Slot(str, str)
    def log_output(self, channel: str, text: str):
        """VS Code-style Output Channel API: any extension or subsystem can write to the Output tab."""
        if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "outputLogReceived"):
            self.editor_backend.outputLogReceived.emit(str(channel or "Extension"), str(text or ""))

    def has_diagnostic_provider(self, filepath: str) -> bool:
        """Returns True if any enabled extension declares a diagnostics runner for filepath's extension."""
        if not filepath:
            return False
        ext_lower = os.path.splitext(filepath)[1].lower()
        if not ext_lower:
            return False
        ext_dict = getattr(self, "_extensions", None) or getattr(self, "extensions", {}) or {}
        for ext_obj in ext_dict.values():
            if not getattr(ext_obj, "enabled", True):
                continue
            d = getattr(ext_obj, "diagnostics", None)
            if not isinstance(d, dict):
                continue
            supported = [e.lower() for e in (d.get("supportedExtensions") or getattr(ext_obj, "extensions", []) or [])]
            if ext_lower in supported:
                return True
        return False

    @Slot(list, str)
    def publish_diagnostics(self, problems: list, source: str = ""):
        """VS Code-style DiagnosticCollection API: extensions publish problems to the Problems tab."""
        probs = problems if isinstance(problems, list) else []
        self._last_published_diagnostics = probs
        if hasattr(self, "editor_backend") and self.editor_backend and hasattr(self.editor_backend, "diagnosticsUpdated"):
            self.editor_backend.diagnosticsUpdated.emit(probs)

    @Slot(str)
    def run_diagnostics_for_file(self, filepath: str):
        """Public slot to trigger declarative extension diagnostics for a file."""
        self._run_extension_diagnostics(filepath)

    def _run_extension_diagnostics(self, filepath: str, unsaved_text: Optional[str] = None):
        """Runs declarative compiler/linter diagnostics declared by any matching enabled extension."""
        if not filepath or not os.path.isfile(filepath):
            return
        ext_lower = os.path.splitext(filepath)[1].lower()
        if not ext_lower:
            return

        ext_dict = getattr(self, "_extensions", None) or getattr(self, "extensions", {}) or {}
        candidates = []
        for ext_obj in ext_dict.values():
            if not getattr(ext_obj, "enabled", True):
                continue
            d = getattr(ext_obj, "diagnostics", None)
            if not isinstance(d, dict):
                continue
            supported = [e.lower() for e in (d.get("supportedExtensions") or getattr(ext_obj, "extensions", []) or [])]
            if ext_lower in supported:
                ed = getattr(ext_obj, "path", "") or getattr(ext_obj, "directory", "") or ""
                candidates.append((d, ed))

        if not candidates:
            return

        def _find_manifest_root(start_file: str, manifest_list: list):
            if not manifest_list:
                return os.path.dirname(os.path.abspath(start_file)), ""
            c_dir = os.path.dirname(os.path.abspath(start_file))
            norms = [str(m).replace("\\", "/").strip() for m in manifest_list if m]
            for _ in range(7):
                for m in norms:
                    cand_p = os.path.join(c_dir, m.replace("/", os.sep))
                    if os.path.exists(cand_p):
                        return c_dir, cand_p
                try:
                    entries = os.listdir(c_dir)
                except Exception:
                    entries = []
                for fn in entries:
                    fn_l = fn.lower()
                    if any(fn_l == m.lower() or fn_l.endswith(m.lower()) for m in norms):
                        return c_dir, os.path.join(c_dir, fn)
                parent = os.path.dirname(c_dir)
                if parent == c_dir:
                    break
                c_dir = parent
            return "", ""

        # Prefer manifest-specific providers (e.g. Unity when ProjectSettings/ProjectVersion.txt exists)
        diag_spec = None
        ext_dir = ""
        proj_root = ""
        manifest_path = ""
        for d, ed in candidates:
            m_list = d.get("manifests") or []
            if m_list:
                pr, mp = _find_manifest_root(filepath, m_list)
                if mp:
                    diag_spec, ext_dir, proj_root, manifest_path = d, ed, pr, mp
                    break
        if not diag_spec:
            for d, ed in candidates:
                if not (d.get("manifests") or []):
                    diag_spec = d
                    ext_dir = ed
                    proj_root = os.path.dirname(os.path.abspath(filepath))
                    break

        if not diag_spec:
            return
        cmd_name = diag_spec.get("command", "")
        if not cmd_name or not shutil.which(cmd_name):
            return

        with self._diag_lock:
            self._diag_seq += 1
            my_seq = self._diag_seq
            old_proc = self._active_diag_proc
            self._active_diag_proc = None
        if old_proc is not None:
            self._kill_process_tree(old_proc)

        def _worker():
            temp_buf_path = ""
            proc = None
            try:
                args = [
                    str(a)
                    .replace("${manifest}", manifest_path)
                    .replace("${filePath}", os.path.abspath(filepath))
                    .replace("${projectRoot}", proj_root)
                    .replace("${extensionDir}", ext_dir)
                    for a in (diag_spec.get("args") or [])
                ]
                env = os.environ.copy()
                for ek, ev in (diag_spec.get("env") or {}).items():
                    env[str(ek)] = str(ev)
                if unsaved_text is not None:
                    import tempfile
                    tf = tempfile.NamedTemporaryFile(mode="w", suffix=ext_lower, delete=False, encoding="utf-8")
                    tf.write(unsaved_text)
                    tf.close()
                    temp_buf_path = tf.name
                    env["POD_BUFFER_FILE"] = temp_buf_path
                    env["DGX_BUFFER_FILE"] = temp_buf_path
                    env["POD_TARGET_FILE"] = os.path.abspath(filepath)
                    env["DGX_TARGET_FILE"] = os.path.abspath(filepath)

                startupinfo = None
                if hasattr(subprocess, "STARTUPINFO"):
                    startupinfo = subprocess.STARTUPINFO()
                    startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW

                with self._diag_lock:
                    if my_seq != self._diag_seq:
                        return
                proc = subprocess.Popen(
                    [cmd_name] + args,
                    cwd=proj_root,
                    env=env,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    text=True,
                    startupinfo=startupinfo
                )
                with self._diag_lock:
                    if my_seq != self._diag_seq:
                        try:
                            proc.kill()
                        except Exception:
                            pass
                        return
                    self._active_diag_proc = proc

                try:
                    stdout_data, stderr_data = proc.communicate(timeout=20.0)
                except subprocess.TimeoutExpired:
                    self._kill_process_tree(proc)
                    try:
                        stdout_data, stderr_data = proc.communicate(timeout=2.0)
                    except Exception:
                        stdout_data, stderr_data = "", ""
                    with self._diag_lock:
                        if my_seq != self._diag_seq:
                            return
                    raise subprocess.TimeoutExpired(cmd_name, 20.0)

                with self._diag_lock:
                    if my_seq != self._diag_seq:
                        return

                output = (stdout_data or "") + "\n" + (stderr_data or "")
                pattern = diag_spec.get("regex", "")
                groups = diag_spec.get("groups", {})
                source_label = diag_spec.get("source", cmd_name)
                problems = []
                if pattern:
                    seen_diag = set()
                    for m in re.finditer(pattern, output):
                        f_raw = m.group(groups.get("file", 1)).strip()
                        l_num = int(m.group(groups.get("line", 2)))
                        c_num = int(m.group(groups.get("column", 3)))
                        sev = m.group(groups.get("severity", 4)).lower() if "severity" in groups else "error"
                        code = m.group(groups.get("code")) if "code" in groups and groups["code"] else ""
                        msg = m.group(groups.get("message", 5)).strip()
                        full_p = f_raw if os.path.isabs(f_raw) else os.path.join(proj_root, f_raw)
                        if temp_buf_path and os.path.normcase(os.path.abspath(full_p)) == os.path.normcase(os.path.abspath(temp_buf_path)):
                            full_p = os.path.abspath(filepath)
                        key = (os.path.normcase(full_p), l_num, c_num, code, msg)
                        if key in seen_diag:
                            continue
                        seen_diag.add(key)
                        problems.append({
                            "file": os.path.basename(full_p),
                            "filePath": full_p,
                            "line": l_num,
                            "column": c_num,
                            "length": 4,
                            "message": f"[{code}] {msg}" if code else msg,
                            "severity": sev,
                            "source": source_label
                        })
                if output.strip():
                    self.log_output(source_label, output.strip())
                else:
                    self.log_output(source_label, f"{os.path.basename(filepath)}: 0 problems")
                self.publish_diagnostics(problems, source_label)
            except Exception as ex:
                with self._diag_lock:
                    stale = (my_seq != self._diag_seq)
                if not stale:
                    self.log_output("Diagnostics", f"Diagnostics notice: {ex}")
                    print(f"[ExtensionManager] Diagnostics notice: {ex}")
            finally:
                with self._diag_lock:
                    if proc is not None and self._active_diag_proc is proc:
                        self._active_diag_proc = None
                if temp_buf_path and os.path.exists(temp_buf_path):
                    try:
                        os.unlink(temp_buf_path)
                    except Exception:
                        pass

        threading.Thread(target=_worker, daemon=True).start()



    def get_theme_color(self, token: str) -> str:

        # Default Obsidian tokens

        defaults = {

            "accent": "#0078d4",

            "bgRoot": "#181818",

            "bgEditor": "#1e1e1e",

            "bgSurface": "#252526",

            "bgSurfaceHover": "#2a2d2e",

            "bgSurfaceActive": "#37373d",

            "borderSubtle": "#282828",

            "borderNormal": "#333333",

            "textPrimary": "#cccccc",

            "textBright": "#ffffff",

            "textSecondary": "#858585"

        }

        return defaults.get(token, "#0078d4")







def _load_marketplace_catalog() -> Dict[str, Dict[str, Any]]:
    cat_file = os.path.join(os.path.dirname(os.path.abspath(__file__)), "marketplace_catalog.json")
    if os.path.isfile(cat_file):
        try:
            with open(cat_file, "r", encoding="utf-8") as f:
                data = json.load(f)
            if isinstance(data, dict):
                return data
        except Exception as e:
            print(f"[ExtensionManager] Notice loading marketplace_catalog.json: {e}")
    return {}


POD_MARKETPLACE_EXTENSIONS: Dict[str, Dict[str, Any]] = _load_marketplace_catalog()
DGX_MARKETPLACE_EXTENSIONS = POD_MARKETPLACE_EXTENSIONS



classify_failure = ExtensionManager.classify_failure



__all__ = [

    "ExtensionManager",

    "CommandRecord",

    "RecoverySession",

    "validate_ai_plan_response",

    "classify_failure",

    "POD_MARKETPLACE_EXTENSIONS",
    "DGX_MARKETPLACE_EXTENSIONS"

]





