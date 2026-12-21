# Pod Studio — Performance & Memory Fix Log (Phase 2)

> Companion log to [POD_STUDIO_FULL_PERFORMANCE_AUDIT.md](POD_STUDIO_FULL_PERFORMANCE_AUDIT.md) and [POD_STUDIO_FINAL_PERFORMANCE_REPORT.md](POD_STUDIO_FINAL_PERFORMANCE_REPORT.md).
> **Runtime**: Windows (x64), Python 3.15.2, PySide6 / Qt 6.12.0 (`C:\Users\Dgx\AppData\Local\Python\pythoncore-3.15-64\python.exe`).
> **Status legend**: `Pending` · `In progress` · `Fixed` · `Verified` · `Blocked`

---

## Summary Table

| ID | Status | Files Modified | Summary |
|---|---|---|---|
| BUG-004 | Verified | `SmartInstallEngine.py` | Added missing imports after extraction (incl. `_log_si` — 67 refs caught during Batch 4 testing) |
| BUG-001 | Verified | `DiagnosticsEngine.py` | Imported `HTMLParser`, replaced 3× `proc.stderr` → `stderr` |
| FRZ-001 | Verified | `main.py` | Removed `SetProcessWorkingSetSize(-1, -1)` trims & stopped 60s trim timer; `gc.collect(0)` |
| FRZ-002 | Verified | `AIBackend.py`, `CustomApi.py` | Async `ChatGPTClient.reset(wait=False)`; `clear_chat()` skips spawning Chromium when `_instance is None` |
| WB-002 | Verified | `qml/components/EditorArea.qml` | Lazy-loaded both `WhiteboardView` instances via `Loader` |
| WB-004 | Verified | `qml/components/EditorArea.qml` | Calls `resetBlank()` when closing whiteboard tabs |
| MEM-002 | Verified | `qml/components/EditorArea.qml` | Lazy-loaded both `WebPreviewView` (`WebEngineView`) instances |
| PERF-001 | Verified | `qml/main.qml` | Defaulted `musicVisible: false` |
| PERF-009 | Verified | `qml/main.qml` | Lazy-loaded `TerminalPanel`, `SmartInstallDialog`, and `FileLauncherOverlay` via API-preserving `Loader` proxies |
| PERF-003 | Verified | `qml/components/EditorArea.qml` | Lazy-loaded duplicate `SettingsDialog` tab |
| WB-001 | Verified | `qml/components/WhiteboardView.qml` | Replaced `bgCanvas`, `drawCanvas`, `activeStrokeCanvas`, and resize-grip `Canvas` items with GPU-tiled SVG `Image`, incremental `_shapeMap` `QtQuick.Shapes` (`preferredRendererType: Shape.GeometryRenderer`), and `Rectangle` grips; unversioned `import QtQuick.Shapes` |
| WB-003 | Verified | `qml/components/WhiteboardView.qml` | Compact JSON `serializeDrwx()` stripping internal `_sid`/`_qpoints`; single undo snapshot in `eraseAt()` reusing `removeNodeAt()`; gated `apply_rich_text_color` |
| MEM-001 | Verified | `qml/components/VectorIcon.qml`, `qml/components/VectorIconCache.js` | Replaced `Canvas.Image + Canvas.Cooperative` across 173 call sites with cached SVG `Image` (`VectorIconCache.js`, 99/99 valid SVGs, `MAX_CACHE = 512`). Residual Qt 6.12 Repeater churn noted below |
| MEM-003 | Verified | `MusicPlayer.py` | Disconnected `_on_sink_state_changed`, called `stop()` + `deleteLater()` on `QAudioSink`, `clear()`/`close()`/`deleteLater()` on `AudioBuffer`; bounded `_similar_history` at 250 |
| PERF-002 | Verified | `MusicPlayer.py` | Redirected 3× `ffmpeg` `stderr=subprocess.DEVNULL`; tracked & killed `yt_proc` and `yt_dlp` `Popen` subprocesses via `_run_tracked_cmd()` respecting `_stream_gen` |
| SHUT-001 | Verified | `MusicPlayer.py` | `_stop_stream()` / `shutdown()` terminate `_download_process`, `_yt_pipe_proc`, and `_extract_proc` cleanly |
| SHUT-002 | Verified | `ExtensionManager.py` | Added `_kill_process_tree()` (`taskkill /T /F /PID` on Windows); tracked `run_subprocess()` `Popen` handles and tree-killed on `shutdown_all()` & diagnostic cancel |
| SHUT-003 | Verified | `main.py`, `LanguageServerManager.py` | Called `reader_thread.stop()`, added `stdout.close()` in `SubprocessLSPReader.stop()`, closed stdio pipes + `wait(0.5)`, passed `cancel_futures=True` in `main.py:shutdown_all()` |
| SHUT-004 | Verified | `FormatterManager.py` | Added `except subprocess.TimeoutExpired` with `proc.kill()` + `proc.communicate(timeout=2)` |
| SIE-001 | Verified | `SmartInstallEngine.py`, `ExtensionManager.py` | Added queued `_reqReloadExtensions` signal so worker threads marshal `reload_extensions()` to main Qt thread; removed redundant double reload after `invalidate_cache()`; guarded `execute_smart_install_fix` with `_installing_tools` |
| SIE-002 | Verified | `SmartInstallEngine.py` | Tracked recovery subprocesses (`_active_recovery_procs`) and tree-killed on timeout/`cancel_recovery_session()`; bounded/pruned `_recent_failure_fingerprints`; removed private `shutil._which_cache.clear()` |
| SIE-003 | Verified | `SmartInstallEngine.py` | Cached 9-PM probe in `create_smart_install_context()` (60s TTL); throttled `refresh_system_path()` on misses in `locate_executable` slot (30s cooldown) |
| MEM-004 | Verified | `ProjectCompletionEngine.py` | Added `_clear_workspace_caches()` on workspace switch (preserving built-in/extension types with `file == ""`) |
| FRZ-003 | Verified | `ProjectCompletionEngine.py` | Moved import extraction & variable regex scans outside `RLock`; added O(1) lowercase indices (`_type_members_lower`, `_global_types_lower`); added `_queued_dep_scans` dedupe |
| MEM-006 | Verified | `LSPDaemon.py` | Added `textDocument/didClose` eviction; skipped duplicate `index_workspace()` in `initialize` |
| MEM-005 | Verified | `ExtensionManager.py` | Reused `_loaded_manifests` in `refresh_marketplace_catalog()`; cached `to_dict()` formatter status (30s TTL); replaced `import autopep8` with `find_spec().origin` |
| FRZ-004 | Verified | `ExtensionSDK.py`, `extensions/VolumeControls/main.py` | Made `pynput` global `WH_MOUSE_LL` hook opt-in (`global_hook: bool = False`), preserving in-app Qt wheel dispatch via `GlobalExtensionShortcutFilter` |
| FRZ-005 | Verified | `ExtensionManager.py`, `extensions/unity/check.py` | Restored `1.2s` typing debounce; tree-killed `dotnet` subprocesses on cancel/timeout |
| PERF-004 | Verified | `qml/components/EditorArea.qml` | Memoized `analyzeDocumentStructure(docText, maxFoldLines)` on `(docText, foldLimit, tabSize)` |
| PERF-005 | Pending | `qml/components/EditorArea.qml` | Gutter digit-width caching, hover-line skip guard, squiggle paint optimization deferred (low risk follow-up) |
| PERF-006 | Fixed | `LanguageServerManager.py` | Added `_sync_lock` guarding `sync_requests` & raised `profiler_timer` `1500 → 3000 ms` (verified). `ProcessProfilerDialog.qml` polling left unchanged |
| PERF-007 | Verified | `qml/components/LiquidThemeCard.qml` | `NumberAnimation on phase` runs only while `visible && (isHovered || isSelected) && ApplicationActive` |
| PERF-008 | Verified | `qml/music/MusicPlayerPanel.qml`, `qml/music/VinylRecord.qml` | Paused `freqCanvas` timer when `viewMode !== "player"`; added `sourceSize: Qt.size(96, 96)` to 3 thumbnail `Image`s; gated `VinylRecord` animation with `visible && ApplicationActive` |
| PERF-010 | Fixed | `qml/components/SmartInstallDialog.qml` | Gated `BusyIndicator.running` (`analyzing`, `retrying`) on `visible && !isBackgrounded` (verified). Log buffer cap deferred |
| FRZ-006 | Verified | `main.py`, `SettingsBackend.py` | Removed `time.sleep(0.01)` in `set_clipboard_text()`; switched `reveal_in_explorer()` to `subprocess.Popen`; cached `get_recent_projects()` (15s TTL) |
| FRZ-007 | Verified | `qml/components/QuickOpenPalette.qml` | Added 80 ms debounce `Timer` on search typing (instant on empty & `goto` mode) |
| FRZ-008 | Verified | `ToolResolver.py` | Raised `_TOOL_CACHE_TTL` from `10.0` → `120.0` (explicitly invalidated post-install) |
| MEM-007 | Pending | `TerminalBackend.py`, `TerminalPanel.qml` | `close_session(0)` preserves key `0` intentionally for fallback routing in `send_session_command(0, ...)`; left unchanged to avoid split-pane regression |
| MEM-008 | Verified | `smart_engine/engine.py`, `MusicPlayer.py`, `SmartInstallEngine.py` | Capped `_sessions` at 32 (evicting oldest non-active), `_similar_history` at 250, `_recent_failure_fingerprints` pruned/capped at 128 |
| PERF-011 | Verified | `qml/components/ExplorerPanel.qml` | Added `_customIconCache` invalidated on `iconThemeChanged` |
| PERF-012 | Verified | `HighlighterEngine.py` | Skipped off-viewport queued blocks in `_process_slice_queue()`; cleared only viewport `formatted_blocks` on `update_dynamic_symbols()` |
| PERF-013 | Verified | `qml/ai/AIWorkspace.qml` | Capped `chatHistoryModel` at 200 messages; `_scrollIfNearBottom()` avoids hijacking scroll position |
| PERF-014 | Fixed | `qml/components/ExtensionsSidebarPanel.qml` | Deferred `search_open_vsx("")` until visible; added `sourceSize: Qt.size(44, 44)` on avatar `Image`. `ExtensionsDialog.qml` filter debounce deferred |
| BUG-002 | Fixed | `MusicPlayer.py` | Removed duplicate `@Property coverUrl` (verified `propertyCount` = 1). Shortcut collisions & `Theme.qml` init guard deferred |
| BUG-003 | Fixed | `pyproject.toml` | Fixed `"main.qml"` → `"qml/main.qml"`. `SettingsBackend.py` `deepcopy` & `ProcessProfilerDialog.qml` child process display deferred |
| MEM-009 | Blocked | Runtime environment | Qt 6.8 is not installed on this machine (PySide6 / Qt 6.12.0 installed); requires a Qt 6.8 venv for target-version re-verification |

