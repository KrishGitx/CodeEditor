import os
import re


def _index_unity_dependencies(target_root: str, active_usings, engine) -> None:
    """Indexes Unity PackageCache, Managed XML docs, and ScriptAssemblies for a Unity workspace."""
    if not target_root or not os.path.isdir(target_root):
        return
    if not os.path.isfile(os.path.join(target_root, "ProjectSettings", "ProjectVersion.txt")):
        return

    norm_root = os.path.normcase(os.path.abspath(target_root))

    # 1. Unity PackageCache / Packages indexing (index unimported packages once in background for auto-import)
    pkg_cache = os.path.join(target_root, "Library", "PackageCache")
    if os.path.isdir(pkg_cache):
        for item in os.listdir(pkg_cache):
            pkg_dir = os.path.join(pkg_cache, item)
            pkg_key = f"{norm_root}_{item}"
            if os.path.isdir(pkg_dir) and pkg_key not in engine.indexed_packages:
                engine.indexed_packages.add(pkg_key)
                for c_root, c_dirs, c_files in os.walk(pkg_dir):
                    c_dirs[:] = [d for d in c_dirs if not d.endswith("~") and d not in ("Tests", "Documentation", "Samples", "Editor")]
                    for f in c_files:
                        if f.endswith(".cs"):
                            f_path = os.path.join(c_root, f)
                            try:
                                with open(f_path, "r", encoding="utf-8", errors="replace") as fh:
                                    content = fh.read(160_000)
                                engine.parse_and_store_file(f_path, content)
                            except Exception:
                                pass

    # 2. Unity Editor Managed XML docs from ProjectSettings/ProjectVersion.txt
    pv_file = os.path.join(target_root, "ProjectSettings", "ProjectVersion.txt")
    if os.path.isfile(pv_file):
        try:
            pv_txt = open(pv_file, "r", encoding="utf-8", errors="ignore").read()
            m_ver = re.search(r'm_EditorVersion:\s*([^\s\r\n]+)', pv_txt)
            if m_ver:
                u_ver = m_ver.group(1).strip()
                pf = os.environ.get("ProgramFiles", r"C:\Program Files")
                pf86 = os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")
                cand_bases = [
                    os.path.join(pf, "Unity Hub", "Unity Editor", u_ver, "Editor", "Data", "Managed", "UnityEngine"),
                    os.path.join(pf, "Unity", "Hub", "Editor", u_ver, "Editor", "Data", "Managed", "UnityEngine"),
                    os.path.join(pf86, "Unity Hub", "Unity Editor", u_ver, "Editor", "Data", "Managed", "UnityEngine"),
                ]
                for udir in cand_bases:
                    if os.path.isdir(udir):
                        for xml_f in os.listdir(udir):
                            if xml_f.endswith(".xml"):
                                engine._index_xml_file(os.path.join(udir, xml_f), "csharp")
                        break
                # Also index Managed/*.xml (e.g. mscorlib, netstandard, System.*) if present
                for udir in cand_bases:
                    managed_dir = os.path.dirname(udir)
                    if os.path.isdir(managed_dir):
                        for xml_f in os.listdir(managed_dir):
                            if xml_f.endswith(".xml"):
                                engine._index_xml_file(os.path.join(managed_dir, xml_f), "csharp")
                        break
        except Exception:
            pass

    # 3. Unity ScriptAssemblies / Temp assembly XML docs
    for udir in (
        os.path.join(target_root, "Library", "ScriptAssemblies"),
        os.path.join(target_root, "Temp", "Bin", "Debug"),
    ):
        if os.path.isdir(udir):
            for xml_f in os.listdir(udir):
                if xml_f.endswith(".xml"):
                    engine._index_xml_file(os.path.join(udir, xml_f))


def _extract_csharp_imports(doc_text: str):
    return [u.strip() for u in re.findall(r'^\s*using\s+(?:static\s+)?([A-Za-z0-9_\.]+)\s*;?', doc_text or "", re.MULTILINE)]


def register_completion(engine):
    if engine:
        engine.register_exclusions(["library", "temp", "logs", "usersettings", "memorycaptures"])
        engine.register_dependency_indexer(_index_unity_dependencies)
        if hasattr(engine, "register_import_extractor"):
            engine.register_import_extractor(["csharp"], _extract_csharp_imports)
        if hasattr(engine, "register_universal_methods"):
            engine.register_universal_methods(["csharp"], ["ToString", "Equals", "GetHashCode", "GetType"])
        try:
            from extensions.csharp.main import _parse_csharp_file, _extract_csharp_base_types
            if hasattr(engine, "register_file_parser") and ".cs" not in getattr(engine, "_file_parsers", {}):
                engine.register_file_parser([".cs", ".csx"], _parse_csharp_file)
            if hasattr(engine, "register_base_type_extractor"):
                engine.register_base_type_extractor(["csharp"], _extract_csharp_base_types)
        except Exception:
            pass
        if hasattr(engine, "register_type_inheritance"):
            engine.register_type_inheritance("csharp", {
                "MonoBehaviour": ["Behaviour", "Component", "Object"],
                "Camera": ["Behaviour", "Component", "Object"],
                "Light": ["Behaviour", "Component", "Object"],
                "AudioSource": ["Behaviour", "Component", "Object"],
                "Animator": ["Behaviour", "Component", "Object"],
                "Behaviour": ["Component", "Object"],
                "Collider": ["Component", "Object"],
                "BoxCollider": ["Collider", "Component", "Object"],
                "SphereCollider": ["Collider", "Component", "Object"],
                "CapsuleCollider": ["Collider", "Component", "Object"],
                "MeshCollider": ["Collider", "Component", "Object"],
                "Renderer": ["Component", "Object"],
                "MeshRenderer": ["Renderer", "Component", "Object"],
                "Rigidbody": ["Component", "Object"],
                "Transform": ["Component", "Object"],
                "Component": ["Object"],
                "ScriptableObject": ["Object"],
            })


def activate(ctx):
    engine = getattr(ctx, "completion_engine", None) or getattr(getattr(ctx, "_manager", None), "completion_engine", None)
    register_completion(engine)
