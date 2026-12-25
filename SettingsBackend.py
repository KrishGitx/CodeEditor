"""
SettingsBackend.py - Persistent User Preferences Manager for POD Studio
Automatically saves and restores settings (theme, volume, editor config, shortcuts, layout) to JSON.
"""

import os
import json
import copy
import tempfile
import threading
from pathlib import Path
from PySide6.QtCore import QObject, Signal, Slot, QTimer, QCoreApplication, QThread, QUrl
from HighlighterEngine import DEFAULT_THEME as _DEFAULT_THEME

APP_NAME       = "POD Studio"
APP_CONFIG_DIR = ".pod_studio"   # kept as-is to avoid breaking existing installs

_DEFAULT_EXPLORER_WIDTH    = 260
_DEFAULT_RIGHT_PANEL_WIDTH = 340

_DEFAULT_RADIAL_ITEMS = [
    { "slot": 1, "id": "format", "label": "Formatter", "icon": "sparkles", "shortcut": "Shift+Alt+F", "custom": False, "action": "" },
    { "slot": 2, "id": "run",    "label": "Run",       "icon": "play",     "shortcut": "F5",           "custom": False, "action": "" },
    { "slot": 3, "id": "copy",   "label": "Copy",      "icon": "copy",     "shortcut": "Ctrl+C",       "custom": False, "action": "" },
    { "slot": 4, "id": "cut",    "label": "Cut",       "icon": "close",    "shortcut": "Ctrl+X",       "custom": False, "action": "" },
    { "slot": 5, "id": "paste",  "label": "Paste",     "icon": "file",     "shortcut": "Ctrl+V",       "custom": False, "action": "" },
    { "slot": 6, "id": "undo",   "label": "Undo",      "icon": "undo",     "shortcut": "Ctrl+Z",       "custom": False, "action": "" },
    { "slot": 7, "id": "find",   "label": "Find",      "icon": "search",   "shortcut": "Ctrl+F",       "custom": False, "action": "" }
]


