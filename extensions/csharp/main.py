import os
import re


def _extract_csharp_imports(doc_text: str):
    return [u.strip() for u in re.findall(r'^\s*using\s+(?:static\s+)?([A-Za-z0-9_\.]+)\s*;?', doc_text or "", re.MULTILINE)]


def _extract_csharp_base_types(doc_text: str):
    bases = []
    for m in re.finditer(r'(?:class|struct|interface|record)\s+[A-Za-z0-9_]+(?:\s*<[^>]+>)?\s*:\s*([A-Za-z0-9_,\s\.]+)', doc_text or ""):
        for part in m.group(1).split(","):
            b = part.strip().split(".")[-1].split("<")[0].strip()
            if b and b not in bases:
                bases.append(b)
    return bases


def _parse_csharp_file(file_path: str, content: str, engine):
    base_name = os.path.basename(file_path)
    types = set()
    functions = set()
    variables = {}
    declarations = {}
    local_type_members = {}

    import bisect
    ns_positions = []
    ns_names = []
    for nsm in re.finditer(r'(?m)^[ \t]*namespace\s+([A-Za-z0-9_\.]+)', content):
        ns_positions.append(nsm.start())
        ns_names.append(nsm.group(1).strip())

    def _ns_at(pos: int) -> str:
        idx = bisect.bisect_right(ns_positions, pos) - 1
        return ns_names[idx] if idx >= 0 else ""

    _noise_words = {"var", "new", "by", "is", "as", "in", "to", "of", "on", "at", "an", "or", "if", "from", "into", "join", "let", "where", "select", "group", "orderby", "equals", "get", "set", "value", "class", "struct", "interface", "record", "while", "for", "switch"}
    inh_updates = {}
    for tm in re.finditer(r'(?:class|struct|interface|record)\s+([A-Za-z0-9_]+)(?:\s*<[^>]+>)?(?:\s*:\s*([A-Za-z0-9_,\s\.]+))?', content):
        c = tm.group(1)
        if c.lower() not in _noise_words and len(c) >= 2 and not (c[0].islower() and len(c) <= 3):
            types.add(c)
            declarations[c] = {"title": f"class {c}", "args": [], "doc": f"Type declared in {base_name}", "kind": "class"}
            file_ns = _ns_at(tm.start())
            if file_ns and engine is not None:
                if hasattr(engine, "_set_preferred_namespace"):
                    engine._set_preferred_namespace(c, file_ns)
                else:
                    engine.type_namespaces[c] = file_ns
            if tm.group(2):
                bases = [p.strip().split(".")[-1].split("<")[0].strip() for p in tm.group(2).split(",") if p.strip()]
                bases = [b for b in bases if b and b != c]
                if bases:
                    inh_updates[c] = bases
            if c not in local_type_members:
                local_type_members[c] = []
    if inh_updates and engine is not None and hasattr(engine, "register_type_inheritance"):
        engine.register_type_inheritance("csharp", inh_updates)

    for gt in re.findall(r'<([A-Za-z0-9_]+)>', content):
        if len(gt) >= 2 and gt.lower() not in _noise_words and not (gt[0].islower() and len(gt) <= 3) and not re.match(r'^T\d+$', gt) and gt not in types:
            types.add(gt)

    for m in re.finditer(r'(?m)^[ \t]*(?:\[[^\]]*\]\s*)*public\s+(?:(?:unsafe|override|virtual|static|async|new|sealed|extern)\s+)*[A-Za-z0-9_<>\[\]\?\.]+\s+([A-Za-z0-9_]+)\s*(?:<[^>]+>)?\s*\(([^;{}]*)\)\s*(?:[{;]|=>)', content):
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

    for p in re.finditer(r'(?m)^[ \t]*(?:\[[^\]]*\]\s*)*public\s+(?:(?:unsafe|override|virtual|static|readonly|new|extern)\s+)*([A-Za-z0-9_<>\[\]\?\.]+)\s+([A-Za-z0-9_]+)\s*(?:=>|\{\s*(?:get|set))', content):
        p_ret = p.group(1).split(".")[-1].split("<")[0].rstrip("?[]").strip()
        p_name = p.group(2)
        if p_name not in ("if", "while", "for", "switch", "class"):
            for c in types:
                if c in local_type_members:
                    local_type_members[c].append((p_name, "property"))
                if engine is not None and hasattr(engine, "member_types") and p_ret:
                    engine.member_types[(c.lower(), p_name.lower())] = p_ret

    for call_m in re.finditer(r'\b([A-Za-z_][A-Za-z0-9_]*)\s*(?:<[^>\n]+>\s*)?\(', content):
        callee = call_m.group(1)
        if callee not in ("if", "while", "for", "switch", "catch", "return", "throw", "new", "sizeof", "typeof", "nameof"):
            functions.add(callee)

    for m in re.finditer(r'(?m)^[ \t]*(?:\[[^\]]*\]\s*)*(?:(public|private|protected|internal)\s+)?(?:(?:static|readonly|const|volatile|new)\s+)*([A-Za-z0-9_<>\[\]\?\.]+)\s+([a-zA-Z0-9_]+)\s*(?:=|;|\{)', content):
        acc_mod, var_type, var_name = (m.group(1) or ""), m.group(2), m.group(3)
        if var_type not in {"return", "new", "throw", "case", "if", "while", "for", "foreach", "var", "else", "class", "struct", "interface", "record", "namespace", "using", "void"}:
            variables[var_name] = var_type
            base_vt = var_type.split(".")[-1].split("<")[0].rstrip("?[]").strip()
            if base_vt and base_vt[0].isupper():
                types.add(base_vt)
            if acc_mod in ("public", "internal") and var_name not in ("if", "while", "for", "switch", "class"):
                for c in types:
                    if c in local_type_members:
                        local_type_members[c].append((var_name, "property"))
                    if engine is not None and hasattr(engine, "member_types") and base_vt:
                        engine.member_types[(c.lower(), var_name.lower())] = base_vt

    return {
        "types": types,
        "functions": functions,
        "variables": variables,
        "declarations": declarations,
        "local_type_members": local_type_members,
    }