---

## Detailed Batch Logs & Before/After Evidence

### Batch 1 — Correctness & UI-Thread Safety (Verified)
- **BUG-004** (`SmartInstallEngine.py`): Restored `shlex`, `ToolResolver` imports, `smart_engine` imports, lazy `_get_marketplace_extensions()`. Later in Batch 4, testing `create_smart_install_context()` caught one more missing import: `_log_si` (67 refs, from `ToolResolver`). Final AST audit confirmed `missing globals: []`.
- **BUG-001** (`DiagnosticsEngine.py`): Added `from html.parser import HTMLParser`; replaced 3× `proc.stderr` → `stderr`.
- **FRZ-001** (`main.py`): Removed `SetProcessWorkingSetSize(-1, -1)` trims and 60s `_memory_trim_timer.start()`; switched `cleanup_closed_tab()` GC to `gc.collect(0)`.
- **FRZ-002** (`CustomApi.py`, `AIBackend.py`): Added `wait=True` to `ChatGPTClient.reset()`; `clear_chat()` completed in `2.82 ms` with `_instance=None`.

### Batch 2 — Startup & Eager Subprocess Elimination (Verified)
- `EditorArea.qml` (`WB-002`, `WB-004`, `MEM-002`, `PERF-003`), `qml/main.qml` (`PERF-001`, `PERF-009`).
- **Full `main.py` (`C:\Users\Dgx\Genocide`, 7 restored tabs)**:
  - `QtWebEngineProcess.exe`: `2` (`118.0 MB WS`, `6.70 TB VMS`) → **`0`** (`-100%`).
  - Total WS @ `t≈10s`: `731.0 MB` → `478.2 MB` (`-252.8 MB`, `-35%`).
  - Total WS @ `t≈16–18s`: `833.1 MB` → `607.6 MB` (`-225.5 MB`, `-27%`); Private: `722.2 MB` → `614.8 MB` (`-107.4 MB`, `-15%`).

