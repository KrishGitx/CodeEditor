import os
import re


def _extract_rust_imports(doc_text: str):
    if not doc_text:
        return []
    imports = []
    for m in re.finditer(r'^\s*(?:pub\s+)?use\s+([A-Za-z0-9_:]+)', doc_text, re.MULTILINE):
        path = m.group(1).strip(":")
        if path:
            imports.append(path)
            imports.append(path.split("::")[0])
    return imports


def _index_rust_dependencies(target_root: str, active_usings, engine) -> None:
    """Indexes Cargo.toml crate dependencies for Rust workspaces."""
    cargo_path = os.path.join(target_root, "Cargo.toml")
    if not os.path.isfile(cargo_path):
        return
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
                    with engine.lock:
                        engine.global_types[crate_name] = {"file": cargo_path, "language": "rust"}
    except Exception:
        pass


def _parse_rust_file(file_path: str, content: str, engine):
    base_name = os.path.basename(file_path)
    types = set()
    functions = set()
    variables = {}
    declarations = {}
    local_type_members = {}

    for s in re.findall(r'(?:pub(?:\(crate\))?\s+)?(?:struct|enum|trait)\s+([A-Za-z0-9_]+)', content):
        types.add(s)
        declarations[s] = {"title": f"struct {s}", "args": [], "doc": f"Rust declaration in {base_name}", "kind": "class"}
    for impl_m in re.finditer(r'impl(?:\s+<[^>]+>)?\s+([A-Za-z0-9_]+)[^{]*\{([^}]*)\}', content):
        struct_name, impl_body = impl_m.group(1), impl_m.group(2)
        if struct_name not in local_type_members:
            local_type_members[struct_name] = []
        for fn_m in re.finditer(r'(?:pub\s+)?fn\s+([A-Za-z0-9_]+)', impl_body):
            local_type_members[struct_name].append((fn_m.group(1), "method"))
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
    for var_name, var_type in re.findall(r'let\s+(?:mut\s+)?([a-zA-Z0-9_]+)\s*:\s*([A-Za-z0-9_]+)', content):
        variables[var_name] = var_type

    return {"types": types, "functions": functions, "variables": variables, "declarations": declarations, "local_type_members": local_type_members}


def register_completion(engine):
    if engine:
        engine.register_exclusions(["target"])
        engine.register_dependency_indexer(_index_rust_dependencies)
        if hasattr(engine, "register_file_parser"):
            engine.register_file_parser([".rs"], _parse_rust_file)
        if hasattr(engine, "register_import_extractor"):
            engine.register_import_extractor(["rust"], _extract_rust_imports)
        if hasattr(engine, "register_language_detector"):
            engine.register_language_detector("rust", lambda doc: ("fn main()" in doc or "pub struct" in doc))


def activate(ctx):
    engine = getattr(ctx, "completion_engine", None) or getattr(getattr(ctx, "_manager", None), "completion_engine", None)
    register_completion(engine)
