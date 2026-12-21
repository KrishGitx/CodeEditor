"""
languages.py - Single authoritative source for file extension → language ID mapping.
All IDE subsystems import from here. Extensions may contribute additional mappings
via ExtensionManager.register_language_mapping(ext, lang_id).
"""

EXT_TO_LANG: dict = {
    ".py": "python",   ".pyw": "python",
    ".c": "c",         ".h": "c",
    ".cpp": "cpp",     ".hpp": "cpp",     ".cc": "cpp",   ".cxx": "cpp",
    ".cs": "csharp",   ".csx": "csharp",
    ".java": "java",
    ".js": "javascript",  ".jsx": "javascript",
    ".ts": "typescript",  ".tsx": "typescript",
    ".go": "go",
    ".rs": "rust",
    ".php": "php",
    ".html": "html",   ".htm": "html",
    ".css": "css",     ".scss": "scss",   ".less": "less",
    ".json": "json",
    ".xml": "xml",
    ".yaml": "yaml",   ".yml": "yaml",
    ".md": "markdown",
    ".sql": "sql",
    ".sh": "bash",     ".bash": "bash",
    ".bat": "batch",   ".cmd": "batch",
    ".ps1": "powershell",
    ".qml": "qml",
    ".toml": "toml",
    ".ini": "ini",
    ".txt": "text",
    ".gd": "gdscript",
    ".lua": "lua",
    ".zig": "zig",
    ".astro": "astro",
    ".vue": "vue",
    ".svelte": "svelte",
}

def register(ext: str, lang_id: str) -> None:
    """Called by ExtensionManager to contribute extension → language mappings."""
    if ext and lang_id:
        EXT_TO_LANG[ext.lower()] = lang_id.lower()
