import os
import re


def _extract_gdscript_imports(doc_text: str):
    if not doc_text:
        return []
    imports = []
    for m in re.finditer(r'^\s*extends\s+([A-Za-z0-9_]+)', doc_text, re.MULTILINE):
        imports.append(m.group(1))
    for m in re.finditer(r'\b(?:preload|load)\s*\(\s*[\'"]([^\'"]+)[\'"]\s*\)', doc_text):
        imports.append(m.group(1))
    return imports


def _index_godot_dependencies(target_root: str, active_usings, engine) -> None:
    """Registers Godot project context and engine class baseline when project.godot is present."""
    godot_path = os.path.join(target_root, "project.godot")
    if not os.path.isfile(godot_path):
        return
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
    with engine.lock:
        for node in godot_core_nodes:
            engine.global_types[node] = {"file": godot_path, "language": "gdscript"}
            if node not in engine.type_members:
                engine.type_members[node] = list(godot_core_methods)


def _parse_gdscript_file(file_path: str, content: str, engine):
    base_name = os.path.basename(file_path)
    types = set()
    functions = set()
    variables = {}
    declarations = {}
    local_type_members = {}

    for c in re.findall(r'class_name\s+([A-Za-z0-9_]+)', content):
        types.add(c)
        declarations[c] = {"title": f"class_name {c}", "args": [], "doc": f"GDScript class in {base_name}", "kind": "class"}
        if c not in local_type_members:
            local_type_members[c] = []
    for c in re.findall(r'class\s+([A-Za-z0-9_]+)\s*:', content):
        types.add(c)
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
    for var_name, var_type in re.findall(r'(?:@export\s+)?var\s+([a-zA-Z0-9_]+)\s*:\s*([A-Za-z0-9_]+)', content):
        variables[var_name] = var_type

    return {"types": types, "functions": functions, "variables": variables, "declarations": declarations, "local_type_members": local_type_members}


def register_completion(engine):
    if engine:
        engine.register_exclusions([".godot"])
        engine.register_dependency_indexer(_index_godot_dependencies)
        if hasattr(engine, "register_import_extractor"):
            engine.register_import_extractor(["gdscript"], _extract_gdscript_imports)
        if hasattr(engine, "register_file_parser"):
            engine.register_file_parser([".gd"], _parse_gdscript_file)
        if hasattr(engine, "register_language_detector"):
            engine.register_language_detector("gdscript", lambda doc: ("extends " in doc or "class_name " in doc))


def activate(ctx):
    engine = getattr(ctx, "completion_engine", None) or getattr(getattr(ctx, "_manager", None), "completion_engine", None)
    register_completion(engine)
