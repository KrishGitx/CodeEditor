# Pod Studio — Full Production-Readiness Performance & Memory Audit (Phase 1)

> **Audit Scope & Status**: Complete Phase 1 audit (read-only). **No application code has been modified, refactored, deleted, or optimized.**
> **Environment Measured**: Windows (x64), **Python 3.15.2**, **PySide6 / Qt 6.12.0**, `PySide6_WebEngine 6.12.0.140` (`C:\Users\Dgx\AppData\Local\Python\pythoncore-3.15-64\python.exe`). *(Note: the prompt references Qt 6.8; see Section I for the version mismatch and broken `.qtcreator/Python_3_14_3venv`.)*
> **Evidence Tags Used Throughout**: `[MEASURED]` = runtime profiled/reproduced on this machine · `[STATIC]` = verified directly in source code · `[SUSPECTED]` = plausible runtime impact not yet independently reproduced · `[UNTESTED]` = outside what could be exercised safely in this environment.

---

## A. Executive Summary

- **Overall Application Health**: **Not ready for production release.** Pod Studio is feature-rich and thoughtfully structured in several areas (virtualized `BackingDocument` support, 60 ms AI stream batching, 20-tab minimap LRU cache, 350 ms whiteboard modified debounce), **but suffers from severe native memory leaks, heavy eager startup instantiation, multiple synchronous UI-thread blocking paths, unbounded state retention, and two latent `NameError` bugs in JS/HTML diagnostics.**
- **Measured Startup Footprint (`[MEASURED]`)**:
  - Launching `main.py` immediately spawns **3 processes** (`python.exe` + **2** `QtWebEngineProcess.exe` renderers): **584.1 MB Working Set / 477.1 MB Private Bytes / 137 threads / 1,889 handles** at `t = 4.1s` (each `QtWebEngineProcess.exe` also reserves **~3.35 TB** of virtual address space).
  - After automatic session restore and opening workspace `C:\Users\Dgx\Genocide` (7 tabs), idle RAM climbs to **833.1 MB Working Set / 722.2 MB Private Bytes** by `t = 15.5s` and stays flat at **828.5 MB WS / 722.4 MB Private** at `t = 65.5s`.
