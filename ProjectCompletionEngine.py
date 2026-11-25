import os
import re
import threading
from pathlib import Path
from typing import Dict, List, Set, Any, Optional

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
        self.xml_doc_cache: Dict[str, Dict[str, Any]] = {}
        self.indexed_xml_files: Set[str] = set()
        self.indexed_manifests: Set[str] = set()
        self.indexed_packages: Set[str] = set()
        self.indexed_namespaces: Set[str] = set()
        # Dynamic type members: type_name -> list of (member_name, kind)
        self.type_members: Dict[str, List[tuple]] = {}
        # Dynamic type namespace mapping: type_name -> namespace (e.g. InputAction -> UnityEngine.InputSystem)
        self.type_namespaces: Dict[str, str] = {}
        # Dynamic dot accesses observed across files: obj -> set of members
        self.project_dot_accesses: Dict[str, Set[str]] = {}
        self.is_indexing = False

        # Pre-index project dependencies in background after startup settles (zero GIL contention during UI load)
        t_scan = threading.Timer(2.5, self._initial_background_scan)
        t_scan.daemon = True
        t_scan.start()

        # DGX Internal Extension SDK subsystems (for DGX Studio extensions like VolumeControls)
        dgx_ctx_members = [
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
            target_map["DGXExtensionContext"] = dgx_ctx_members
            target_map["ctx"] = dgx_ctx_members
            target_map["_ctx"] = dgx_ctx_members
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

    def _initial_background_scan(self):
        """Scans recent projects on launch in the background with zero UI freeze."""
        try:
            import json
            pod_settings = Path.home() / ".pod_studio" / "settings.json"
            if pod_settings.exists():
                d = json.loads(pod_settings.read_text(encoding="utf-8"))
                for rp in d.get("recent_projects", []):
                    rpath = rp.get("path")
                    if rpath and os.path.isdir(rpath):
                        self.discover_and_index_dependencies(rpath)
        except Exception:
            pass

    def register_extension_types(self, ext_id: str, lang: str, types_dict: Dict[str, Any]):
        """
        Dynamically registers framework / engine types from extensions.
        """
        if not types_dict or not isinstance(types_dict, dict):
            return
        clean_lang = (lang or "").lower().strip()
        lang_map = {
            "js": "javascript", "jsx": "javascriptreact", "ts": "typescript", "tsx": "typescriptreact",
            "cs": "csharp", "gd": "gdscript", "py": "python", "rs": "rust"
        }
        clean_lang = lang_map.get(clean_lang, clean_lang)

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

    def index_workspace(self, folder_path: str):
        if not folder_path or not os.path.exists(folder_path):
            return
        self.workspace_path = os.path.normpath(folder_path)
        t = threading.Thread(target=self._index_worker, daemon=True)
        t.start()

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
                        if len(files_to_index) >= 600:
                            break
                if len(files_to_index) >= 600:
                    break

            for fpath in files_to_index:
                try:
                    with open(fpath, "r", encoding="utf-8", errors="replace") as fh:
                        content = fh.read(160000)
                    self.parse_and_store_file(fpath, content)
                except Exception:
                    pass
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

        # Find project root by walking upward if inside a subfolder (e.g. Assets/Scripts)
        current_check = os.path.abspath(root_dir) if os.path.isdir(root_dir) else os.path.dirname(os.path.abspath(root_dir))
        found_project_root = ""
        for _ in range(5):
            if any(os.path.exists(os.path.join(current_check, marker)) for marker in ("Library", "Packages", "Assets", ".git", "Cargo.toml", "package.json")):
                found_project_root = current_check
                break
            parent = os.path.dirname(current_check)
            if parent == current_check:
                break
            current_check = parent

        search_roots = [r for r in [found_project_root, root_dir, self.workspace_path] if r and os.path.isdir(r)]
        # Also check recent projects if search_roots don't have PackageCache
        if not any(os.path.isdir(os.path.join(sr, "Library", "PackageCache")) for sr in search_roots):
            try:
                import json
                pod_settings = Path.home() / ".pod_studio" / "settings.json"
                if pod_settings.exists():
                    d = json.loads(pod_settings.read_text(encoding="utf-8"))
                    for rp in d.get("recent_projects", []):
                        rpath = rp.get("path")
                        if rpath and os.path.isdir(rpath) and rpath not in search_roots:
                            search_roots.append(rpath)
            except Exception:
                pass

        for target_root in search_roots:
            norm_root = os.path.normcase(os.path.abspath(target_root))
            # Avoid re-scanning unless there are genuinely unindexed namespaces
            if active_usings:
                unindexed_us = [u for u in active_usings if u.lower() not in self.indexed_namespaces]
                if not unindexed_us and norm_root in self.indexed_manifests:
                    continue
                self.indexed_namespaces.update(u.lower() for u in active_usings)
            elif norm_root in self.indexed_manifests:
                continue
            self.indexed_manifests.add(norm_root)

            try:
                # 1. Unity PackageCache / Packages indexing
                pkg_cache = os.path.join(target_root, "Library", "PackageCache")
                if os.path.isdir(pkg_cache):
                    for item in os.listdir(pkg_cache):
                        item_lower = item.lower()
                        should_index_pkg = True
                        if active_usings:
                            using_tokens = []
                            for u in active_usings:
                                using_tokens.extend([tok for tok in re.split(r'[^a-zA-Z0-9]+', u.lower()) if len(tok) >= 3])
                            should_index_pkg = any(tok in item_lower for tok in using_tokens)

                        pkg_dir = os.path.join(pkg_cache, item)
                        pkg_key = f"{norm_root}_{item}"
                        if should_index_pkg and pkg_key not in self.indexed_packages:
                            self.indexed_packages.add(pkg_key)
                            for c_root, c_dirs, c_files in os.walk(pkg_dir):
                                c_dirs[:] = [d for d in c_dirs if not d.endswith("~") and d not in ("Tests", "Documentation", "Samples", "Editor")]
                                for f in c_files:
                                    if f.endswith(".cs"):
                                        f_path = os.path.join(c_root, f)
                                        try:
                                            with open(f_path, "r", encoding="utf-8", errors="replace") as fh:
                                                content = fh.read(160000)
                                            self.parse_and_store_file(f_path, content)
                                        except Exception:
                                            pass

                # 2. Check up to 3 levels deep from target_root for project manifests
                for current_root, dirs, files in os.walk(target_root):
                    dirs[:] = [d for d in dirs if d.lower() not in self.IGNORED_DIRS and not d.startswith(".") and d.lower() != "library"]
                    rel_depth = len(Path(current_root).relative_to(target_root).parts)
                    if rel_depth > 4:
                        dirs.clear()
                        continue

                    for f in files:
                        f_lower = f.lower()
                        f_path = os.path.join(current_root, f)

                        # A. C# / .NET / Unity / Godot C# (.csproj & XML documentation)
                        if f_lower.endswith(".csproj"):
                            self._parse_csproj_references(f_path)
                        elif f_lower.endswith(".xml") and not f_lower.endswith(".csproj.xml"):
                            dll_candidate = os.path.splitext(f_path)[0] + ".dll"
                            if os.path.isfile(dll_candidate) or "ScriptAssemblies" in f_path or "mono" in f_path.lower():
                                self._index_xml_file(f_path)

                        # B. Node / TypeScript / React / Next.js / Astro (.d.ts declarations)
                        elif f_lower.endswith(".d.ts"):
                            self._index_dts_file(f_path)

                        # C. Rust Cargo.toml
                        elif f_lower == "cargo.toml":
                            self._index_cargo_manifest(f_path)

                        # D. Godot project.godot
                        elif f_lower == "project.godot":
                            self._index_godot_manifest(f_path)

                        # E. Unreal Engine .uproject
                        elif f_lower.endswith(".uproject"):
                            self._index_unreal_project(current_root)

                # Check well-known Unity assembly folders if present in project
                unity_asm_dirs = [
                    os.path.join(target_root, "Library", "ScriptAssemblies"),
                    os.path.join(target_root, "Temp", "Bin", "Debug")
                ]
                for udir in unity_asm_dirs:
                    if os.path.isdir(udir):
                        for xml_f in os.listdir(udir):
                            if xml_f.endswith(".xml"):
                                self._index_xml_file(os.path.join(udir, xml_f))

            except Exception:
                pass

    def _parse_csproj_references(self, csproj_path: str):
        try:
            import xml.etree.ElementTree as ET
            tree = ET.parse(csproj_path)
            root = tree.getroot()
            for hint in root.findall(".//HintPath"):
                dll_path = (hint.text or "").strip()
                if dll_path:
                    # If relative path, resolve against csproj directory
                    if not os.path.isabs(dll_path):
                        dll_path = os.path.normpath(os.path.join(os.path.dirname(csproj_path), dll_path))
                    xml_cand = os.path.splitext(dll_path)[0] + ".xml"
                    if os.path.isfile(xml_cand) and xml_cand not in self.indexed_xml_files:
                        self._index_xml_file(xml_cand)
        except Exception:
            pass

    def _index_xml_file(self, xml_path: str):
        try:
            import xml.etree.ElementTree as ET
            norm_p = os.path.normcase(os.path.abspath(xml_path))
            if norm_p in self.indexed_xml_files:
                return
            self.indexed_xml_files.add(norm_p)
            tree = ET.parse(xml_path)
            for m in tree.getroot().findall(".//member"):
                name = m.attrib.get("name", "")
                if not name or len(name) < 3:
                    continue
                kind_code = name[0]  # M = method, T = type, P = property, F = field
                raw_sig = name[2:]
                member_name = raw_sig.split("(")[0].split(".")[-1].split("`")[0]
                summary_el = m.find("summary")
                summary = "".join(summary_el.itertext()).strip() if summary_el is not None else ""
                summary = " ".join(summary.split())

                param_list = []
                for p in m.findall("param"):
                    p_name = p.attrib.get("name", "")
                    p_desc = "".join(p.itertext()).strip()
                    if p_name:
                        param_list.append(f"{p_name}: {p_desc}" if p_desc else p_name)

                type_prefix = raw_sig.split("(")[0]
                if "(" in raw_sig:
                    call_params = raw_sig.split("(")[1].rstrip(")")
                    clean_params = ", ".join(call_params.split(","))
                    title = f"{type_prefix}({clean_params})"
                else:
                    title = type_prefix

                new_entry = {
                    "title": title,
                    "args": param_list,
                    "doc": summary or f"Documentation from {os.path.basename(xml_path)}",
                    "kind": "method" if kind_code == "M" else ("class" if kind_code == "T" else "property")
                }

                with self.lock:
                    if member_name not in self.xml_doc_cache:
                        self.xml_doc_cache[member_name] = new_entry

                    # Register dynamic types and type members for autocompletion & syntax highlighting
                    if kind_code == "T":
                        type_name = member_name
                        self.global_types[type_name] = {"file": xml_path, "language": "csharp"}
                        if type_name not in self.global_declarations:
                            self.global_declarations[type_name] = []
                        self.global_declarations[type_name].append(new_entry)
                        if type_name not in self.type_members:
                            self.type_members[type_name] = []
                        # Store namespace from raw_sig: e.g. T:UnityEngine.InputSystem.InputAction
                        ns_parts = raw_sig.split(".")
                        if len(ns_parts) >= 2:
                            ns = ".".join(ns_parts[:-1])
                            if ns:
                                self.type_namespaces[type_name] = ns
                    else:
                        sig_without_params = raw_sig.split("(")[0]
                        parts = sig_without_params.split(".")
                        if len(parts) >= 2:
                            parent_type = parts[-2].split("`")[0]
                            mem_kind = "method" if kind_code == "M" else "property"
                            if parent_type not in self.type_members:
                                self.type_members[parent_type] = []
                            existing = [x[0] for x in self.type_members[parent_type]]
                            if member_name not in existing:
                                self.type_members[parent_type].append((member_name, mem_kind))

                            if len(parts) >= 3:
                                parent_ns = ".".join(parts[:-2])
                                if parent_ns and parent_type not in self.type_namespaces:
                                    self.type_namespaces[parent_type] = parent_ns

                            if parent_type not in self.project_dot_accesses:
                                self.project_dot_accesses[parent_type] = set()
                            self.project_dot_accesses[parent_type].add(member_name)
                            p_lower = parent_type.lower()
                            if p_lower not in self.project_dot_accesses:
                                self.project_dot_accesses[p_lower] = set()
                            self.project_dot_accesses[p_lower].add(member_name)
        except Exception:
            pass

    def _index_dts_file(self, dts_path: str):
        """Extracts interfaces, types, and functions from TypeScript declaration files."""
        try:
            with open(dts_path, "r", encoding="utf-8", errors="replace") as fh:
                content = fh.read(60000)
            base_name = os.path.basename(dts_path)

            # Match: interface Name { prop: type; method(): type; }
            for m in re.finditer(r'(?:export\s+)?interface\s+([A-Za-z0-9_]+)(?:<[^>]+>)?(?:\s+extends\s+[^{]+)?\s*\{([^}]*)\}', content):
                if_name, if_body = m.group(1), m.group(2)
                with self.lock:
                    self.global_types[if_name] = {"file": dts_path, "language": "typescript"}
                    if if_name not in self.type_members:
                        self.type_members[if_name] = []
                    for line in if_body.splitlines():
                        line = line.strip()
                        prop_m = re.match(r'([A-Za-z0-9_]+)\s*(\??\s*\(|:)', line)
                        if prop_m:
                            p_name = prop_m.group(1)
                            p_kind = "method" if "(" in prop_m.group(2) else "property"
                            if p_name not in [x[0] for x in self.type_members[if_name]]:
                                self.type_members[if_name].append((p_name, p_kind))
                            if if_name not in self.project_dot_accesses:
                                self.project_dot_accesses[if_name] = set()
                            self.project_dot_accesses[if_name].add(p_name)

            # Match: declare function name(...) / export function name(...)
            for m in re.finditer(r'(?:declare\s+|export\s+)?function\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)', content):
                fn_name, p_str = m.group(1), m.group(2)
                with self.lock:
                    clean_params = [p.strip() for p in p_str.split(',') if p.strip()]
                    self.global_declarations[fn_name] = [{
                        "title": f"function {fn_name}({p_str.strip()})",
                        "args": clean_params,
                        "doc": f"Declaration in {base_name}",
                        "kind": "function"
                    }]
        except Exception:
            pass

    def _index_cargo_manifest(self, cargo_path: str):
        """Indexes Rust crate dependencies from Cargo.toml."""
        try:
            with open(cargo_path, "r", encoding="utf-8", errors="replace") as fh:
                content = fh.read(20000)
            in_deps = False
            for line in content.splitlines():
                line = line.strip()
                if line.startswith("[") and "dependencies" in line:
                    in_deps = True
                    continue
                elif line.startswith("["):
                    in_deps = False
                if in_deps and "=" in line:
                    crate_name = line.split("=")[0].strip()
                    if crate_name and crate_name.isidentifier():
                        with self.lock:
                            self.global_types[crate_name] = {"file": cargo_path, "language": "rust"}
        except Exception:
            pass

    def _index_godot_manifest(self, godot_path: str):
        """Registers Godot project context and engine class baseline."""
        godot_core_nodes = [
            "Node", "Node2D", "Node3D", "CharacterBody2D", "CharacterBody3D",
            "RigidBody2D", "RigidBody3D", "Area2D", "Area3D", "CollisionShape2D",
            "Sprite2D", "Sprite3D", "Camera2D", "Camera3D", "AnimationPlayer",
            "Control", "CanvasLayer", "Timer", "Vector2", "Vector3", "Transform2D", "Transform3D"
        ]
        godot_core_methods = [
            ("get_node", "method"), ("add_child", "method"), ("remove_child", "method"),
            ("queue_free", "method"), ("get_tree", "method"), ("move_and_slide", "method"),
            ("is_on_floor", "method"), ("look_at", "method"), ("emit_signal", "method")
        ]
        with self.lock:
            for node in godot_core_nodes:
                self.global_types[node] = {"file": godot_path, "language": "gdscript"}
                if node not in self.type_members:
                    self.type_members[node] = list(godot_core_methods)

    def _index_unreal_project(self, unreal_dir: str):
        """Registers Unreal Engine context."""
        ue_core_types = [
            "AActor", "APawn", "ACharacter", "APlayerController", "UObject",
            "USceneComponent", "UStaticMeshComponent", "FVector", "FRotator", "FTransform"
        ]
        ue_core_members = [
            ("GetActorLocation", "method"), ("SetActorLocation", "method"),
            ("GetActorRotation", "method"), ("SetActorRotation", "method"),
            ("GetWorld", "method"), ("Destroy", "method")
        ]
        with self.lock:
            for ue_t in ue_core_types:
                self.global_types[ue_t] = {"file": unreal_dir, "language": "cpp"}
                if ue_t not in self.type_members:
                    self.type_members[ue_t] = list(ue_core_members)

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

        # 2. Language-specific AST/Regex Extraction
        if ext == ".rs":
            # Rust structs, enums, traits
            for s in re.findall(r'(?:pub(?:\(crate\))?\s+)?(?:struct|enum|trait)\s+([A-Za-z0-9_]+)', content):
                types.add(s)
                declarations[s] = {"title": f"struct {s}", "args": [], "doc": f"Rust declaration in {base_name}", "kind": "class"}
            # Rust impl blocks: impl StructName { pub fn method(...) }
            for impl_m in re.finditer(r'impl(?:\s+<[^>]+>)?\s+([A-Za-z0-9_]+)[^{]*\{([^}]*)\}', content):
                struct_name, impl_body = impl_m.group(1), impl_m.group(2)
                if struct_name not in local_type_members:
                    local_type_members[struct_name] = []
                for fn_m in re.finditer(r'(?:pub\s+)?fn\s+([A-Za-z0-9_]+)', impl_body):
                    local_type_members[struct_name].append((fn_m.group(1), "method"))
            # Rust functions
            for m in re.finditer(r'(?m)(?:pub\s+)?fn\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)(?:\s*->\s*([^{;]+))?', content):
                fn_name, p_str, ret = m.group(1), m.group(2), m.group(3)
                functions.add(fn_name)
                clean_params = [p.strip() for p in p_str.split(',') if p.strip() and p.strip() not in ('&self', '&mut self', 'self')]
                ret_str = f" -> {ret.strip()}" if ret else ""
                declarations[fn_name] = {
                    "title": f"fn {fn_name}({p_str.strip()}){ret_str}",
                    "args": clean_params,
                    "doc": f"Function defined in {base_name}",
                    "kind": "function"
                }
            # Rust let bindings with explicit types
            for var_name, var_type in re.findall(r'let\s+(?:mut\s+)?([a-zA-Z0-9_]+)\s*:\s*([A-Za-z0-9_]+)', content):
                variables[var_name] = var_type

        elif ext == ".gd":
            # Godot GDScript class_name
            for c in re.findall(r'class_name\s+([A-Za-z0-9_]+)', content):
                types.add(c)
                declarations[c] = {"title": f"class_name {c}", "args": [], "doc": f"GDScript class in {base_name}", "kind": "class"}
                if c not in local_type_members:
                    local_type_members[c] = []
            for c in re.findall(r'class\s+([A-Za-z0-9_]+)\s*:', content):
                types.add(c)
            # GDScript functions
            for m in re.finditer(r'(?m)^[ \t]*func\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)(?:\s*->\s*([^:]+))?:', content):
                fn_name, p_str, ret = m.group(1), m.group(2), m.group(3)
                functions.add(fn_name)
                clean_params = [p.strip() for p in p_str.split(',') if p.strip()]
                ret_str = f" -> {ret.strip()}" if ret else ""
                declarations[fn_name] = {
                    "title": f"func {fn_name}({p_str.strip()}){ret_str}",
                    "args": clean_params,
                    "doc": f"GDScript function in {base_name}",
                    "kind": "function"
                }
                for c in types:
                    if c in local_type_members:
                        local_type_members[c].append((fn_name, "method"))
            # GDScript vars with explicit types
            for var_name, var_type in re.findall(r'(?:@export\s+)?var\s+([a-zA-Z0-9_]+)\s*:\s*([A-Za-z0-9_]+)', content):
                variables[var_name] = var_type

        elif ext == ".cs":
            # Extract namespace
            ns_match = re.search(r'(?m)^[ \t]*namespace\s+([A-Za-z0-9_\.]+)', content)
            file_ns = ns_match.group(1).strip() if ns_match else ""

            # C# classes, structs, interfaces, records
            for c in re.findall(r'(?:class|struct|interface|record)\s+([A-Za-z0-9_]+)', content):
                if c not in ("if", "while", "for", "switch", "class", "struct", "interface", "record"):
                    types.add(c)
                    declarations[c] = {"title": f"class {c}", "args": [], "doc": f"Type declared in {base_name}", "kind": "class"}
                    if file_ns:
                        self.type_namespaces[c] = file_ns
                    if c not in local_type_members:
                        local_type_members[c] = []

            # C# generic type arguments: <Type>
            for gt in re.findall(r'<([A-Za-z0-9_]+)>', content):
                if gt not in ("T", "U", "K", "V") and gt not in types:
                    types.add(gt)

            # C# public methods
            for m in re.finditer(r'(?m)^[ \t]*public\s+(?:(?:unsafe|override|virtual|static|async|new|sealed)\s+)*[A-Za-z0-9_<>\[\]\?]+\s+([A-Za-z0-9_]+)\s*(?:<[^>]+>)?\s*\(([^;{}]*)\)\s*[{;]', content):
                fn_name, p_str = m.group(1), m.group(2)
                if fn_name not in ("if", "while", "for", "switch", "catch", "return", "throw", "new", "using", "else"):
                    functions.add(fn_name)
                    clean_params = [p.strip() for p in p_str.split(',') if p.strip()]
                    declarations[fn_name] = {
                        "title": f"{fn_name}({p_str.strip()})",
                        "args": clean_params,
                        "doc": f"Method defined in {base_name}",
                        "kind": "method"
                    }
                    for c in types:
                        if c in local_type_members:
                            local_type_members[c].append((fn_name, "method"))

            # C# public properties
            for p in re.finditer(r'(?m)^[ \t]*public\s+(?:(?:unsafe|override|virtual|static|readonly|new)\s+)*[A-Za-z0-9_<>\[\]\?]+\s+([A-Za-z0-9_]+)\s*(?:=>|\{\s*(?:get|set))', content):
                p_name = p.group(1)
                if p_name not in ("if", "while", "for", "switch", "class"):
                    for c in types:
                        if c in local_type_members:
                            local_type_members[c].append((p_name, "property"))

            # Inferred method calls and generic invocations (e.g. GetComponent<Rigidbody>(), AddForce(), etc.)
            for call_m in re.finditer(r'\b([A-Za-z_][A-Za-z0-9_]*)\s*(?:<[^>\n]+>\s*)?\(', content):
                callee = call_m.group(1)
                if callee not in ("if", "while", "for", "switch", "catch", "return", "throw", "new", "sizeof", "typeof", "nameof"):
                    functions.add(callee)

            # C# field, variable, and property declarations: [optional modifier] Type name [= | ; | {]
            for m in re.finditer(r'(?m)^[ \t]*(?:(?:public|private|protected|internal|static)\s+)?([A-Za-z0-9_<>\[\]]+)\s+([a-zA-Z0-9_]+)\s*(?:=|;|\{)', content):
                var_type, var_name = m.group(1), m.group(2)
                if var_type not in {"return", "new", "throw", "case", "if", "while", "for", "var", "else", "class", "namespace", "using", "void"}:
                    variables[var_name] = var_type
                    if var_type.isalnum() and var_type[0].isupper():
                        types.add(var_type)

        elif ext == ".py":
            for c in re.findall(r'class\s+([A-Za-z0-9_]+)', content):
                types.add(c)
                declarations[c] = {"title": f"class {c}", "args": [], "doc": f"Class defined in {base_name}", "kind": "class"}
            for m in re.finditer(r'(?m)^[ \t]*(?:async\s+)?def\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)(?:\s*->\s*([^:]+))?:', content):
                fn_name, p_str, ret = m.group(1), m.group(2), m.group(3)
                functions.add(fn_name)
                clean_params = [p.strip() for p in p_str.split(',') if p.strip() and p.strip() not in ('self', 'cls')]
                ret_str = f" -> {ret.strip()}" if ret else ""
                declarations[fn_name] = {
                    "title": f"def {fn_name}({p_str.strip()}){ret_str}",
                    "args": clean_params,
                    "doc": f"Function defined in {base_name}",
                    "kind": "function"
                }
            for var_name, var_type in re.findall(r'([a-zA-Z0-9_]+)\s*:\s*([A-Za-z0-9_]+)', content):
                variables[var_name] = var_type

        elif ext in {".ts", ".js", ".tsx", ".jsx", ".astro", ".vue"}:
            for c in re.findall(r'(?:class|interface|type)\s+([A-Za-z0-9_]+)', content):
                types.add(c)
                declarations[c] = {"title": f"type {c}", "args": [], "doc": f"Type declared in {base_name}", "kind": "class"}
            for m in re.finditer(r'(?m)^[ \t]*(?:(?:export(?:\s+default)?|public|private|protected|async|static)\s+)*(?:function\s+([A-Za-z0-9_]+)|([A-Za-z0-9_]+)\s*\(([^)]*)\))', content):
                fn_name = m.group(1) or m.group(2)
                p_str = m.group(3) or ""
                if fn_name and fn_name not in {"if", "for", "while", "switch", "catch"}:
                    functions.add(fn_name)
                    clean_params = [p.strip() for p in p_str.split(',') if p.strip()]
                    declarations[fn_name] = {
                        "title": f"{fn_name}({p_str.strip()})",
                        "args": clean_params,
                        "doc": f"Function defined in {base_name}",
                        "kind": "function"
                    }
            for var_name, var_type in re.findall(r'(?:const|let|var)\s+([a-zA-Z0-9_]+)\s*:\s*([A-Za-z0-9_]+)', content):
                variables[var_name] = var_type

        elif ext in {".cpp", ".c", ".h", ".hpp"}:
            for c in re.findall(r'(?:class|struct)\s+([A-Za-z0-9_]+)', content):
                types.add(c)
                declarations[c] = {"title": f"class {c}", "args": [], "doc": f"Type declared in {base_name}", "kind": "class"}
            for m in re.finditer(r'([A-Za-z0-9_:<>&*]+)\s+([A-Za-z0-9_]+)\s*\(([^;{}]*)\)\s*[{;]', content):
                ret_t, fn_name, p_str = m.group(1), m.group(2), m.group(3)
                if fn_name not in {"if", "for", "while", "switch"}:
                    functions.add(fn_name)
                    clean_params = [p.strip() for p in p_str.split(',') if p.strip()]
                    declarations[fn_name] = {
                        "title": f"{ret_t} {fn_name}({p_str.strip()})",
                        "args": clean_params,
                        "doc": f"Function declared in {base_name}",
                        "kind": "function"
                    }

        file_lang = self._detect_language(ext, content)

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
                self.global_types[t] = {"file": file_path, "language": file_lang}
            for fn, decl in declarations.items():
                if fn not in self.global_declarations:
                    self.global_declarations[fn] = []
                self.global_declarations[fn].append(decl)

            # Update project_dot_accesses cleanly, removing stale entries from previous parse of this file
            affected_objs = set(old_dot_accesses.keys()) | set(dot_accesses.keys())
            for obj in affected_objs:
                rebuilt = set()
                for f_data in self.file_symbols.values():
                    f_dots = f_data.get("dot_accesses", {})
                    if obj in f_dots:
                        rebuilt.update(f_dots[obj])
                if rebuilt:
                    self.project_dot_accesses[obj] = rebuilt
                elif obj in self.project_dot_accesses:
                    del self.project_dot_accesses[obj]
            for t_name, mems in local_type_members.items():
                if t_name not in self.type_members:
                    self.type_members[t_name] = []
                self.type_members[t_name].extend(mems)

    def get_completions(self, file_path: str, line: int, col: int, target_obj: str, prefix: str, current_doc: str = "", force_lang: str = "", on_update: Optional[Any] = None) -> List[Dict[str, Any]]:
        """
        Calculates context-aware, language-adaptive completions dynamically.
        100% dynamic: walks types, multi-level chained dot accesses, and dynamic member harvests.
        """
        ext = os.path.splitext(file_path)[1].lower() if file_path else ""
        detected = self._detect_language(ext, current_doc)
        raw_lang = (force_lang or detected or "general").lower().strip()
        lang_alias = {
            "cs": "csharp", "c#": "csharp", "py": "python", "rs": "rust",
            "gd": "gdscript", "js": "javascript", "ts": "javascript", "tsx": "javascript", "jsx": "javascript"
        }
        lang = lang_alias.get(raw_lang, raw_lang)
        prefix_lower = prefix.lower() if prefix else ""
        obj_lower = target_obj.lower() if target_obj else ""

        results = []
        seen = set()

        norm_cur_file = os.path.normcase(os.path.abspath(file_path)) if (file_path and os.path.isabs(file_path)) else os.path.normcase(file_path or "")

        with self.lock:
            # Extract imported namespaces in current document (e.g. using UnityEngine.InputSystem;)
            doc_usings = [u.strip() for u in re.findall(r'using\s+([A-Za-z0-9_\.]+);?', current_doc)]

            # Check if background indexing is needed for unindexed project/namespaces (ZERO UI freeze)
            project_dir = os.path.dirname(file_path) if file_path else self.workspace_path
            if project_dir and os.path.isdir(project_dir):
                norm_p = os.path.normcase(os.path.abspath(project_dir))
                unindexed_us = [u for u in doc_usings if u.lower() not in self.indexed_namespaces]
                if norm_p not in self.indexed_manifests or unindexed_us:
                    def _async_index_and_notify():
                        self.discover_and_index_dependencies(project_dir, doc_usings)
                        if on_update and callable(on_update):
                            try:
                                on_update()
                            except Exception:
                                pass

                    threading.Thread(
                        target=_async_index_and_notify,
                        daemon=True
                    ).start()

            # Gather relevant language types
            lang_types = dict(self.COMMON_TYPE_MEMBERS.get("general", {}))
            if lang in ("javascript", "typescript", "typescriptreact", "javascriptreact"):
                lang_types.update(self.COMMON_TYPE_MEMBERS.get("javascript", {}))
                lang_types.update(self.COMMON_TYPE_MEMBERS.get("typescript", {}))
            lang_types.update(self.COMMON_TYPE_MEMBERS.get(lang, {}))

            # IF TARGET OBJECT ACCESS (e.g. Physics. or cam1. or player. or main. or ctx.keyboard.)
            if target_obj:
                segs = target_obj.split(".")
                last_seg = segs[-1]

                # B. Multi-level chained dot resolution: walk through segments
                effective_type = ""
                # Check if base segment is a declared variable in active document or file
                base_seg = segs[0]
                if current_doc:
                    patterns = [
                        rf'(?:let\s+(?:mut\s+)?)?{re.escape(base_seg)}\s*:\s*([A-Za-z0-9_]+)',
                        rf'(?:@export\s+)?var\s+{re.escape(base_seg)}\s*:\s*([A-Za-z0-9_]+)',
                        rf'(?:\[[^\]]*\]\s*)*(?:(?:public|private|protected|internal|static|readonly)\s+)*([A-Za-z0-9_<>]+)\s+{re.escape(base_seg)}\s*(?:=|;|,|\)|\{{)',
                        rf'([A-Za-z0-9_<>]+)\s+{re.escape(base_seg)}\s*(?:=|;|,|\)|\{{)',
                        rf'var\s+{re.escape(base_seg)}\s*=\s*new\s+([A-Za-z0-9_]+)'
                    ]
                    for pat in patterns:
                        m = re.search(pat, current_doc)
                        if m:
                            effective_type = m.group(1)
                            break

                if not effective_type and file_path in self.file_symbols:
                    effective_type = self.file_symbols[file_path]["variables"].get(base_seg, "")

                if not effective_type:
                    # Check if base segment is a type name itself
                    if base_seg in self.type_members or base_seg in lang_types or base_seg in self.global_types:
                        effective_type = base_seg
                    else:
                        for kt in list(self.type_members.keys()) + list(lang_types.keys()):
                            if kt.lower() == base_seg.lower():
                                effective_type = kt
                                break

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
                curr_type = effective_type
                for seg in segs[1:]:
                    next_type = ""
                    # 1. Singleton/instance property idiom on a type: T.current, T.instance, T.default, T.main -> returns T
                    if seg.lower() in ("current", "instance", "default", "active", "main", "shared") and curr_type:
                        next_type = curr_type
                    # 2. Check if seg directly matches a known type case-insensitively (e.g. transform -> Transform)
                    if not next_type:
                        for kt in list(self.type_members.keys()) + list(self.global_types.keys()) + list(lang_types.keys()):
                            if kt.lower() == seg.lower():
                                next_type = kt
                                break
                    # 3. Check if member on curr_type matches a known type
                    if not next_type and curr_type:
                        mems = self.type_members.get(curr_type) or lang_types.get(curr_type) or []
                        for m_name, m_kind in mems:
                            if m_name.lower() == seg.lower():
                                for kt in list(self.type_members.keys()) + list(self.global_types.keys()):
                                    if kt.lower() == m_name.lower():
                                        next_type = kt
                                        break
                                break
                    curr_type = next_type or seg

                # If curr_type resolved, pull all its members
                if curr_type:
                    type_mems = self.type_members.get(curr_type) or lang_types.get(curr_type)
                    if not type_mems:
                        for kt in list(self.type_members.keys()) + list(lang_types.keys()):
                            if kt.lower() == curr_type.lower():
                                type_mems = self.type_members.get(kt) or lang_types.get(kt)
                                break
                    if type_mems:
                        for mem_name, mem_kind in type_mems:
                            self._add_match(results, seen, mem_name, mem_kind, prefix_lower, 90)

                # C. Dynamic duck-typing fallback on last segment (only if not explicitly scoped out)
                if not results and not is_scoped_out:
                    last_seg_mems = self.type_members.get(last_seg) or lang_types.get(last_seg)
                    if not last_seg_mems:
                        for kt in list(self.type_members.keys()) + list(lang_types.keys()):
                            if kt.lower() == last_seg.lower():
                                last_seg_mems = self.type_members.get(kt) or lang_types.get(kt)
                                break
                    if last_seg_mems:
                        for mem_name, mem_kind in last_seg_mems:
                            self._add_match(results, seen, mem_name, mem_kind, prefix_lower, 85)

                # D. Duck-typing fallback from workspace/local dot accesses ONLY when type could not be resolved
                if not results and not is_scoped_out:
                    if target_obj in self.project_dot_accesses:
                        for mem in self.project_dot_accesses[target_obj]:
                            self._add_match(results, seen, mem, "property", prefix_lower, 75)
                    if last_seg in self.project_dot_accesses:
                        for mem in self.project_dot_accesses[last_seg]:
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

                # F. Universal object methods
                universal_methods = ["ToString", "Equals", "GetHashCode", "GetType"] if lang == "csharp" else ["toString", "valueOf"]
                for um in universal_methods:
                    self._add_match(results, seen, um, "method", prefix_lower, 30)

            else:
                # NORMAL WORD COMPLETION (Types, Functions, Keywords, Variables)
                # 1. Dynamically indexed library types
                for t, t_info in self.global_types.items():
                    auto_imp = self.type_namespaces.get(t, "")
                    self._add_match(results, seen, t, "class", prefix_lower, 55, auto_import=auto_imp)

                # 2. Dynamically harvested type names
                for t_name in self.type_members.keys():
                    auto_imp = self.type_namespaces.get(t_name, "")
                    self._add_match(results, seen, t_name, "class", prefix_lower, 52, auto_import=auto_imp)

                # 3. Known extension types and functions
                for kt, kmems in lang_types.items():
                    type_kind = "class" if (kt and kt[0].isupper()) else "property"
                    self._add_match(results, seen, kt, type_kind, prefix_lower, 50)
                    for m_name, m_kind in kmems:
                        self._add_match(results, seen, m_name, m_kind, prefix_lower, 48)

                # 4. Workspace functions and variables
                for f_file, f_data in self.file_symbols.items():
                    norm_f_file = os.path.normcase(os.path.abspath(f_file)) if os.path.isabs(f_file) else os.path.normcase(f_file)
                    if norm_cur_file and norm_f_file == norm_cur_file:
                        for var_name in f_data["variables"].keys():
                            self._add_match(results, seen, var_name, "variable", prefix_lower, 45)
                    for func_name in f_data["functions"]:
                        self._add_match(results, seen, func_name, "function", prefix_lower, 42)

        # Sort: priority DESC, label length ASC
        results.sort(key=lambda x: (-x["priority"], len(x["label"])))
        return results[:35]

    def _add_match(self, results: list, seen: set, label: str, kind: str, prefix_lower: str, base_priority: int, auto_import: str = ""):
        if not label:
            return
        key = (label, kind)
        if key in seen:
            return
        if label.lower() == prefix_lower:
            return

        priority = base_priority
        if prefix_lower:
            if label.lower().startswith(prefix_lower):
                priority = base_priority + 25
            else:
                return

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
        ext_map = {
            "gd": "gdscript",
            "rs": "rust",
            "cs": "csharp",
            "py": "python",
            "ts": "typescript", "tsx": "typescript",
            "js": "javascript", "jsx": "javascript",
            "cpp": "cpp", "cc": "cpp", "cxx": "cpp", "c": "c", "h": "cpp", "hpp": "cpp",
            "astro": "astro",
            "vue": "vue",
            "svelte": "svelte",
            "go": "go",
            "json": "json",
            "html": "html",
            "css": "css",
            "qml": "qml"
        }
        if clean_ext in ext_map:
            return ext_map[clean_ext]
        if clean_ext in self.COMMON_TYPE_MEMBERS:
            return clean_ext
        if "extends " in doc or "class_name " in doc:
            return "gdscript"
        if "fn main()" in doc or "pub struct" in doc:
            return "rust"
        if "using " in doc or "namespace " in doc:
            return "csharp"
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
            types = list(data.get("classes", []))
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

    def get_symbol_info(self, symbol: str, file_path: str = "", doc_text: str = "", language: str = "") -> Optional[Dict[str, Any]]:
        if not symbol:
            return None

        # 1. Check workspace parsed definitions
        with self.lock:
            if symbol in self.global_declarations and self.global_declarations[symbol]:
                return self.global_declarations[symbol][0]

        # 2. Check XML documentation cache
        with self.lock:
            if symbol in self.xml_doc_cache:
                return self.xml_doc_cache[symbol]

        # 3. Dynamic lookup: find dependencies in project directory
        project_dir = os.path.dirname(file_path) if file_path else self.workspace_path
        if project_dir and os.path.isdir(project_dir):
            self.discover_and_index_dependencies(project_dir)
            with self.lock:
                if symbol in self.xml_doc_cache:
                    return self.xml_doc_cache[symbol]
                if symbol in self.global_declarations and self.global_declarations[symbol]:
                    return self.global_declarations[symbol][0]

        return None