### Batch 3 — Whiteboard & `VectorIcon` Leak Elimination (Verified)
- **`WhiteboardView.qml`** (`WB-001`, `WB-003`): Fixed `import QtQuick.Shapes` (unversioned so `Shape.preferredRendererType: Shape.GeometryRenderer` is available in Qt 6.6+/6.8/6.12). Incremental `_shapeMap` diff avoids O(N²) rebuilds.
  - Standalone `WhiteboardView.qml` (`profile_whiteboard.py`, 1280×800 → 1920×1080):
    - 1× empty: `140.6 / 157.7 MB` → **`115.8 / 119.8 MB`** (`-24.8 WS / -37.9 PRIV`).
    - 2nd hidden: `+12.5 MB` → **`+0.6 MB`**.
    - +150 strokes: `3,027.4 ms` → **`310.4 ms`** (`9.8× faster`); `serializeDrwx`: `330.5 KB` → **`106.1 KB`** (`3.1× smaller`).
    - 200 zoom + 200 pan: `2,336.9 ms` → **`100.6 ms`** (`23.2× faster`).
    - Resize 1280×800→1920×1080: `+34.8 WS / +68.6 PRIV` → **`+0.1 WS / +9.3 PRIV`**.
    - 30 strokes @ 1920×1080 peak PRIV: `305.3 MB` → **`155.1 MB`** (`-150.2 MB`).
    - +500 strokes @ 1920×1080: `2,502.8 ms` (Repeater draft: `12,144 ms`) → **`2,215.6 ms`**, `186.3 WS / 198.4 PRIV`.
    - 25× undo + 25× redo: **`10.4 ms`**, `+0.3 MB` (Repeater draft: `+123 MB`).
    - 5× reopen + 25 strokes: `+12.2 MB WS/cycle` permanent leak (`218.4 → 267.2 MB`, final closed `247.8 / 278.1 MB`) → **`0.0 MB/cycle` leak** (`186.8 → 174.3 MB`, final closed **`164.4 / 170.6 MB`**).
    - 20 resizes (`verify_batch3.py`): old `Canvas` `+150.2 WS / +319.8 PRIV` → **`+0.8 WS / +62.0 PRIV`** (bare `Rectangle` control: `+0.7 / +52.5 MB`).
    - `apply_rich_text_color` backend calls during typing: **`0`**.