class SettingsBackend(QObject):
    settingsLoaded = Signal(str)
    settingChanged = Signal(str, str)
    recentProjectsChanged = Signal(list)
    iconThemeChanged = Signal()
    availableThemesChanged = Signal(list)

    def __init__(self):
        super().__init__()
        # Store settings in user home directory under .pod_studio/settings.json (with migration from legacy .dgx_studio)
        legacy_dir = Path.home() / ".dgx_studio"
        self.config_dir = Path.home() / ".pod_studio"
        self.config_file = self.config_dir / "settings.json"
        self.icon_theme_file = self.config_dir / "icon_theme.json"
        self._session_io_lock = threading.Lock()
        self._settings_io_lock = threading.Lock()
        self._settings_state_lock = threading.Lock()
        self._save_dirty = False
        self._save_thread = None
        self._save_timer = QTimer(self)
        self._save_timer.setSingleShot(True)
        self._save_timer.setInterval(150)
        self._save_timer.timeout.connect(self._start_async_save)

        if not self.config_file.exists() and (legacy_dir / "settings.json").exists():
            try:
                self.config_dir.mkdir(parents=True, exist_ok=True)
                import shutil
                shutil.copy2(legacy_dir / "settings.json", self.config_file)
            except Exception as e:
                print(f"[SettingsBackend] Migration notice: {e}")
        elif not self.config_file.exists() and legacy_dir.exists():
            self.config_dir = legacy_dir
            self.config_file = legacy_dir / "settings.json"
            self.icon_theme_file = legacy_dir / "icon_theme.json"

        self.settings = self._load_default_settings()
        self._load_from_disk()
        self._ensure_default_icon_theme()

    def _load_default_settings(self):
        return {
            "theme": _DEFAULT_THEME,
            "music_volume": 75,
            "music_loop": False,
            "music_shuffle": False,
            "editor_font_size": 13,
            "enable_word_wrap": False,
            "enable_minimap": True,
            "enable_line_numbers": True,
            "enable_ai": True,
            "html_run_target": "built_in",
            "tab_size": 4,
            "ui_density": "compact",
            "context_menu_style": "radial",
            "explorer_width": _DEFAULT_EXPLORER_WIDTH,
            "right_panel_width": _DEFAULT_RIGHT_PANEL_WIDTH,
            "explorer_visible": True,
            "terminal_visible": False,
            "ai_visible": False,
            "music_visible": True,
            "shortcuts": {
                "shortcutNewFile": "Ctrl+N",
                "shortcutOpenFile": "Ctrl+O",
                "shortcutOpenFolder": "Ctrl+Shift+O",
                "shortcutSave": "Ctrl+S",
                "shortcutSaveAs": "Ctrl+Shift+S",
                "shortcutCloseTab": "Ctrl+W",
                "shortcutFind": "Ctrl+F",
                "shortcutReplace": "Ctrl+H",
                "shortcutRun": "F5",
                "shortcutToggleExplorer": "Ctrl+B",
                "shortcutToggleTerminal": "Ctrl+`",
                "shortcutFormat": "Shift+Alt+F",
                "shortcutZenMode": "Ctrl+Shift+Z",
                "shortcutSettings": "Ctrl+,",
                "shortcutToggleAI": "Ctrl+Shift+A",
                "shortcutToggleMusic": "Ctrl+Shift+M",
                "shortcutComment": "Ctrl+/",
                "shortcutWhiteboard": "Ctrl+Alt+W"
            }
        }

    def _load_from_disk(self):
        if self.config_file.exists():
            try:
                with open(self.config_file, "r", encoding="utf-8") as f:
                    data = json.load(f)
                    if isinstance(data, dict):
                        self.settings.update(data)
            except Exception as e:
                print(f"[SettingsBackend] Error reading {self.config_file}: {e}")

    def _write_snapshot_atomic(self, snapshot):
        tmp_path = None
        try:
            self.config_dir.mkdir(parents=True, exist_ok=True)
            with self._settings_io_lock:
                fd, tmp_path = tempfile.mkstemp(
                    prefix=".settings_", suffix=".tmp", dir=str(self.config_dir)
                )
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    json.dump(snapshot, f, indent=2)
                    f.flush()
                    os.fsync(f.fileno())
                os.replace(tmp_path, self.config_file)
                tmp_path = None
        except Exception as e:
            print(f"[SettingsBackend] Error writing {self.config_file}: {e}")
        finally:
            if tmp_path and os.path.exists(tmp_path):
                try:
                    os.unlink(tmp_path)
                except Exception:
                    pass

    def _start_async_save(self):
        with self._settings_state_lock:
            if not self._save_dirty:
                return
            self._save_dirty = False
            snapshot = copy.deepcopy(self.settings)

        def _worker():
            self._write_snapshot_atomic(snapshot)
            # If more edits arrived while writing, ensure they are flushed
            with self._settings_state_lock:
                still_dirty = self._save_dirty
                if still_dirty:
                    self._save_dirty = False
                    next_snap = copy.deepcopy(self.settings)
                else:
                    next_snap = None
            if next_snap is not None:
                self._write_snapshot_atomic(next_snap)

        t = threading.Thread(target=_worker, daemon=True)
        self._save_thread = t
        t.start()

    def _save_to_disk(self):
        with self._settings_state_lock:
            self._save_dirty = True
        app = QCoreApplication.instance()
        if app is not None and QThread.currentThread() == self.thread():
            self._save_timer.start()
        elif app is not None:
            # Called from non-GUI thread; write snapshot atomically right away
            with self._settings_state_lock:
                self._save_dirty = False
                snapshot = copy.deepcopy(self.settings)
            self._write_snapshot_atomic(snapshot)
        else:
            with self._settings_state_lock:
                self._save_dirty = False
                snapshot = copy.deepcopy(self.settings)
            self._write_snapshot_atomic(snapshot)

    def flush_settings(self):
        """Synchronously flushes any pending debounced settings to disk (used on shutdown)."""
        try:
            if self._save_timer.isActive():
                self._save_timer.stop()
        except Exception:
            pass
        t = self._save_thread
        if t is not None and t.is_alive():
            t.join(timeout=2.0)
        with self._settings_state_lock:
            if not self._save_dirty:
                return
            self._save_dirty = False
            snapshot = copy.deepcopy(self.settings)
        self._write_snapshot_atomic(snapshot)

    @staticmethod
    def _parse_setting_value(value):
        if not isinstance(value, str):
            return value
        try:
            return json.loads(value)
        except Exception:
            low = value.lower()
            if low == "true":
                return True
            if low == "false":
                return False
            try:
                return int(value)
            except ValueError:
                try:
                    return float(value)
                except ValueError:
                    return value

    def _apply_setting(self, key, raw_value):
        parsed = self._parse_setting_value(raw_value)
        with self._settings_state_lock:
            has_key = key in self.settings
            old_val = self.settings.get(key)
            changed = (not has_key) or (type(old_val) is not type(parsed)) or (old_val != parsed)
            if changed:
                self.settings[key] = parsed
        return changed, parsed

    @Slot(str, str, result=str)
    def get_value(self, key, default=""):
        val = self.settings.get(key, default)
        if isinstance(val, (dict, list)):
            return json.dumps(val)
        return str(val)

    @Slot(str, str)
    def set_value(self, key, value):
        changed, parsed = self._apply_setting(key, value)
        if changed:
            self._save_to_disk()
            self.settingChanged.emit(key, str(parsed))

    @Slot("QVariantMap")
    def set_values(self, values):
        if not isinstance(values, dict) or not values:
            return
        changed_items = []
        for key, raw_val in values.items():
            changed, parsed = self._apply_setting(str(key), raw_val)
            if changed:
                changed_items.append((str(key), parsed))
        if changed_items:
            self._save_to_disk()
            for key, parsed in changed_items:
                self.settingChanged.emit(key, str(parsed))

    @Slot(result=str)
    def get_all_settings_json(self):
        return json.dumps(self.settings)

    @Slot(str)
    def save_all_settings_json(self, json_str):
        try:
            data = json.loads(json_str)
            if isinstance(data, dict):
                self.settings.update(data)
                self._save_to_disk()
        except Exception as e:
            print(f"[SettingsBackend] Failed to update settings from JSON: {e}")

    @Slot(str)
    def add_recent_project(self, folder_path):
        if not folder_path or not folder_path.strip():
            return
        clean_path = folder_path.replace("file:///", "").strip()
        if not os.path.exists(clean_path):
            return

        name = os.path.basename(os.path.normpath(clean_path)) or clean_path
        recent = self.settings.get("recent_projects", [])
        if not isinstance(recent, list):
            recent = []

        # Remove existing instance of same path
        recent = [p for p in recent if isinstance(p, dict) and os.path.normpath(p.get("path", "")) != os.path.normpath(clean_path)]
        recent.insert(0, {
            "name": name,
            "path": clean_path
        })
        recent = recent[:12]  # Keep up to 12 recent projects
        self.settings["recent_projects"] = recent
        self._save_to_disk()
        self.recentProjectsChanged.emit(recent)

    @Slot(result=list)
    def get_recent_projects(self):
        recent = self.settings.get("recent_projects", [])
        if not isinstance(recent, list):
            return []
        import time as _t
        key = tuple((p.get("path", "") if isinstance(p, dict) else "") for p in recent)
        now = _t.monotonic()
        cache = getattr(self, "_recent_projects_cache", None)
        if cache and cache[0] == key and (now - cache[1]) < 15.0:
            return list(cache[2])
        # Filter existing directories
        valid = []
        for p in recent:
            if isinstance(p, dict) and "path" in p and os.path.exists(p["path"]):
                valid.append(p)
        self._recent_projects_cache = (key, now, list(valid))
        return valid

    def _atomic_write_text(self, target_path, content: str):
        import tempfile
        target = str(target_path)
        parent = os.path.dirname(target)
        os.makedirs(parent, exist_ok=True)
        tmp_path = None
        try:
            with tempfile.NamedTemporaryFile(
                "w", encoding="utf-8", dir=parent, prefix=".tmp_", suffix=".json", delete=False
            ) as tmp:
                tmp_path = tmp.name
                tmp.write(content)
                tmp.flush()
                os.fsync(tmp.fileno())
            os.replace(tmp_path, target)
        finally:
            if tmp_path and os.path.exists(tmp_path):
                try:
                    os.unlink(tmp_path)
                except Exception:
                    pass

    def _workspace_session_path(self, norm_key: str):
        import hashlib
        digest = hashlib.sha1(norm_key.encode("utf-8")).hexdigest()[:16]
        return self.config_dir / "workspace_sessions" / f"{digest}.json"

    @Slot(str)
    def save_session_state(self, session_json):
        def _write():
            try:
                data = json.loads(session_json)
                session_file = self.config_dir / "session_state.json"
                payload = json.dumps(data, indent=2)
                with self._session_io_lock:
                    self._atomic_write_text(session_file, payload)
            except Exception as e:
                print(f"[SettingsBackend] Error saving session state: {e}")

        threading.Thread(target=_write, daemon=True).start()

    @Slot(result=str)
    def get_session_state(self):
        session_file = self.config_dir / "session_state.json"
        if session_file.exists():
            try:
                with open(session_file, "r", encoding="utf-8") as f:
                    return f.read()
            except Exception as e:
                print(f"[SettingsBackend] Error reading session state: {e}")
        return "{}"

    @Slot(str, str)
    def save_project_session(self, project_path: str, session_json: str):
        if not project_path or not session_json:
            return
        try:
            norm_key = os.path.normpath(project_path).lower()
            data = json.loads(session_json)
            if not isinstance(data, dict) or not data.get("tabs"):
                return
            ws_file = self._workspace_session_path(norm_key)
            payload = json.dumps({"workspace": norm_key, "session": data}, indent=2)
            with self._session_io_lock:
                self._atomic_write_text(ws_file, payload)
        except Exception as e:
            print(f"[SettingsBackend] Error saving project session: {e}")

    @Slot(str, result=str)
    def get_project_session(self, project_path: str) -> str:
        if not project_path:
            return "{}"
        try:
            norm_key = os.path.normpath(project_path).lower()
            ws_file = self._workspace_session_path(norm_key)
            with self._session_io_lock:
                if ws_file.exists():
                    with open(ws_file, "r", encoding="utf-8") as f:
                        rec = json.load(f)
                    if isinstance(rec, dict) and "session" in rec:
                        return json.dumps(rec["session"])
                    return json.dumps(rec)
                # Backward-compatible read fallback from legacy monolithic file
                sessions_file = self.config_dir / "workspace_sessions.json"
                if sessions_file.exists():
                    with open(sessions_file, "r", encoding="utf-8") as f:
                        all_sessions = json.load(f)
                    if isinstance(all_sessions, dict) and norm_key in all_sessions:
                        return json.dumps(all_sessions[norm_key])
        except Exception as e:
            print(f"[SettingsBackend] Error reading project session: {e}")
        return "{}"

    @Slot()
    def clear_session_state(self):
        session_file = self.config_dir / "session_state.json"
        if session_file.exists():
            try:
                session_file.unlink()
            except Exception as e:
                print(f"[SettingsBackend] Error clearing session state: {e}")

    @Slot(result=list)
    def get_radial_menu_config(self):
        default_items = _DEFAULT_RADIAL_ITEMS
        saved = self.settings.get("radial_menu_items")
        if isinstance(saved, list) and len(saved) > 0:
            return saved
        return default_items

    @Slot(str)
    def save_radial_menu_config(self, config_json):
        try:
            items = json.loads(config_json)
            if isinstance(items, list):
                self.settings["radial_menu_items"] = items
                self._save_to_disk()
                self.settingChanged.emit("radial_menu_items", config_json)
        except Exception as e:
            print(f"[SettingsBackend] Error saving radial menu config: {e}")

    @Slot(result=list)
    def reset_radial_menu_config(self):
        default_items = _DEFAULT_RADIAL_ITEMS
        self.settings["radial_menu_items"] = default_items
        self._save_to_disk()
        self.settingChanged.emit("radial_menu_items", json.dumps(default_items))
        return default_items

    @Slot(result=list)
    def get_custom_actions(self):
        saved = self.settings.get("radial_custom_actions")
        if isinstance(saved, list):
            normalized = []
            for item in saved:
                if isinstance(item, dict):
                    it = dict(item)
                    label_val = it.get("label") or it.get("name") or "Custom Action"
                    it["label"] = label_val
                    it["name"] = label_val

                    type_val = it.get("action_type") or it.get("type") or "bash"
                    it["action_type"] = type_val.lower()
                    it["type"] = type_val.lower()

                    # Extract commands list
                    raw_cmds = it.get("commands")
                    if isinstance(raw_cmds, list) and raw_cmds:
                        cmds = [str(c).strip() for c in raw_cmds if str(c).strip()]
                    elif "command" in it and isinstance(it["command"], str):
                        cmds = [it["command"].strip()]
                    elif "action" in it and isinstance(it["action"], str):
                        cmds = [line.strip() for line in it["action"].split("\n") if line.strip()]
                    else:
                        cmds = []

                    it["commands"] = cmds
                    it["action"] = "\n".join(cmds)
                    it["custom"] = True
                    it["shortcut"] = "CMD" if it["action_type"] == "cmd" else "Bash"
                    normalized.append(it)
            return normalized
        return []

    @Slot(str)
    def save_custom_actions(self, custom_actions_json):
        try:
            items = json.loads(custom_actions_json)
            if isinstance(items, list):
                normalized = []
                for item in items:
                    if isinstance(item, dict):
                        it = dict(item)
                        label_val = it.get("label") or it.get("name") or "Custom Action"
                        it["label"] = label_val
                        it["name"] = label_val
                        type_val = it.get("action_type") or it.get("type") or "bash"
                        it["action_type"] = type_val.lower()
                        it["type"] = type_val.lower()

                        raw_cmds = it.get("commands")
                        if isinstance(raw_cmds, list) and raw_cmds:
                            cmds = [str(c).strip() for c in raw_cmds if str(c).strip()]
                        elif "command" in it and isinstance(it["command"], str):
                            cmds = [it["command"].strip()]
                        elif "action" in it and isinstance(it["action"], str):
                            cmds = [line.strip() for line in it["action"].split("\n") if line.strip()]
                        else:
                            cmds = []

                        it["commands"] = cmds
                        it["action"] = "\n".join(cmds)
                        it["custom"] = True
                        it["shortcut"] = "CMD" if it["action_type"] == "cmd" else "Bash"
                        normalized.append(it)

                self.settings["radial_custom_actions"] = normalized
                self._save_to_disk()
                self.settingChanged.emit("radial_custom_actions", json.dumps(normalized))
        except Exception as e:
            print(f"[SettingsBackend] Error saving custom actions: {e}")

    def _get_theme_dirs(self):
        dirs = []
        app_themes = Path(__file__).parent / "themes"
        if app_themes.exists() and app_themes.is_dir():
            dirs.append(app_themes)
        user_themes = self.config_dir / "themes"
        if user_themes.exists() and user_themes.is_dir():
            dirs.append(user_themes)
        for extra in [Path.home() / ".pod_studio" / "themes", Path.home() / ".dgx_studio" / "themes"]:
            if extra.exists() and extra.is_dir() and extra not in dirs:
                dirs.append(extra)
        return dirs

    @Slot(result=str)
    def get_saved_theme_data(self):
        saved_theme = self.get_value("theme", _DEFAULT_THEME)
        return self.get_theme_data(saved_theme)

    @Slot(result=str)
    def get_saved_theme_name(self):
        return self.get_value("theme", _DEFAULT_THEME)

    @Slot(result=list)
    def get_available_themes(self):
        themes = []
        seen_ids = set()
        for tdir in self._get_theme_dirs():
            try:
                for file_path in sorted(tdir.glob("*.json")):
                    try:
                        with open(file_path, "r", encoding="utf-8") as f:
                            data = json.load(f)
                        tid = str(data.get("id", file_path.stem)).lower()
                        if tid in seen_ids:
                            continue
                        seen_ids.add(tid)

                        # Dynamically classify category from JSON metadata or palette characteristics
                        explicit_cat = str(data.get("category", "")).lower().strip()
                        if explicit_cat in ("plain", "gradients", "theme"):
                            category = explicit_cat
                        elif data.get("gradientColors") or "glass" in tid or "gradient" in tid or "aurora" in tid:
                            category = "gradients"
                        else:
                            category = "theme"

                        # Extract dynamic palette matching the actual theme's own surface & accent colors
                        base_col = str(data.get("color", data.get("bgEditor", data.get("bgRoot", "#181818"))))
                        # Strip alpha if 8-digit hex (#AARRGGBB -> #RRGGBB) so liquid is rich and visible
                        if len(base_col) == 9 and base_col.startswith("#"):
                            base_col = "#" + base_col[3:]
                        surf_col = str(data.get("bgSurface", data.get("bgPanel", base_col)))
                        if len(surf_col) == 9 and surf_col.startswith("#"):
                            surf_col = "#" + surf_col[3:]
                        accent_col = str(data.get("accent", "#38bdf8"))
                        kw_col = str(data.get("synKeyword", data.get("terminalPrompt", accent_col)))

                        if data.get("palette"):
                            palette = [str(c) for c in data.get("palette") if c][:4]
                        elif data.get("gradientColors"):
                            palette = [str(c) for c in data.get("gradientColors") if c][:4]
                        elif category == "plain":
                            palette = [base_col, surf_col, accent_col]
                        else:
                            palette = [base_col, accent_col, kw_col]
                        if not palette:
                            palette = [base_col]

                        entry = {
                            "id": tid,
                            "name": str(data.get("name", file_path.stem.capitalize())),
                            "color": str(data.get("color", data.get("bgRoot", "#181818"))),
                            "bgEditor": str(data.get("bgEditor", data.get("bgRoot", "#181818"))),
                            "accent": str(data.get("accent", "#38bdf8")),
                            "type": str(data.get("type", "dark")),
                            "category": category,
                            "palette": palette,
                        }
                        if data.get("windowBackdrop"):
                            entry["windowBackdrop"] = data.get("windowBackdrop")
                        themes.append(entry)
                    except Exception as err:
                        print(f"[SettingsBackend] Error reading theme file {file_path}: {err}")
            except Exception as e:
                print(f"[SettingsBackend] Error listing themes in {tdir}: {e}")
        return themes

    def _find_theme_file(self, name: str):
        target_name = (name or _DEFAULT_THEME).lower().strip()
        for tdir in self._get_theme_dirs():
            direct_file = tdir / f"{target_name}.json"
            if direct_file.exists():
                return direct_file
            try:
                for file_path in tdir.glob("*.json"):
                    if file_path.stem.lower() == target_name:
                        return file_path
            except Exception:
                pass
        return None

    @Slot(str, str, result=str)
    def get_theme_asset_url(self, theme_id: str, rel_path: str) -> str:
        if not rel_path or not isinstance(rel_path, str):
            return ""
        clean_rel = rel_path.replace("\\", "/").lstrip("/")
        if ".." in clean_rel.split("/"):
            return ""
        theme_file = self._find_theme_file(theme_id)
        if not theme_file:
            return ""
        try:
            base_dir = theme_file.parent.resolve()
            asset_path = (base_dir / clean_rel).resolve()
            if asset_path != base_dir and base_dir not in asset_path.parents:
                return ""
            if asset_path.exists() and asset_path.is_file():
                return QUrl.fromLocalFile(str(asset_path)).toString()
        except Exception as err:
            print(f"[SettingsBackend] Error resolving theme asset {theme_id}/{rel_path}: {err}")
        return ""

    @Slot(str, result=str)
    def get_theme_data(self, name: str):
        theme_file = self._find_theme_file(name)
        if theme_file is not None:
            try:
                with open(theme_file, "r", encoding="utf-8") as f:
                    return f.read()
            except Exception as err:
                print(f"[SettingsBackend] Error reading {theme_file}: {err}")

        # Fallback to glass.json (default preserved theme) if requested theme was removed
        fallback_file = self._find_theme_file(_DEFAULT_THEME) or self._find_theme_file("glass")
        if fallback_file is not None:
            try:
                with open(fallback_file, "r", encoding="utf-8") as f:
                    return f.read()
            except Exception:
                pass
        return "{}"

    def _ensure_default_icon_theme(self):
        try:
            if not self.icon_theme_file.exists():
                self.config_dir.mkdir(parents=True, exist_ok=True)
                default_theme = {
                    "themeName": "Pod Material Colorful",
                    "description": "Customizable Icon Theme for Pod Studio. Add, edit, or customize folder and file colors/icons below.",
                    "folders": {
                        "assets": { "color": "#f59e0b", "icon": "folder" },
                        "scripts": { "color": "#06b6d4", "icon": "folder" },
                        "scenes": { "color": "#a855f7", "icon": "folder" },
                        "packages": { "color": "#3b82f6", "icon": "folder" },
                        ".vscode": { "color": "#38bdf8", "icon": "folder" },
                        "misc": { "color": "#f97316", "icon": "folder" },
                        "npc": { "color": "#10b981", "icon": "folder" },
                        "player": { "color": "#10b981", "icon": "folder" },
                        "behaviours": { "color": "#14b8a6", "icon": "folder" },
                        "core": { "color": "#6366f1", "icon": "folder" },
                        "prefabs": { "color": "#059669", "icon": "folder" },
                        "materials": { "color": "#ec4899", "icon": "folder" },
                        "audio": { "color": "#d946ef", "icon": "folder" },
                        "urp": { "color": "#9333ea", "icon": "folder" },
                        "editor": { "color": "#eab308", "icon": "folder" },
                        "tests": { "color": "#22c55e", "icon": "folder" },
                        "docs": { "color": "#0284c7", "icon": "folder" }
                    },
                    "files": {
                        "cs": { "color": "#38bdf8", "icon": "file-code" },
                        "sln": { "color": "#a855f7", "icon": "file-code" },
                        "slnx": { "color": "#a855f7", "icon": "file-code" },
                        "csproj": { "color": "#a855f7", "icon": "file-code" },
                        "unity": { "color": "#10b981", "icon": "file-code" },
                        "prefab": { "color": "#10b981", "icon": "file-code" },
                        "mat": { "color": "#10b981", "icon": "file-code" },
                        "shader": { "color": "#10b981", "icon": "file-code" },
                        "py": { "color": "#38bdf8", "icon": "file-code" },
                        "js": { "color": "#facc15", "icon": "file-code" },
                        "ts": { "color": "#3b82f6", "icon": "file-code" },
                        "cpp": { "color": "#60a5fa", "icon": "file-code" },
                        "json": { "color": "#facc15", "icon": "file-code" }
                    }
                }
                with open(self.icon_theme_file, "w", encoding="utf-8") as f:
                    json.dump(default_theme, f, indent=2)
        except Exception as e:
            print(f"[SettingsBackend] Error creating default icon_theme.json: {e}")

    @Slot(result=str)
    def get_icon_theme_json(self) -> str:
        if self.icon_theme_file.exists():
            try:
                with open(self.icon_theme_file, "r", encoding="utf-8") as f:
                    return f.read()
            except Exception as e:
                print(f"[SettingsBackend] Error reading icon_theme.json: {e}")
        return "{}"

    @Slot(str, result=bool)
    def save_icon_theme_json(self, content: str) -> bool:
        try:
            parsed = json.loads(content)
            with open(self.icon_theme_file, "w", encoding="utf-8") as f:
                json.dump(parsed, f, indent=2)
            self.iconThemeChanged.emit()
            return True
        except Exception as e:
            print(f"[SettingsBackend] Error saving icon_theme.json: {e}")
            return False

    @Slot(result=str)
    def get_icon_theme_file_path(self) -> str:
        return str(self.icon_theme_file).replace("\\", "/")