def _find_dotnet_ref_xml_dir() -> str:
    """Dynamically locates the newest installed .NET Reference Pack XML doc directory."""
    candidates = []
    pf = os.environ.get("ProgramFiles", r"C:\Program Files")
    pf86 = os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)")
    dotnet_root = os.environ.get("DOTNET_ROOT", os.path.join(pf, "dotnet"))

    search_roots = [
        os.path.join(dotnet_root, "packs", "Microsoft.NETCore.App.Ref"),
        os.path.join(pf, "dotnet", "packs", "Microsoft.NETCore.App.Ref"),
        os.path.join(pf86, "dotnet", "packs", "Microsoft.NETCore.App.Ref"),
        "/usr/share/dotnet/packs/Microsoft.NETCore.App.Ref",
        "/usr/local/share/dotnet/packs/Microsoft.NETCore.App.Ref",
    ]
    for base in search_roots:
        if not os.path.isdir(base):
            continue
        try:
            versions = sorted(os.listdir(base), reverse=True)
            for ver in versions:
                ref_parent = os.path.join(base, ver, "ref")
                if os.path.isdir(ref_parent):
                    tfms = sorted(os.listdir(ref_parent), reverse=True)
                    for tfm in tfms:
                        tfm_dir = os.path.join(ref_parent, tfm)
                        if os.path.isdir(tfm_dir) and any(f.endswith(".xml") for f in os.listdir(tfm_dir)):
                            candidates.append(tfm_dir)
                            break
                if candidates:
                    break
        except OSError:
            pass
        if candidates:
            break
    return candidates[0] if candidates else ""


def _index_dotnet_bcl_async(engine) -> None:
    """Indexes installed .NET Reference Pack XML docs in the background (no hardcoded type lists)."""
    ref_dir = _find_dotnet_ref_xml_dir()
    if not ref_dir or not hasattr(engine, "_index_xml_file"):
        return
    if getattr(engine, "_dotnet_bcl_indexed_dir", "") == ref_dir:
        return
    engine._dotnet_bcl_indexed_dir = ref_dir

    def _worker():
        try:
            priority_names = (
                "System.Runtime.xml",
                "System.Collections.xml",
                "System.Collections.NonGeneric.xml",
                "System.Collections.Concurrent.xml",
                "System.Console.xml",
                "System.Threading.Tasks.xml",
                "System.Linq.xml",
            )
            all_xmls = [f for f in os.listdir(ref_dir) if f.endswith(".xml")]
            ordered = [f for f in priority_names if f in all_xmls] + [f for f in sorted(all_xmls) if f not in priority_names]
            import time
            for fn in ordered:
                engine._index_xml_file(os.path.join(ref_dir, fn), "csharp")
                time.sleep(0.005)
        except Exception:
            pass

    import threading
    threading.Thread(target=_worker, daemon=True).start()


def register_completion(engine):
    if engine:
        if hasattr(engine, "register_import_extractor"):
            engine.register_import_extractor(["csharp"], _extract_csharp_imports)
        if hasattr(engine, "register_universal_methods"):
            engine.register_universal_methods(["csharp"], ["ToString", "Equals", "GetHashCode", "GetType"])
        if hasattr(engine, "register_language_detector"):
            engine.register_language_detector("csharp", lambda doc: ("using " in doc or "namespace " in doc))
        if hasattr(engine, "register_file_parser"):
            engine.register_file_parser([".cs", ".csx"], _parse_csharp_file)
        if hasattr(engine, "register_base_type_extractor"):
            engine.register_base_type_extractor(["csharp"], _extract_csharp_base_types)
        _index_dotnet_bcl_async(engine)


def activate(ctx):
    engine = getattr(ctx, "completion_engine", None) or getattr(getattr(ctx, "_manager", None), "completion_engine", None)
    register_completion(engine)
