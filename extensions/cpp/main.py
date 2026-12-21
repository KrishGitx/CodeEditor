import os
import re


def _parse_cpp_file(file_path: str, content: str, engine):
    base_name = os.path.basename(file_path)
    types = set()
    functions = set()
    declarations = {}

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

    return {"types": types, "functions": functions, "declarations": declarations}


def register_completion(engine):
    if engine and hasattr(engine, "register_file_parser"):
        engine.register_file_parser([".cpp", ".c", ".h", ".hpp"], _parse_cpp_file)


def activate(ctx):
    engine = getattr(ctx, "completion_engine", None) or getattr(getattr(ctx, "_manager", None), "completion_engine", None)
    register_completion(engine)