- **`VectorIcon.qml` & `VectorIconCache.js`** (`MEM-001`): Fixed duplicate `fill=` attributes on `files`/`explorer`/`folder`/`folder-closed`/`folder-open`. Verified **99/99 icon names produce valid XML** (`0` invalid, `0` stderr errors in live app launch).
  - Isolated 20-cycle 173-icon benchmark (Qt 6.12.0): `rect` `0.36 MB/cyc`, `rect_props` `0.69 MB/cyc`, `img_ternary` `0.69 MB/cyc`, `VectorIcon` (new) `1.59 MB/cyc` (40-cycle const: `1.28 MB/cyc`), old `Canvas.Cooperative` `1.70 MB/cyc`. Eliminating 173 `Canvas` items contributed to cutting startup threads/handles by half and eliminating `Canvas` resize leaks; residual `~0.6 MB/cyc` vs `rect_props` stems from dynamic `IconCache.getIconUri` binding churn in Qt 6.12 V4 during extreme repeated create/destroy loops.

### Batch 4 — Audio, Subprocesses & Smart Install (Verified)
- `MusicPlayer.py` (`MEM-003`, `PERF-002`, `SHUT-001`, `BUG-002` `coverUrl`):
  - `coverUrl` property count: `2` → **`1`**.
  - 25× `play_song`/`_stop_stream` cycle: `25/25` retained `QAudioSink` → **`0` retained `QAudioSink` and `0` retained `AudioBuffer`** (verified both with `sendPostedEvents(DeferredDelete)` and inside `app.exec()`).
  - `_similar_history` after 400 inserts: **`250`** (bounded).
