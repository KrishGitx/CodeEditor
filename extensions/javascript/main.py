import os
import re


def _index_dts_file(dts_path: str, engine) -> None:
    """Extracts interfaces, types, and functions from TypeScript declaration files."""
    try:
        with open(dts_path, "r", encoding="utf-8", errors="replace") as fh:
            content = fh.read(60000)
        base_name = os.path.basename(dts_path)

        for m in re.finditer(r'(?:export\s+)?interface\s+([A-Za-z0-9_]+)(?:<[^>]+>)?(?:\s+extends\s+[^{]+)?\s*\{([^}]*)\}', content):
            if_name, if_body = m.group(1), m.group(2)
            with engine.lock:
                engine.global_types[if_name] = {"file": dts_path, "language": "typescript"}
                if if_name not in engine.type_members:
                    engine.type_members[if_name] = []
                for line in if_body.splitlines():
                    line = line.strip()
                    prop_m = re.match(r'([A-Za-z0-9_]+)\s*(\??\s*\(|:)', line)
                    if prop_m:
                        p_name = prop_m.group(1)
                        p_kind = "method" if "(" in prop_m.group(2) else "property"
                        if p_name not in [x[0] for x in engine.type_members[if_name]]:
                            engine.type_members[if_name].append((p_name, p_kind))
                        if if_name not in engine.project_dot_accesses:
                            engine.project_dot_accesses[if_name] = set()
                        engine.project_dot_accesses[if_name].add(p_name)

        for m in re.finditer(r'(?:declare\s+|export\s+)?function\s+([A-Za-z0-9_]+)\s*\(([^)]*)\)', content):
            fn_name, p_str = m.group(1), m.group(2)
            with engine.lock:
                clean_params = [p.strip() for p in p_str.split(',') if p.strip()]
                engine.global_declarations[fn_name] = [{
                    "title": f"function {fn_name}({p_str.strip()})",
                    "args": clean_params,
                    "doc": f"Declaration in {base_name}",
                    "kind": "function"
                }]
    except Exception:
        pass


def _index_js_ts_dependencies(target_root: str, active_usings, engine) -> None:
    if not target_root or not os.path.isdir(target_root):
        return
    for current_root, dirs, files in os.walk(target_root):
        dirs[:] = [d for d in dirs if d.lower() not in engine.IGNORED_DIRS and not d.startswith(".")]
        rel_depth = len(os.path.relpath(current_root, target_root).split(os.sep)) if current_root != target_root else 0
        if rel_depth > 4:
            dirs.clear()
            continue
        for f in files:
            if f.lower().endswith(".d.ts"):
                _index_dts_file(os.path.join(current_root, f), engine)


def _extract_js_ts_imports(doc_text: str):
    if not doc_text:
        return []
    imports = []
    # ES imports: import ... from 'pkg' / import 'pkg'
    for m in re.finditer(r'^\s*import\s+(?:[^;\'"]+?\s+from\s+)?[\'"]([^\'"]+)[\'"]', doc_text, re.MULTILINE):
        imports.append(m.group(1))
    # CommonJS require('pkg')
    for m in re.finditer(r'\brequire\s*\(\s*[\'"]([^\'"]+)[\'"]\s*\)', doc_text):
        imports.append(m.group(1))
    return imports


def _parse_js_ts_file(file_path: str, content: str, engine):
    base_name = os.path.basename(file_path)
    types = set()
    functions = set()
    variables = {}
    declarations = {}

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

    return {"types": types, "functions": functions, "variables": variables, "declarations": declarations}


def register_completion(engine):
    if engine:
        engine.register_exclusions(["node_modules", "dist", "build"])
        engine.register_dependency_indexer(_index_js_ts_dependencies)
        if hasattr(engine, "register_import_extractor"):
            engine.register_import_extractor(
                ["javascript", "typescript", "javascriptreact", "typescriptreact"],
                _extract_js_ts_imports,
            )
        if hasattr(engine, "register_language_fallback"):
            for lg in ("javascript", "typescript", "javascriptreact", "typescriptreact"):
                engine.register_language_fallback(lg, ["javascript", "typescript"])
        if hasattr(engine, "register_universal_methods"):
            engine.register_universal_methods(
                ["javascript", "typescript", "javascriptreact", "typescriptreact"],
                ["toString", "valueOf"],
            )
        if hasattr(engine, "register_file_parser"):
            engine.register_file_parser([".ts", ".js", ".tsx", ".jsx", ".astro", ".vue"], _parse_js_ts_file)


def activate(ctx):
    engine = getattr(ctx, "completion_engine", None) or getattr(getattr(ctx, "_manager", None), "completion_engine", None)
    register_completion(engine)
