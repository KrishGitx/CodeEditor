import os
import re
import threading
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Dict, List, Set, Any, Optional

_WORD_TOKEN_RE = re.compile(r'[A-Z]+(?=[A-Z][a-z]|\d|$)|[A-Z]?[a-z]+|\d+')

COMPLETION_MAX_FILES      = 600      # Override with SettingsBackend key "completion.maxFiles"
COMPLETION_MAX_FILE_BYTES = 160_000  # Override with SettingsBackend key "completion.maxFileBytes"

class ProjectCompletionEngine:
    """
    Universal multi-language project symbol indexer and dynamic completion engine.
    100% dynamic: harvests symbols and dependencies across any framework or language:
    C# (.NET / Unity / Godot C#), Rust (Cargo), Godot (GDScript),
    TypeScript / JavaScript (React / Next.js / Astro / Vue), C++ (Unreal Engine), Python, etc.
    Extracts:
      - Types / Classes / Structs / Traits / Interfaces / Enums
      - Functions / Methods / Properties / Fields
      - Variable declarations and inferred types
      - Multi-level chained dot-access traversal and duck typing
      - Dynamic library manifest and documentation crawlers (.xml, .d.ts, Cargo.toml, .csproj, project.godot, etc.)
    """

    IGNORED_DIRS = {
        ".git", ".svn", ".hg", "node_modules", "target", "bin", "obj",
        ".godot", "build", "dist", ".idea", ".vscode", "__pycache__",
        "temp", "logs", ".gradle"
    }

    SUPPORTED_EXTS = {
        ".rs", ".gd", ".cs", ".py", ".cpp", ".c", ".h", ".hpp",
        ".ts", ".js", ".tsx", ".jsx", ".go", ".lua", ".zig", ".qml", ".astro", ".vue"
    }

    # Generic standard profiles (clean baseline, no hardcoded framework tables)
    STANDARD_PROFILES: Dict[str, Dict[str, Any]] = {}

    # High-precision type and class member registry across engines and languages
    COMMON_TYPE_MEMBERS: Dict[str, Dict[str, List[tuple]]] = {}

    def __init__(self):
        self.lock = threading.RLock()
        self.workspace_path = ""
        # File path -> parsed file data
        self.file_symbols: Dict[str, Dict[str, Any]] = {}
        # Global symbol pool: name -> {kind, container, file, language}
        self.global_types: Dict[str, Dict[str, Any]] = {}
        self.global_functions: Dict[str, List[Dict[str, Any]]] = {}
        self.global_declarations: Dict[str, List[Dict[str, Any]]] = {}
        self.file_declared_keys: Dict[str, Set[str]] = {}
        self.xml_doc_cache: Dict[str, Dict[str, Any]] = {}
        self.xml_doc_overloads: Dict[str, List[Dict[str, Any]]] = {}
        self.indexed_xml_files: Set[str] = set()
        self.indexed_manifests: Set[str] = set()
        self.indexed_packages: Set[str] = set()
        self.indexed_namespaces: Set[str] = set()
        self._in_flight_dep_scans: Set[str] = set()
        self._queued_dep_scans: Set[str] = set()
        # Dynamic type members: type_name -> list of (member_name, kind)
        self.type_members: Dict[str, List[tuple]] = {}
        self._workspace_type_members: Set[str] = set()
        self._type_members_lower: Optional[Dict[str, str]] = None
        self._global_types_lower: Optional[Dict[str, str]] = None
        # Dynamic type namespace mapping: type_name -> namespace (e.g. InputAction -> UnityEngine.InputSystem)
        self.type_namespaces: Dict[str, str] = {}
        # Dynamic dot accesses observed across files: obj -> set of members
        self.project_dot_accesses: Dict[str, Set[str]] = {}
        self._dot_access_counts: Dict[str, Counter] = {}
        self._word_tokens_cache: Dict[str, List[str]] = {}
        self._executor = ThreadPoolExecutor(max_workers=2, thread_name_prefix="pce")
        self._dependency_indexers: List[Any] = []
        self._import_extractors: Dict[str, List[Any]] = {}
        self._lang_fallbacks: Dict[str, List[str]] = {}
        self._universal_methods: Dict[str, List[str]] = {}
        self._lang_detectors: List[tuple] = []
        self._file_parsers: Dict[str, Any] = {}
        self._type_inheritance: Dict[str, Dict[str, List[str]]] = {}
        self._base_type_extractors: Dict[str, Any] = {}
        self.member_types: Dict[tuple, str] = {}
        self.is_indexing = False

        # Workspace scan is now triggered externally via index_workspace() or set_recent_workspaces()
        # Called from main.py after the workspace folder is opened — not on a blind timer.

        # POD Internal Extension SDK subsystems (for POD Studio extensions like VolumeControls)
        pod_ctx_members = [
            ("audio", "property"), ("shortcuts", "property"), ("notifications", "property"),
            ("editor", "property"), ("theme", "property"), ("ui", "property"),
            ("dialogs", "property"), ("clipboard", "property"), ("terminal", "property"),
            ("system", "property"), ("timers", "property"), ("particles", "property"),
            ("settings", "property")
        ]
        audio_members = [
            ("set_music_volume", "method"), ("get_music_volume", "method"),
            ("volume_up", "method"), ("volume_down", "method"),
            ("play_sound", "method"), ("beep", "method")
        ]
        shortcut_members = [("register", "method")]
        notification_members = [("show", "method")]
        editor_members = [
            ("get_active_file", "method"), ("get_text", "method"),
            ("get_selected_text", "method"), ("get_cursor_position", "method"),
            ("get_line_count", "method"), ("on_change", "method"), ("on_save", "method")
        ]
        theme_members = [("get_palette", "method"), ("get_color", "method")]
        ui_members = [
            ("create_floating_widget", "method"), ("create_popup", "method"),
            ("create_tab", "method"), ("create_column", "method"),
            ("create_row", "method"), ("create_button", "method"),
            ("create_text", "method"), ("create_slider", "method"),
            ("create_switch", "method"), ("create_image", "method")
        ]
        dialog_members = [
            ("alert", "method"), ("confirm", "method"), ("open_file", "method"),
            ("save_file", "method"), ("select_folder", "method")
        ]
        clipboard_members = [("get_text", "method"), ("set_text", "method")]
        terminal_members = [("send", "method"), ("run", "method"), ("clear", "method"), ("interrupt", "method")]
        system_members = [("open_url", "method"), ("run_command", "method"), ("get_env", "method"), ("get_platform", "method")]
        timer_members = [("set_timeout", "method"), ("set_interval", "method"), ("clear_timer", "method")]
        particle_members = [("emit", "method")]
        settings_members = [("get", "method"), ("set", "method"), ("register", "method")]

        for lang_key in ("python", "general"):
            if lang_key not in self.COMMON_TYPE_MEMBERS:
                self.COMMON_TYPE_MEMBERS[lang_key] = {}
            target_map = self.COMMON_TYPE_MEMBERS[lang_key]
            target_map["PODExtensionContext"] = pod_ctx_members
            target_map["DGXExtensionContext"] = pod_ctx_members
            target_map["ctx"] = pod_ctx_members
            target_map["_ctx"] = pod_ctx_members
            target_map["AudioEngine"] = audio_members
            target_map["audio"] = audio_members
            target_map["ShortcutEngine"] = shortcut_members
            target_map["shortcuts"] = shortcut_members
            target_map["NotificationEngine"] = notification_members
            target_map["notifications"] = notification_members
            target_map["EditorEngine"] = editor_members
            target_map["editor"] = editor_members
            target_map["ThemeEngine"] = theme_members
            target_map["theme"] = theme_members
            target_map["UIEngine"] = ui_members
            target_map["ui"] = ui_members
            target_map["DialogEngine"] = dialog_members
            target_map["dialogs"] = dialog_members
            target_map["ClipboardEngine"] = clipboard_members
            target_map["clipboard"] = clipboard_members
            target_map["TerminalEngine"] = terminal_members
            target_map["terminal"] = terminal_members
            target_map["SystemEngine"] = system_members
            target_map["system"] = system_members
            target_map["TimerEngine"] = timer_members
            target_map["timers"] = timer_members
            target_map["ParticleEngine"] = particle_members
            target_map["particles"] = particle_members
            target_map["SettingsEngine"] = settings_members
            target_map["settings"] = settings_members

    def set_recent_workspaces(self, paths: list):
        """Stores recent workspace paths without eagerly scanning un-opened projects at startup."""
        self._recent_workspace_paths = [p for p in (paths or []) if p and os.path.isdir(p)]

    def _initial_background_scan(self):
        """Scans recent projects on launch in the background with zero UI freeze."""
        try:
            pass  # Workspace paths now injected via set_recent_workspaces()
        except Exception:
            pass

    def register_dependency_indexer(self, fn) -> None:
        """Called by extensions to register a workspace dependency indexer callback(root_dir, active_usings, engine)."""
        if callable(fn) and fn not in self._dependency_indexers:
            self._dependency_indexers.append(fn)

    @staticmethod
    def _normalize_lang(lang: str) -> str:
        clean = (lang or "").lower().strip()
        if not clean:
            return "general"
        if clean == "c#":
            return "csharp"
        from languages import EXT_TO_LANG as _ext_map
        return _ext_map.get("." + clean.lstrip("."), clean)

    def register_import_extractor(self, langs, fn) -> None:
        """Called by language extensions to register an import/using extractor callback(doc_text) -> list[str]."""
        if not callable(fn):
            return
        lang_list = [langs] if isinstance(langs, str) else list(langs or [])
        with self.lock:
            for lg in lang_list:
                norm_lg = self._normalize_lang(str(lg))
                if not norm_lg or norm_lg == "general":
                    continue
                bucket = self._import_extractors.setdefault(norm_lg, [])
                if fn not in bucket:
                    bucket.append(fn)

    def register_language_fallback(self, lang: str, fallback_langs) -> None:
        """Called by extensions so one language can inherit COMMON_TYPE_MEMBERS from related languages."""
        norm_lg = self._normalize_lang(lang)
        fb_list = [fallback_langs] if isinstance(fallback_langs, str) else list(fallback_langs or [])
        with self.lock:
            bucket = self._lang_fallbacks.setdefault(norm_lg, [])
            for fb in fb_list:
                norm_fb = self._normalize_lang(str(fb))
                if norm_fb and norm_fb not in bucket:
                    bucket.append(norm_fb)

    def register_universal_methods(self, langs, methods) -> None:
        """Called by extensions to register base object methods for a language."""
        lang_list = [langs] if isinstance(langs, str) else list(langs or [])
        m_list = [str(m) for m in (methods or []) if m]
        with self.lock:
            for lg in lang_list:
                norm_lg = self._normalize_lang(str(lg))
                bucket = self._universal_methods.setdefault(norm_lg, [])
                for m in m_list:
                    if m not in bucket:
                        bucket.append(m)

    def register_language_detector(self, lang: str, fn) -> None:
        """Called by extensions to detect a language from document text when file extension is unknown."""
        if not callable(fn):
            return
        norm_lg = self._normalize_lang(lang)
        with self.lock:
            pair = (norm_lg, fn)
            if pair not in self._lang_detectors:
                self._lang_detectors.append(pair)

    def register_file_parser(self, exts, fn) -> None:
        """Called by language extensions to register a file symbol parser(file_path, content, engine) -> dict."""
        if not callable(fn):
            return
        ext_list = [exts] if isinstance(exts, str) else list(exts or [])
        with self.lock:
            for e in ext_list:
                norm_e = ("." + str(e).lower().lstrip(".")) if e else ""
                if norm_e:
                    self._file_parsers[norm_e] = fn

    def register_type_inheritance(self, lang: str, inheritance_map: Dict[str, List[str]]) -> None:
        """Called by extensions to register base-type chains (e.g. MonoBehaviour -> [Behaviour, Component, Object])."""
        norm_lg = self._normalize_lang(lang)
        if not isinstance(inheritance_map, dict):
            return
        with self.lock:
            bucket = self._type_inheritance.setdefault(norm_lg, {})
            for child, parents in inheritance_map.items():
                existing = bucket.setdefault(child, [])
                for p in (parents or []):
                    if p and p not in existing:
                        existing.append(p)

    def register_base_type_extractor(self, langs, fn) -> None:
        """Called by language extensions to register a base-type extractor(doc_text) -> list[str]."""
        if not callable(fn):
            return
        lang_list = [langs] if isinstance(langs, str) else list(langs or [])
        with self.lock:
            for lg in lang_list:
                norm_lg = self._normalize_lang(str(lg))
                if norm_lg and norm_lg != "general":
                    self._base_type_extractors[norm_lg] = fn

    def _set_preferred_namespace(self, type_name: str, ns: str) -> None:
        """Stores the cleanest/shallowest namespace for a type so sub-namespaces like .LowLevel don't overwrite main ones."""
        if not type_name or not ns:
            return
        old_ns = self.type_namespaces.get(type_name, "")
        if not old_ns:
            self.type_namespaces[type_name] = ns
            return
        def _ns_rank(n: str):
            nl = n.lower()
            penalty = 1 if any(p in nl for p in (".lowlevel", ".internal", ".experimental", ".tests", ".editor")) else 0
            return (penalty, n.count("."), len(n))
        if _ns_rank(ns) < _ns_rank(old_ns):
            self.type_namespaces[type_name] = ns

    def register_namespace_types(self, namespace: str, types_list, language: str = "general") -> None:
        """Called by extensions to register known types belonging to a namespace for auto-import."""
        if not namespace or not types_list:
            return
        norm_lg = self._normalize_lang(language)
        with self.lock:
            for t in types_list:
                if t:
                    self.global_types.setdefault(t, {"file": "", "language": norm_lg})
                    self.type_namespaces.setdefault(t, namespace)

    def _extract_doc_imports(self, lang: str, raw_lang: str, current_doc: str) -> List[str]:
        """Runs extension-registered import extractors for the active language."""
        if not current_doc:
            return []
        extractors = list(self._import_extractors.get(lang, []))
        if not extractors and raw_lang and raw_lang in self._import_extractors:
            extractors = list(self._import_extractors.get(raw_lang, []))
        seen_imps = set()
        imports: List[str] = []
        for fn in extractors:
            try:
                for item in (fn(current_doc) or []):
                    val = str(item).strip()
                    key = val.lower()
                    if val and key not in seen_imps:
                        seen_imps.add(key)
                        imports.append(val)
            except Exception:
                pass
        return imports

    def register_exclusions(self, dirs: list) -> None:
        """Called by ExtensionManager. Extensions contribute additional ignored directories."""
        for d in (dirs or []):
            self.IGNORED_DIRS.add(str(d).lower())

    def register_index_extensions(self, exts: list) -> None:
        """Called by ExtensionManager. Extensions contribute additional file extensions to index."""
        for e in (exts or []):
            self.SUPPORTED_EXTS.add(e.lower() if e.startswith(".") else "." + e.lower())

    def register_extension_types(self, ext_id: str, lang: str, types_dict: Dict[str, Any]):
        """
        Dynamically registers framework / engine types from extensions.
        """
        if not types_dict or not isinstance(types_dict, dict):
            return
        clean_lang = self._normalize_lang(lang)

        with self.lock:
            if clean_lang not in self.COMMON_TYPE_MEMBERS:
                self.COMMON_TYPE_MEMBERS[clean_lang] = {}
            for type_name, members in types_dict.items():
                mem_tuples = []
                for m in members:
                    if isinstance(m, (list, tuple)) and len(m) >= 2:
                        mem_tuples.append((m[0], m[1]))
                    elif isinstance(m, dict):
                        mem_tuples.append((m.get("name", ""), m.get("kind", "method")))
                    elif isinstance(m, str):
                        kind = "method" if (m.endswith("()") or m.startswith("use") or m.startswith("get_") or m.startswith("set_")) else "property"
                        clean_name = m.replace("()", "")
                        mem_tuples.append((clean_name, kind))
                self.COMMON_TYPE_MEMBERS[clean_lang][type_name] = mem_tuples
                self.type_members[type_name] = mem_tuples

    def _clear_workspace_caches(self):
        """Clears workspace-derived completion caches while keeping built-in/extension SDK symbols."""
        self.file_symbols.clear()
        self.global_functions.clear()
        self.global_declarations.clear()
        self.file_declared_keys.clear()
        self.xml_doc_cache.clear()
        self.xml_doc_overloads.clear()
        self.indexed_xml_files.clear()
        self.indexed_manifests.clear()
        self.indexed_packages.clear()
        self.indexed_namespaces.clear()
        self._in_flight_dep_scans.clear()
        self._queued_dep_scans.clear()
        self.project_dot_accesses.clear()
        self._dot_access_counts.clear()
        self._word_tokens_cache.clear()
        self.member_types.clear()
        self.type_namespaces.clear()
        # Preserve built-in/extension types (file == "")
        self.global_types = {k: v for k, v in self.global_types.items() if not v.get("file")}
        for t_name in list(self._workspace_type_members):
            self.type_members.pop(t_name, None)
        self._workspace_type_members.clear()
        self._type_members_lower = None
        self._global_types_lower = None

    def _get_type_members_lower(self) -> Dict[str, str]:
        idx = self._type_members_lower
        if idx is None:
            idx = {}
            for kt, mems in self.type_members.items():
                kl = kt.lower()
                if kl not in idx or (mems and not self.type_members.get(idx[kl])):
                    idx[kl] = kt
            self._type_members_lower = idx
        return idx

    def _get_global_types_lower(self) -> Dict[str, str]:
        idx = self._global_types_lower
        if idx is None:
            idx = {}
            for kt in self.global_types:
                idx.setdefault(kt.lower(), kt)
            self._global_types_lower = idx
        return idx

    def index_workspace(self, folder_path: str):
        if not folder_path or not os.path.exists(folder_path):
            return
        new_ws = os.path.normpath(folder_path)
        with self.lock:
            if self.is_indexing:
                return
            if self.workspace_path and os.path.normcase(os.path.abspath(self.workspace_path)) != os.path.normcase(os.path.abspath(new_ws)):
                self._clear_workspace_caches()
            self.is_indexing = True
        self.workspace_path = new_ws
        self._executor.submit(self._index_worker)

    def _index_worker(self):
        with self.lock:
            self.is_indexing = True
        try:
            # 1. Discover and index library dependencies across frameworks
            self.discover_and_index_dependencies(self.workspace_path)

            # 2. Discover and parse workspace source code files
            files_to_index = []
            for root, dirs, files in os.walk(self.workspace_path):
                dirs[:] = [d for d in dirs if d.lower() not in self.IGNORED_DIRS and not d.startswith(".")]
                for f in files:
                    ext = os.path.splitext(f)[1].lower()
                    if ext in self.SUPPORTED_EXTS:
                        files_to_index.append(os.path.join(root, f))
                        if len(files_to_index) >= COMPLETION_MAX_FILES:
                            break
                if len(files_to_index) >= COMPLETION_MAX_FILES:
                    break

            import time
            for idx, fpath in enumerate(files_to_index):
                try:
                    with open(fpath, "r", encoding="utf-8", errors="replace") as fh:
                        content = fh.read(COMPLETION_MAX_FILE_BYTES)
                    self.parse_and_store_file(fpath, content)
                except Exception:
                    pass
                if idx % 5 == 4:
                    time.sleep(0.002)
        finally:
            with self.lock:
                self.is_indexing = False

    def discover_and_index_dependencies(self, root_dir: str, active_usings: Optional[List[str]] = None):
        """
        Universally discovers dependencies and indexes types for ANY framework:
        - C# / .NET / Unity / Godot C#: .csproj, referenced DLL .xml docs, Library/PackageCache, dotnet packs
        - Node / React / Next.js / Astro / Vue: package.json, .d.ts files in @types or workspace
        - Rust: Cargo.toml dependencies, src/*.rs struct/trait/impl definitions
        - Godot: project.godot, *.gd script classes and signals
        - Unreal Engine: *.uproject, *.Build.cs, Source/**/*.h UCLASS/UPROPERTY/UFUNCTION
        """
        if not root_dir:
            return

        # Find project root by walking upward if inside a subfolder
        current_check = os.path.abspath(root_dir) if os.path.isdir(root_dir) else os.path.dirname(os.path.abspath(root_dir))
        found_project_root = ""
        for _ in range(10):
            if any(os.path.exists(os.path.join(current_check, marker)) for marker in (".git", "Cargo.toml", "package.json", "ProjectSettings")):
                found_project_root = current_check
                break
            parent = os.path.dirname(current_check)
            if parent == current_check:
                break
            current_check = parent

        search_roots = [r for r in [found_project_root, root_dir, self.workspace_path] if r and os.path.isdir(r)]

        for target_root in search_roots:
            norm_root = os.path.normcase(os.path.abspath(target_root))
            # Avoid re-scanning or racing concurrent scans on the same workspace root
            with self.lock:
                if norm_root in self._in_flight_dep_scans:
                    continue
                if active_usings:
                    unindexed_us = [u for u in active_usings if u.lower() not in self.indexed_namespaces]
                    if not unindexed_us and norm_root in self.indexed_manifests:
                        continue
                    self.indexed_namespaces.update(u.lower() for u in active_usings)
                elif norm_root in self.indexed_manifests:
                    continue
                self.indexed_manifests.add(norm_root)
                self._in_flight_dep_scans.add(norm_root)

            try:
                # 1. Run extension-contributed dependency indexers (e.g. Unity, etc.)
                for idx_fn in list(self._dependency_indexers):
                    try:
                        idx_fn(target_root, active_usings, self)
                    except Exception:
                        pass

                # 2. Check up to 3 levels deep from target_root for generic project manifests
                for current_root, dirs, files in os.walk(target_root):
                    dirs[:] = [d for d in dirs if d.lower() not in self.IGNORED_DIRS and not d.startswith(".")]
                    rel_depth = len(Path(current_root).relative_to(target_root).parts)
                    if rel_depth > 4:
                        dirs.clear()
                        continue

                    for f in files:
                        f_lower = f.lower()
                        f_path = os.path.join(current_root, f)

                        # Generic .csproj / .xml documentation
                        if f_lower.endswith(".csproj"):
                            self._parse_csproj_references(f_path)
                        elif f_lower.endswith(".xml") and not f_lower.endswith(".csproj.xml"):
                            dll_candidate = os.path.splitext(f_path)[0] + ".dll"
                            if os.path.isfile(dll_candidate) or "ScriptAssemblies" in f_path or "mono" in f_path.lower():
                                self._index_xml_file(f_path)

            except Exception:
                pass
            finally:
                with self.lock:
                    self._in_flight_dep_scans.discard(norm_root)

    def _parse_csproj_references(self, csproj_path: str):
        try:
            import xml.etree.ElementTree as ET
            tree = ET.parse(csproj_path)
            root = tree.getroot()
            for elem in root.iter():
                tag_name = elem.tag.split("}")[-1] if "}" in elem.tag else elem.tag
                if tag_name == "HintPath":
                    dll_path = (elem.text or "").strip()
                    if dll_path:
                        # If relative path, resolve against csproj directory
                        if not os.path.isabs(dll_path):
                            dll_path = os.path.normpath(os.path.join(os.path.dirname(csproj_path), dll_path))
                        xml_cand = os.path.splitext(dll_path)[0] + ".xml"
                        if os.path.isfile(xml_cand):
                            norm_cand = os.path.normcase(os.path.abspath(xml_cand))
                            with self.lock:
                                already = norm_cand in self.indexed_xml_files
                            if not already:
                                self._index_xml_file(xml_cand)
        except Exception:
            pass

    def _index_xml_file(self, xml_path: str, language: str = "dotnet"):
        try:
            import sys
            import time
            import xml.etree.ElementTree as ET
            norm_p = sys.intern(os.path.normcase(os.path.abspath(xml_path)))
            with self.lock:
                if norm_p in self.indexed_xml_files:
                    return
                self.indexed_xml_files.add(norm_p)

            default_doc = sys.intern(f"Documentation from {os.path.basename(xml_path)}")
            kind_map = {"M": "method", "T": "class", "P": "property", "F": "property"}
            parsed_items = []

            # Stream XML with iterparse + clear() so multi-MB DOM trees never sit in RAM
            for _event, m in ET.iterparse(xml_path, events=("end",)):
                if m.tag != "member":
                    continue
                name = m.attrib.get("name", "")
                if not name or len(name) < 3:
                    m.clear()
                    continue
                kind_code = name[0]  # M = method, T = type, P = property, F = field
                raw_sig = name[2:]
                paren_pos = raw_sig.find("(")
                type_prefix = raw_sig[:paren_pos] if paren_pos != -1 else raw_sig
                member_name = sys.intern(type_prefix.split(".")[-1].split("`")[0])

                summary_el = m.find("summary")
                summary = " ".join("".join(summary_el.itertext()).split()) if summary_el is not None else ""

                param_list = []
                for p in m.findall("param"):
                    p_name = p.attrib.get("name", "")
                    p_desc = "".join(p.itertext()).strip()
                    if p_name:
                        param_list.append(f"{p_name}: {p_desc}" if p_desc else p_name)

                if paren_pos != -1:
                    call_params = raw_sig[paren_pos + 1 :].rstrip(")")
                    raw_type_list = [p.strip() for p in call_params.split(",") if p.strip()]
                    short_types = [p.split(".")[-1] for p in raw_type_list]
                    clean_params = ", ".join(raw_type_list)
                    title = f"{type_prefix}({clean_params})"
                    if param_list and len(param_list) == len(short_types):
                        param_list = [f"{st} {pl}" for st, pl in zip(short_types, param_list)]
                    elif not param_list and short_types:
                        param_list = short_types
                else:
                    title = type_prefix

                new_entry = {
                    "title": title,
                    "args": tuple(param_list) if param_list else (),
                    "doc": summary or default_doc,
                    "kind": kind_map.get(kind_code, "property"),
                    "file": norm_p,
                }
                parsed_items.append((kind_code, raw_sig, member_name, type_prefix, new_entry))
                m.clear()

            if not parsed_items:
                return

            with self.lock:
                # Build fast local membership sets to avoid O(N^2) scans
                member_seen_map: Dict[str, Set[str]] = {}
                for kind_code, raw_sig, member_name, type_prefix, new_entry in parsed_items:
                    title = new_entry["title"]
                    args_len = len(new_entry["args"])

                    cur_doc = self.xml_doc_cache.get(member_name)
                    if cur_doc is None or args_len > len(cur_doc.get("args", ())):
                        self.xml_doc_cache[member_name] = new_entry

                    ov_list = self.xml_doc_overloads.get(member_name)
                    if ov_list is None:
                        self.xml_doc_overloads[member_name] = [new_entry]
                    elif not any(e.get("title") == title for e in ov_list):
                        ov_list.append(new_entry)

                    tp_parts = type_prefix.split(".")
                    if len(tp_parts) >= 2:
                        qual_key = f"{tp_parts[-2].split('`')[0]}.{member_name}"
                        q_list = self.xml_doc_overloads.get(qual_key)
                        if q_list is None:
                            self.xml_doc_overloads[qual_key] = [new_entry]
                        elif not any(e.get("title") == title for e in q_list):
                            q_list.append(new_entry)

                    # Register dynamic types and type members for autocompletion & syntax highlighting
                    if kind_code == "T":
                        type_name = member_name
                        if len(type_name) < 2:
                            continue
                        self.global_types[type_name] = {"file": norm_p, "language": language}
                        self._global_types_lower = None
                        decls = self.global_declarations.setdefault(type_name, [])
                        if not any(d.get("file") == norm_p and d.get("title") == title for d in decls):
                            decls.append(new_entry)
                        if type_name not in self.type_members:
                            self.type_members[type_name] = []
                            self._workspace_type_members.add(type_name)
                            self._type_members_lower = None
                        if len(tp_parts) >= 2:
                            ns = ".".join(tp_parts[:-1])
                            if ns:
                                self._set_preferred_namespace(type_name, ns)
                    else:
                        if len(tp_parts) >= 2:
                            parent_type = sys.intern(tp_parts[-2].split("`")[0])
                            mem_kind = "method" if kind_code == "M" else "property"
                            m_list = self.type_members.get(parent_type)
                            if m_list is None:
                                m_list = []
                                self.type_members[parent_type] = m_list
                                self._workspace_type_members.add(parent_type)
                                self._type_members_lower = None
                                member_seen_map[parent_type] = set()
                            elif parent_type not in member_seen_map:
                                member_seen_map[parent_type] = {x[0] for x in m_list}

                            seen_mems = member_seen_map[parent_type]
                            if member_name not in seen_mems:
                                seen_mems.add(member_name)
                                m_list.append((member_name, mem_kind))

                            if len(tp_parts) >= 3 and parent_type not in self.type_namespaces:
                                parent_ns = ".".join(tp_parts[:-2])
                                if parent_ns:
                                    self.type_namespaces[parent_type] = sys.intern(parent_ns)

            # Briefly yield the GIL between large XML files so QML animations stay silky smooth
            time.sleep(0.006)
        except Exception:
            pass

    def parse_and_store_file(self, file_path: str, content: str):
        ext = os.path.splitext(file_path)[1].lower()
        base_name = os.path.basename(file_path)
        types: Set[str] = set()
        functions: Set[str] = set()
        variables: Dict[str, str] = {}  # var_name -> declared_type
        dot_accesses: Dict[str, Set[str]] = {}  # obj -> set(members)
        declarations: Dict[str, Dict[str, Any]] = {}
        local_type_members: Dict[str, List[tuple]] = {}

        # 1. Dot-access harvesting (Universal across all languages)
        for m in re.finditer(r'([a-zA-Z_][a-zA-Z0-9_]*)\.([a-zA-Z_][a-zA-Z0-9_]*)', content):
            obj, mem = m.group(1), m.group(2)
            if obj not in dot_accesses:
                dot_accesses[obj] = set()
            dot_accesses[obj].add(mem)

        # 2. Language-specific AST/Regex Extraction (delegated to registered language extensions)
        parser_fn = self._file_parsers.get(ext)
        if callable(parser_fn):
            try:
                parsed = parser_fn(file_path, content, self) or {}
                types.update(parsed.get("types") or ())
                functions.update(parsed.get("functions") or ())
                variables.update(parsed.get("variables") or {})
                declarations.update(parsed.get("declarations") or {})
                for t_k, mem_list in (parsed.get("local_type_members") or {}).items():
                    local_type_members.setdefault(t_k, []).extend(mem_list)
            except Exception:
                pass

        file_lang = self._detect_language(ext, content)
        norm_path = os.path.normcase(os.path.abspath(file_path)) if file_path else ""
        for decl in declarations.values():
            decl["file"] = norm_path

        with self.lock:
            old_dot_accesses = self.file_symbols.get(file_path, {}).get("dot_accesses", {})
            self.file_symbols[file_path] = {
                "language": file_lang,
                "types": types,
                "functions": functions,
                "variables": variables,
                "dot_accesses": dot_accesses,
                "declarations": declarations
            }
            for t in types:
                if len(t) >= 2 and not (t[0].islower() and len(t) <= 3) and not re.match(r'^T\d+$', t):
                    self.global_types[t] = {"file": file_path, "language": file_lang}
                    self._global_types_lower = None

            # Prune prior declarations originating from this file before inserting updated ones
            if norm_path:
                old_keys = self.file_declared_keys.get(norm_path, set())
                for old_fn in old_keys:
                    existing_list = self.global_declarations.get(old_fn)
                    if existing_list:
                        kept = [d for d in existing_list if d.get("file") != norm_path]
                        if kept:
                            self.global_declarations[old_fn] = kept
                        else:
                            self.global_declarations.pop(old_fn, None)
                self.file_declared_keys[norm_path] = set(declarations.keys())

            for fn, decl in declarations.items():
                self.global_declarations.setdefault(fn, []).append(decl)

            # Incrementally update project_dot_accesses in O(file_dot_accesses) via reference counts
            for obj, old_mems in old_dot_accesses.items():
                cnt = self._dot_access_counts.get(obj)
                if not cnt:
                    continue
                for mem in old_mems:
                    if cnt[mem] <= 1:
                        cnt.pop(mem, None)
                    else:
                        cnt[mem] -= 1
                if cnt:
                    self.project_dot_accesses[obj] = set(cnt.keys())
                else:
                    self._dot_access_counts.pop(obj, None)
                    self.project_dot_accesses.pop(obj, None)

            norm_low_fp = norm_path.lower()
            is_external_pkg = ("packagecache" in norm_low_fp or "node_modules" in norm_low_fp)
            if not is_external_pkg:
                for obj, new_mems in dot_accesses.items():
                    cnt = self._dot_access_counts.setdefault(obj, Counter())
                    for mem in new_mems:
                        cnt[mem] += 1
                    self.project_dot_accesses[obj] = set(cnt.keys())
            for t_name, mems in local_type_members.items():
                if t_name not in self.type_members:
                    self._workspace_type_members.add(t_name)
                existing_mems = self.type_members.setdefault(t_name, [])
                seen_mems = set(existing_mems)
                added = False
                for pair in mems:
                    if pair not in seen_mems:
                        seen_mems.add(pair)
                        existing_mems.append(pair)
                        added = True
                if added:
                    self._type_members_lower = None

    def get_completions(self, file_path: str, line: int, col: int, target_obj: str, prefix: str, current_doc: str = "", force_lang: str = "", on_update: Optional[Any] = None) -> List[Dict[str, Any]]:
        """
        Calculates context-aware, language-adaptive completions dynamically.
        100% dynamic: walks types, multi-level chained dot accesses, and dynamic member harvests.
        """
        ext = os.path.splitext(file_path)[1].lower() if file_path else ""
        detected = self._detect_language(ext, current_doc)
        raw_lang = (force_lang or detected or "general").lower().strip()
        lang = self._normalize_lang(raw_lang)
        prefix_lower = prefix.lower() if prefix else ""
        obj_lower = target_obj.lower() if target_obj else ""

        results = []
        seen = set()

        norm_cur_file = os.path.normcase(os.path.abspath(file_path)) if (file_path and os.path.isabs(file_path)) else os.path.normcase(file_path or "")

        # Extract imports & target variable type OUTSIDE self.lock to avoid stalling background indexer (FRZ-003)
        doc_usings = self._extract_doc_imports(lang, raw_lang, current_doc)
        doc_usings_lower = {u.lower() for u in doc_usings}
        segs = target_obj.split(".") if target_obj else []
        last_seg = segs[-1] if segs else ""
        base_seg = segs[0] if segs else ""
        scanned_var_type = ""
        if target_obj and current_doc and base_seg and base_seg in current_doc:
            _non_type_keywords = {
                "return", "new", "throw", "case", "if", "while", "for", "foreach", "var", "else",
                "class", "struct", "interface", "record", "namespace", "using", "void",
                "in", "is", "as", "out", "ref", "params", "await", "yield", "const", "readonly",
                "static", "public", "private", "protected", "internal", "override", "virtual",
                "abstract", "sealed", "async", "typeof", "sizeof", "nameof", "delete",
                "let", "mut", "pub", "fn", "def", "import", "from", "elif", "except",
            }
            esc_base = re.escape(base_seg)
            patterns = (
                rf'(?:let\s+(?:mut\s+)?)?{esc_base}\s*:\s*([A-Za-z0-9_]+)',
                rf'(?:@export\s+)?var\s+{esc_base}\s*:\s*([A-Za-z0-9_]+)',
                rf'\bforeach\s*\(\s*([A-Za-z0-9_<>]+)\s+{esc_base}\s+in\b',
                rf'(?:\[[^\]]*\]\s*)*(?:(?:public|private|protected|internal|static|readonly)\s+)*([A-Za-z0-9_<>]+)\s+{esc_base}\s*(?:=|;|,|\)|\{{)',
                rf'([A-Za-z0-9_<>]+)\s+{esc_base}\s*(?:=|;|,|\)|\{{)',
                rf'\bvar\s+{esc_base}\s*=\s*new\s+([A-Za-z0-9_]+)',
                rf'\bvar\s+{esc_base}\s*=\s*([A-Z][A-Za-z0-9_]*)\s*(?:\.|;)',
            )
            for pat in patterns:
                for m in re.finditer(pat, current_doc):
                    cand_type = m.group(1).split("<")[0].strip()
                    if cand_type and cand_type.lower() not in _non_type_keywords:
                        scanned_var_type = cand_type
                        break
                if scanned_var_type:
                    break

        with self.lock:
            # Check if background indexing is needed for unindexed project/namespaces (ZERO UI freeze)
            project_dir = os.path.dirname(file_path) if file_path else self.workspace_path
            if project_dir and os.path.isdir(project_dir):
                norm_p = os.path.normcase(os.path.abspath(project_dir))
                unindexed_us = [u for u in doc_usings if u.lower() not in self.indexed_namespaces]
                if (norm_p not in self.indexed_manifests and norm_p not in self._in_flight_dep_scans and norm_p not in self._queued_dep_scans) or unindexed_us:
                    if unindexed_us:
                        self.indexed_namespaces.update(u.lower() for u in unindexed_us)
                    self._queued_dep_scans.add(norm_p)
                    def _async_index_and_notify(target_p=project_dir, target_norm=norm_p, target_us=list(doc_usings)):
                        try:
                            self.discover_and_index_dependencies(target_p, target_us)
                            if on_update and callable(on_update):
                                try:
                                    on_update()
                                except Exception:
                                    pass
                        finally:
                            with self.lock:
                                self._queued_dep_scans.discard(target_norm)

                    self._executor.submit(_async_index_and_notify)

            # Gather relevant language types
            lang_types = dict(self.COMMON_TYPE_MEMBERS.get("general", {}))
            for fb_lang in self._lang_fallbacks.get(lang, []):
                lang_types.update(self.COMMON_TYPE_MEMBERS.get(fb_lang, {}))
            lang_types.update(self.COMMON_TYPE_MEMBERS.get(lang, {}))
            lang_types_lower = {k.lower(): k for k in lang_types}
            tm_lower = self._get_type_members_lower()
            gt_lower = self._get_global_types_lower()

            # IF TARGET OBJECT ACCESS (e.g. Physics. or cam1. or player. or main. or ctx.keyboard.)
            if target_obj:
                # B. Multi-level chained dot resolution: walk through segments
                effective_type = scanned_var_type

                if not effective_type and file_path in self.file_symbols:
                    cand_fs = self.file_symbols[file_path]["variables"].get(base_seg, "")
                    if cand_fs and cand_fs.lower() not in {"return", "in", "is", "as", "new", "var", "void"}:
                        effective_type = cand_fs

                if not effective_type:
                    # O(1) lookup via lowercase indices (FRZ-003)
                    if (base_seg in self.type_members and self.type_members[base_seg]) or (base_seg in lang_types and lang_types[base_seg]):
                        effective_type = base_seg
                    else:
                        b_low = base_seg.lower()
                        cand_tm = tm_lower.get(b_low, "")
                        cand_lt = lang_types_lower.get(b_low, "")
                        if cand_tm and self.type_members.get(cand_tm):
                            effective_type = cand_tm
                        elif cand_lt and lang_types.get(cand_lt):
                            effective_type = cand_lt
                        elif cand_tm or cand_lt:
                            effective_type = cand_tm or cand_lt
                        elif base_seg in self.global_types:
                            effective_type = base_seg

                # Validate namespace scope: if effective_type belongs to a library namespace,
                # ensure that library namespace is imported in document using statements
                is_scoped_out = False
                type_ns = self.type_namespaces.get(effective_type, "")
                if type_ns:
                    type_last_seg = type_ns.split(".")[-1].lower()
                    is_in_scope = any(
                        u.lower() == type_ns.lower()
                        or type_last_seg in u.lower()
                        or (len(u.split(".")[-1]) >= 4 and u.split(".")[-1].lower() in type_last_seg)
                        for u in doc_usings
                    )
                    if not is_in_scope:
                        effective_type = ""
                        curr_type = ""
                        is_scoped_out = True

                # Walk each subsequent segment along the chain
                # First check if segs[0] itself is a generic/typeof call (e.g. GetComponent<Panic>() or GetComponent(typeof(Panic)))
                if not effective_type and segs:
                    m_gen0 = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*<\s*([A-Za-z0-9_\.]+)\s*>\s*(?:\(.*\))?$', segs[0].strip())
                    m_typeof0 = re.match(r'^[A-Za-z_][A-Za-z0-9_]*\s*\(\s*typeof\s*\(\s*([A-Za-z0-9_\.]+)\s*\)\s*\)$', segs[0].strip())
                    if m_gen0:
                        effective_type = m_gen0.group(2).split(".")[-1]
                    elif m_typeof0:
                        effective_type = m_typeof0.group(1).split(".")[-1]

                curr_type = effective_type
                inh_map_chain = self._type_inheritance.get(lang, {})
                for seg in segs[1:]:
                    next_type = ""
                    seg_clean = seg.strip()
                    # 0. Generic method / typeof call in chain: e.g. GetComponent<Panic>() or GetComponent(typeof(Panic))
                    m_gen = re.match(r'^([A-Za-z_][A-Za-z0-9_]*)\s*<\s*([A-Za-z0-9_\.]+)\s*>\s*(?:\(.*\))?$', seg_clean)
                    if m_gen:
                        next_type = m_gen.group(2).split(".")[-1]
                    if not next_type:
                        m_typeof = re.match(r'^[A-Za-z_][A-Za-z0-9_]*\s*\(\s*typeof\s*\(\s*([A-Za-z0-9_\.]+)\s*\)\s*\)$', seg_clean)
                        if m_typeof:
                            next_type = m_typeof.group(1).split(".")[-1]
                    seg_ident = re.sub(r'(?:<[^<>]*>)?\s*\([^()]*\)$', '', seg_clean).strip()
                    # 1. Singleton/instance property idiom on a type: T.current, T.instance, T.default, T.main -> returns T
                    if not next_type and seg_ident.lower() in ("current", "instance", "default", "active", "main", "shared") and curr_type:
                        next_type = curr_type
                    # 2. Check recorded member return types along curr_type + its inheritance chain (e.g. Transform.position -> Vector3)
                    if not next_type and curr_type:
                        q_walk = [curr_type]
                        seen_walk = set()
                        while q_walk:
                            wt = q_walk.pop(0)
                            if not wt or wt in seen_walk:
                                continue
                            seen_walk.add(wt)
                            mt = self.member_types.get((wt.lower(), seg_ident.lower()), "")
                            if mt:
                                next_type = mt
                                break
                            for p_wt in inh_map_chain.get(wt, []):
                                if p_wt not in seen_walk:
                                    q_walk.append(p_wt)
                    # 3. O(1) case-insensitive type match (FRZ-003)
                    if not next_type:
                        sl = seg_ident.lower()
                        next_type = tm_lower.get(sl) or gt_lower.get(sl) or lang_types_lower.get(sl) or ""
                    # 4. Check if member on curr_type matches a known type
                    if not next_type and curr_type:
                        mems = self.type_members.get(curr_type) or lang_types.get(curr_type) or []
                        for m_name, m_kind in mems:
                            if m_name.lower() == seg_ident.lower():
                                ml = m_name.lower()
                                next_type = tm_lower.get(ml) or gt_lower.get(ml) or ""
                                break
                    curr_type = next_type or seg_ident

                # If curr_type resolved, pull all its members (plus inherited base-type members)
                if curr_type:
                    inh_map = self._type_inheritance.get(lang, {})
                    visited_dot_types = set()
                    queue_dot_types = [curr_type]
                    while queue_dot_types:
                        dt = queue_dot_types.pop(0)
                        if not dt or dt in visited_dot_types:
                            continue
                        visited_dot_types.add(dt)
                        for p_dt in inh_map.get(dt, []):
                            if p_dt not in visited_dot_types:
                                queue_dot_types.append(p_dt)
                        type_mems = self.type_members.get(dt) or lang_types.get(dt)
                        if not type_mems:
                            dl = dt.lower()
                            kt = tm_lower.get(dl) or lang_types_lower.get(dl)
                            if kt:
                                type_mems = self.type_members.get(kt) or lang_types.get(kt)
                                for p_kt in inh_map.get(kt, []):
                                    if p_kt not in visited_dot_types:
                                        queue_dot_types.append(p_kt)
                        if type_mems:
                            base_p = 90 if dt == curr_type else 82
                            for mem_name, mem_kind in type_mems:
                                self._add_match(results, seen, mem_name, mem_kind, prefix_lower, base_p)

                # C. Dynamic duck-typing fallback on last segment (only if not explicitly scoped out)
                if not results and not is_scoped_out:
                    last_seg_mems = self.type_members.get(last_seg) or lang_types.get(last_seg)
                    if not last_seg_mems:
                        lsl = last_seg.lower()
                        kt = tm_lower.get(lsl) or lang_types_lower.get(lsl)
                        if kt:
                            last_seg_mems = self.type_members.get(kt) or lang_types.get(kt)
                    if last_seg_mems:
                        for mem_name, mem_kind in last_seg_mems:
                            self._add_match(results, seen, mem_name, mem_kind, prefix_lower, 85)

                # D. Duck-typing fallback from workspace/local dot accesses ONLY when base type could not be resolved
                if not results and not is_scoped_out and not effective_type:
                    if target_obj in self.project_dot_accesses:
                        for mem in self.project_dot_accesses[target_obj]:
                            if len(mem) >= 2 or mem in ("x", "y", "z", "w"):
                                self._add_match(results, seen, mem, "property", prefix_lower, 75)
                    if last_seg in self.project_dot_accesses:
                        for mem in self.project_dot_accesses[last_seg]:
                            if len(mem) >= 2 or mem in ("x", "y", "z", "w"):
                                self._add_match(results, seen, mem, "property", prefix_lower, 72)

                    if current_doc:
                        # Exclude the current line/token at (line, col) so unfinished typed/backspaced chars are never suggested
                        doc_lines = current_doc.splitlines()
                        if 0 <= line < len(doc_lines):
                            cur_l = doc_lines[line]
                            c_idx = min(col, len(cur_l))
                            left_part = re.sub(rf'{re.escape(target_obj)}\.[a-zA-Z0-9_]*$', '', cur_l[:c_idx])
                            right_part = re.sub(r'^[a-zA-Z0-9_]*', '', cur_l[c_idx:])
                            doc_lines[line] = left_part + right_part
                        clean_doc = "\n".join(doc_lines)
                        doc_mems = re.findall(rf'\b{re.escape(target_obj)}\.([a-zA-Z_][a-zA-Z0-9_]*)', clean_doc)
                        for dm in doc_mems:
                            self._add_match(results, seen, dm, "property", prefix_lower, 70)

                # F. Universal object methods (contributed by extensions)
                for um in self._universal_methods.get(lang, []):
                    self._add_match(results, seen, um, "method", prefix_lower, 30)

            else:
                # NORMAL WORD COMPLETION (Types, Functions, Keywords, Variables)
                # 0. Inherited members from base classes of types in current document (e.g. MonoBehaviour -> Component -> gameObject, transform)
                base_ext_fn = self._base_type_extractors.get(lang)
                if callable(base_ext_fn) and current_doc:
                    try:
                        seed_bases = list(base_ext_fn(current_doc) or [])
                    except Exception:
                        seed_bases = []
                    inh_map = self._type_inheritance.get(lang, {})
                    visited_bases = set()
                    queue_bases = list(seed_bases)
                    while queue_bases:
                        bt = queue_bases.pop(0)
                        if not bt or bt in visited_bases:
                            continue
                        visited_bases.add(bt)
                        for p_bt in inh_map.get(bt, []):
                            if p_bt not in visited_bases:
                                queue_bases.append(p_bt)
                        for m_name, m_kind in (self.type_members.get(bt) or lang_types.get(bt) or []):
                            self._add_match(results, seen, m_name, m_kind, prefix_lower, 58, raw_prefix=prefix)

                def _resolve_auto_import(type_key: str) -> tuple:
                    ns_val = self.type_namespaces.get(type_key, "")
                    if not ns_val:
                        return ("", False)
                    if ns_val.lower() in doc_usings_lower:
                        return ("", True)
                    if len(prefix_lower) < 3:
                        return ("", False)
                    ns_l = ns_val.lower()
                    if any(bad in ns_l for bad in (".lowlevel", ".internal", ".experimental", ".tests", "jetbrains")):
                        return ("", False)
                    return (ns_val, False)

                # 1. Dynamically indexed library types (filtered by compatible language)
                for t, t_info in self.global_types.items():
                    t_lang = (t_info.get("language") or "").lower()
                    if t_lang and t_lang not in ("general", "dotnet", lang):
                        continue
                    auto_imp, is_imported = _resolve_auto_import(t)
                    if self.type_namespaces.get(t, "") and not is_imported and not auto_imp:
                        continue
                    prio = 36 if auto_imp else 55
                    self._add_match(results, seen, t, "class", prefix_lower, prio, auto_import=auto_imp, raw_prefix=prefix)

                # 2. Dynamically harvested type names
                for t_name in self.type_members.keys():
                    t_info2 = self.global_types.get(t_name)
                    if t_info2:
                        t_lang2 = (t_info2.get("language") or "").lower()
                        if t_lang2 and t_lang2 not in ("general", "dotnet", lang):
                            continue
                    auto_imp, is_imported = _resolve_auto_import(t_name)
                    if self.type_namespaces.get(t_name, "") and not is_imported and not auto_imp:
                        continue
                    prio = 35 if auto_imp else 52
                    self._add_match(results, seen, t_name, "class", prefix_lower, prio, auto_import=auto_imp, raw_prefix=prefix)

                # 3. Known extension types and functions
                for kt, kmems in lang_types.items():
                    type_kind = "class" if (kt and kt[0].isupper()) else "property"
                    self._add_match(results, seen, kt, type_kind, prefix_lower, 50, raw_prefix=prefix)
                    for m_name, m_kind in kmems:
                        self._add_match(results, seen, m_name, m_kind, prefix_lower, 48, raw_prefix=prefix)

                # 4. Current-file variables and functions (never leak unrelated class methods from other scripts)
                for f_file, f_data in self.file_symbols.items():
                    norm_f_file = os.path.normcase(os.path.abspath(f_file)) if os.path.isabs(f_file) else os.path.normcase(f_file)
                    if norm_cur_file and norm_f_file == norm_cur_file:
                        for var_name in f_data["variables"].keys():
                            self._add_match(results, seen, var_name, "variable", prefix_lower, 45, raw_prefix=prefix)
                        for func_name in f_data["functions"]:
                            self._add_match(results, seen, func_name, "function", prefix_lower, 42, raw_prefix=prefix)

        # Sort: priority DESC, label length ASC
        results.sort(key=lambda x: (-x["priority"], len(x["label"])))
        return results[:300]

    def _fuzzy_score(self, label: str, prefix_lower: str) -> int:
        if not prefix_lower:
            return 0
        ll = label.lower()
        if ll.startswith(prefix_lower):
            return 45
        p_len = len(prefix_lower)
        # 1. CamelCase / word-boundary initials + tail match (e.g. NMA -> NavMeshAgent, NMAegnt -> NavMeshAgent)
        words = self._word_tokens_cache.get(label)
        if words is None:
            words = _WORD_TOKEN_RE.findall(label)
            if len(self._word_tokens_cache) >= 10000:
                self._word_tokens_cache.clear()
            self._word_tokens_cache[label] = words
        if len(words) >= 2:
            initials = "".join(w[0].lower() for w in words)
            if initials.startswith(prefix_lower):
                return 32
            # Match prefix chars sequentially across word starts/bodies with tolerance for 1 adjacent swap
            wi, pi = 0, 0
            while wi < len(words) and pi < p_len:
                wl = words[wi].lower()
                if wl[0] == prefix_lower[pi]:
                    # Consume matching chars (or 1 adjacent transposition) in this word
                    ci = 0
                    while ci < len(wl) and pi < p_len:
                        if wl[ci] == prefix_lower[pi]:
                            ci += 1
                            pi += 1
                        elif ci + 1 < len(wl) and pi + 1 < p_len and wl[ci] == prefix_lower[pi + 1] and wl[ci + 1] == prefix_lower[pi]:
                            ci += 2
                            pi += 2
                        else:
                            break
                wi += 1
            if pi == p_len:
                return 28

        # 2. Substring match (len >= 3)
        if p_len >= 3 and prefix_lower in ll:
            return 16

        # 3. Tight subsequence match (only if starting at index 0 or hitting >= 2 CamelCase boundaries)
        p_idx = 0
        camel_hits = 0
        first_hit = -1
        for i, ch in enumerate(ll):
            if ch == prefix_lower[p_idx]:
                if first_hit == -1:
                    first_hit = i
                if i == 0 or label[i].isupper() or label[i - 1] in ("_", "-"):
                    camel_hits += 1
                p_idx += 1
                if p_idx == p_len:
                    break
        if p_idx == p_len and (first_hit == 0 or camel_hits >= 2):
            return 18 if camel_hits >= 2 else 10
        return -1

    def _add_match(self, results: list, seen: set, label: str, kind: str, prefix_lower: str, base_priority: int, auto_import: str = "", raw_prefix: str = ""):
        if not label:
            return
        if kind == "class" and (len(label) <= 1 or (label[0].islower() and len(label) <= 3) or re.match(r'^T\d+$', label)):
            return
        key = (label, kind)
        if key in seen:
            return
        # Allow case-mismatch completions (e.g. 'Navmeshagent' -> 'NavMeshAgent') and exact types that need auto-import.
        is_exact_match = (label == raw_prefix) if raw_prefix else (label.lower() == prefix_lower)
        if is_exact_match and not auto_import:
            return

        priority = base_priority
        if prefix_lower:
            fscore = self._fuzzy_score(label, prefix_lower)
            if fscore < 0:
                return
            priority = base_priority + fscore

        seen.add(key)
        item = {
            "label": label,
            "insertText": label,
            "type": kind,
            "priority": priority
        }
        if auto_import:
            item["autoImport"] = auto_import
        results.append(item)

    def _detect_language(self, ext: str, doc: str) -> str:
        clean_ext = ext.lower().lstrip(".")
        from languages import EXT_TO_LANG as _ext_map
        if "." + clean_ext in _ext_map:
            return _ext_map["." + clean_ext]
        if clean_ext in self.COMMON_TYPE_MEMBERS:
            return clean_ext
        for lang_name, det_fn in list(self._lang_detectors):
            try:
                if det_fn(doc):
                    return lang_name
            except Exception:
                pass
        return "general"

    def load_referenced_xml_docs(self, project_dir: str):
        """Discovers and parses XML documentation files dynamically."""
        self.discover_and_index_dependencies(project_dir)

    def get_file_symbols(self, file_path: str, content: str = "") -> Dict[str, Any]:
        """
        Dynamically extracts all symbols (types, functions, properties) from file
        AND from dynamic indexed libraries so syntax highlighters can format them instantly.
        """
        with self.lock:
            if content:
                self.parse_and_store_file(file_path, content)
            data = self.file_symbols.get(file_path, {})
            if not data and file_path:
                norm_fp = os.path.normcase(os.path.abspath(file_path))
                for k, v in self.file_symbols.items():
                    if os.path.normcase(os.path.abspath(k)) == norm_fp:
                        data = v
                        break

            funcs = list(data.get("functions", []))
            types = list(data.get("types", data.get("classes", [])))
            vars_dict = data.get("variables", {})
            props = list(vars_dict.keys())

            # Only include types/methods that are actually referenced in active content
            # (Prevents compiling massive 10,000-word regexes on every keystroke)
            if content:
                for t_name in self.type_members.keys():
                    if t_name in content:
                        types.append(t_name)

            return {
                "functions": list(set(funcs)),
                "classes": list(set(types)),
                "types": list(set(types)),
                "properties": list(set(props)),
                "variables": list(set(props))
            }

    def _pick_best_xml_entry(self, entries: List[Dict[str, Any]], call_arg_count: int = -1) -> Optional[Dict[str, Any]]:
        if not entries:
            return None
        if call_arg_count >= 0:
            exact_cnt = [e for e in entries if len(e.get("args") or []) == call_arg_count]
            if exact_cnt:
                best = max(exact_cnt, key=lambda e: len(e.get("doc") or ""))
            else:
                best = min(entries, key=lambda e: (abs(len(e.get("args") or []) - call_arg_count), -len(e.get("doc") or "")))
        else:
            best = max(entries, key=lambda e: (len(e.get("args") or []), len(e.get("doc") or "")))
        if len(entries) <= 1:
            return best
        # Include overload count in title/doc if multiple overloads exist
        res = dict(best)
        res["title"] = f"{best['title']}  (+{len(entries) - 1} overloads)"
        return res

    def get_symbol_info(self, symbol: str, file_path: str = "", doc_text: str = "", language: str = "", full_expr: str = "", call_arg_count: int = -1) -> Optional[Dict[str, Any]]:
        if not symbol:
            return None

        # 0. Qualified XML overload lookup when full_expr has receiver (e.g. Physics.Raycast, col.Raycast)
        if full_expr and "." in full_expr:
            recv = full_expr.rsplit(".", 1)[0].split(".")[-1].strip()
            if recv:
                recv_type = ""
                if doc_text:
                    m = re.search(rf'(?:\bvar\s+{re.escape(recv)}\s*=\s*(?:new\s+)?([A-Z][A-Za-z0-9_]*)|\b([A-Za-z0-9_<>]+)\s+{re.escape(recv)}\s*(?:=|;|,|\)|\{{))', doc_text)
                    if m:
                        cand = (m.group(1) or m.group(2) or "").split("<")[0].strip()
                        if cand and cand.lower() not in {"return", "new", "var", "in", "is", "as", "if", "else"}:
                            recv_type = cand
                if not recv_type and file_path in self.file_symbols:
                    recv_type = self.file_symbols[file_path]["variables"].get(recv, "")
                if not recv_type:
                    recv_type = recv
                with self.lock:
                    q_key = f"{recv_type}.{symbol}"
                    entries = self.xml_doc_overloads.get(q_key)
                    if not entries:
                        q_low = q_key.lower()
                        for k_ov, v_ov in self.xml_doc_overloads.items():
                            if k_ov.lower() == q_low:
                                entries = v_ov
                                break
                    if entries:
                        return self._pick_best_xml_entry(entries, call_arg_count)

        # 1. Check workspace parsed definitions
        with self.lock:
            if symbol in self.global_declarations and self.global_declarations[symbol]:
                return self.global_declarations[symbol][0]

        # 2. Check XML documentation cache
        with self.lock:
            if symbol in self.xml_doc_overloads and self.xml_doc_overloads[symbol]:
                return self._pick_best_xml_entry(self.xml_doc_overloads[symbol], call_arg_count)
            if symbol in self.xml_doc_cache:
                return self.xml_doc_cache[symbol]

        # 3. Dynamic lookup: find dependencies in project directory
        project_dir = os.path.dirname(file_path) if file_path else self.workspace_path
        if project_dir and os.path.isdir(project_dir):
            self.discover_and_index_dependencies(project_dir)
            with self.lock:
                if symbol in self.xml_doc_overloads and self.xml_doc_overloads[symbol]:
                    return self._pick_best_xml_entry(self.xml_doc_overloads[symbol], call_arg_count)
                if symbol in self.xml_doc_cache:
                    return self.xml_doc_cache[symbol]
                if symbol in self.global_declarations and self.global_declarations[symbol]:
                    return self.global_declarations[symbol][0]

        return None
