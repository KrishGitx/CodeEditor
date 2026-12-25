"""
HighlighterEngine.py - High-Performance, Fully Accurate Multi-Language Syntax Highlighting Engine
Uses unified single-pass regular expressions with fast integer group indices, comment fast-paths,
and standard Qt QSyntaxHighlighter block-state propagation for multiline docstrings and comments.
Supports 25+ programming languages, file types, and dynamic color themes.
"""

from PySide6.QtGui import QSyntaxHighlighter, QTextCharFormat, QColor, QFont
from PySide6.QtCore import QTimer
import os
import re
import json
import collections

DEFAULT_THEME = "glass"
_STATIC_LANG_REGEXES = {}

def load_themes():
    themes = {}
    theme_dirs = [
        os.path.join(os.path.dirname(__file__), "themes"),
        os.path.join(os.path.expanduser("~"), ".pod_studio", "themes"),
        os.path.join(os.path.expanduser("~"), ".dgx_studio", "themes")
    ]
    for tdir in theme_dirs:
        if not os.path.isdir(tdir):
            continue
        try:
            for fname in os.listdir(tdir):
                if not fname.endswith(".json"):
                    continue
                fpath = os.path.join(tdir, fname)
                try:
                    with open(fpath, "r", encoding="utf-8") as f:
                        data = json.load(f)
                    tid = str(data.get("id", os.path.splitext(fname)[0])).lower()
                    syn = data.get("syntax") if isinstance(data.get("syntax"), dict) else {}
                    def _pick(*keys, default=None):
                        for k in keys:
                            if k in syn and syn[k]:
                                return syn[k]
                            if k in data and data[k]:
                                return data[k]
                        return default

                    theme_entry = {
                        "background": _pick("background", "bgEditor", default="#12141a"),
                        "foreground": _pick("foreground", "textPrimary", default="#e8ecf4"),
                        "keywords": _pick("keywords", "synKeyword", default="#c678dd"),
                        "functions": _pick("functions", "synFunction", default="#61afef"),
                        "strings": _pick("strings", "synString", default="#98c379"),
                        "numbers": _pick("numbers", "synNumber", default="#d19a66"),
                        "comments": _pick("comments", "synComment", default="#5c6478"),
                        "types": _pick("types", "synType", default="#e5c07b"),
                        "properties": _pick("properties", "synProperty"),
                        "variables": _pick("variables", "synVariable"),
                        "operators": _pick("operators", "accent", default="#56b6c2"),
                        "preprocessor": _pick("preprocessor", "error", default="#e06c75"),
                        "paren": _pick("paren", default="#ffd700"),
                        "bracket": _pick("bracket", default="#da70d6"),
                        "brace": _pick("brace", default="#179fff"),
                        "angle": _pick("angle", default="#4ec9b0"),
                        "semicolon": _pick("semicolon", default="#e5c07b"),
                        "colon": _pick("colon", default="#f97583"),
                        "current_line": _pick("current_line", "synCurrentLine", default="#181b24"),
                        "selection": _pick("selection", "synSelection", default="#264f78")
                    }
                    themes[tid] = theme_entry
                except Exception as err:
                    print(f"[HighlighterEngine] Error loading theme file {fpath}: {err}")
        except Exception as e:
            print(f"[HighlighterEngine] Error scanning theme dir {tdir}: {e}")

    # Aliases & default fallback
    if DEFAULT_THEME in themes:
        themes["dark"] = themes[DEFAULT_THEME]
    elif themes:
        first_theme = next(iter(themes.values()))
        themes["dark"] = first_theme
        themes[DEFAULT_THEME] = first_theme
    else:
        themes[DEFAULT_THEME] = {
            "background": "#12141a", "foreground": "#e8ecf4",
            "keywords": "#c678dd", "functions": "#61afef", "strings": "#98c379",
            "numbers": "#d19a66", "comments": "#5c6478", "types": "#e5c07b",
            "operators": "#56b6c2", "preprocessor": "#e06c75",
            "paren": "#ffd700", "bracket": "#da70d6", "brace": "#179fff",
            "angle": "#4ec9b0", "semicolon": "#e5c07b", "colon": "#f97583",
            "current_line": "#181b24", "selection": "#264f78"
        }
        themes["dark"] = themes[DEFAULT_THEME]
    return themes

THEMES = load_themes()

