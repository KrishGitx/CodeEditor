.pragma library

var LANGUAGES = [
    { id: "python", name: "Python", extensions: [".py", ".pyw"] },
    { id: "javascript", name: "JavaScript", extensions: [".js", ".mjs", ".cjs", ".jsx"] },
    { id: "typescript", name: "TypeScript", extensions: [".ts", ".tsx", ".d.ts"] },
    { id: "cpp", name: "C++", extensions: [".cpp", ".hpp", ".cc", ".cxx", ".c++", ".h++"] },
    { id: "c", name: "C", extensions: [".c", ".h"] },
    { id: "csharp", name: "C#", extensions: [".cs", ".csx"] },
    { id: "java", name: "Java", extensions: [".java"] },
    { id: "rust", name: "Rust", extensions: [".rs"] },
    { id: "go", name: "Go", extensions: [".go"] },
    { id: "qml", name: "QML", extensions: [".qml"] },
    { id: "html", name: "HTML", extensions: [".html", ".htm"] },
    { id: "css", name: "CSS", extensions: [".css"] },
    { id: "scss", name: "SCSS", extensions: [".scss", ".sass"] },
    { id: "json", name: "JSON", extensions: [".json"] },
    { id: "xml", name: "XML", extensions: [".xml", ".svg"] },
    { id: "yaml", name: "YAML", extensions: [".yaml", ".yml"] },
    { id: "sql", name: "SQL", extensions: [".sql"] },
    { id: "shell", name: "Shell", extensions: [".sh", ".bash", ".ps1", ".bat", ".cmd"] },
    { id: "markdown", name: "Markdown", extensions: [".md", ".markdown"] }
];

function detectLanguage(fileName) {
    if (!fileName) return { id: "text", name: "Plain Text", keywords: [] };
    var lower = fileName.toLowerCase();
    for (var i = 0; i < LANGUAGES.length; i++) {
        var lang = LANGUAGES[i];
        for (var e = 0; e < lang.extensions.length; e++) {
            if (lower.endsWith(lang.extensions[e])) {
                return lang;
            }
        }
    }
    return { id: "text", name: "Plain Text", keywords: [] };
}

function getKeywords(langId) {
    return [];
}

function getCompletionsForLanguage(langId, prefix) {
    return [];
}
