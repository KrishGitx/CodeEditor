import os
import re


def _extract_python_imports(doc_text: str):
    if not doc_text:
        return []
    imports = []
    for m in re.finditer(r'^\s*(?:from\s+([A-Za-z0-9_\.]+)\s+import|import\s+([A-Za-z0-9_\.,\s]+))', doc_text, re.MULTILINE):
        if m.group(1):
            imports.append(m.group(1).strip())
        elif m.group(2):
            for part in m.group(2).split(","):
                mod = part.strip().split(" as ")[0].strip()
                if mod:
                    imports.append(mod)
    return imports


def _parse_python_file(file_path: str, content: str, engine):
    base_name = os.path.basename(file_path)
    types = set()
    functions = set()
    variables = {}
    declarations = {}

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

    return {"types": types, "functions": functions, "variables": variables, "declarations": declarations}


def register_completion(engine):
    if engine:
        if hasattr(engine, "register_import_extractor"):
            engine.register_import_extractor(["python"], _extract_python_imports)
        if hasattr(engine, "register_file_parser"):
            engine.register_file_parser([".py", ".pyw"], _parse_python_file)


def activate(ctx):
    engine = getattr(ctx, "completion_engine", None) or getattr(getattr(ctx, "_manager", None), "completion_engine", None)
    register_completion(engine)