def reload_themes():
    global THEMES
    THEMES = load_themes()


from languages import EXT_TO_LANG

STATE_NONE = 0
STATE_PY_TRIPLE_DOUBLE = 1
STATE_PY_TRIPLE_SINGLE = 2
STATE_C_BLOCK_COMMENT = 3
STATE_HTML_COMMENT = 4

# Standard Group Indices:
# 1: comment
# 2: string
# 3: keyword
# 4: function / identifier
# 5: number
# 6: type
# 7: preprocessor / decorator

class MultiLanguageHighlighter(QSyntaxHighlighter):
    def __init__(self, parent_document=None, theme_name=DEFAULT_THEME):
        super().__init__(parent_document)
        self.theme_name = theme_name if theme_name in THEMES else DEFAULT_THEME
        self.current_theme = THEMES[self.theme_name]
        self.file_path = ""
        self.language = "python"
        self.formats = {}
        self.unified_regex = None
        self.dynamic_functions = set()
        self.dynamic_types = set()
        self.dynamic_properties = set()
        self._init_formats()
        self._build_language_regex("python")

        self.viewport_start = 0
        self.viewport_end = 150
        self.buffer_size = 60
        self.formatted_blocks = set()

        self._pending_blocks_queue = collections.deque()
        self._pending_blocks_set = set()
        self._slice_timer = QTimer(self)
        self._slice_timer.setInterval(12)
        self._slice_timer.timeout.connect(self._process_slice_queue)
        self._batch_slice_size = 30
        self._is_incremental_loading = False

    def setDocument(self, doc):
        if doc is None:
            self._slice_timer.stop()
            self._pending_blocks_queue.clear()
            self._pending_blocks_set.clear()
            self.formatted_blocks.clear()
        super().setDocument(doc)

    def attach_document(self, doc, file_path="", explicit_lang=None, visible_lines=150):
        self.file_path = file_path or ""
        ext = os.path.splitext(self.file_path)[1].lower() if self.file_path else ""
        new_lang = EXT_TO_LANG.get(ext, None)
        if not new_lang and explicit_lang:
            new_lang = explicit_lang.lower()
        if not new_lang:
            new_lang = "text"

        self.language = new_lang
        self._build_language_regex(new_lang)

        self._slice_timer.stop()
        self._pending_blocks_queue.clear()
        self.formatted_blocks.clear()

        total_blocks = doc.blockCount() if doc else 0
        if total_blocks <= 1000:
            self.viewport_start = 0
            self.viewport_end = total_blocks
        else:
            self.viewport_start = 0
            self.viewport_end = min(total_blocks, visible_lines + self.buffer_size)

        self.setDocument(doc)
        print("[Timing] First visible syntax highlight complete", flush=True)

    def attach_document_incremental(self, doc, file_path="", explicit_lang=None):
        self.attach_document(doc, file_path, explicit_lang)

    def update_visible_range(self, start_line, end_line):
        doc = self.document()
        if not doc or self.language in ("text", "binary", "plain") or not self.unified_regex:
            return

        total_blocks = doc.blockCount()
        if total_blocks <= 1000:
            self.viewport_start = 0
            self.viewport_end = total_blocks
            return

        w_start = min(total_blocks - 1, max(0, start_line - self.buffer_size))
        w_end = min(total_blocks - 1, max(w_start, end_line + self.buffer_size + 40))

        self.viewport_start = w_start
        self.viewport_end = w_end

        new_blocks = [b for b in range(w_start, w_end + 1) if b not in self.formatted_blocks]
        if not new_blocks:
            return

        vp_blocks = [b for b in new_blocks if start_line <= b <= end_line]
        buf_blocks = [b for b in new_blocks if b < start_line or b > end_line]
        sorted_blocks = vp_blocks + buf_blocks

        for b in sorted_blocks:
            if b not in self._pending_blocks_set:
                self._pending_blocks_set.add(b)
                self._pending_blocks_queue.append(b)

        if not self._slice_timer.isActive():
            self._slice_timer.start()

    def _process_slice_queue(self):
        doc = self.document()
        if not doc or not self._pending_blocks_queue:
            self._pending_blocks_set.clear()
            self._slice_timer.stop()
            return

        count = 0
        while self._pending_blocks_queue and count < self._batch_slice_size:
            b_num = self._pending_blocks_queue.popleft()
            self._pending_blocks_set.discard(b_num)
            if b_num < self.viewport_start or b_num > self.viewport_end:
                continue
            if b_num not in self.formatted_blocks:
                block = doc.findBlockByNumber(b_num)
                if block.isValid():
                    self.rehighlightBlock(block)
                count += 1

        if not self._pending_blocks_queue:
            self._pending_blocks_set.clear()
            self._slice_timer.stop()

    def set_language_for_file(self, file_path, explicit_lang=None, force_rehighlight=True):
        self.file_path = file_path or ""
        ext = os.path.splitext(self.file_path)[1].lower() if self.file_path else ""
        new_lang = EXT_TO_LANG.get(ext, None)
        if not new_lang and explicit_lang:
            new_lang = explicit_lang.lower().strip()
        if not new_lang:
            new_lang = "text"

        # Alias normalization
        if new_lang in ("shell", "sh", "bash", "powershell", "bat", "cmd", "batch"):
            new_lang = "bash" if new_lang in ("shell", "sh", "bash") else new_lang
        elif new_lang in ("plain", "plaintext"):
            new_lang = "text"
        elif new_lang in ("js", "javascript"):
            new_lang = "javascript"
        elif new_lang in ("ts", "typescript"):
            new_lang = "typescript"
        elif new_lang in ("py", "python"):
            new_lang = "python"
        elif new_lang in ("c++", "cpp"):
            new_lang = "cpp"

        lang_changed = (new_lang != self.language or self.unified_regex is None)
        if lang_changed or force_rehighlight:
            self.language = new_lang
            self._build_language_regex(new_lang)
            self._slice_timer.stop()
            self._pending_blocks_queue.clear()
            self.formatted_blocks.clear()

        doc = self.document()
        if doc and (force_rehighlight or lang_changed):
            total_blocks = doc.blockCount()
            self.viewport_start = 0
            self.viewport_end = min(total_blocks, 150 + self.buffer_size)
            self.rehighlight()

    def _init_formats(self):
        self.formats.clear()

        def make_fmt(color_hex, bold=False, italic=False):
            fmt = QTextCharFormat()
            fmt.setForeground(QColor(color_hex))
            if bold:
                fmt.setFontWeight(QFont.Bold)
            if italic:
                fmt.setFontItalic(True)
            return fmt

        t = self.current_theme
        self.formats["keyword"] = make_fmt(t.get("keywords", "#c678dd"), bold=False)
        self.formats["function"] = make_fmt(t.get("functions", "#61afef"))
        self.formats["string"] = make_fmt(t.get("strings", "#98c379"))
        self.formats["number"] = make_fmt(t.get("numbers", "#d19a66"))
        self.formats["comment"] = make_fmt(t.get("comments", "#5c6478"), italic=True)
        self.formats["type"] = make_fmt(t.get("types", "#e5c07b"))
        self.formats["type2"] = self.formats["type"]
        self.formats["property"] = make_fmt(t.get("properties") or "#7dd3fc")
        self.formats["variable"] = make_fmt(t.get("variables") or "#9cdcfe")
        self.formats["operator"] = make_fmt(t.get("operators", "#56b6c2"))
        self.formats["preprocessor"] = make_fmt(t.get("preprocessor", "#e06c75"))
        self.formats["paren"] = make_fmt(t.get("paren", "#ffd700"))
        self.formats["bracket"] = make_fmt(t.get("bracket", "#da70d6"))
        self.formats["brace"] = make_fmt(t.get("brace", "#179fff"))
        self.formats["angle"] = make_fmt(t.get("angle", "#4ec9b0"))
        self.formats["semicolon"] = make_fmt(t.get("semicolon", "#e5c07b"))
        self.formats["colon"] = make_fmt(t.get("colon", "#f97583"))

    def set_theme(self, theme_name):
        normalized = (theme_name or DEFAULT_THEME).lower().strip()
        if normalized not in THEMES:
            reload_themes()
        target = normalized if normalized in THEMES else DEFAULT_THEME
        if target != self.theme_name or self.current_theme is not THEMES.get(target):
            self.theme_name = target
            self.current_theme = THEMES[target]
            self._init_formats()
            self.formatted_blocks.clear()
            if self.document():
                self.rehighlight()

    def update_dynamic_symbols(self, symbols: dict):
        if not symbols or not isinstance(symbols, dict):
            return
        changed = False
        funcs = symbols.get("functions") or symbols.get("methods")
        if funcs:
            new_f = set(funcs)
            if new_f != self.dynamic_functions:
                self.dynamic_functions = new_f
                changed = True
        types = symbols.get("types") or symbols.get("classes")
        if types:
            new_t = set(types)
            if new_t != self.dynamic_types:
                self.dynamic_types = new_t
                changed = True
        props = symbols.get("properties") or symbols.get("variables") or symbols.get("fields")
        if props:
            new_p = set(props)
            if new_p != self.dynamic_properties:
                self.dynamic_properties = new_p
                changed = True
        if changed:
            doc = self.document()
            if doc:
                total_blocks = doc.blockCount()
                if total_blocks <= 120:
                    self.formatted_blocks.clear()
                    self.rehighlight()
                else:
                    # Only invalidate visible viewport blocks instead of discarding the entire file cache (PERF-012)
                    vp_s = max(0, getattr(self, "viewport_start", 0))
                    vp_e = min(total_blocks - 1, getattr(self, "viewport_end", total_blocks - 1))
                    for b_num in range(vp_s, vp_e + 1):
                        self.formatted_blocks.discard(b_num)
                    # Only rehighlight visible viewport blocks to avoid stalling the UI thread
                    s_b = max(0, self.viewport_start)
                    e_b = min(total_blocks - 1, self.viewport_end)
                    blk = doc.findBlockByNumber(s_b)
                    cur = s_b
                    while blk.isValid() and cur <= e_b:
                        self.rehighlightBlock(blk)
                        blk = blk.next()
                        cur += 1

    def _build_language_regex(self, lang):
        if lang == "text" or lang == "binary" or lang == "plain":
            self.unified_regex = None
            return
        cached = _STATIC_LANG_REGEXES.get(lang)
        if cached is not None:
            self.unified_regex = cached
            return

        punct_pat = (
            r"(?P<operator>->|=>|==|!=|<=|>=|\+\+|--|\+=|-=|\*=|/=|&&|\|\|)|"
            r"(?P<paren>[()])|"
            r"(?P<bracket>[\[\]])|"
            r"(?P<brace>[{}])|"
            r"(?P<angle>[<>])|"
            r"(?P<semicolon>[;])|"
            r"(?P<colon>[:])"
        )

        # Dynamic symbols are resolved in O(1) via sets in _highlight_range (no regex recompilation)
        dyn_func_prefix = ""
        dyn_type_prefix = ""
        dyn_prop_prefix = ""

        # 1. Python
        if lang == "python":
            kw = (
                r"\b(?:def|class|return|import|from|if|else|elif|while|for|try|except|finally|"
                r"with|as|pass|break|continue|yield|lambda|global|nonlocal|raise|assert|"
                r"async|await|None|True|False|is|in|not|and|or)\b"
            )
            prop_pat = rf"(?P<property>{dyn_prop_prefix}(?<=\.)[A-Za-z_][A-Za-z0-9_]*\b)|"
            pattern = (
                r"(?P<comment>#.*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                rf"(?P<keyword>{kw})|"
                rf"(?P<function>{dyn_func_prefix}\b[A-Za-z_][A-Za-z0-9_]*(?=\s*\())|"
                r"(?P<number>\b\d+(?:\.\d+)?\b)|"
                rf"(?P<type>{dyn_type_prefix}\b(?:self|cls|int|str|float|list|dict|set|tuple|bool|bytes|[A-Z][A-Za-z0-9_]*)\b)|"
                + prop_pat +
                r"(?P<preprocessor>@[A-Za-z0-9_]+)|"
                r"(?P<variable>\b[a-z_][A-Za-z0-9_]*\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 2. C / C++ / C# / Java
        elif lang in ("c", "cpp", "csharp", "java"):
            kw = (
                r"\b(?:struct|class|union|enum|typedef|const|static|extern|register|volatile|inline|"
                r"virtual|override|public|private|protected|internal|sealed|friend|namespace|using|template|typename|"
                r"new|delete|if|else|switch|case|default|while|do|for|break|continue|return|goto|"
                r"try|catch|throw|sizeof|decltype|constexpr|nullptr|this|package|import|interface|"
                r"extends|implements|abstract|final|finally|synchronized|native|transient|var|async|await|true|false|null)\b"
            )
            types = (
                rf"{dyn_type_prefix}\b(?:int|float|double|char|void|long|short|byte|sbyte|decimal|unsigned|signed|bool|string|auto|"
                r"object|std|size_t|int8_t|int16_t|int32_t|int64_t|uint8_t|uint16_t|uint32_t|uint64_t|[A-Z][A-Za-z0-9_]*)\b"
            )
            prop_pat = rf"(?P<property>{dyn_prop_prefix}(?<=\.)[A-Za-z_][A-Za-z0-9_]*\b)|"
            pattern = (
                r"(?P<comment>//.*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                rf"(?P<keyword>{kw})|"
                r"(?P<type>(?<=\bnew\s)[A-Z][A-Za-z0-9_]*\b)|"
                rf"(?P<function>{dyn_func_prefix}\b[A-Za-z_][A-Za-z0-9_]*(?=\s*(?:<[^;\n\(\)]*>\s*)?\())|"
                r"(?P<number>\b\d+(?:\.\d+)?[fFlLuU]?\b)|"
                rf"(?P<type2>{types})|"
                + prop_pat +
                r"(?P<preprocessor>#[a-zA-Z_]\w*)|"
                r"(?P<variable>\b[a-z_][A-Za-z0-9_]*\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 3. JavaScript / TypeScript / QML
        elif lang in ("javascript", "typescript", "qml"):
            kw = (
                r"\b(?:function|const|let|var|if|else|while|for|do|switch|case|default|break|"
                r"continue|return|try|catch|finally|throw|class|extends|super|this|new|"
                r"import|export|from|as|default|async|await|yield|typeof|instanceof|void|"
                r"delete|null|undefined|true|false|in|of|interface|type|enum|implements|"
                r"public|private|protected|readonly|static|declare|property|signal|alias|"
                r"Component|Item|Rectangle|Text|ListView|MouseArea|TapHandler|ColumnLayout|"
                r"RowLayout|GridLayout|ScrollView|Window|Popup|Timer|Canvas|Flickable|Repeater|"
                r"WheelHandler|DragHandler|ScrollBar|ToolTip|Action|FileDialog|FolderDialog|"
                r"Loader|State|Transition|NumberAnimation|PropertyAnimation|SequentialAnimation|"
                r"ParallelAnimation|Connections|Binding|QtObject|FontMetrics|TextMetrics|"
                r"ListModel|ListElement|DoubleValidator|IntValidator|RegExpValidator|Shortcut|"
                r"SplitView|SplitHandle|StackView|SwipeView|TabBar|TabButton|ToolBar|ToolButton|"
                r"Button|CheckBox|RadioButton|Switch|Slider|ProgressBar|BusyIndicator)\b"
            )
            types = (
                rf"{dyn_type_prefix}\b(?:string|number|boolean|any|unknown|never|void|object|console|document|window|"
                r"int|real|double|bool|url|color|var|point|size|rect|font|vector2d|vector3d|vector4d|matrix4x4|[A-Z][A-Za-z0-9_]*)\b"
            )
            prop_pat = rf"(?P<property>{dyn_prop_prefix}(?<=\.)[A-Za-z_][A-Za-z0-9_]*\b)|"
            pattern = (
                r"(?P<comment>//.*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*'|`[^`]*`)|"
                rf"(?P<keyword>{kw})|"
                rf"(?P<function>{dyn_func_prefix}\b[A-Za-z_][A-Za-z0-9_]*(?=\s*(?:<[^;\n\(\)]*>\s*)?\())|"
                r"(?P<number>\b\d+(?:\.\d+)?\b)|"
                rf"(?P<type>{types})|"
                + prop_pat +
                r"(?P<preprocessor>@[A-Za-z0-9_]+)|"
                r"(?P<variable>\b[a-z_][A-Za-z0-9_]*\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 4. Rust
        elif lang == "rust":
            kw = (
                r"\b(?:fn|let|mut|if|else|while|loop|for|in|match|return|break|continue|"
                r"struct|enum|trait|impl|type|pub|mod|use|as|crate|super|self|Self|"
                r"const|static|unsafe|async|await|dyn|where|true|false|Some|None|Ok|Err|"
                r"i8|i16|i32|i64|i128|isize|u8|u16|u32|u64|u128|usize|f32|f64|bool|char|str)\b"
            )
            prop_pat = rf"(?P<property>{dyn_prop_prefix}(?<=\.)[A-Za-z_][A-Za-z0-9_]*\b)|"
            pattern = (
                r"(?P<comment>//.*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                rf"(?P<keyword>{kw})|"
                rf"(?P<function>{dyn_func_prefix}\b[A-Za-z_][A-Za-z0-9_]*(?=\s*(?:<[^;\n\(\)]*>\s*)?[\(!]))|"
                r"(?P<number>\b\d+(?:\.\d+)?\b)|"
                rf"(?P<type>{dyn_type_prefix}\b[A-Z][A-Za-z0-9_]*\b)|"
                + prop_pat +
                r"(?P<preprocessor>#!?\[.*?\])|"
                r"(?P<variable>\b[a-z_][A-Za-z0-9_]*\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 5. Go
        elif lang == "go":
            kw = (
                r"\b(?:func|var|const|type|struct|interface|package|import|return|if|else|"
                r"for|range|switch|case|default|select|go|defer|chan|map|make|new|len|cap|"
                r"append|true|false|nil|iota|int|int64|float64|string|bool|byte|error)\b"
            )
            prop_pat = rf"(?P<property>{dyn_prop_prefix}(?<=\.)[A-Za-z_][A-Za-z0-9_]*\b)|"
            pattern = (
                r"(?P<comment>//.*)|"
                r"(?P<string>\"[^\"]*\"|`[^`]*`|'[^\']*')|"
                rf"(?P<keyword>{kw})|"
                r"(?P<function>\b[A-Za-z_][A-Za-z0-9_]*(?=\s*\())|"
                r"(?P<number>\b\d+(?:\.\d+)?\b)|"
                rf"(?P<type>{dyn_type_prefix}\b[A-Z][A-Za-z0-9_]*\b)|"
                + prop_pat +
                r"(?P<variable>\b[a-z_][A-Za-z0-9_]*\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 6. HTML / XML
        elif lang in ("html", "xml"):
            pattern = (
                r"(?P<comment><!--.*?-->)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                r"(?P<keyword></?[a-zA-Z0-9_-]+)|"
                r"(?P<function>\b[a-zA-Z0-9_-]+(?=\=))|"
                r"(?P<number>\b\d+\b)|"
                r"(?P<type>&[a-zA-Z0-9#]+;)|"
                r"(?P<preprocessor><!DOCTYPE.*?>)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 7. CSS / SCSS
        elif lang in ("css", "scss"):
            pattern = (
                r"(?P<comment>/\*.*?\*/)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                r"(?P<keyword>\b[a-zA-Z0-9_-]+(?=\s*:))|"
                r"(?P<function>#[a-zA-Z0-9_-]+|\.[a-zA-Z0-9_-]+)|"
                r"(?P<number>\b\d+(?:px|em|rem|%|vh|vw|s|ms|pt)?\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 8. JSON / YAML / TOML
        elif lang in ("json", "yaml", "toml"):
            pattern = (
                r"(?P<comment>#.*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                r"(?P<keyword>\b(?:true|false|null)\b)|"
                r"(?P<function>\"[^\"]+\"\s*(?=:))|"
                r"(?P<number>\b\d+(?:\.\d+)?\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 9. SQL
        elif lang == "sql":
            kw = (
                r"\b(?:SELECT|FROM|WHERE|INSERT|INTO|UPDATE|DELETE|JOIN|LEFT|RIGHT|INNER|OUTER|"
                r"ON|GROUP|BY|ORDER|HAVING|LIMIT|OFFSET|CREATE|TABLE|DATABASE|DROP|ALTER|"
                r"INDEX|VIEW|PRIMARY|KEY|FOREIGN|REFERENCES|NOT|NULL|DEFAULT|AND|OR|IN|"
                r"LIKE|IS|AS|UNION|ALL|DISTINCT|COUNT|SUM|AVG|MIN|MAX|VARCHAR|INT|TEXT|BOOLEAN)\b"
            )
            pattern = (
                r"(?P<comment>--.*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                rf"(?P<keyword>{kw})|"
                r"(?P<function>\b[A-Za-z_][A-Za-z0-9_]*(?=\s*\())|"
                r"(?P<number>\b\d+(?:\.\d+)?\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern, re.IGNORECASE)

        # 10. Bash / Shell / PowerShell
        elif lang in ("bash", "powershell", "batch", "shell"):
            kw = r"\b(?:if|else|elif|fi|for|in|while|do|done|case|esac|function|echo|exit|set|export)\b"
            pattern = (
                r"(?P<comment>(?:#|::|REM\s).*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                rf"(?P<keyword>{kw})|"
                r"(?P<function>\b[A-Za-z_][A-Za-z0-9_]*(?=\s*\())|"
                r"(?P<number>\b\d+\b)|"
                r"(?P<type>\$[a-zA-Z0-9_]+|\%[a-zA-Z0-9_]+\%)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # 11. Markdown
        elif lang == "markdown":
            pattern = (
                r"(?P<comment><!--.*?-->)|"
                r"(?P<string>`[^`]*`)|"
                r"(?P<keyword>^#+.*)|"
                r"(?P<function>\[.*?\]\(.*?\))|"
                r"(?P<number>\b\d+\b)|"
                r"(?P<type>\*\*.*?\*\*|\*.*?\*)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        # Fallback Generic
        else:
            pattern = (
                r"(?P<comment>(?:#|//).*)|"
                r"(?P<string>\"[^\"]*\"|'[^\']*')|"
                r"(?P<keyword>\b(?:function|class|return|if|else|for|while)\b)|"
                r"(?P<function>\b[A-Za-z_][A-Za-z0-9_]*(?=\s*\())|"
                r"(?P<number>\b\d+\b)|" + punct_pat
            )
            self.unified_regex = re.compile(pattern)

        if self.unified_regex is not None:
            _STATIC_LANG_REGEXES[lang] = self.unified_regex

    def highlightBlock(self, text):
        if not text or not self.unified_regex or self.language in ("text", "binary", "plain"):
            self.setCurrentBlockState(STATE_NONE)
            return

        b_num = self.currentBlock().blockNumber()
        doc = self.document()
        total_blocks = doc.blockCount() if doc else 0
        in_window = (total_blocks <= 1000) or (self.viewport_start <= b_num <= self.viewport_end)

        state = self.previousBlockState()
        if state <= 0:
            state = STATE_NONE

        offset = 0

        # 1. Handle incoming multiline construct state from previous block
        if state == STATE_PY_TRIPLE_DOUBLE:
            end_idx = text.find('"""')
            if end_idx == -1:
                if in_window:
                    self.setFormat(0, len(text), self.formats["comment"])
                    self.formatted_blocks.add(b_num)
                self.setCurrentBlockState(STATE_PY_TRIPLE_DOUBLE)
                return
            else:
                if in_window:
                    self.setFormat(0, end_idx + 3, self.formats["comment"])
                offset = end_idx + 3
                state = STATE_NONE

        elif state == STATE_PY_TRIPLE_SINGLE:
            end_idx = text.find("'''")
            if end_idx == -1:
                if in_window:
                    self.setFormat(0, len(text), self.formats["comment"])
                    self.formatted_blocks.add(b_num)
                self.setCurrentBlockState(STATE_PY_TRIPLE_SINGLE)
                return
            else:
                if in_window:
                    self.setFormat(0, end_idx + 3, self.formats["comment"])
                offset = end_idx + 3
                state = STATE_NONE

        elif state == STATE_C_BLOCK_COMMENT:
            end_idx = text.find("*/")
            if end_idx == -1:
                if in_window:
                    self.setFormat(0, len(text), self.formats["comment"])
                    self.formatted_blocks.add(b_num)
                self.setCurrentBlockState(STATE_C_BLOCK_COMMENT)
                return
            else:
                if in_window:
                    self.setFormat(0, end_idx + 2, self.formats["comment"])
                offset = end_idx + 2
                state = STATE_NONE

        elif state == STATE_HTML_COMMENT:
            end_idx = text.find("-->")
            if end_idx == -1:
                if in_window:
                    self.setFormat(0, len(text), self.formats["comment"])
                    self.formatted_blocks.add(b_num)
                self.setCurrentBlockState(STATE_HTML_COMMENT)
                return
            else:
                if in_window:
                    self.setFormat(0, end_idx + 3, self.formats["comment"])
                offset = end_idx + 3
                state = STATE_NONE

        # Fast path for line comments (strictly matching language syntax)
        rem_text = text[offset:]
        s_text = rem_text.lstrip()
        is_comment = False
        if self.language in ("python", "bash", "powershell", "yaml", "toml", "shell") and s_text.startswith("#"):
            is_comment = True
        elif self.language in ("c", "cpp", "csharp", "java", "javascript", "typescript", "qml", "rust", "go", "css", "scss") and s_text.startswith("//"):
            is_comment = True
        elif self.language == "sql" and s_text.startswith("--"):
            is_comment = True

        if is_comment:
            if in_window:
                self.setFormat(offset, len(rem_text), self.formats["comment"])
                self.formatted_blocks.add(b_num)
            self.setCurrentBlockState(STATE_NONE)
            return

        # 2. Check for newly opened multiline construct in current line
        if self.language == "python":
            td_idx = rem_text.find('"""')
            ts_idx = rem_text.find("'''")
            if td_idx != -1 and (ts_idx == -1 or td_idx < ts_idx):
                close_idx = rem_text.find('"""', td_idx + 3)
                if close_idx == -1:
                    if in_window:
                        self._highlight_range(text, offset, offset + td_idx)
                        self.setFormat(offset + td_idx, len(rem_text) - td_idx, self.formats["comment"])
                        self.formatted_blocks.add(b_num)
                    self.setCurrentBlockState(STATE_PY_TRIPLE_DOUBLE)
                    return
            elif ts_idx != -1:
                close_idx = rem_text.find("'''", ts_idx + 3)
                if close_idx == -1:
                    if in_window:
                        self._highlight_range(text, offset, offset + ts_idx)
                        self.setFormat(offset + ts_idx, len(rem_text) - ts_idx, self.formats["comment"])
                        self.formatted_blocks.add(b_num)
                    self.setCurrentBlockState(STATE_PY_TRIPLE_SINGLE)
                    return

        elif self.language in ("c", "cpp", "csharp", "java", "javascript", "typescript", "qml", "rust", "go", "css", "scss"):
            c_idx = rem_text.find("/*")
            if c_idx != -1:
                close_idx = rem_text.find("*/", c_idx + 2)
                if close_idx == -1:
                    if in_window:
                        self._highlight_range(text, offset, offset + c_idx)
                        self.setFormat(offset + c_idx, len(rem_text) - c_idx, self.formats["comment"])
                        self.formatted_blocks.add(b_num)
                    self.setCurrentBlockState(STATE_C_BLOCK_COMMENT)
                    return

        elif self.language in ("html", "xml"):
            h_idx = rem_text.find("<!--")
            if h_idx != -1:
                close_idx = rem_text.find("-->", h_idx + 4)
                if close_idx == -1:
                    if in_window:
                        self._highlight_range(text, offset, offset + h_idx)
                        self.setFormat(offset + h_idx, len(rem_text) - h_idx, self.formats["comment"])
                        self.formatted_blocks.add(b_num)
                    self.setCurrentBlockState(STATE_HTML_COMMENT)
                    return

        self.setCurrentBlockState(STATE_NONE)
        if in_window:
            self._highlight_range(text, offset, len(text))
            self.formatted_blocks.add(b_num)

    def _highlight_range(self, full_text, start_pos, end_pos):
        if end_pos <= start_pos or not self.unified_regex:
            return
        sub_str = full_text[start_pos:end_pos]
        fmts = self.formats
        set_fmt = self.setFormat
        dyn_funcs = self.dynamic_functions
        dyn_types = self.dynamic_types
        dyn_props = self.dynamic_properties

        for m in self.unified_regex.finditer(sub_str):
            grp = m.lastgroup
            if not grp:
                continue
            s_m, e_m = m.span(grp)
            fmt = None
            if grp == "variable" and (dyn_funcs or dyn_types or dyn_props):
                tok = sub_str[s_m:e_m]
                if tok in dyn_funcs:
                    fmt = fmts.get("function")
                elif tok in dyn_types:
                    fmt = fmts.get("type")
                elif tok in dyn_props:
                    fmt = fmts.get("property")
            elif grp in ("type", "type2") and dyn_funcs:
                tok = sub_str[s_m:e_m]
                if tok in dyn_funcs:
                    fmt = fmts.get("function")
            if fmt is None:
                fmt = fmts.get(grp)
            if fmt:
                set_fmt(start_pos + s_m, e_m - s_m, fmt)