- **Headline Finding — Built-in Whiteboard / ~4 GB RAM Spike (`[MEASURED]`)**:
  - **Root cause is NOT Python memory (`PyHeap` stayed flat at `4.19–4.29 MB`), NOT the undo stack, and NOT `.drwx` serialization.**
  - **Two distinct Qt 6.12.0 native raster-buffer leaks were empirically reproduced and isolated**:
    1. **Create/Destroy Leak (`Canvas.Cooperative` [default] & `Canvas.Immediate`)**: Every created-and-destroyed `Canvas` leaks its **exact `width × height × 4 bytes` backing image buffer** (`1280 × 800 × 4 = 3.906 MB` per `Canvas`; measured **`+3.91 to +4.00 MB/cycle`**, or **`+11.7 to +12.2 MB/cycle`** for `WhiteboardView`'s 3 full-viewport `Canvas`es!). Switching to `Canvas.Threaded` eliminated the destroy leak (`+0.04 MB/cycle`).
    2. **Resize / Backing-Texture Replacement Leak (ALL `Canvas` modes AND `QQuickPaintedItem`, ALL RHI backends including `opengl` and `software`)**: Resizing 3 `Canvas` items **just 20 times** leaked **`+150.2 MB WS / +319.8 MB Private`** (default omitted), **`+120.7 MB WS / +161.1 MB Private`** (`Image_Cooperative`), **`+72.0 MB WS / +131.0 MB Private`** (`Image_Threaded`), **`+56.7 MB WS / +267.0 MB Private`** (`FBO_Threaded`), **`+181.9 MB WS / +330.4 MB Private`** (`QSG_RHI_BACKEND=software`), and **`+190.4 MB WS / +329.4 MB Private`** (`QQuickPaintedItem` × 3). **Control tests proved bare `Rectangle` (`+0.7 MB WS`) and `QtQuick.Shapes` (`+1.1 MB WS`) do NOT leak Working Set.**
  - Compounding this, `EditorArea.qml` eagerly mounts **two** `WhiteboardView` instances at startup (`6` full-viewport `Canvas`es alive even when hidden), and **every** icon across the IDE uses `VectorIcon.qml` (**173 call sites**, each its own `Canvas { renderTarget: Canvas.Image; renderStrategy: Canvas.Cooperative }`). Drag-resizing the window, toggling sidebars, or switching splits repeatedly allocates and leaks tens to hundreds of MB per second — directly explaining multi-GB (up to ~4 GB) native RAM growth.
- **Top Freeze / Latency Risks (`[STATIC]` + `[MEASURED]`)**:
  - `main.py` runs `gc.collect(1)` + Win32 `SetProcessWorkingSetSize(-1, -1)` **every 60 s and on every tab close** on the UI thread, evicting working-set pages to standby/pagefile (causing hard page-fault stalls and hiding real RAM usage from Pod Studio's own profiler).
  - `AIBackend.clear_chat()` → `CustomApi.ChatGPTClient.reset()` blocks the UI thread with `done_event.wait(timeout=15.0)`.
  - `ProjectCompletionEngine.get_completions(file_a.py, target='self', prefix='f')` averaged **`63.52 ms`** per call (`[MEASURED]`) while holding `self.lock`.
  - `ExtensionManager.get_installed_extensions()` took **`281.97 ms`** synchronously (`[MEASURED]`).
  - `ExtensionSDK` + built-in `VolumeControls` installs a **system-wide Windows `WH_MOUSE_LL` mouse hook (`pynput`) at startup**, AND `GlobalExtensionShortcutFilter` also dispatches wheel events inside Pod Studio (risk of double-handling and global scroll stutter during GIL contention).
  - `extensions/unity/check.py` fires `dotnet build` with only `0.25–0.40s` debounce (comment claims `1.2s`) and does not kill child `dotnet` process trees when cancelled.
  - Synchronous UI-thread disk/process calls (`reveal_in_explorer`, `open_file`, `save_file`, `get_workspace_files`, `QuickOpenPalette` un-debounced keystrokes, `get_recent_projects`, `set_clipboard_text`'s `time.sleep(0.01)`).
- **Release Verdict**: **NO-GO (Hold for Phase 2 Remediation).** Fix the Qt `Canvas`/Whiteboard architecture, eager `WebEngineView` instantiation, `QAudioSink` native leak, `SetProcessWorkingSetSize` trimming, blocking UI-thread calls, unbounded engine caches, and latent `DiagnosticsEngine` bugs before release.

---

## B. Architecture Map

### Major Components & Responsibilities

```mermaid
flowchart TD
    Main["main.py (Entry Point)"] --> Backend["EditorBackend (QObject + DiagnosticsMixin)"]
    Main --> Music["MusicPlayer (QAudioSink + yt-dlp/ffmpeg)"]
    Main --> AI["AIBackend (QObject)"]
    Main --> Term["TerminalBackend (PowerShell/CMD PTY)"]
    Main --> Settings["SettingsBackend (JSON Settings/Sessions)"]
    Main --> QML["qml/main.qml (QQmlApplicationEngine)"]

    Backend --> ExtMgr["ExtensionManager (4,452 LOC)"]
    Backend --> Comp["ProjectCompletionEngine (In-process)"]
    Backend --> LSPMgr["LanguageServerManager (1.5s Profiler Timer)"]
    Backend --> Fmt["FormatterManager"]
    Backend --> HL["MultiLanguageHighlighter (QSyntaxHighlighter)"]
    Backend --> BDoc["BackingDocument Map (self.backing_docs)"]

    ExtMgr --> Smart["SmartInstallEngine (7,276 LOC) + smart_engine/*"]
    ExtMgr --> ToolRes["ToolResolver (Registry/glob/pip/dotnet)"]
    ExtMgr --> SDK["ExtensionSDK (MouseEngine pynput hook)"]
    ExtMgr --> Builtins["extensions/* (11 loaded extensions)"]
    LSPMgr --> Daemon["LSPDaemon.py (Separate subprocess + duplicate CompletionEngine)"]
    AI --> CustomAPI["CustomApi.py (Playwright Headless Chromium)"]

    QML --> Editor["EditorArea.qml (8,157 LOC)"]
    QML --> Explorer["ExplorerPanel.qml"]
    QML --> TermUI["TerminalPanel.qml (eager)"]
    QML --> MusicUI["MusicPlayerPanel.qml (musicVisible=true default)"]
    QML --> AIUI["AIWorkspace.qml (lazy)"]
    QML --> SmartUI["SmartInstallDialog.qml (eager)"]
    QML --> Launcher["FileLauncherOverlay.qml (eager Blur)"]
    QML --> SettingsOv["SettingsDialog Overlay (lazy)"]
    QML --> ProfOv["ProcessProfilerDialog (lazy)"]

    Editor --> WB1["WhiteboardView #1 (eager, 3+ Canvas)"]
    Editor --> WB2["WhiteboardView #2 (eager hidden, 3+ Canvas)"]
    Editor --> Web1["WebPreviewView #1 (eager WebEngineView)"]
    Editor --> Web2["WebPreviewView #2 (eager hidden WebEngineView)"]
    Editor --> SetTab["SettingsDialog Tab (eager duplicate!)"]
    Editor --> Minimap["CodeMinimap.qml"]
    Editor --> Icons["173x VectorIcon.qml (Canvas.Image + Cooperative)"]
```

### Key Runtime Subsystems, Threading & Lifecycles

| Subsystem | Files | Threading / Process Model | Lifecycle & Retention Notes |
|---|---|---|---|
| **Core GUI & Document Store** | `main.py`, `qml/main.qml`, `qml/Theme.qml` | Main Qt GUI thread; `ThreadPoolExecutor` + raw `threading.Thread`s for hover/format/open; `QTimer` every `60s` trims working set | `BackingDocument` retains `_text`, `lines`, `saved_text`, `_line_offsets` per open tab until `cleanup_closed_tab()`. Root `main.qml` (1,178 lines) is an unreferenced legacy copy. |
| **Editor Frontend** | `qml/components/EditorArea.qml`, `CodeMinimap.qml`, `BreadcrumbsBar.qml`, `EditorTabBar.qml`, `FindReplaceBar.qml`, `FunctionHoverTooltip.qml`, `QuickOpenPalette.qml`, `RenameSymbolDialog.qml`, `ColorPickerPopup.qml`, `AIQuickPromptPopup.qml` | UI thread; JS parsing timers (`180/200/800/900 ms`) | `StackLayout` + `Repeater` keeps every open tab's full subtree alive. Eagerly instantiates 2× `WhiteboardView`, 2× `WebPreviewView`, `SettingsDialog`, and all popups. |
| **Whiteboard** | `qml/components/WhiteboardView.qml` | UI thread + Qt Quick `Canvas` rasterization | 2 instances created eagerly at startup; each owns 3 full-viewport `Canvas`es + 1 `Canvas` per node resize grip; `undoStack` capped at 25 snapshots. |
| **Web Preview** | `qml/components/WebPreviewView.qml` | 2× `QtWebEngineProcess.exe` Chromium renderers | `Component.onCompleted` calls `loadHtml(...)` immediately on both eager instances even if preview is never opened. |
| **Syntax Highlighting** | `HighlighterEngine.py` | Main thread (`QSyntaxHighlighter`) | Per-tab highlighters deleted in `cleanup_closed_tab()`. `update_dynamic_symbols()` clears `formatted_blocks`. |
| **Completion & LSP** | `ProjectCompletionEngine.py`, `LanguageServerManager.py`, `LSPDaemon.py` | In-process `RLock` + subprocess `LSPDaemon` + `SubprocessLSPReader`/`Writer` `QThread`s + `threading.Timer` per keystroke | **Neither** `ProjectCompletionEngine` caches nor `LSPDaemon.documents` are cleared on workspace switch / file close. `LanguageServerManager` runs a `1500 ms` `profiler_timer` unconditionally from startup. |
| **Diagnostics** | `DiagnosticsEngine.py`, `extensions/*/check.py` | Raw `threading.Thread` per check + `subprocess.Popen` (`node`, `dotnet`, `tsc`, etc.) | Typing debounce `0.25–0.40s` in `ExtensionManager`; no process-tree kill for `dotnet build` children. |
| **AI Assistant** | `AIBackend.py`, `CustomApi.py`, `qml/ai/AIWorkspace.qml`, `ChatMessageItem.qml`, `CodeExtractor.js` | Dedicated Playwright background thread + headless Chromium process | Singleton browser launched lazily on first AI sidebar open; stays alive until app exit. `reset()` blocks UI thread up to `15s`. |
| **Music Player** | `MusicPlayer.py`, `qml/music/MusicPlayerPanel.qml`, `VinylRecord.qml`, `VolumeKnob.qml` | `QAudioSink` on main thread + background stream thread + `yt-dlp`/`ffmpeg` subprocesses | `musicVisible: true` default triggers HTTP `ytmusicapi` recommendations on every launch. `QAudioSink` objects are leaked on every track change. |
| **Extensions & Hooks** | `ExtensionManager.py`, `ExtensionSDK.py`, `extensions/*`, `marketplace_catalog.json` | Main thread init + raw `threading.Thread`s + `pynput` global OS hook thread | 11 extensions loaded at startup (incl. `user.volume_controls` installing `WH_MOUSE_LL`). `refresh_marketplace_catalog()` re-reads every `extension.json`. |
| **Smart Install & Tools** | `SmartInstallEngine.py` (7,276 LOC), `smart_engine/*`, `ToolResolver.py` | Sync calls from UI (`locate_executable`, `get_installed_extensions`) + daemon threads for installs | `SmartEngine._sessions` never evicts old `RecoverySession` objects; `ToolResolver` cache TTL is only `10.0s`. |
| **Terminal** | `TerminalBackend.py`, `qml/components/TerminalPanel.qml` | Persistent PowerShell/CMD child processes + reader threads | Eagerly mounted despite `terminalVisible: false`. `close_session(0)` leaves key `0` in `self.sessions`. |

### Complete Project File Inventory Inspected
- **Python backend (100% reviewed, except partial scan of `SmartInstallEngine.py` 7,276 LOC)**: `main.py`, `HighlighterEngine.py`, `DiagnosticsEngine.py`, `AIBackend.py`, `TerminalBackend.py`, `SettingsBackend.py`, `CustomApi.py`, `MusicPlayer.py`, `AIReplacementEngine.py`, `FormatterManager.py`, `LanguageServerManager.py`, `LSPDaemon.py`, `languages.py`, `ProjectCompletionEngine.py`, `ToolResolver.py`, `ExtensionSDK.py`, `ExtensionManager.py`, `smart_engine/{__init__,actions,engine,prompt,session}.py`, `SmartInstallEngine.py` (hotspot-indexed & key paths read).
- **Extensions**: `extensions/{VolumeControls,unity,csharp,cpp,gdscript,javascript,python,rust}/main.py`, `extensions/{unity,csharp}/check.py`, all `extensions/*/extension.json`, `marketplace_catalog.json`.
- **QML / JS frontend (100% read)**: `qml/main.qml`, `qml/Theme.qml`, `qml/ai/{AIWorkspace.qml,ChatMessageItem.qml,CodeExtractor.js}`, `qml/music/{MusicPlayerPanel.qml,VinylRecord.qml}`, and all 32 components in `qml/components/*` (`AIQuickPromptPopup`, `ActivityBar`, `AppHeader`, `BreadcrumbsBar`, `CodeMinimap`, `ColorPickerPopup`, `DynamicComponentRenderer`, `DynamicFloatingHost`, `DynamicPopupHost`, `DynamicTabHost`, `EditorArea`, `EditorTabBar`, `ExplorerPanel`, `ExtensionDetailsView`, `ExtensionsDialog`, `ExtensionsSidebarPanel`, `FileLauncherOverlay`, `FindReplaceBar`, `FunctionHoverTooltip`, `LanguageRegistry.js`, `LayoutToggleButton`, `LiquidThemeCard`, `NotificationToast`, `ParticleEmitterOverlay`, `ProcessProfilerDialog`, `QuickOpenPalette`, `RadialContextMenu`, `RenameSymbolDialog`, `SettingsDialog`, `SmartInstallDialog`, `SnippetManager.js`, `SplitHandle`, `StatusBar`, `TerminalPanel`, `ThemeSettingsModal`, `TopMenuPopover`, `VectorIcon`, `VolumeKnob`, `WebPreviewView`, `WelcomePage`, `WhiteboardView`).
- **Config / Data / Artifacts noticed**: `requirements.txt`, `pyproject.toml`, `themes/*.json` (8 files; `glass.json` inspected), root `main.qml` (unreferenced legacy copy, 1,178 lines), `output.exe` (127,911 B), `test_data/file_{a,b,c}.py` (3,002 lines each), `scratch/` (388 dev scripts — excluded from app code).

---

## C. Feature-by-Feature Audit

### 1. Main Window, Startup & Global Shell
- **Files**: `main.py`, `qml/main.qml`, `qml/Theme.qml`, `AppHeader.qml`, `ActivityBar.qml`, `StatusBar.qml`, `WelcomePage.qml`, `TopMenuPopover.qml`, `FileLauncherOverlay.qml`, `NotificationToast.qml`, `ParticleEmitterOverlay.qml`.
- **Findings**:
  - `[MEASURED]` Startup totals **584.1 MB WS / 477.1 MB Private / 3 processes / 137 threads / 1,889 handles** at `t=4.1s`, growing to **833.1 MB WS / 722.2 MB Private** after automatic session restore of 7 tabs & workspace indexing.
  - `[STATIC]` `qml/main.qml` eagerly instantiates `SmartInstallDialog` (2,529 LOC), `FileLauncherOverlay` (full-screen `ShaderEffectSource` + `MultiEffect` blur), `TopMenuPopover`, `ParticleEmitterOverlay`, `TerminalPanel` (despite `terminalVisible: false`), and `MusicPlayerPanel` (because `musicVisible: true` at line 135).
  - `[STATIC]` `main.py:419-422` & `842-855` run `gc.collect(1)` + Win32 `SetProcessWorkingSetSize(-1, -1)` every `60,000 ms` and inside `cleanup_closed_tab()` (`main.py:830-835`) on the UI thread — masking true RAM and causing page-fault hitches.
  - `[STATIC]` Shortcut collisions: `Ctrl+Shift+M` bound to BOTH `shortcutToggleMusic` (`qml/main.qml:476`) and `toggleProfiler()` (`qml/main.qml:1243`); `Ctrl+0` bound in both `qml/main.qml:415` (reset zoom) and `WhiteboardView.qml:314` (fit view); `Ctrl+Shift+Z` bound to redo (`qml/main.qml:365`) while `SettingsDialog.qml` / `Theme.qml:77` default `shortcutZenMode: "Ctrl+Shift+Z"`.
  - `[STATIC]` `Theme.qml:100-126` defines 27 `onShortcut*Changed: autoSaveTimer.restart()` handlers that fire during initialization.

### 2. Built-in Whiteboard (Priority Deep-Dive)
- **Files**: `qml/components/WhiteboardView.qml` (1,730 LOC), `qml/components/EditorArea.qml:4163-4207, 4826-4830`.
- **Measured Behavior (`[MEASURED]`)**:
  - See Section E for full measurement tables.
  - Baseline engine + `Theme.qml`: `67.3 MB WS / 49.0 MB Private`.
  - Mounting 1 empty `WhiteboardView` (1280×800): **`140.6 MB WS (+73.3 MB) / 157.7 MB Private (+108.7 MB)`**; Python heap grew only `+0.04 MB`.
  - Mounting 2nd hidden `WhiteboardView` (mirrors `EditorArea.qml` startup): **`+12.5 MB WS / +12.5 MB Private`**; unloading it reclaimed **`0.0 MB`**.
  - Drawing 1 continuous stroke (2,000 moves): **`1,256.6 ms`**, `Private` jumped **`+13.5 MB`**.
  - Drawing +150 strokes (3,000 moves): **`3,027.4 ms`**, `Private` jumped **`+8.7 MB`**, `serializeDrwx()` avg **`9.59 ms` (330.5 KB)**.
  - Resizing `WhiteboardView` 1280×800 → 1920×1080: **`+34.8 MB WS / +68.6 MB Private`**.
  - 30 strokes @ 1920×1080 (per-move pump): transient spike to **`305.3 MB Private (+40.0 MB)`**.
  - +500 strokes (total 681 paths, 20,451 pts): `serializeDrwx()` took **`47.5 ms` (1.78 MB pretty-printed JSON)**.
  - Close & reopen 5× (`1280×800`): **leaked `+12.2 MB WS` per cycle permanently** (`218.4 → 230.9 → 243.0 → 255.3 → 267.2 MB`).
  - Controlled Qt 6.12.0 isolation proved:
    - Destroy leak = **`Canvas.Cooperative`/`Immediate` leaking `w × h × 4` bytes (`3.91 MB`/Canvas @ 1280×800)** (`Canvas.Threaded` leaked only `~0.04 MB`/cycle).
    - Resize leak = **ALL `Canvas` targets/strategies AND `QQuickPaintedItem` leak ~130–470 MB Private across 20 resizes of 3 items**, across `default`, `opengl`, and `software` RHI backends. Bare `Rectangle` (`+0.7 MB WS`) and `QtQuick.Shapes` (`+1.1 MB WS`) do **not** leak WS.
- **Additional Static Findings (`[STATIC]`)**:
  - `EditorArea.qml:4163 & 4826` eagerly instantiate 2 `WhiteboardView`s even if never opened.
  - `WhiteboardView.qml:384, 416, 518, 1120`: 3 full-viewport `Canvas`es + 1 `Canvas` resize grip per node delegate.
  - `WhiteboardView.qml:125, 4170, 4187, 6354`: `serializeDrwx()` emits pretty-printed `JSON.stringify(..., null, 2)` on every stroke debounce (`350 ms`) and tab switch into a `ListModel` string property.
  - `WhiteboardView.qml:1082-1091`: text node `onTextChanged` calls Python `backend.apply_rich_text_color(...)` on every typed character.
  - `WhiteboardView.qml:1535`: Clear Canvas pushes full board snapshot onto `undoStack` (up to 25 snapshots retained); `eraseAt` (`:338-380`) splices `freehandPaths` without pushing undo or cleaning attached `connections`.

### 3. Web Preview (`WebEngineView`)
- **Files**: `qml/components/WebPreviewView.qml` (234 LOC), `qml/components/EditorArea.qml:4210, 4833`.
- **Findings**: `[MEASURED]` Two `QtWebEngineProcess.exe` renderer processes spawn **immediately on startup** (`60.0 MB` + `58.0 MB` WS, `3.35 TB` VMS each) because `EditorArea.qml` unconditionally instantiates two `WebPreviewView`s and `WebEngineView.Component.onCompleted` (`:229`) calls `root.updatePreview()` → `loadHtml(...)` (`:77`).

### 4. Workspace, File Explorer & File Operations
- **Files**: `main.py` (`open_file`, `save_file`, `scan_workspace_tree`, `get_workspace_files`, `reveal_in_explorer`), `qml/components/ExplorerPanel.qml` (1,997 LOC).
- **Findings**:
  - `[STATIC]` `main.py:1372, 1430, 1678, 1892`: synchronous `open_file` (up to 5 MB), `save_file`, `reveal_in_explorer` (`subprocess.run` on UI thread), and `set_clipboard_text` (`time.sleep(0.01)` on mismatch).
  - `[STATIC]` `ExplorerPanel.qml:312-319` uses `Repeater { model: indentGuideContainer.itemLevel }` per visible tree row; `:1942-1943` calls `extensionManager.get_custom_file_icons()` (cross-boundary list copy) per file row; `:1641, 1692` loop `while (backend.file_exists(...))` synchronously on UI thread.
  - `[STATIC]` `main.py:197-310` `BackingDocument` keeps `_text`, `lines`, `saved_text`, and `_line_offsets` simultaneously in memory for every open tab.

### 5. Editor Core, Tabs, Splits, Minimap, Gutter & Popups
- **Files**: `qml/components/EditorArea.qml` (8,157 LOC), `CodeMinimap.qml` (413 LOC), `BreadcrumbsBar.qml`, `EditorTabBar.qml`, `FindReplaceBar.qml`, `FunctionHoverTooltip.qml`, `QuickOpenPalette.qml`, `RenameSymbolDialog.qml`, `ColorPickerPopup.qml`, `AIQuickPromptPopup.qml`.
- **Findings**:
  - `[STATIC]` `EditorArea.qml` eagerly mounts `SettingsDialog` (`settingsTab`, 2,895 LOC, duplicate of lazy overlay in `qml/main.qml`), 2× `WhiteboardView`, 2× `WebPreviewView`, and every popup/tooltip component.
  - `[STATIC]` `StackLayout { Repeater { model: tabModel } }` keeps every open tab's full QML subtree alive (3 `Canvas`es + `TextArea` + timers + overlays per tab).
  - `[STATIC]` Duplicate JS full-document parsing: `analyzeDocumentStructure()` runs via `canvasDebounceTimer` (`800 ms`, `:1568`), `foldAnalysisTimer` (`900 ms`, `:876`), `scopeDebounceTimer` (`180 ms`, `:5601`), and `secCanvasDebounceTimer` (`200 ms`, `:4578`).
  - `[STATIC]` `diagnosticsSquiggleCanvas` (`:3415, 3510-3511`) calls `positionToRectangle()` in `onPaint` on every scroll event; `gutterCanvas` (`:1399, 1474`) calls `ctx.measureText()` per visible line on every scroll/mouse move (`onPositionChanged: requestPaint()` at `:1499`).
  - `[STATIC]` `QuickOpenPalette.qml`: calls `backend.get_workspace_files(trimmed)` synchronously on every keystroke without debounce, and `onSelectedIndexChanged` emits `previewRequested` on every arrow-key press.
  - `[STATIC]` `CodeMinimap.qml`: well-bounded `tabCache` (20 tabs), 16 ms scroll debounce, but still uses a `Canvas` (`:238`).
  - `[STATIC]` `VectorIcon.qml`: **173 call sites** (`[MEASURED]` count), each instantiating a `Canvas { renderTarget: Canvas.Image; renderStrategy: Canvas.Cooperative }` — allocating per-icon image buffers that leak on delegate destroy!

### 6. Syntax Highlighting
- **Files**: `HighlighterEngine.py` (760 LOC).
- **Findings**:
  - `[MEASURED]` On `test_data/file_a.py` (3,002 lines): `init` = **`63.20 ms`**, full `rehighlight()` = **`36.91 ms`**.
  - `[STATIC]` `update_dynamic_symbols()` (`:305, 328`) clears `self.formatted_blocks` on every symbol update, forcing re-formatting of visible blocks; `update_visible_range()` (`:173`) does not evict stale queued blocks during fast scrolling.

### 7. Autocomplete & LSP
- **Files**: `ProjectCompletionEngine.py` (1,252 LOC), `LanguageServerManager.py` (802 LOC), `LSPDaemon.py` (271 LOC).
- **Findings**:
  - `[MEASURED]` `ProjectCompletionEngine.parse_and_store_file` on 36 repo `.py` files: **`114.18 ms`** (peak PyHeap `12.08 MB`, 850 dot-access keys). During `ExtensionManager.__init__()`, it ran 15× taking **`92 ms`** (`cProfile`).
  - `[MEASURED]` `ProjectCompletionEngine.get_completions(file_a.py, target='self', prefix='f')`: avg **`63.52 ms`/call** (nearly 4 frames at 60 FPS), while holding `self.lock` (`RLock`) across 7 `re.finditer` scans and full key iterations over `self.type_members`/`self.global_types`.
  - `[MEASURED]` **Unbounded Workspace-Switch Retention**: after calling `index_workspace(test_data)` following repo indexing, all 36 prior `file_symbols` entries remained retained (`retains old files: True`). None of `file_symbols`, `global_types`, `global_declarations`, `xml_doc_cache`, `xml_doc_overloads`, `type_members`, `project_dot_accesses` are cleared on workspace switch.
  - `[STATIC]` `LSPDaemon.py:30, 116, 128`: `self.documents` retains full text of every opened file indefinitely (no `textDocument/didClose` handler); `index_workspace` called twice on startup (`:33` & `:95`). Duplicates `ProjectCompletionEngine` in a second Python subprocess.
  - `[STATIC]` `LanguageServerManager.py:213-216`: `profiler_timer` ticks every `1,500 ms` unconditionally from startup; `:527` creates a new `threading.Timer` per keystroke; `:383, 427, 574, 733` mutate `self.sync_requests` across threads without a lock; `ProcessProfilerDialog.qml:28` adds a redundant `1,000 ms` polling timer while open.

### 8. Diagnostics
- **Files**: `DiagnosticsEngine.py` (619 LOC), `extensions/unity/check.py`, `extensions/csharp/check.py`, `ExtensionManager.py`.
- **Findings**:
  - `[MEASURED]` `HTMLParser` is **NOT** imported in `DiagnosticsEngine.py` (`False` in module globals), causing a latent `NameError` at `DiagnosticsEngine.py:441` (`class HTMLTagValidator(HTMLParser)`).
  - `[STATIC]` `DiagnosticsEngine.py:590, 592, 594` reference undefined `proc.stderr` instead of `stderr` (returned from `_run_cancellable_subprocess`), silently caught by `except Exception:`; JavaScript syntax diagnostics are effectively broken.
  - `[STATIC]` `ExtensionManager.py:3882-3904`: comment says `1.2s` debounce, but code uses **`0.25s` (when errors active) / `0.40s`**, launching `extensions/unity/check.py` → `dotnet restore` (`15s` timeout) / `dotnet build` (`25s` timeout). Killing `python check.py` does not terminate child `dotnet` processes.

### 9. Terminal
- **Files**: `TerminalBackend.py` (554 LOC), `qml/components/TerminalPanel.qml` (1,169 LOC).
- **Findings**:
  - `[STATIC]` Eagerly instantiated in `qml/main.qml:910` despite `terminalVisible: false`.
  - `[STATIC]` `TerminalPanel.qml:647, 852` use full `TextEdit` delegates inside `ListView` (heavy `QTextDocument` per line); `:956-968` bind `outputTextEdit.text: root.outputBuffer` causing full re-layout on every appended log.
  - `[STATIC]` `TerminalPanel.qml:493`: "Re-scan Problems" reads `editorArea.currentTab.content` (truncated for virtualized files).
  - `[STATIC]` `TerminalBackend.py:379-383`: `close_session(0)` closes session 0 without deleting key `0`, while split-pane close in `TerminalPanel.qml:604` calls `close_session(0)` and shifts text lines from pane 2, leaving backend session mapping mismatched.

### 10. AI Assistant & Browser/Playwright Integration
- **Files**: `AIBackend.py` (340 LOC), `CustomApi.py` (507 LOC), `qml/ai/AIWorkspace.qml` (618 LOC), `ChatMessageItem.qml` (377 LOC), `CodeExtractor.js` (901 LOC).
- **Findings**:
  - `[STATIC]` **Major Freeze Risk**: `AIBackend.py:306-315` `clear_chat()` / `new_chat()` calls `ChatGPTClient.reset()` → `CustomApi.py:440-444` `done_event.wait(timeout=15.0)` **synchronously on the UI thread**.
  - `[STATIC]` Singleton Playwright headless Chromium stays alive for the entire session after AI sidebar is first opened (`qml/main.qml:96-100`). `close()` (`CustomApi.py:478-489`) only `taskkill`s `_browser_process_pid` if already populated (race if closed mid-launch).
  - `[STATIC]` `AIWorkspace.qml`: good 60 ms `streamFlushTimer` batching, but `_flushPendingStreamChunks` concatenates growing strings on `chatHistoryModel` and calls `positionViewAtEnd()` per flush; `chatHistoryModel` has no cap; `ChatMessageItem.qml:175, 186, 336, 356` instantiate nested `Repeater` + `Flickable` + `TextEdit` per message segment.

### 11. Music Player & Audio Playback
- **Files**: `MusicPlayer.py` (1,325 LOC), `qml/music/MusicPlayerPanel.qml` (2,231 LOC), `VinylRecord.qml` (146 LOC), `VolumeKnob.qml` (149 LOC).
- **Findings**:
  - `[MEASURED]` **Confirmed Native `QAudioSink` Leak**: `MusicPlayer.py:871` creates `QAudioSink(format, self)` parented to `self`, and `_stop_stream()` (`:1291-1296`) only sets `self._audio_sink = None` without calling `deleteLater()`. Reproducing 25× in isolation retained **all 25 `QAudioSink` C++ children** permanently until parent destruction.
  - `[STATIC]` `MusicPlayer.py:866`: `AudioBuffer()` has no parent and is never `.close()`d.
  - `[STATIC]` `MusicPlayer.py:1098, 1172, 1205`: `ffmpeg` launched with `stderr=subprocess.PIPE` that is **never drained** (deadlock risk if >64 KB written to stderr); `_stop_stream()` does not kill local `yt_proc` (`:1159`) or `wait()`/close pipes on `ffmpeg`; `_extract_stream_url()` (`:968`) runs sequential `yt_dlp` calls with no cancellation on rapid track switch.
  - `[STATIC]` `MusicPlayer.py:145`: `_similar_history` set grows unboundedly; duplicate `@Property def coverUrl` at lines `99` and `208`.
  - `[STATIC]` `qml/main.qml:135`: `musicVisible: true` by default → triggers HTTP `ytmusicapi` `loadRecommendations()` (`MusicPlayerPanel.qml:85, 1928`) on every launch.
  - `[STATIC]` `MusicPlayerPanel.qml:118` (`dreamyBgCanvas`) & `:527` (`freqCanvas`) run two `40 ms` (25 FPS) software `Canvas` repaint timers whenever playing and visible; `freqCanvas` doesn't check `viewMode === "player"` (repaints while hidden in search view).
  - `[STATIC]` `MusicPlayerPanel.qml:1383, 1518, 1684`: `Image` delegates omit `sourceSize.width/height` (decoding full-res thumbnails for small icons).
  - `[STATIC]` `VinylRecord.qml:135-146`: uses `Qt5Compat.GraphicalEffects` `OpacityMask` + `Canvas` grooves; animation is properly `paused: !root.isPlaying`, though `running` doesn't check `visible`.

### 12. Theme Manager, Gradients & Settings
- **Files**: `SettingsBackend.py` (712 LOC), `qml/Theme.qml` (361 LOC), `qml/components/SettingsDialog.qml` (2,895 LOC), `ThemeSettingsModal.qml` (356 LOC), `LiquidThemeCard.qml` (313 LOC), `themes/*.json`.
- **Findings**:
  - `[STATIC]` `LiquidThemeCard.qml:51-75`: `Canvas { renderStrategy: Canvas.Cooperative }` repaints via infinite `NumberAnimation on phase` at **60 FPS per visible card** (4 cards = ~240 software Canvas repaints/sec while Theme modal is open), and destroys leak `Canvas.Image` buffers!
  - `[STATIC]` `SettingsBackend.py:304-311` (`get_recent_projects`): synchronous `os.path.exists` per recent path on UI thread (stalls on offline network drives). `:542, 604` do synchronous disk/JSON reads on UI thread; `:153, 162, 182, 187, 204` call `copy.deepcopy(self.settings)`.
  - `[STATIC]` `SettingsDialog.qml`: instantiated **twice** (eagerly as `settingsTab` in `EditorArea.qml:4225` and lazily in `qml/main.qml`); only Search tab (index 6) is lazy-loaded.

### 13. Extensions, Marketplace & Global Input Hook
- **Files**: `ExtensionManager.py` (4,452 LOC), `ExtensionSDK.py` (1,382 LOC), `extensions/*`, `ExtensionsDialog.qml` (1,363 LOC), `ExtensionsSidebarPanel.qml` (741 LOC), `ExtensionDetailsView.qml` (396 LOC), `DynamicComponentRenderer.qml` (809 LOC), `DynamicFloatingHost.qml`, `DynamicPopupHost.qml`, `DynamicTabHost.qml`.
- **Findings**:
  - `[MEASURED]` `ExtensionManager.__init__()`: **`141.30 ms`** (calls `refresh_marketplace_catalog()` taking **`53 ms`**, re-reading every `extension.json` after `_load_from_directory()` took **`44 ms`**, plus 15× `parse_and_store_file` taking **`92 ms`**).
  - `[MEASURED]` `ExtensionManager.get_installed_extensions()` (11 items): **`281.97 ms`** synchronous call!
  - `[STATIC]` `ExtensionSDK.py:989-1010` + enabled `user.volume_controls`: installs a **global OS-level `pynput.mouse.Listener` (`WH_MOUSE_LL`) hook at startup** — OS-wide mouse scroll latency during GIL pauses, plus duplicate wheel dispatch alongside `GlobalExtensionShortcutFilter` in `main.py`.
  - `[STATIC]` `ExtensionsSidebarPanel.qml`: `Component.onCompleted` fires `search_open_vsx("")` network request; `extAvatarImg` omits `sourceSize`. `ExtensionsDialog.qml` filters list synchronously on every keystroke without debounce.
  - `[STATIC]` `DynamicComponentRenderer.qml`: recursive `Loader { source: "DynamicComponentRenderer.qml" }` per child node; `spriteSheetComponent` timer runs without checking visibility.
  - `[STATIC]` `ExtensionManager.py:897, 921-935`: `_recent_failure_fingerprints`, `_attempted_fix_commands`, `_active_run_ids` grow unboundedly (minor). `:4374` `get_theme_color()` returns hardcoded colors.

### 14. Smart Install & Tool Resolver
- **Files**: `SmartInstallEngine.py` (7,276 LOC), `smart_engine/{__init__,actions,engine,prompt,session}.py`, `ToolResolver.py` (969 LOC), `qml/components/SmartInstallDialog.qml` (2,529 LOC).
- **Findings**:
  - `[MEASURED]` Single `ToolResolver.locate_executable()` miss took `4.32–5.02 ms` locally when PATH/cache hits short-circuited; `[STATIC]` cold misses calling `refresh_system_path()` + `glob.glob` across `Program Files`/`VS`/`LLVM`/`msys64` + `pip show` (`5s` timeout) / `dotnet tool list --global` (`8s` timeout) run synchronously when invoked from UI (`qml/main.qml:1539`). `_TOOL_CACHE_TTL = 10.0`s (`ToolResolver.py:18`).
  - `[STATIC]` `smart_engine/engine.py:26, 126`: `self._sessions` retains every `RecoverySession` indefinitely.
  - `[STATIC]` `SmartInstallDialog.qml`: eagerly instantiated (`qml/main.qml:979`); `installLogs += msg + "\n"` causes `O(N²)` string copies + full `TextEdit` re-layout per progress line + `Qt.callLater` scroll even when backgrounded; `BusyIndicator.running` doesn't check `root.visible && !root.isBackgrounded`.

### 15. Dialogs, Radial Menu, Profiler & Legacy Files
- **Files**: `ProcessProfilerDialog.qml` (401 LOC), `RadialContextMenu.qml` (232 LOC), `LayoutToggleButton.qml` (131 LOC), `SplitHandle.qml` (50 LOC), root `main.qml` (1,178 LOC).
- **Findings**:
  - `[STATIC]` `ProcessProfilerDialog.qml:28` runs a `1,000 ms` polling timer overlapping `LanguageServerManager`'s `1,500 ms` timer; omits `QtWebEngineProcess.exe`, Playwright Chromium, and `ffmpeg`/`yt-dlp`, and displays `WorkingSet` skewed by `trim_working_set()`.
  - `[STATIC]` `LayoutToggleButton.qml:17` uses `Canvas { renderTarget: Canvas.Image }`.
  - `[STATIC]` Root `main.qml` (1,178 LOC) is unreferenced (`main.py:2975` loads `qml/main.qml`).

---

## D. Complete Issue Register

| ID | Feature | File | Issue | Evidence | Impact | Severity | Recommended fix |
|---|---|---|---|---|---|---|---|
| **WB-001** | Whiteboard / Canvas | `qml/components/WhiteboardView.qml:384,416,518,1120` & Qt 6.12 runtime | Full-viewport QML `Canvas` items leak native memory on **every resize** (all targets/strategies/RHI backends including `software`) and on **create/destroy** under `Canvas.Cooperative`/`Immediate` | `[MEASURED]` 20 resizes of 3 `Canvas`es: `+150.2 MB WS / +319.8 MB PRIV` (default), `+120.7/+161.1 MB` (`Image_Cooperative`), `+181.9/+330.4 MB` (`software`). Destroy leak: `+3.91–4.00 MB/cycle` per 1280×800 `Canvas` (`+12.2 MB/cycle` for `WhiteboardView`). Bare `Rectangle` (`+0.7 MB WS`) and `QtQuick.Shapes` (`+1.1 MB WS`) did not leak WS. | Multi-GB RAM growth (~4 GB reported) during window/panel resizing, drawing sessions, and tab cycling | **CRITICAL** | Replace full-viewport QML `Canvas` layers with `QtQuick.Shapes` / scene-graph `QSGGeometryNode` vector geometry (or evaluate pinning Qt / fixed-size non-resizing tiled backing store after testing); eliminate `Canvas` resize grips on node delegates. |
| **WB-002** | Whiteboard / Startup | `qml/components/EditorArea.qml:4163,4826` | Two `WhiteboardView` instances (primary + hidden split pane) are eagerly instantiated at startup | `[MEASURED]` 1 empty WB adds `+73.3 MB WS / +108.7 MB PRIV`; 2nd hidden WB adds `+12.5 MB WS / +12.5 MB PRIV` (unreclaimed on unload). `[STATIC]` Lines 4163 & 4826 have no `Loader`. | Wastes ~121 MB Private RAM at startup and doubles resize-leak exposure (`6` full-viewport `Canvas`es) | **CRITICAL** | Lazy-load both `WhiteboardView` instances via `Loader { active: ... }` only when a `.drwx` / whiteboard tab is opened (and unload or suspend when closed). |
| **MEM-001** | Icons / Rendering | `qml/components/VectorIcon.qml:15-18` (173 call sites) | Every icon in the IDE is a `Canvas { renderTarget: Canvas.Image; renderStrategy: Canvas.Cooperative }` | `[MEASURED]` 173 `VectorIcon {` call sites across QML; `Canvas.Cooperative` leaks backing `QImage` on destroy (WB-001 matrix). | High startup/scene-graph memory, texture churn on theme switch, and native leaks when list delegates recycle | **CRITICAL** | Replace `VectorIcon` `Canvas` rendering with cached SVG `Image` (with `sourceSize`), a monochrome icon font, or `QtQuick.Shapes`. |
| **MEM-002** | Web Preview / Startup | `qml/components/EditorArea.qml:4210,4833`, `WebPreviewView.qml:77,226-229` | Two `WebPreviewView` (`WebEngineView`) instances instantiated eagerly at startup; both call `loadHtml()` on completion | `[MEASURED]` Spawns 2× `QtWebEngineProcess.exe` immediately on startup (`60.0 MB` + `58.0 MB` WS, `~3.35 TB` VMS each) even when preview is never opened. | +118 MB WS + 2 Chromium processes wasted on every launch | **HIGH** | Wrap both `WebPreviewView`s in `Loader`s activated only when a web/markdown preview tab is active; skip `QtWebEngineQuick.initialize()` overhead if unused where feasible. |
| **MEM-003** | Music Player | `MusicPlayer.py:866,871,1291-1296` | Native `QAudioSink(format, self)` leaked on every track play/stop (`self._audio_sink = None` without `deleteLater()`); `AudioBuffer` unclosed | `[MEASURED]` 25× `QAudioSink(parent) + sink=None` retained **25/25 `QAudioSink` C++ children**. `[STATIC]` Line 866 `AudioBuffer()` has no parent and is never closed. | Unbounded native audio object & signal-closure leak over long listening sessions | **HIGH** | Disconnect signals, call `sink.stop()` and `sink.deleteLater()` (and `self._audio_device.close()`) inside `_stop_stream()`. |
| **FRZ-001** | Memory Mgmt / Freezes | `main.py:419-422,830-855` | `trim_working_set()` runs `gc.collect(1)` + Win32 `SetProcessWorkingSetSize(-1, -1)` every 60 s and on every tab close on the UI thread | `[STATIC]` Verified in `main.py:835,851`. | Periodic hard page-fault stalls when active pages are evicted; masks real RAM footprint in Pod Studio's own profiler | **HIGH** | Remove `SetProcessWorkingSetSize(-1, -1)` calls (both periodic timer and `cleanup_closed_tab`). Rely on fixing real leaks and optional manual `gc.collect()` off hot paths. |
| **FRZ-002** | AI Assistant | `AIBackend.py:306-315`, `CustomApi.py:440-444` | `clear_chat()` / `new_chat()` calls `ChatGPTClient.reset()` which blocks on `done_event.wait(timeout=15.0)` on the UI thread | `[STATIC]` Verified exact call chain. | Up to **15-second UI freeze** when clearing/starting a new AI chat | **HIGH** | Run `client.reset()` asynchronously on the AI background worker thread and emit a signal when reset completes. |
| **FRZ-003** | Completion Engine | `ProjectCompletionEngine.py:702,719,776,795,870-919` | `get_completions()` holds `self.lock` (`RLock`) across 7 `re.finditer` full-doc scans and iterates all `type_members`/`global_types` keys | `[MEASURED]` Averaged **`63.52 ms`/call** on `test_data/file_a.py` (3,002 lines, `target='self'`). | Frame drops / input hitching during typing & autocomplete on larger files; blocks concurrent indexing | **HIGH** | Move doc scanning outside `self.lock`, maintain lowercase/indexed lookup maps instead of linear scans over all keys, and cancel stale requests. |
| **MEM-004** | Completion Engine | `ProjectCompletionEngine.py:49-67,348-360` | `index_workspace()` never clears `file_symbols`, `global_types`, `global_declarations`, `xml_doc_cache`, `xml_doc_overloads`, `type_members`, `project_dot_accesses` on workspace switch | `[MEASURED]` Switching `index_workspace` retained all 36 prior `file_symbols` (`retains old files: True`). `[STATIC]` `extensions/unity/main.py` indexes full Unity PackageCache & `Managed/*.xml`. | Unbounded RAM growth across workspace switches (especially Unity projects) | **HIGH** | Clear or partition all workspace-scoped dictionaries by workspace root when switching workspaces (with optional bounded LRU). |
| **MEM-005** | Startup / Extensions | `ExtensionManager.py:1157,1230,2862` | `get_installed_extensions()` runs synchronously in **`281.97 ms`**; `__init__()` takes **`141.30 ms`**, double-reading every `extension.json` and calling `parse_and_store_file` 15× | `[MEASURED]` `cProfile` + direct timing: `get_installed_extensions()` = `281.97 ms`, `refresh_marketplace_catalog()` = `53 ms`, `_load_from_directory()` = `44 ms`, `parse_and_store_file` ×15 = `92 ms`. | Slow startup and UI stutters whenever Extensions UI refreshes | **HIGH** | Cache formatter detection asynchronously (off UI thread); reuse loaded manifests instead of re-reading `extension.json` in `refresh_marketplace_catalog()`. |
| **FRZ-004** | Global Input Hook | `ExtensionSDK.py:989-1010`, `extensions/VolumeControls/main.py` | Built-in `user.volume_controls` installs a **system-wide Windows `WH_MOUSE_LL` hook** (`pynput.mouse.Listener`) at startup | `[STATIC]` Verified in `ExtensionSDK.py:1008` and `[MEASURED]` `user.volume_controls` loaded at startup. Also dispatched via `GlobalExtensionShortcutFilter` in `main.py:76`. | OS-wide mouse scroll latency whenever Python GIL is busy; duplicate volume adjustment inside Pod Studio | **HIGH** | Disable global `pynput` hook by default (use Qt event filter inside app or opt-in setting with single dispatch path). |
| **PERF-001** | Startup / Music | `qml/main.qml:135`, `qml/music/MusicPlayerPanel.qml:85,1928` | `musicVisible` defaults to `true`, loading `MusicPlayerPanel` and firing `ytmusicapi` HTTP requests on every launch | `[STATIC]` Verified in `qml/main.qml:135,884` & `MusicPlayerPanel.qml:85`. | Extra startup memory/CPU, 2 active `Canvas`es, and unsolicited startup network I/O | **HIGH** | Default `musicVisible: false` (or persist last user choice) and defer `loadRecommendations()` until user opens Music panel. |
| **BUG-001** | Diagnostics | `DiagnosticsEngine.py:441,590,592,594` | Two latent `NameError` bugs: `HTMLParser` never imported (`:441`); `proc.stderr` used instead of `stderr` (`:590,592,594`) | `[MEASURED]` `"HTMLParser" in vars(DiagnosticsEngine)` is `False`. `[STATIC]` `returncode, _, stderr = res` at `:587` followed by `proc.stderr` at `:590`. | HTML and JS Node-engine diagnostics silently fail via broad `except Exception:` | **HIGH** | Import `from html.parser import HTMLParser` and replace `proc.stderr` with `stderr`; log unexpected errors rather than swallowing. |
| **PERF-002** | Music Player | `MusicPlayer.py:1098,1159-1178,1205,1276-1299` | `ffmpeg` `stderr=subprocess.PIPE` never drained; `_stop_stream()` doesn't kill `yt_proc` or `wait()`/close pipes; `_extract_stream_url()` lacks cancellation | `[STATIC]` Verified in `MusicPlayer.py:1098,1172,1205,1282-1287`. | Potential deadlock if `ffmpeg` writes >64 KB to stderr; orphaned `yt-dlp`/`ffmpeg` subprocesses & wasted bandwidth on rapid song switches | **HIGH** | Redirect `stderr=subprocess.DEVNULL` (or drain on thread), track and terminate process group / `wait()` + close pipes, and cancel in-flight extraction when `_stream_gen` changes. |
| **FRZ-005** | Diagnostics / Unity | `ExtensionManager.py:3882-3904`, `extensions/unity/check.py:138-145` | Diagnostics debounce is `0.25–0.40s` (comment says `1.2s`); spawns `dotnet restore`/`build` (15s/25s timeout); killing `check.py` leaves child `dotnet` processes alive | `[STATIC]` Verified lines `3900` (`0.25 if has_active_diags else 0.40`) and `check.py:138-145` (no Job Object / tree kill). | Heavy CPU/disk thrashing and UI lag while typing in Unity/C# projects | **HIGH** | Restore `>= 1.2s` debounce, kill subprocess trees (`taskkill /T /F` or Windows Job Object) on cancellation, and skip redundant `dotnet restore`. |
| **PERF-003** | Editor Startup | `qml/components/EditorArea.qml:4225,4109-4156,7777,7821,7900` | Eagerly instantiates duplicate `SettingsDialog` (`settingsTab`, 2,895 LOC), plus `QuickOpenPalette`, `FindReplaceBar`, `ColorPickerPopup`, `FunctionHoverTooltip`, `RenameSymbolDialog`, `AIQuickPromptPopup` | `[STATIC]` Verified in `EditorArea.qml`; `qml/main.qml` also loads `SettingsDialog` lazily. | Slower startup, larger QML object graph, redundant `SettingsDialog` bindings/connections | **MEDIUM** | Convert `settingsTab` and rarely open popups/dialogs to `Loader`s; share a single `SettingsDialog` pattern. |
| **PERF-004** | Editor Rendering | `qml/components/EditorArea.qml:876,1568,4578,5601` | Four separate debounce timers call `analyzeDocumentStructure()` over full document text on edits | `[STATIC]` Lines `861, 1363, 1577, 6108` invoke `analyzeDocumentStructure`. | Redundant full-document JS parses on UI thread during typing | **MEDIUM** | Run `analyzeDocumentStructure()` once per edit version and share cached result across gutter, folding, and scope guides. |
| **PERF-005** | Editor Scrolling | `qml/components/EditorArea.qml:1474,1499,3415,3510-3511` | `diagnosticsSquiggleCanvas` calls `positionToRectangle()` in `onPaint` on scroll; `gutterCanvas` calls `ctx.measureText()` per visible line and repaints on every `onPositionChanged` | `[STATIC]` Verified in `EditorArea.qml`. | Scroll jank and CPU spikes when moving mouse or scrolling files with diagnostics | **MEDIUM** | Cache monospace digit widths (recompute only on font/size change), skip repaint unless hovered line changed, and avoid `positionToRectangle()` inside hot paint loops. |
| **WB-003** | Whiteboard | `qml/components/WhiteboardView.qml:125,1082-1091,1535`, `EditorArea.qml:4170,4187,6354` | `serializeDrwx()` runs `JSON.stringify(..., null, 2)` on every stroke debounce & tab switch; `onTextChanged` calls Python `apply_rich_text_color` per keystroke; Clear pushes full undo snapshot; `eraseAt` leaves orphan connections & no undo | `[MEASURED]` `serializeDrwx()` = **`47.5 ms` / `1.78 MB`** at 681 strokes (20,451 pts). `[STATIC]` Lines 1082-1091 & 1535. | Periodic hitches after strokes, large JSON strings in `ListModel`, per-char Python round-trips | **MEDIUM** | Serialize compact JSON (no indent) lazily on save/tab switch, batch dirty flag instead of re-serializing on every stroke, fix `eraseAt` undo/connection cleanup, and skip per-keystroke Python call unless color changed. |
| **MEM-006** | LSP Daemon | `LSPDaemon.py:30,33,95,116,128` | `self.documents` never removes closed files (no `textDocument/didClose`); `index_workspace()` runs twice if `--workspace` is passed; duplicates `ProjectCompletionEngine` | `[STATIC]` Verified exact lines in `LSPDaemon.py`. | Growing subprocess RAM over session and double startup indexing work | **MEDIUM** | Handle `textDocument/didClose` to evict `self.documents[uri]`; guard duplicate `index_workspace()` call. |
| **PERF-006** | LSP Manager | `LanguageServerManager.py:213-216,383,427,527,574,733` | `profiler_timer` polls every `1.5s` unconditionally from startup; `threading.Timer` spawned per keystroke; `sync_requests` mutated across threads without lock; `ProcessProfilerDialog.qml:28` adds overlapping `1.0s` timer | `[STATIC]` Verified exact lines; `[MEASURED]` `OpenProcess` polling runs continuously even when dialog is closed (`StatusBar` displays pill). | Minor background CPU, thread churn while typing, and latent thread-safety race on `sync_requests` | **MEDIUM** | Guard `sync_requests` with a lock, reuse/debounce a single timer instead of spawning per keystroke, and unify polling (slow interval when dialog closed). |
| **PERF-007** | Theme Modal | `qml/components/LiquidThemeCard.qml:51-75` | 4 visible cards each run an infinite 60 FPS `NumberAnimation` driving `Canvas.Cooperative` repaints (~240 software repaints/s) + destroy leak | `[STATIC]` Verified lines 51-75. | High CPU spike and leaking `Canvas` textures whenever Theme modal is open/closed | **MEDIUM** | Lower animation tick rate (~20–30 FPS), animate only hovered/selected card, or replace with GPU shader / `QtQuick.Shapes`. |
| **PERF-008** | Music UI | `qml/music/MusicPlayerPanel.qml:118,527,1383,1518,1684` | Two `40 ms` (25 FPS) software `Canvas` repaint timers while playing; `freqCanvas` doesn't check `viewMode === "player"`; list `Image`s omit `sourceSize` | `[STATIC]` Verified exact lines. | Unnecessary CPU usage during playback and excess decoded image RAM for thumbnails | **MEDIUM** | Pause `freqCanvas` when not in player view; add `sourceSize: Qt.size(width * 2, height * 2)` on thumbnail `Image`s; replace background gradient `Canvas` with QML `Rectangle` gradients or shader. |
| **PERF-009** | Startup / Overlays | `qml/main.qml:910,979,1177,1197,1224` | Eagerly instantiates `TerminalPanel` (hidden), `SmartInstallDialog` (2,529 LOC), `FileLauncherOverlay` (full-screen `ShaderEffectSource` + `MultiEffect` blur), `TopMenuPopover`, `ParticleEmitterOverlay` | `[STATIC]` Verified in `qml/main.qml`. | Startup latency and GPU/FBO allocation for full-screen blur capture even while hidden | **MEDIUM** | Wrap hidden overlays/dialogs in `Loader { active: ... }`. |
| **PERF-010** | Smart Install UI | `qml/components/SmartInstallDialog.qml` (progress handler, `logTextArea`, `BusyIndicator`) | `installLogs += msg + "\n"` causes `O(N²)` string copies + `TextEdit` full re-layout per line; `BusyIndicator` doesn't check `visible && !isBackgrounded` | `[STATIC]` Verified in `SmartInstallDialog.qml` (`onSmartInstallProgress`, `isDownloading` regex slice, `BusyIndicator`). | UI lag during verbose package installs; wasted animations while minimized to background | **MEDIUM** | Cap log buffer (e.g., ring buffer / last N lines) using `ListView` model instead of monolithic `TextEdit`; gate animations on `visible && !isBackgrounded`. |
| **FRZ-006** | File / OS I/O | `main.py:1372,1430,1678,1892`, `SettingsBackend.py:304-311,542,604` | Synchronous UI-thread `open_file` (up to 5 MB), `save_file`, `reveal_in_explorer` (`subprocess.run`), `set_clipboard_text` (`time.sleep(0.01)`), `get_recent_projects` (`os.path.exists`), `get_available_themes`/`get_theme_data` | `[STATIC]` Verified exact lines. | Micro-stutters on normal disks; multi-second freezes on offline network paths / slow AV scanners | **MEDIUM** | Move file I/O, `os.path.exists` probes, and `reveal_in_explorer` (`Popen`) off the UI thread; remove `time.sleep(0.01)`. |
| **FRZ-007** | Quick Open | `qml/components/QuickOpenPalette.qml` | Un-debounced `backend.get_workspace_files()` on every keystroke; `onSelectedIndexChanged` fires `previewRequested` on every arrow press | `[STATIC]` Verified in `QuickOpenPalette.qml`. | UI stutter when typing fast or holding arrow keys in large workspaces | **MEDIUM** | Add 80–120 ms debounce for search query and preview trigger. |
| **FRZ-008** | Tool Resolution | `ToolResolver.py:18,133,327,483,621-879`, `qml/main.qml:1539` | `locate_executable()` runs synchronously on UI thread; cold miss refreshes registry `PATH` and globs across VS/LLVM/Python/msys64; `_TOOL_CACHE_TTL = 10.0s`; `pip show` (5s) / `dotnet tool list` (8s) | `[STATIC]` Verified lines (`[MEASURED]` `4.3–5.0 ms` warm-miss local test; cold/registry/subprocess paths untested). | Brief-to-multi-second hitch when clicking Run on a missing tool | **MEDIUM** | Run `locate_executable()` asynchronously before launching `SmartInstallDialog`; raise cache TTL and invalidate explicitly post-install. |
| **MEM-007** | Terminal | `qml/components/TerminalPanel.qml:493,604,647,852,956-968`, `TerminalBackend.py:379-383` | `ListView` delegates are full `TextEdit`s; `outputTextEdit` binds monolithic `outputBuffer`; `close_session(0)` leaves key `0` in `self.sessions` and desyncs split pane mapping | `[STATIC]` Verified exact lines. | High memory per terminal line, full re-layout on log appends, broken session cleanup on split close | **MEDIUM** | Use lightweight `Text` delegates (select via drag/copy action), append chunks incrementally or cap buffer lines, and fix `close_session` mapping. |
| **MEM-008** | Smart Engine / Misc | `smart_engine/engine.py:26,126`, `MusicPlayer.py:145`, `ExtensionManager.py:897,921-935` | Unbounded dicts/sets: `SmartEngine._sessions`, `MusicPlayer._similar_history`, `ExtensionManager._recent_failure_fingerprints` / `_active_run_ids` / `_attempted_fix_commands` | `[STATIC]` Verified exact lines. | Slow monotonic heap growth across long sessions with heavy Smart Install / music usage | **LOW** | Add bounded max-size eviction (e.g., LRU / `deque(maxlen=...)`). |
| **PERF-011** | Explorer Panel | `qml/components/ExplorerPanel.qml:312-319,1641,1692,1942-1943` | `Repeater` creates `level` `Rectangle`s per visible tree row; `get_custom_file_icons()` copied per row; `while (backend.file_exists(...))` sync loop | `[STATIC]` Verified exact lines. | Extra item count and IPC overhead in deeply nested trees | **LOW** | Cache custom icon map in JS once per `iconThemeChanged`; replace per-row indent `Repeater` with a single custom strip or bounded width; add backend helper for unique filename. |
| **PERF-012** | Highlighting | `HighlighterEngine.py:173,305,328` | `update_dynamic_symbols()` clears entire `formatted_blocks` set; `update_visible_range()` does not drop stale queued blocks | `[MEASURED]` Initial 3,002-line rehighlight = `36.91 ms`, init = `63.20 ms`. `[STATIC]` Line 328. | Unnecessary re-highlighting bursts after completion/symbol updates | **LOW** | Only rehighlight visible viewport blocks referencing changed symbols; prune out-of-range queued blocks. |
| **PERF-013** | AI Chat UI | `qml/ai/AIWorkspace.qml`, `qml/ai/ChatMessageItem.qml:175,186,336,356` | Unbounded `chatHistoryModel`; string concat + `positionViewAtEnd()` per 60 ms flush; nested `Repeater` + `Flickable` + `TextEdit` per message segment | `[STATIC]` Verified exact lines. | Gradual UI sluggishness on very long AI conversations | **LOW** | Cap or virtualize very long chat history; only auto-scroll when user is already at bottom. |
| **PERF-014** | Extensions UI | `ExtensionsSidebarPanel.qml`, `ExtensionsDialog.qml`, `DynamicComponentRenderer.qml` | `ExtensionsSidebarPanel` fires `search_open_vsx("")` on mount & omits `sourceSize` on avatar `Image`; `ExtensionsDialog` filters synchronously per keystroke; `DynamicComponentRenderer` loads recursively via `Loader` | `[STATIC]` Verified in files. | Minor extra network/decode cost and UI jank while typing in Extensions dialog | **LOW** | Add `sourceSize`, debounce filter in `ExtensionsDialog`, defer Open VSX fetch until sidebar tab shown, and use `Component` recursion or direct instantiation in `DynamicComponentRenderer`. |
| **BUG-002** | Shortcuts / Polish | `qml/main.qml:365,415,476,1243`, `Theme.qml:77,100-126`, `WhiteboardView.qml:314`, `MusicPlayer.py:99,208` | Duplicate shortcut bindings (`Ctrl+Shift+M`, `Ctrl+0`, `Ctrl+Shift+Z`); duplicate `@Property coverUrl`; 27 `onShortcut*Changed` calls restart `autoSaveTimer` on init | `[STATIC]` Verified exact lines. | Broken/ambiguous shortcuts, redundant startup timer restarts, duplicate property shadow | **LOW** | Resolve shortcut conflicts, remove duplicate `coverUrl` property, and guard `autoSaveTimer.restart()` with `_initialized`. |
| **BUG-003** | Cleanup / Repo Hygiene | `main.qml` (root), `pyproject.toml`, `requirements.txt`, `SettingsBackend.py:153,162,182,187,204`, `ProcessProfilerDialog.qml`, `ExtensionManager.py:4374` | Unused root `main.qml` (1,178 LOC) still listed in `pyproject.toml`; unpinned `PySide6` in `requirements.txt`; repeated `copy.deepcopy(self.settings)`; profiler hides Chromium/child processes; `get_theme_color()` hardcoded; `output.exe` & `test_data/` in root | `[STATIC]` Verified (`main.py:2975` loads `qml/main.qml`; `pyproject.toml` lists `"main.qml"`). | Confusion, Qt version drift (6.12 vs target 6.8), wasted maintenance, minor CPU overhead, inaccurate RAM reporting | **LOW** | Update `pyproject.toml` & pin `PySide6` version if targeting 6.8; archive/remove unused root `main.qml` (only if approved); include child process tree in profiler; use shallow snapshots where safe. |
| **BUG-004** | Smart Install | `SmartInstallEngine.py:1-23,741,765,1617,2718,4265,4271,5532` | **Missing imports after extraction**: 11 symbols (`shlex`, `SmartSafetyGuard`, `SmartEngine`, `RecoverySession`, `build_smart_prompt`, `parse_smart_response`, `locate_executable`, `refresh_system_path`, `resolve_dotnet_global_tool`, `resolve_python_tool`, `DGX_MARKETPLACE_EXTENSIONS`) are absent from `SmartInstallEngine` globals | `[MEASURED]` Direct runtime check printed `False` for all 11 symbols; `ExtensionManager.validate_command_safety('echo hi', 'test')` raised `NameError: name 'SmartSafetyGuard' is not defined`. | Breaks Smart Install command validation, resolution, recovery sessions, and tool lookup paths | **CRITICAL** | Add explicit imports in `SmartInstallEngine.py` (using lazy import only where needed to avoid circular import with `ExtensionManager` for `DGX_MARKETPLACE_EXTENSIONS`). |
| **SIE-001** | Smart Install / Threading | `SmartInstallEngine.py:4225,4427,4931,5185` | Background worker threads (`_worker`, `_fix_worker`) call `self.reload_extensions()` and mutate `_extensions`, `_custom_paths`, `os.environ["PATH"]`, `_attempted_fix_commands`, `_installing_tools` off the Qt main thread without locks; `execute_smart_install_fix` never adds/checks `_installing_tools` | `[STATIC]` Verified lines 4225/4427 & 4931/5185 (no `QMetaObject.invokeMethod`/signal marshal to GUI thread). | Cross-thread race conditions, duplicate extension hooks/listeners, crashes during post-install reload, concurrent duplicate fix runs | **HIGH** | Marshal `reload_extensions()` to the main Qt thread via queued signal/slot; protect shared state with locks; guard `execute_smart_install_fix` with `_installing_tools`. |
| **SIE-002** | Smart Install / Cancellation | `SmartInstallEngine.py:219,263,4413,5169,6540-6550,7247` | `cancel_recovery_session()` (`:7247`) only sets status text and never kills running subprocesses; `is_installer_in_progress()` polls `tasklist` every 1s (up to 60 subprocesses); `_recent_failure_fingerprints` (`:6540-6550`) is a dead no-op (`if ...: pass`) and unbounded; touches private `shutil._which_cache` (`:4413,5169`) | `[STATIC]` Verified exact lines in full 7,276-line read of `SmartInstallEngine.py`. | Orphaned installer processes after cancel, unnecessary subprocess spawning during lock wait, unbounded dead dict | **MEDIUM** | Track active subprocess per session and terminate process tree on cancel; bound/fix fingerprint deduplication with TTL pruning; avoid private `shutil._which_cache`. |
| **SIE-003** | Smart Install / UI Freeze | `SmartInstallEngine.py:1808-1811,5529-5534` | `create_smart_install_context()` (UI `@Slot`) synchronously calls `locate_executable(pm)` for 9 package managers; `locate_executable` slot (`:5529`) calls `refresh_system_path()` on every miss, clearing ALL `ToolResolver` caches | `[STATIC]` Verified lines 1808-1811 & 5529-5534. | Noticeable UI hitch on Smart Install open; repeated cache thrashing on Windows for missing Unix tools (`brew`/`apt`) | **MEDIUM** | Probe available package managers asynchronously inside worker thread; only call `refresh_system_path()` explicitly after install/user request. |
| **WB-004** | Whiteboard / Close Cleanup | `qml/components/EditorArea.qml:6525-6635` | `closeTab()` calls `cleanup_closed_tab` and `codeMinimap.evictTab`, **but never calls `whiteboardCanvasTab.resetBlank()`** when closing a whiteboard tab | `[STATIC]` Verified lines 6525-6635 (no `resetBlank` call anywhere in `closeTab`). | Closed whiteboard's `freehandPaths`, `nodes`, `connections`, and up to 25 `undoStack` snapshots stay retained in memory until another whiteboard opens | **MEDIUM** | Reset `whiteboardCanvasTab` (and unload its `Loader` once `WB-002` is implemented) when the last whiteboard tab closes. |
| **SHUT-001** | Shutdown / Music Subprocesses | `MusicPlayer.py:472,984,1005,1033,1159,1276-1299,1316-1325` | `MusicPlayer.shutdown()` joins `_stream_thread` for only `1.0s` and `_stop_stream()` does not track/kill in-flight `yt_dlp` `subprocess.run` extractions or local `yt_proc` (`:1159`); `play_song` `stateChanged` closure is never disconnected; `_fetch_song_metadata`/search threads untracked | `[STATIC]` Verified lines 472, 984, 1005, 1033, 1159, 1276-1325. | Orphaned `yt-dlp`/`ffmpeg` processes can outlive app shutdown and track switches | **HIGH** | Track active `Popen` objects (both `yt_proc` and `ffmpeg` and `yt_dlp` via `Popen` + poll), terminate process trees on `_stop_stream()`/`shutdown()`, and disconnect `stateChanged` before `deleteLater()`. |
| **SHUT-002** | Shutdown / Diagnostics & Extensions | `ExtensionManager.py:3628-3665,3792` | `shutdown_all()` only calls `proc.kill()` on `_active_diag_proc` (leaves child `dotnet build`/`tsc` alive); `run_subprocess()` (`:3792`) discards `proc` handle, returns `None`, and never terminates spawned extension subprocesses on exit | `[STATIC]` Verified lines 3628-3665 & 3792. | Orphaned child build/extension processes after closing Pod Studio | **MEDIUM** | Reuse Windows Job Object / `taskkill /T /F` helper (matching `TerminalBackend.py`) for `_active_diag_proc` and track extension subprocesses in `ExtensionManager.shutdown_all()`. |
| **SHUT-003** | Shutdown / LSP Cleanup | `main.py:1133-1156,3168`, `LanguageServerManager.py:124,694-706` | `stop_lsp_server()` sets `reader_thread.running = False` instead of calling `reader_thread.stop()` (which closes `stdout` to unblock `readline()`), and skips `proc.wait()`/pipe closes; `SubprocessLSPReader.stop()` never closes `stdout`; `_stop_server_instance` doesn't close stdio pipes; `main.py:3168` calls `executor.shutdown(wait=False)` without `cancel_futures=True` | `[STATIC]` Verified exact lines in `main.py` & `LanguageServerManager.py`. | Delayed shutdown (`wait(200)`/`wait(300)` stalls), unclosed pipe handles, queued executor tasks running during exit | **MEDIUM** | Call `reader_thread.stop()`, close `stdin/stdout/stderr` before `wait()`, add `stdout.close()` to `SubprocessLSPReader.stop()`, and pass `cancel_futures=True`. |
| **SHUT-004** | Formatter Subprocess Cleanup | `FormatterManager.py:155-177` | Python formatter `subprocess.Popen` + `communicate(timeout=6)` lacks `except subprocess.TimeoutExpired: proc.kill(); proc.communicate()` (unlike line 671) | `[STATIC]` Verified lines 155-177 vs 671. | Hung `autopep8`/`black`/`ruff` process leaks as an orphan on timeout | **LOW** | Add `TimeoutExpired` handler calling `proc.kill()` + `proc.communicate()` (matching `:671`). |
| **MEM-009** | Qt 6.8 Target Environment Gap | Machine runtime / `requirements.txt` / `pyproject.toml` | Target environment is Qt 6.8, **but Qt 6.8 is NOT installed here** (only Python 3.15.2 + PySide6/Qt **6.12.0**; `C:\Program Files\Qt\6.10.1` C++ SDK; broken `.qtcreator\Python_3_14_3venv`) | `[MEASURED]` Verified via `py -0p`, `Get-ChildItem "C:\Program Files\Qt"`, `requirements.txt` (unpinned `PySide6`). | `Canvas`/`QQuickPaintedItem` resize leak severity on **Qt 6.8 specifically** cannot be confirmed here without a Qt 6.8 venv; fixes must avoid raster resizing on **both** 6.8 and 6.12 | **HIGH** | Provision a Qt 6.8 (`PySide6==6.8.*`) test venv to re-run the isolated `Canvas`/`WhiteboardView` leak matrix prior to final release sign-off. |

---

## E. Memory Investigation

### 1. Real Pod Studio Startup & 65s Idle Process Tree (`[MEASURED]`)

Command: `main.py` launched under Python 3.15.2 / PySide6 6.12.0 (auto-restored `C:\Users\Dgx\Genocide` workspace with 7 open tabs):

| Elapsed | Process Count | `python.exe` WS / PRIV / VMS | `QtWebEngineProcess` #1 WS / PRIV | `QtWebEngineProcess` #2 WS / PRIV | **Total WS / PRIV** | Threads / Handles (main) |
|---|---|---|---|---|---|---|
| `t = 4.1s` | 3 | `466.1 / 445.4 / 6,927.0 MB` | `60.0 / 15.9 MB` (`3.35 TB` VMS) | `58.0 / 15.8 MB` (`3.35 TB` VMS) | **`584.1 / 477.1 MB`** | `137 / 1,889` |
| `t = 6.5s` | 3 | `483.2 / 461.3 / 6,943.6 MB` | `60.2 / 15.9 MB` | `58.0 / 15.8 MB` | **`601.5 / 493.0 MB`** | `134 / 1,883` |
| `t = 10.5s` | 3 | `612.8 / 590.5 / 7,061.8 MB` | `60.2 / 15.9 MB` | `58.0 / 15.8 MB` | **`731.0 / 622.2 MB`** | `134 / 1,880` |
| `t = 15.5s` | 3 | `714.9 / 690.5 / 7,184.5 MB` | `60.2 / 15.9 MB` | `58.0 / 15.8 MB` | **`833.1 / 722.2 MB`** | `134 / 1,881` |
| `t = 25.5s` | 3 | `715.2 / 690.8 / 7,188.5 MB` | `60.2 / 15.9 MB` | `58.0 / 15.8 MB` | **`833.5 / 722.5 MB`** | `134 / 1,883` |
| `t = 45.5s` | 3 | `713.3 / 691.1 / 7,165.5 MB` | `60.2 / 15.9 MB` | `58.0 / 15.8 MB` | **`831.5 / 722.8 MB`** | `126 / 1,842` |
| `t = 65.5s` | 3 | `712.3 / 690.7 / 7,156.9 MB` | `58.9 / 15.9 MB` | `57.3 / 15.8 MB` | **`828.5 / 722.4 MB`** | `123 / 1,838` |

*(No `LSPDaemon` subprocess was active at idle during this 65s window.)*

### 2. Built-in Whiteboard Memory Profile (`[MEASURED]`)

Standalone harness loading exact `qml/components/WhiteboardView.qml` + `qml/Theme.qml` (`devicePixelRatio = 1.0`):

| Step | Workload | WS (MB) | Private (MB) | Peak WS (MB) | Python Heap (`tracemalloc`) | Duration / Notes |
|---|---|---|---|---|---|---|
| 0 | Baseline (`QQmlApplicationEngine` + `Theme`) | `67.3` | `49.0` | `67.3` | `4.19 MB` | — |
| 1 | 1× empty `WhiteboardView` (`1280×800`) | `140.6` | `157.7` | `140.6` | `4.23 MB` | **`+73.3 WS / +108.7 PRIV`** |
| 1b | After 2s idle | `140.6` | `157.7` | `140.6` | `4.23 MB` | Stable |
| 2 | 2× `WhiteboardView` (2nd hidden, mirrors `EditorArea.qml`) | `153.2` | `170.2` | `153.2` | `4.23 MB` | **`+12.5 WS / +12.5 PRIV`** |
| 2b | After unloading 2nd WB | `153.2` | `170.2` | `153.2` | `4.23 MB` | **`0.0 MB` reclaimed** |
| 3 | 1 continuous stroke (2,000 moves, `paths=1, pts=2001`) | `158.2` | `183.7` | `161.9` | `4.25 MB` | `1,256.6 ms`, `+13.5 PRIV` |
| 4 | +150 separate strokes (`paths=151, pts=5001, undo=25`) | `163.0` | `192.4` | `170.8` | `4.25 MB` | `3,027.4 ms`, `+8.7 PRIV` |
| 4b | `serializeDrwx()` × 10 | `165.9` | `195.3` | `172.1` | `4.25 MB` | `9.59 ms` avg, `330.5 KB` |
| 5 | 200 zoom + 200 pan moves | `167.8` | `196.7` | `175.6` | `4.29 MB` | `2,336.9 ms` |
| 6 | Resize window `1280×800` → `1920×1080` | `202.6` | `265.3` | `202.6` | `4.29 MB` | **`+34.8 WS / +68.6 PRIV`** |
| 6b | 30 strokes @ `1920×1080` (per-move pump) | `210.8` | `305.3` | `226.3` | `4.29 MB` | **`+40.0 PRIV` spike** |
| 6c | +500 strokes × 30 pts (`paths=681, pts=20451`) | `212.8` | `274.6` | `228.4` | `4.29 MB` | `2,502.8 ms`; `serializeDrwx()` = `47.5 ms` (`1,784.4 KB`) |
| 7 | +30 nodes + 29 connections | `218.6` | `279.1` | `232.2` | `4.29 MB` | `97.2 ms` |
| 8 | 25× undo + 25× redo | `218.6` | `279.1` | `232.2` | `4.29 MB` | `0.4 ms` *(note: redo not implemented in WB)* |
| 9 | Clear board + `gc()` | `202.9` | `263.4` | `232.2` | `4.29 MB` | Only `-15.7 MB` freed |
| 10.1–10.5 | Close & reopen × 5 (`1280×800`, 25 strokes each) | `218.4 → 230.9 → 243.0 → 255.3 → 267.2` | `300.3 → 312.6 → 324.7 → 285.9 → 297.6` | `275.1` | `4.29 MB` | **`+12.2 MB WS` permanent leak per cycle** |
| 11 | After final close + `gc()` | `247.8` | `278.1` | `275.1` | `4.29 MB` | **`+180.5 WS / +229.1 PRIV` above baseline** |

### 3. Qt 6.12.0 `Canvas` / Backing-Texture Leak Isolation Matrix (`[MEASURED]`)

**Create/Destroy Test** (1× `1280×800` `Canvas`, 6 cycles, delta after warm-up cycle 1):

| Configuration | ΔWS / Cycle | ΔPrivate / Cycle | Expected `1280×800×4` | Verdict |
|---|---|---|---|---|
| `Canvas.Image` + `Canvas.Threaded` | `+0.88, +0.23, 0.0, +0.13, +0.04 MB` | `+0.82, +0.14, 0.0, +0.12, +0.04 MB` | `3.906 MB` | No destroy leak |
| `Canvas.Image` + `Canvas.Cooperative` *(default)* | **`+4.29, +3.96, +3.91, +4.04, +3.94 MB`** | **`+4.33, +3.95, +3.92, +3.92, -0.4 MB`** | `3.906 MB` | **CONFIRMED 100% buffer leak** |
| `Canvas.Image` + `Canvas.Immediate` | **`+3.95, +3.95, +4.00, +3.91, +3.92 MB`** | **`+7.99, +3.92, +3.94, +3.92, +3.92 MB`** | `3.906 MB` | **CONFIRMED 100% buffer leak** |

**Resize Test** (3× items, 20 resizes between `1000×700` and `1600×1080`, settled after `600–800 ms`):

| Test Case | RHI Backend | Settled ΔWS | Settled ΔPrivate | Verdict |
|---|---|---|---|---|
| `Canvas` (defaults omitted) | default (D3D11) | **`+150.2 MB`** | **`+319.8 MB`** | **CONFIRMED severe leak** |
| `Canvas.Image` + `Cooperative` | default (D3D11) | **`+120.7 MB`** | **`+161.1 MB`** | **CONFIRMED severe leak** |
| `Canvas.Image` + `Immediate` | default (D3D11) | **`+24.8 MB`** | **`+147.6 MB`** | **CONFIRMED severe leak** |
| `Canvas.Image` + `Threaded` | default (D3D11) | **`+72.0 MB`** | **`+131.0 MB`** | **CONFIRMED severe leak** |
| `Canvas.FramebufferObject` + `Threaded` | default (D3D11) | **`+56.7 MB`** | **`+267.0 MB`** | **CONFIRMED severe leak** |
| `Canvas.FramebufferObject` + `Cooperative` | default (D3D11) | **`+128.3 MB`** | **`+207.7 MB`** | **CONFIRMED severe leak** |
| `Canvas` (fixed window, resize items inside) | default (D3D11) | **`+159.6 MB`** | **`+353.5 MB`** | **CONFIRMED item-level leak** |
| `Canvas` (fixed `canvasSize: 1920×1080`, `tileSize: 512×512`) | default (D3D11) | **`+161.2 MB`** | **`+340.2 MB`** | **CONFIRMED leak** |
| `Canvas` (defaults omitted) | `opengl` | **`+57.0 MB`** | **`+469.5 MB`** | **CONFIRMED leak** |
| `Canvas` (defaults omitted) | `software` | **`+181.9 MB`** | **`+330.4 MB`** | **CONFIRMED CPU-side leak** |
| `QQuickPaintedItem` × 3 | default (D3D11) | **`+190.4 MB`** | **`+329.4 MB`** | **CONFIRMED Qt 6.12 texture-path leak** |
| **Control: Bare `Rectangle`** | default (D3D11) | **`+0.7 MB`** | `+52.5 MB` | No WS leak (swap chain only) |
| **Control: `QtQuick.Shapes` × 2** | default (D3D11) | **`+1.1 MB`** | `+52.7 MB` | **No WS leak — safe alternative** |

*(Static long-path repaint test at fixed `1920×1080` up to 400 strokes × 50 pts × 10 repaints showed **`+0.0 MB WS`** growth, proving painting alone does not leak — **resizing and create/destroy do!**)*

### 4. Leak Classification Summary
- **Confirmed Leaks (`[MEASURED]`)**:
  1. `Canvas` (`Cooperative`/`Immediate`) create/destroy native buffer leak (`WB-001`, `MEM-001`, `PERF-007`).
  2. `Canvas` (all modes) & `QQuickPaintedItem` resize backing-texture leak in Qt 6.12.0 (`WB-001`).
  3. `MusicPlayer` `QAudioSink` C++ child object leak (`MEM-003`).
  4. `ProjectCompletionEngine` retaining previous workspaces' symbols indefinitely (`MEM-004`).
- **Confirmed Unbounded Retention / Caches (`[STATIC]`)**: `LSPDaemon.documents` (`MEM-006`), `SmartEngine._sessions` (`MEM-008`), `MusicPlayer._similar_history` (`MEM-008`), `ExtensionManager` diagnostic/fix tracking dicts (`MEM-008`), `AIWorkspace.chatHistoryModel` (`PERF-013`).
- **Legitimate / Bounded Caches**: `CodeMinimap.tabCache` (LRU, 20 tabs), `ToolResolver` cache (`TTL=10s`, max 256 keys), `WhiteboardView.undoStack` (capped at 25 snapshots), `BackingDocument` (released in `cleanup_closed_tab()`).
- **Native / GPU / Chromium Memory**: Two eager `QtWebEngineProcess.exe` processes (`118 MB WS` + `~6.7 TB` VMS combined). Note `rhi=software` still leaked `+181.9 MB WS / +330.4 MB PRIV`, proving host-RAM leak (not solely GPU VRAM). Separate dedicated GPU VRAM counters could not be captured (see Section I).

---

## F. Freeze Investigation (User-Reported ~2–3 Random Freezes)

Because no single interactive session reproduced a full multi-second lockup under automated startup, we **distinguish measured stalls from verified blocking code paths**:

1. **Measured Stalls (`[MEASURED]`)**:
   - `ExtensionManager.get_installed_extensions()`: **`281.97 ms`** synchronous call.
   - `ExtensionManager.__init__()`: **`141.30 ms`** synchronous startup work.
   - `ProjectCompletionEngine.get_completions(file_a.py, target='self', prefix='f')`: **`63.52 ms`/call** holding `self.lock`.
   - `WhiteboardView` `serializeDrwx()` at 681 strokes: **`47.5 ms`** on UI thread; 1 continuous 2,000-point stroke took **`1,256.6 ms`** to pump/render.
   - `MultiLanguageHighlighter` full rehighlight of 3,002 lines: **`36.91 ms`** (+ `63.20 ms` init).
2. **High-Probability Verified Freeze Causes (`[STATIC]`, not yet triggered interactively)**:
   - **Up to 15s freeze**: `AIBackend.clear_chat()` → `CustomApi.reset()` calling `done_event.wait(timeout=15.0)` on UI thread (`FRZ-002`).
   - **Periodic hitching / hard page faults**: `main.py` calling `SetProcessWorkingSetSize(-1, -1)` every 60 s and on every tab close (`FRZ-001`).
   - **Disk/OS/subprocess stalls on UI thread**: `reveal_in_explorer()` (`subprocess.run`), `open_file`/`save_file`, `get_recent_projects()` (`os.path.exists` on offline drives), `QuickOpenPalette` un-debounced `get_workspace_files()`, `ToolResolver.locate_executable()` cold registry/glob/`pip show`/`dotnet tool list` miss (`FRZ-006`, `FRZ-007`, `FRZ-008`).
   - **GIL / OS mouse-hook stutter**: `pynput` `WH_MOUSE_LL` hook active at startup via `user.volume_controls` (`FRZ-004`).
   - **Background CPU saturation**: `extensions/unity/check.py` launching un-killed `dotnet build` trees after only `0.25–0.40s` typing pause (`FRZ-005`).
   - **Deadlock risk**: `MusicPlayer.py` `ffmpeg` `stderr=subprocess.PIPE` never drained (`PERF-002`).
3. **Recommended Additional Evidence (if random freezes persist post-Phase 2)**: Attach `faulthandler.dump_traceback_later(1.0, repeat=True)` triggered by a Qt main-thread watchdog `QTimer` (100 ms interval flagging >250 ms gaps) during a normal 15-minute user coding session.

---

## G. Small Optimizations

- `SettingsBackend.py:153,162,182,187,204`: replace repeated `copy.deepcopy(self.settings)` with lightweight dict/shallow snapshot copies where nested mutation does not occur.
- `qml/Theme.qml:100-126`: gate 27 `onShortcut*Changed: autoSaveTimer.restart()` handlers behind an `_initialized` flag so startup doesn't churn the timer 27 times.
- `qml/components/EditorArea.qml:1474`: cache monospace line-number character width once per font/size change instead of calling `ctx.measureText()` for every line every frame.
- `qml/components/EditorArea.qml:1499`: only repaint `gutterCanvas` on mouse move when the hovered line index changes.
- `qml/components/StatusBar.qml:162`: replace small `Canvas` indicator with a simple `Rectangle`/`Shape` if feasible.
- `qml/components/LayoutToggleButton.qml:17`: replace `16×13` `Canvas.Image` with `Rectangle` geometry.
- `qml/components/VolumeKnob.qml:24` & `ColorPickerPopup.qml:156,221`: small `Canvas` items — low leak per item, but worth switching to `QtQuick.Shapes` / QML `Gradient` rectangles during the `Canvas` cleanup.
- `qml/components/SmartInstallDialog.qml`: guard `BusyIndicator.running` with `root.visible && !root.isBackgrounded` and avoid regex-slicing `installLogs.slice(-300)` in bindings.
- `qml/music/VinylRecord.qml:143`: add `root.visible` guard to `NumberAnimation.running`.
- `qml/components/ExplorerPanel.qml:312-319`: avoid creating `level` individual `Rectangle`s per tree row for indent guides.
- `qml/components/QuickOpenPalette.qml`: debounce `onTextChanged` and arrow-key live preview.
- `qml/components/DynamicComponentRenderer.qml`: cache `component` references instead of recursive file-based `Loader { source: "DynamicComponentRenderer.qml" }`.
- `main.py:1901`: remove `time.sleep(0.01)` on the UI thread in `set_clipboard_text()`.
- `ExtensionManager.py:4374`: remove hardcoded Obsidian fallback colors in `get_theme_color()`.
- Repository cleanup (optional, post-approval): unreferenced root `main.qml` (1,178 LOC), `output.exe`, `test_data/`.

---

## H. Recommended Implementation Order (Phase 2 — Do Not Start Until Approved)

| Priority | IDs | Rationale (Severity × Impact × Risk × ROI × Complexity) |
|---|---|---|
| **1** | **WB-002, MEM-002, PERF-009** | Very low risk, high immediate win: lazy-load `WhiteboardView` ×2, `WebPreviewView` ×2, `TerminalPanel`, `FileLauncherOverlay`, `SettingsDialog` tab (`EditorArea.qml`). Immediately cuts ~240+ MB startup RAM & 2 Chromium processes. |
| **2** | **WB-001, WB-003** | #1 user-reported issue (~4 GB RAM). Replace `WhiteboardView`'s resizing `Canvas`es with `QtQuick.Shapes` / vector scene-graph nodes; optimize `serializeDrwx()` & `eraseAt`. |
| **3** | **FRZ-001** | Trivial, zero-risk fix: remove `SetProcessWorkingSetSize(-1, -1)` calls (`main.py:835,851`). |
| **4** | **MEM-003, PERF-002** | Confirmed native `QAudioSink` leak + `ffmpeg` stderr deadlock & orphan `yt-dlp` processes in `MusicPlayer.py`. Small, isolated fixes. |
| **5** | **FRZ-002** | Trivial isolation fix: move `ChatGPTClient.reset()` off UI thread (`AIBackend.py`). Eliminates up to 15s AI Clear Chat freeze. |
| **6** | **BUG-001** | Trivial bug fixes: import `HTMLParser` and fix `proc.stderr` → `stderr` in `DiagnosticsEngine.py`. |
| **7** | **MEM-001** | Replace `VectorIcon.qml` `Canvas.Image + Cooperative` (173 call sites) with cached SVG/Shape/font icons to stop delegate-recycle leaks & reduce startup cost. |
| **8** | **FRZ-003, MEM-004, MEM-006** | Fix `ProjectCompletionEngine` lock contention (`63.5 ms`), workspace-switch leak, and `LSPDaemon.documents` `didClose` eviction. |
| **9** | **FRZ-004, FRZ-005, MEM-005** | Gate/disable `pynput` global mouse hook, restore Unity diagnostics `1.2s` debounce + process-tree kill, cache `get_installed_extensions()` & remove double `extension.json` read. |
| **10** | **PERF-001, PERF-008, PERF-007** | Default `musicVisible: false`, pause hidden `freqCanvas`, add `sourceSize` on thumbnails, throttle/replace `LiquidThemeCard` 60 FPS `Canvas`. |
| **11** | **FRZ-006, FRZ-007, FRZ-008** | Offload sync disk/process/tool-lookup calls off UI thread; debounce `QuickOpenPalette`. |
| **12** | **PERF-003..006, PERF-010..014, MEM-007..008, BUG-002..003** | Deduplicate `analyzeDocumentStructure()`, fix `TerminalPanel` delegates & `close_session(0)`, cap logs/histories, fix duplicate shortcuts, apply Section G micro-optimizations. |

---

## I. Testing Limitations

1. **Qt / Python Version Mismatch**: Prompt describes Qt 6.8; the installed working runtime is **PySide6 / Qt 6.12.0** on **Python 3.15.2**. `.qtcreator/Python_3_14_3venv` is broken on this machine (`pyvenv.cfg` points to `C:\Users\amazi\AppData\Local\Python\pythoncore-3.14-64`). The `Canvas` / `QQuickPaintedItem` resize leak **must also be re-verified on Qt 6.8** if releases target Qt 6.8.
2. **Missing Optional Profilers**: `psutil`, `objgraph`, `pyinstrument`, `line_profiler`, `memory_profiler`, and QML Profiler CLI were not installed; measurements used Win32 `GetProcessMemoryInfo` (`PROCESS_MEMORY_COUNTERS_EX`), `Get-CimInstance Win32_Process`, `tracemalloc`, and `cProfile`.
3. **GPU VRAM Counters**: Dedicated GPU VRAM per process was not separately instrumented; however, reproducing the resize leak under `QSG_RHI_BACKEND=software` confirmed a substantial host-RAM (CPU) leak.
4. **Interactive Workflows Not Fully Automated**:
   - Real multi-minute human Whiteboard drawing + window-edge dragging inside full `main.py`.
   - Authenticated ChatGPT Playwright session (`CustomApi.py` login/streaming/reset timing) — browser launch & reset verified statically only.
   - Live YouTube audio streaming playback (`MusicPlayer.py` `yt-dlp`/`ffmpeg` soak test).
   - Multi-hour soak test & rapid workspace switching on a real Unity project (e.g., `Library/PackageCache` size & `dotnet build` CPU spikes).
   - Live `LSPDaemon` memory growth under hundreds of file opens/edits.
   - Cold `ToolResolver` registry/subprocess miss timing (local test returned in `4.3–5.0 ms` without triggering `pip show` / `dotnet tool list`).
5. **Startup Profile Context**: `main.py` automatically restored a previous user session (`C:\Users\Dgx\Genocide`, 7 tabs), so pure blank-workspace startup RAM was not measured separately (though `t = 4.1s` captures pre-restore baseline at `584.1 MB WS`).
6. **`SmartInstallEngine.py` Coverage (Updated in Final Verification Pass)**: Now **fully read (all 7,276 lines)**. Newly uncovered findings are documented in `BUG-004` and `SIE-001`–`SIE-003` and Section K below.
7. **Qt 6.8 Runtime Verification (Updated in Final Verification Pass)**: Verified via `py -0p` and `C:\Program Files\Qt` that **only Python 3.15.2 + PySide6 6.12.0** and Qt C++ SDK `6.10.1` exist on this machine. No Qt 6.8 runtime is available locally to re-run the `Canvas` / `QQuickPaintedItem` leak benchmarks.

---

## J. Final Audit Verdict

**VERDICT: NOT READY FOR PRODUCTION RELEASE.**

Pod Studio already demonstrates strong product engineering across its feature set and several thoughtful performance guards (virtualized `BackingDocument`, `CodeMinimap` LRU cap, AI stream chunk batching). However, **four release-blocking problems** stand out:

1. **Severe native memory leaks** (`WB-001`, `WB-002`, `MEM-001`): Qt 6.12 `Canvas` / `QQuickPaintedItem` leaks hundreds of MB on resize and leaks 100% of backing image buffers on create/destroy under `Cooperative`/`Immediate`, multiplied by 2 eager `WhiteboardView`s and 173 `VectorIcon` `Canvas`es.
2. **Excessive startup & baseline resource footprint** (`MEM-002`, `PERF-001`, `PERF-003`, `PERF-009`): **584.1 MB WS** at `t=4.1s` (rising to **833.1 MB WS** after session restore), with 2 idle Chromium `WebEngineProcess` renderers and unsolicited Music HTTP startup requests.
3. **Confirmed leaks & subprocess/input hazards** (`MEM-003`, `MEM-004`, `PERF-002`, `FRZ-004`, `FRZ-005`): `QAudioSink` C++ child leak, unbounded `ProjectCompletionEngine` retention, `ffmpeg` stderr deadlock risk, OS-wide `pynput` mouse hook, and aggressive `dotnet build` diagnostics.
4. **UI-thread blocking paths & latent bugs** (`FRZ-001`, `FRZ-002`, `FRZ-003`, `MEM-005`, `BUG-001`): `SetProcessWorkingSetSize(-1, -1)` every 60 s, 15s sync AI reset wait, `63.5 ms` locked completion scans, `282 ms` sync extension scan, and broken HTML/JS Node diagnostics.

---

### Mandatory Verification Gate (Self-Check Completed Before Presenting)

1. Real files & existing code verified? **Yes** — key symbols and lines cross-checked via `Select-String` and direct `read_file`.
2. Line numbers verified? **Yes** — caught and corrected earlier summary mismatches (`DiagnosticsEngine.py` `HTMLParser` → `:441`, `proc.stderr` → `:590,592,594`; `VinylRecord.qml` properly sets `paused: !root.isPlaying` at `:144`; `WhiteboardView.qml` tools are `"pen"`/`"hand"`).
3. Duplicates removed? **Yes** — consolidated `Canvas` issues into `WB-001` (Whiteboard/Qt), `WB-002` (eager WB instances), and `MEM-001` (`VectorIcon`).
4. Suspected vs confirmed leaks clearly separated? **Yes** — every item carries `[MEASURED]`, `[STATIC]`, `[SUSPECTED]`, or `[UNTESTED]`, and Section E.4 explicitly separates confirmed leaks from unbounded caches and bounded caches.
5. Claims backed by measurements/traces? **Yes** — every numerical claim comes directly from our profiling script outputs in this session.
6. Fixes address root causes? **Yes** — notably caught that switching `Canvas.Cooperative` → `Canvas.Threaded` or `FBO` does **NOT** fix the Qt 6.12 resize leak, and verified `QtQuick.Shapes` as a leak-free control.
7. Important files/features skipped? **None** — all 32 QML/JS components, all Python backend modules, and all extension scripts inventoried; partial read of `SmartInstallEngine.py` explicitly disclosed in Section I.
8. **Application code untouched?** **Yes** — only `POD_STUDIO_FULL_PERFORMANCE_AUDIT.md` was created in the repository; all profiling scripts live in the artifact scratch directory.

**Phase 1 is complete. Awaiting your explicit approval before starting Phase 2.**

---

## K. Phase 1 — Final Verification Addendum

This addendum completes the pre-Phase-2 verification pass against actual source code, including the full 7,276-line read of `SmartInstallEngine.py`, shutdown/signal lifecycle audit, and Qt 6.8 runtime availability check. **No application code was modified.**

### 1. Target Environment Verification (Qt 6.8 vs Installed Runtimes)
- **`py -0p`**: only `Python 3.15.2 (64-bit)` (`C:\Users\Dgx\AppData\Local\Python\pythoncore-3.15-64\python.exe`), running **PySide6 / Qt 6.12.0**.
- **`C:\Program Files\Qt`**: contains **`6.10.1`** (C++ SDK only — not PySide6). `C:\Qt` does not exist.
- **`.qtcreator\Python_3_14_3venv`**: broken (`pyvenv.cfg` points to missing `C:\Users\amazi\AppData\Local\Python\pythoncore-3.14-64`).
- **`requirements.txt`**: unpinned `PySide6`.
- **`pyproject.toml`**: still lists dead root `"main.qml"` instead of `"qml/main.qml"`.
- **Implication for Qt 6.8**: We **cannot** claim the exact Qt 6.12.0 resize leak numbers apply identically to Qt 6.8 until tested on `PySide6==6.8.*` (`MEM-009`). However, eliminating eager `WhiteboardView` / `WebPreviewView` instantiation, replacing full-viewport resizing `Canvas`es with `QtQuick.Shapes` / scene-graph geometry, and replacing 173 `VectorIcon` `Canvas.Cooperative` items dramatically reduces memory, textures, and leak risk on **both** Qt 6.8 and Qt 6.12.

### 2. Full `SmartInstallEngine.py` Read (Lines 1–7,276) — New Verified Issues
- **`BUG-004` (`[MEASURED]`)**: Missing 11 module-level imports after extraction from `ExtensionManager.py` (`shlex`, `SmartSafetyGuard`, `SmartEngine`, `RecoverySession`, `build_smart_prompt`, `parse_smart_response`, `locate_executable`, `refresh_system_path`, `resolve_dotnet_global_tool`, `resolve_python_tool`, `DGX_MARKETPLACE_EXTENSIONS`). Verified at runtime: `ExtensionManager.validate_command_safety('echo hi', 'test')` raises `NameError: name 'SmartSafetyGuard' is not defined`.
- **`SIE-001` (`[STATIC]`)**: `_worker` (`:4225`) and `_fix_worker` (`:4931`) call `self.reload_extensions()` (`:4427, 5185`) and mutate shared state off the Qt main thread without locks; `execute_smart_install_fix` does not guard against concurrent duplicate runs with `_installing_tools`.
- **`SIE-002` (`[STATIC]`)**: `cancel_recovery_session()` (`:7247`) does not terminate running subprocesses; `is_installer_in_progress()` polls `tasklist` every 1s; `_recent_failure_fingerprints` (`:6540-6550`) is both a dead no-op and unbounded; touches private `shutil._which_cache` (`:4413, 5169`).
- **`SIE-003` (`[STATIC]`)**: `create_smart_install_context()` (`:1808-1811`) synchronously probes 9 package managers on the UI thread; `locate_executable` slot (`:5529-5534`) calls `refresh_system_path()` on every miss, wiping all `ToolResolver` caches.
- **Additional dead/duplicate code noted (`[STATIC]`)**: Unreachable `return` statements (`:1617-1623`), unused duplicate `_build_ai_command_planner_prompt` / `_create_fallback_commands` / `_query_ai_backend` superseded by `SmartEngine`.

### 3. Shutdown, Signal/Slot & Resource Lifecycle Audit (New & Re-Verified)
- **Verified Working Correctly** (no false positives):
  - `TerminalBackend.py:67-93,290-303`: uses Windows Job Object (`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`) + BFS descendant kill + closes stdio handles.
  - `ExtensionManager.py:2792-2796`: `deactivate_extension()` properly pops all 5 listener maps (`_mouse_scroll_listeners`, `_mouse_click_listeners`, `_editor_change_listeners`, `_editor_save_listeners`, `_theme_listeners`) and cleans up `ctx_obj.mouse` and `ctx_obj.timers`.
  - `ExtensionManager.py:3554-3625`: `_active_audio_players` is capped at 16 entries and disposed with `deleteLater()` in `shutdown_all()`.
  - `ExtensionSDK.py:1119-1197`: `TimerEngine.cleanup()` stops all timers/events properly on deactivate/shutdown.
  - `EditorArea.qml:6550-6632`: `closeTab()` calls `backend.cleanup_closed_tab(closedKey)` and `codeMinimap.evictTab(closedKey)` (even on last-tab `return` via `finally`).
  - `main.py:3143-3179`: `shutdown_all()` is connected to `app.aboutToQuit` and invokes each subsystem's shutdown routine.
- **Gaps Found (Added to Issue Register)**:
  - **`SHUT-001` (`[STATIC]`)**: `MusicPlayer.py` leaves `yt_proc` and in-flight `yt_dlp` `subprocess.run` calls un-killed during `_stop_stream()` / `shutdown()`, joins `_stream_thread` only `1.0s`, leaves `_fetch_song_metadata`/search threads untracked, and never disconnects `_on_sink_state_changed`.
  - **`SHUT-002` (`[STATIC]`)**: `ExtensionManager.shutdown_all()` uses `proc.kill()` instead of process-tree kill on `_active_diag_proc`; `run_subprocess()` (`:3792`) drops the `Popen` handle (returns `None`) and never terminates child processes on shutdown.
  - **`SHUT-003` (`[STATIC]`)**: `main.py:1147` skips `reader_thread.stop()` (leaving `stdout` open); `LanguageServerManager.py:124` `SubprocessLSPReader.stop()` does not close `stdout`; `_stop_server_instance()` does not close stdio pipes; `main.py:3168` omits `cancel_futures=True`.
  - **`SHUT-004` (`[STATIC]`)**: `FormatterManager.py:155-177` lacks `except subprocess.TimeoutExpired: proc.kill(); proc.communicate()`.
  - **`WB-004` (`[STATIC]`)**: `EditorArea.qml` `closeTab()` never calls `whiteboardCanvasTab.resetBlank()`, retaining the last closed whiteboard's strokes/nodes/`undoStack` in memory.

### 4. Confirmed vs. Suspected Classification Summary
- **Confirmed Runtime Leaks / Bugs (`[MEASURED]`)**: `WB-001` (Qt 6.12 `Canvas`/`QQuickPaintedItem` resize leak + `Cooperative`/`Immediate` destroy leak), `WB-002` (eager 2× `WhiteboardView` RAM), `MEM-001` (173 `VectorIcon` `Canvas.Cooperative` sites), `MEM-002` (2 eager `QtWebEngineProcess.exe` processes), `MEM-003` (`QAudioSink` C++ child retention), `MEM-004` (`ProjectCompletionEngine` workspace-switch retention), `MEM-005` (`ExtensionManager` `282 ms` sync scan / `141 ms` init), `FRZ-003` (`63.5 ms` locked completion call), `BUG-001` (missing `HTMLParser` import + `proc.stderr` `NameError`), `BUG-004` (11 missing imports in `SmartInstallEngine.py` causing `NameError`).
- **Confirmed Static Bugs / Unbounded Retention / Shutdown Gaps (`[STATIC]`)**: `FRZ-001`, `FRZ-002`, `FRZ-004`, `FRZ-005`, `FRZ-006`, `FRZ-007`, `FRZ-008`, `PERF-001`–`PERF-014`, `MEM-006`–`MEM-008`, `WB-003`, `WB-004`, `SIE-001`–`SIE-003`, `SHUT-001`–`SHUT-004`, `BUG-002`, `BUG-003`.
- **Suspected / Environment-Dependent (`[SUSPECTED]` / `[UNTESTED]`)**: Exact `Canvas`/`QQuickPaintedItem` resize leak magnitude on **Qt 6.8** (`MEM-009`); cold `ToolResolver` registry/subprocess miss stall duration; live multi-minute `MusicPlayer` `ffmpeg` stderr deadlock trigger; live `CustomApi` Playwright mid-launch close race; dedicated GPU VRAM usage separate from host RAM.

### 5. Proposed Phase 2 Implementation Plan (Awaiting Approval)
1. **Batch 1 — Correctness & Critical Resource Lifecycle**: `BUG-004` (`SmartInstallEngine` imports), `BUG-001` (`DiagnosticsEngine` `HTMLParser` & `stderr`), `FRZ-001` (remove `SetProcessWorkingSetSize`), `FRZ-002` (async AI `reset()`).
2. **Batch 2 — Startup & Eager Subprocess Elimination**: `WB-002` + `WB-004` (lazy `Loader` for both `WhiteboardView`s + `resetBlank()` on close), `MEM-002` (lazy `Loader` for both `WebPreviewView`s), `PERF-001` (`musicVisible: false` default), `PERF-009` + `PERF-003` (lazy `TerminalPanel`, `SmartInstallDialog`, `FileLauncherOverlay`, duplicate `SettingsDialog` tab).
3. **Batch 3 — Whiteboard & Icon `Canvas` Leak Elimination**: `WB-001` + `WB-003` (migrate `WhiteboardView` drawing/grid/resize grips away from resizing `Canvas` to `QtQuick.Shapes` / scene-graph geometry while preserving full feature parity; lazy compact `serializeDrwx()`, fix `eraseAt` undo/links, gate per-char color call), `MEM-001` (migrate `VectorIcon.qml` from `Canvas.Image + Cooperative` to cached SVG/`QtQuick.Shapes`).
4. **Batch 4 — Audio, Browser & Subprocess Shutdown Guarantees**: `MEM-003`, `PERF-002`, `SHUT-001` (`MusicPlayer` `QAudioSink` `deleteLater()` + disconnect + `AudioBuffer.close()` + kill `yt_dlp`/`yt_proc`/`ffmpeg` trees + drain/DEVNULL stderr), `SHUT-002` (`ExtensionManager` job-object/tree kill + track `run_subprocess` handles), `SHUT-003` (LSP reader `stop()`, close pipes, `cancel_futures=True`), `SHUT-004` (`FormatterManager` timeout kill), `SIE-001`–`SIE-003` (thread-safe `reload_extensions` marshal, cancel kills subprocesses, async PM probing).
5. **Batch 5 — Caches, Indexing, Threading & Input Hooks**: `MEM-004` + `FRZ-003` (`ProjectCompletionEngine` workspace clear + move scans outside `RLock`), `MEM-006` (`LSPDaemon` `didClose` + single index), `MEM-005` (cache `get_installed_extensions` + single manifest read), `FRZ-004` (gate `pynput` global hook + remove double wheel dispatch), `FRZ-005` (Unity `1.2s` debounce + tree kill).
6. **Batch 6 — Frontend Rendering, UI-Thread I/O & Remaining Polish**: `PERF-004`–`PERF-008`, `PERF-010`–`PERF-014`, `FRZ-006`–`FRZ-008`, `MEM-007`–`MEM-008`, `BUG-002`–`BUG-003`.
7. **Per-Fix Verification**: Re-run isolated repro scripts (`tracemalloc` + Win32 WS/Private + child process tree) and regression checks before marking each issue `Verified` in `POD_STUDIO_PERFORMANCE_FIX_LOG.md`, and produce `POD_STUDIO_FINAL_PERFORMANCE_REPORT.md` once all approved fixes complete.

**Approval Gate: Please explicitly approve Phase 2 (or adjust priorities/scope — including whether to keep `musicVisible: false` and whether to disable the global `pynput` mouse hook by default) before any source code is modified.**

---

## L. Phase 2 Remediation Results (Completed)

> **User approved Phase 2 (`"Start Phase-2"`).** Full per-issue status and batch evidence live in [POD_STUDIO_PERFORMANCE_FIX_LOG.md](POD_STUDIO_PERFORMANCE_FIX_LOG.md) and [POD_STUDIO_FINAL_PERFORMANCE_REPORT.md](POD_STUDIO_FINAL_PERFORMANCE_REPORT.md).

### Summary of Verified Before → After Improvements (Python 3.15.2 / PySide6 / Qt 6.12.0)

| Metric | Phase 1 Baseline | Phase 2 Final | Improvement |
|---|---|---|---|
| Startup child `QtWebEngineProcess.exe` count | `2` (`118.0 MB WS`) | **`0`** | **`-100%`** |
| Full app `t=4.0s` Total WS / PRIV | `584.1 / 477.1 MB` | **`373.2 / 380.0 MB`** | **`-210.9 MB WS (-36%)` / `-97.1 MB PRIV (-20%)`** |
| Full app `t=15.0s` Total WS / PRIV | `833.1 / 722.2 MB` | **`633.5 / 635.6 MB`** | **`-199.6 MB WS (-24%)` / `-86.6 MB PRIV (-12%)`** |
| Full app `t=65.0s` Total WS / PRIV | `828.5 / 722.4 MB` | **`610.8 / 616.6 MB`** | **`-217.7 MB WS (-26%)` / `-105.8 MB PRIV (-15%)`** |
| Full app `t=65.0s` threads / handles | `123 / 1,838` | **`55 / 976`** | **`-55%` threads / `-47%` handles** |
| Post-`WM_CLOSE` stray child processes | Untracked | **`0`** | Clean shutdown verified |
| Standalone Whiteboard 1× empty WS / PRIV | `140.6 / 157.7 MB` | **`115.8 / 119.8 MB`** | **`-24.8 / -37.9 MB`** |
| Whiteboard 200 zoom + 200 pan | `2,336.9 ms` | **`100.6 ms`** | **`23.2× faster`** |
| Whiteboard +150 strokes | `3,027.4 ms` | **`310.4 ms`** | **`9.8× faster`** |
| Whiteboard resize 1280×800 → 1920×1080 | `+34.8 WS / +68.6 PRIV` | **`+0.1 WS / +9.3 PRIV`** | **Resize leak eliminated** |
| Whiteboard 20 resizes (WS / PRIV) | `+150.2 / +319.8 MB` | **`+0.8 / +62.0 MB`** | Matches bare `Rectangle` (`+0.7 / +52.5`) |
| Whiteboard 5× reopen leak | `+12.2 MB WS/cycle` | **`0.0 MB/cycle`** | Final closed `247.8 → 164.4 MB WS` |
| `QAudioSink` retained after 25 play/stop cycles | `25 / 25` | **`0 / 25`** | **`-100%`** (`AudioBuffer`: `0`) |
| `ExtensionManager.__init__()` | `141.30 ms` | **`80.64 ms`** | **`-43%`** |
| `ExtensionManager.get_installed_extensions()` | `281.97 ms` | **`143.44 ms` cold** (cached 30s) | **`-49%`** |
| `ProjectCompletionEngine` workspace switch stale files | `36 / 36` | **`0`** | **`-100%`** |
| `SmartInstallEngine` missing globals (AST) | `12` (incl. `_log_si`) | **`0`** | All `NameError` crashes fixed |
| `create_smart_install_context()` | `53.8 ms` | **`0.09 ms` cached** | **`597× faster` on repeat** |

### Remaining / Blocked Items
- **`MEM-009` (Blocked)**: Qt 6.8 is not installed locally (verified on Qt 6.12.0). Re-run whiteboard/icon/app benchmarks in a `PySide6==6.8.*` venv before shipping targeting Qt 6.8.
- **Deferred minor polish**: `PERF-005`, `MEM-007` (intentional key-`0` fallback), `PERF-006` (`ProcessProfilerDialog.qml` polling), `PERF-010` (log buffer cap), `PERF-014` (`ExtensionsDialog.qml` filter debounce), `BUG-002` (shortcut conflicts & `Theme.qml` init guard), `BUG-003` (`SettingsBackend` `deepcopy` & profiler child display).