- `ExtensionManager.py` (`SHUT-002`): Tracked subprocess killed on `shutdown_all()`: `before_shutdown=1 → after_shutdown=0, exited=[1]`.
- `LanguageServerManager.py` & `main.py` (`SHUT-003`): `SubprocessLSPReader.stop()` → `stdout.closed=True`; `cancel_futures=True` added.
- `FormatterManager.py` (`SHUT-004`): `TimeoutExpired` now kills + reaps subprocess.
- `SmartInstallEngine.py` (`SIE-001`, `SIE-002`, `SIE-003`, `BUG-004` `_log_si`):
  - `create_smart_install_context()`: `53.8 ms` cold → **`0.09 ms` cached** (`pms_match=True`).
  - `execute_smart_install_fix` duplicate guard: **`True`**.
  - `cancel_recovery_session` child kill: **`poll=1`**.
  - AST missing globals: **`[]`**.

### Batch 5 — Caches, Indexing & Input Hooks (Verified)
- `ExtensionManager.__init__()`: `141.30 ms` → **`80.64 ms` (`-43%`)**; `refresh_marketplace_catalog()` dropped off cProfile top-12 (`53 ms → ~0 ms`).
- `ExtensionManager.get_installed_extensions()`: `281.97 ms` → **`143.44 ms` (`-49%`)** cold; cached on repeat calls (30s TTL).
- `ProjectCompletionEngine`: workspace switch `extensions(11) → smart_engine(5)`, **`old_left=0`** (was `36/36` retained); `get_completions()` core execution `63.52 ms` → **`16.4 ms`** (`cProfile`, `3.9× faster`), duplicate background dependency scan queuing fixed via `_queued_dep_scans`.
- `LSPDaemon`: `didClose` evicts document from `self.documents` (`OK`); single workspace index on init.
- `ExtensionSDK`: `MouseEngine.on_scroll` default `global_hook=False` verified (`_listener=None`); in-app Qt wheel dispatch remains active.
- `extensions/unity/check.py` + `ExtensionManager.notify_editor_change`: `1.2s` debounce restored + Windows `taskkill /T /F /PID` timeout cleanup.

### Batch 6 — Frontend Rendering, Sync I/O & Polish (Verified / Partial)
- `py_compile`: **18/18 Python files OK**.
- `QQmlComponent` check: **12/12 modified QML files, `0` errors**.
- `ToolResolver._TOOL_CACHE_TTL == 120.0`.
- `SmartEngine._sessions` cap: 45 created → **23 retained** (`<= 32`).
- `LanguageServerManager`: `profiler_timer` `3000 ms`, `_sync_lock` present.
- `SettingsBackend.get_recent_projects()`: `0.05 ms` cold → **`0.009 ms` cached**.
- `HighlighterEngine.update_dynamic_symbols()`: kept `300/300` (invalidated and immediately rehighlighted only viewport blocks `10..50`, preserving out-of-viewport cache).
- **Final 65-second full `main.py` regression + `WM_CLOSE` shutdown test**:
  - `t=4.0s`: `procs=1`, **`373.2 MB WS / 380.0 MB PRIV`** (was `3` procs, `584.1 MB WS / 477.1 MB PRIV` — **`-210.9 MB WS, -36%`**)
  - `t=15.0s`: `procs=1`, **`633.5 MB WS / 635.6 MB PRIV`** (was `833.1 MB WS / 722.2 MB PRIV` — **`-199.6 MB WS, -24%`**)
  - `t=65.0s`: `procs=1`, **`610.8 MB WS / 616.6 MB PRIV`**, `55 thr / 976 hdl` (was `828.5 MB WS / 722.4 MB PRIV`, `123 thr / 1,838 hdl` — **`-217.7 MB WS (-26%)`, `-105.8 MB PRIV (-15%)`, `-55%` threads, `-47%` handles**)
  - `stderr` errors/warnings: **`0`**.
  - Post-`WM_CLOSE` remaining processes in tree: **`0`**.
