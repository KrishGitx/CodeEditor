# POD Studio — Technical Handoff Document

> **Purpose**: Self-contained technical reference for future development and lower-reasoning-effort AI coding sessions working on POD Studio (`c:\Users\Dgx\Documents\DGX`). Preserves architecture, exact implementation details, Alpine / Snowfall design system, performance measurements, pitfalls, and strict constraints established in this session.
>
> **Environment Note**: Project targets **Qt 6.8 + PySide6**, while local verification ran on the installed **Python 3.15.2 / PySide6 6.12.0 / Qt 6.12.0** venv (`.qtcreator\Python_3_15_2venv\Scripts\python.exe`). `PySide6.QtQuickParticles`, `PIL`, `numpy`, and `cairosvg` are **not** installed in that venv; `QtQuick`, `QtSvg`, `QtQuick.Shapes`, and `QtQuick.Effects` **are** available. All QML APIs used here (`Shape.GeometryRenderer`, unversioned `QtQuick.Shapes`) are compatible with Qt 6.6+ (including Qt 6.8).

---

## 1. Project Architecture

POD Studio is a desktop code editor built with **Python/PySide6** backends and a **Qt Quick/QML** frontend loaded from `qml/main.qml` (note: a legacy top-level `main.qml` exists in the repo root and is **not** loaded by `main.py`).

### Core Python Backends (exposed as QML root context properties in `main.py`)
| Context Property | Module / Class | Responsibility |
|---|---|---|
| `backend` | `main.py` → `EditorBackend` | File I/O, workspace explorer, document backing store, highlighter management (`tab_highlighters`, `sec_tab_highlighters`), Windows DWM blur/glass backdrop (`apply_window_glass_mode`, `set_glass_blur`, `_resolve_theme_window_backdrop`), theme application (`set_theme`). |
| `settingsBackend` | `SettingsBackend.py` → `SettingsBackend` | Persistent JSON preferences (`~/.pod_studio/settings.json`), theme discovery (`get_available_themes`), theme JSON reading (`get_theme_data`, `get_saved_theme_data`, `get_saved_theme_name`), theme asset URL resolution (`get_theme_asset_url`). |
| `lspManager` | `LanguageServerManager.py` | Language server lifecycle and RAM/LSP profiler stats (`profilerStatsUpdated`). |
| `extensionManager` | `ExtensionManager.py` | Extension loading/activation (`pod.csharp`, `pod.python`, `pod.yt_music`, etc.), dependency indexers registered into `ProjectCompletionEngine`. |
| `aiBackend` | `AIBackend.py` | AI workspace integration (lazy-initialized). |
| `terminalBackend` | `TerminalBackend.py` | Integrated terminal sessions. |
| `musicPlayer` | `MusicPlayer.py` (via `pod.yt_music`) | Optional music player backend (`None` when disabled). |

### Relevant Supporting Python Modules
- **`HighlighterEngine.py`** (`MultiLanguageHighlighter`, `load_themes`, `reload_themes`, `THEMES`, `DEFAULT_THEME`): Single-pass regex `QSyntaxHighlighter` with incremental viewport-windowed block highlighting (`formatted_blocks` set + `_slice_timer`).
- **`ProjectCompletionEngine.py`** (`ProjectCompletionEngine`): Background project symbol indexer and XML doc indexer (`_index_xml_file`). Triggered by workspace opens and extension indexers (e.g., `extensions/csharp/main.py` for Unity/.NET `.xml` docs).

### Relevant QML Hierarchy
- **`qml/main.qml`**: Root `Window` (`id: mainWindow`, `flags: Qt.Window | Qt.FramelessWindowHint | ...`, `color: theme.bgRoot`). Instantiates `Theme { id: theme; objectName: "appTheme" }` and wraps the UI in `Rectangle { id: rootWindowFrame; color: "transparent" }`.
  - `z: -1`: `ThemeBackdropHost` (inside `rootWindowFrame`, behind all IDE panels).
  - `z: 0`: `ColumnLayout` containing `AppHeader`, `middleWorkspaceArea` (`ActivityBar`, `ExplorerPanel` / `ExtensionsSidebarPanel`, `EditorArea`, right sidebar `AIWorkspace` / `MusicPlayerPanel`), `TerminalPanel`, and `StatusBar`.
  - `z: 100`: `glassNoiseOverlay` (Glass only, unchanged) and `ThemeAtmosphereOverlay` (declarative grain/hatch/vignette for themes with `visuals.overlays`).
  - `z: 225`: `ThemeSettingsModal` (lazy `Loader`, uses `LiquidThemeCard` carousel with `Plain | Gradients | Theme` tabs).
  - `z: 228`: `TopMenuPopover` (Edit / View / Run popover dock).
  - `z: 9999`: `rootWindowBorderOverlay` (frameless rounded top / square bottom 1px border).
- **`qml/Theme.qml`**: Theme state holder, settings persistence, design tokens, and optional declarative capability properties (`themeVisuals`, `themeChrome`, `themeWindowBackdrop`).
- **`qml/components/theme/`**: Reusable, theme-agnostic visual rendering components (no Alpine-specific code).
  - `ThemeBackdropHost.qml`
  - `ThemeGradientLayer.qml`
  - `ThemeParticleLayer.qml`
  - `ThemeAtmosphereOverlay.qml`
- **Other theme-aware UI**: `EditorArea.qml`, `WelcomePage.qml`, `ExplorerPanel.qml`, `EditorTabBar.qml`, `AppHeader.qml`, `ActivityBar.qml`, `StatusBar.qml`, `TerminalPanel.qml`, `CodeMinimap.qml`, `SettingsDialog.qml`, `TopMenuPopover.qml`. All bind panel fills/text/borders to `theme.*` tokens.

### Communication Flow on Theme Switch
```text
User clicks theme (ThemeSettingsModal or SettingsDialog)
  └─▶ Theme.setTheme(name)                            [qml/Theme.qml]
        ├─▶ settingsBackend.get_theme_data(name)      [SettingsBackend.py] -> JSON string
        ├─▶ currentTheme = themeData.id (resolved)    [prevents stale deleted-theme IDs]
        ├─▶ Theme.applyThemeData(themeData)           [resets themeVisuals/themeChrome/themeWindowBackdrop, then updates color tokens]
        ├─▶ backend.set_theme(currentTheme)           [main.py]
        │     ├─▶ _resolve_theme_window_backdrop()    [glass -> (True, 0.46, 0x141722); others -> theme JSON windowBackdrop]
        │     ├─▶ apply_window_glass_mode(...)        [Windows DWM blur/acrylic/tint]
        │     └─▶ hl.set_theme(tname) on ALL tab_highlighters + sec_tab_highlighters + active highlighters
        │           └─▶ HighlighterEngine reloads THEMES if missing, clears formatted_blocks, rehighlights
        └─▶ Theme.saveSettings()                      [persists ~/.pod_studio/settings.json]
```

---

## 2. Theme Engine Architecture

### Directory & Discovery
`SettingsBackend._get_theme_dirs()` scans in order:
1. `<repo>/themes/` (built-in themes)
2. `~/.pod_studio/themes/` (user themes)
3. `~/.dgx_studio/themes/` (legacy user dir)

Currently, built-in `themes/` contains **9 themes**:
- `themes/glass.json` (**preserved untouched**, `1608` bytes)
- `themes/alpine.json` (`id: "alpine"`, `name: "Alpine Snowfall"`, `category: "theme"`)
- `themes/crimson_bloom.json` (`id: "crimson_bloom"`, `name: "Blue Hour / Crimson Bloom"`, `category: "theme"`)
- `themes/misty_sakura.json` (`id: "misty_sakura"`, `name: "Misty Sakura"`, `category: "theme"`)
- `themes/midnight_meadow.json` (`id: "midnight_meadow"`, `name: "Midnight Meadow"`, `category: "theme"`)
- `themes/midnight_meadow_deep.json` (`id: "midnight_meadow_deep"`, `name: "Midnight Meadow (Layered)"`, `category: "theme"`)
- `themes/nyc_after_hours.json` (`id: "nyc_after_hours"`, `name: "NYC / After Hours"`, `category: "theme"`)
- `themes/orbital_silence.json` (`id: "orbital_silence"`, `name: "Orbital Silence"`, `category: "theme"`)
- `themes/silver_moon.json` (`id: "silver_moon"`, `name: "Silver Moon / Pampas"`, `category: "theme"`)

`DEFAULT_THEME` in `HighlighterEngine.py` is `"glass"`.

### Registration & Classification (`SettingsBackend.get_available_themes()`)
Each JSON file returns: `id`, `name`, `color`, `bgEditor`, `accent`, `type`, `category`, `palette`, and optional `windowBackdrop`.
- `category`: uses explicit `data["category"]` if in `("plain", "gradients", "theme")`; else `"gradients"` if `gradientColors` is set or `"glass"` / `"gradient"` / `"aurora"` is in `id`; else `"theme"`.
- `palette` (used by `LiquidThemeCard` beaker): checks `data["palette"]` first, then `data["gradientColors"]`, then derived fallback colors.
- If a requested theme file is missing (e.g., old `settings.json` referencing `"obsidian"` or `"nord"`), `SettingsBackend.get_theme_data()` falls back to `glass.json`, and `Theme.setTheme()` syncs `root.currentTheme` to the resolved `themeData.id` (`"glass"`).

### Theme Variables Exposed by `qml/Theme.qml`
- **Standard color tokens**: `bgRoot`, `bgHeader`, `bgPanel`, `bgEditor`, `bgSidebar`, `bgTerminal`, `bgSurface`, `bgSurfaceHover`, `bgSurfaceActive`, `bgSelected`, `bgInput`, `bgPopup`, `borderSubtle`, `borderNormal`, `borderFocus`, `borderCurrentLine`, `textPrimary`, `textSecondary`, `textMuted`, `textDisabled`, `textBright`, `accent`, `accentHover`, `accentActive`, `accentMuted`, `terminalPrompt`, `success`, `warning`, `error`, `info`.
- **Syntax / editor tokens**: `synKeyword`, `synFunction`, `synString`, `synNumber`, `synComment`, `synType`, `synCurrentLine`, `synSelection`, `editorLineNumberForeground`, `editorLineNumberActiveForeground`, `editorIndentGuideBackground`, `editorIndentGuideActiveBackground`.
- **Optional declarative capability objects** (always reset to `{}` on every `applyThemeData()` call so nothing leaks between themes):
  - `themeVisuals`: `data.visuals` (`fallbackColor`, `baseGradients`, `layers`, `overlays`, `effects`, `particles`).
  - `themeChrome`: `data.chrome` (`windowBorderVisible`, `windowBorderColor`).
  - `themeWindowBackdrop`: `data.windowBackdrop` (`enabled`, `blur`, `tint`).
- **Asset URL helper**: `theme.themeAssetUrl(relPath)` delegates to `settingsBackend.get_theme_asset_url(root.currentTheme, relPath)`.

### Safe Asset Resolution (`SettingsBackend.get_theme_asset_url`)
- Resolves `rel_path` relative to the directory containing `<theme_id>.json` (works for both built-in `themes/` and user `~/.pod_studio/themes/`).
- Rejects `..` segments and verifies `asset_path.resolve()` remains inside `base_dir.resolve()` (path traversal protection).
- Returns a `file:///` URI via `QUrl.fromLocalFile(...)`, or `""` if missing/invalid.

### Optional Visual Capabilities (`visuals` schema)
| Key | Rendered By | Notes |
|---|---|---|
| `fallbackColor` | `ThemeBackdropHost` | Solid backing shown only when `theme.enableTransparency === false`. |
| `baseGradients[]` | `ThemeGradientLayer` | `type: "linear"` (`Rectangle` + `Gradient`) or `type: "radial"` (`QtQuick.Shapes` `Shape` + `RadialGradient`, `preferredRendererType: Shape.GeometryRenderer`). No `Canvas`! |
| `layers[]` | `ThemeBackdropHost` | Ordered `Image` elements (`cache: true`, `smooth: true`, **no `mipmap`**). Supports `anchor` (`fill`, `bottom-fill`, `top-fill`, `top-left`, `top-right`, `bottom-left`, `bottom-right`, `top-center`, `bottom-center`, `center`, `left`, `right`), `widthRatio`, `heightRatio`, `xOffsetRatio`, `yOffsetRatio`, `fillMode` (`stretch`, `preserve-crop`, `preserve-fit`, `tile`), `opacity`, optional `z`, optional cached static `blur` (`layer.enabled` + `MultiEffect`), and optional `motion`. |
| `layers[].motion` | `ThemeBackdropHost` | Optional `{ driftXRatio, driftYRatio, durationMs, opacityMin, opacityMax, pulseDurationMs, orbitAngleDeg, orbitContinuous, orbitReverse, orbitPivotX, orbitPivotY, orbitDurationMs }`. Uses GPU `Translate` (`objectName: "layerDrift"`) and `Rotation` (`objectName: "layerOrbit"`) + native `NumberAnimation` / `SequentialAnimation`. Paused when `!visible || !animationsOn || Qt.application.state !== Qt.ApplicationActive`. |
| `overlays.grain` / `hatch` | `ThemeAtmosphereOverlay` | `{ enabled, source, opacity, tile }`. Mouse-transparent (`enabled: false`), cached tiled `Image`. |
| `overlays.vignette` | `ThemeAtmosphereOverlay` | `{ enabled, opacity, color }`. Four lightweight linear-gradient edge `Rectangle`s (no shaders/Canvas). |
| `effects.blur` | `ThemeBackdropHost` | `{ enabled, amount }`. Opt-in `MultiEffect` pass (disabled by default for performance). |
| `particles` | `ThemeParticleLayer` | `{ enabled, type, source, behindLayers, count, color, minSize, maxSize, minOpacity, maxOpacity, highlightEvery, highlightOpacity, minDurationMs, maxDurationMs, driftX, swayX, rotate, minSpinDeg, maxSpinDeg, swayRotDeg, halo, offscreenGapRatio, spawnXMin, spawnXMax, spawnYMin, spawnYMax, seed }`. Hard-capped at `48` particles; min duration floor is `800ms` (supports crisp rainfall as well as slow snow/petals/fluff). Optional `source` renders cached SVG/image sprites; `behindLayers: true` places particles at `z: 1.5` so they fall between background (`z: 0`) and foreground (`z >= 2`) layers. |

**Zero-cost gating**: Both `ThemeBackdropHost` and `ThemeAtmosphereOverlay` wrap their scene trees in a `Loader` gated on `hasVisuals` / `hasOverlays`. Themes without `visuals` (like **Glass**) allocate zero backdrop items, zero textures, and zero animations.

### Syntax Highlighting Theme Matching
`HighlighterEngine.py` loads syntax colors from every `themes/*.json`:
- Reads both top-level aliases (`keywords`/`synKeyword`, `functions`/`synFunction`, `strings`/`synString`, `numbers`/`synNumber`, `comments`/`synComment`, `types`/`synType`, `properties`/`synProperty`, `variables`/`synVariable`, `operators`/`accent`, `preprocessor`/`error`, `paren`, `bracket`, `brace`, `angle`, `semicolon`, `colon`, `current_line`/`synCurrentLine`, `selection`/`synSelection`) **and** an optional nested `"syntax": { ... }` object (which takes precedence if provided).
- Preserves Glass defaults for omitted `properties`/`variables` (`#7dd3fc` / `#9cdcfe`).
- `MultiLanguageHighlighter.set_theme()` calls `reload_themes()` if the requested theme ID isn't in `THEMES`, clears `self.formatted_blocks`, and calls `self.rehighlight()`.
- `EditorBackend.set_theme()` updates **all** open primary and split-pane highlighters (`tab_highlighters`, `sec_tab_highlighters`, `highlighter`, `sec_highlighter`), deduplicated by `id(hl)` and wrapped in `try/except RuntimeError` for disposed C++ objects. Newly registered tabs initialize with `self._get_active_theme_name()`.

---

## 3. Implementation Details

### Files Created
- `themes/alpine.json` (`7321` B) — Alpine Snowfall configuration and declarative `visuals`.
- `themes/assets/alpine/` (total ~`3.8 MB` on disk):
  - `cliff-left.png` (`704222` B) — cross-hatched left granite cliff wall (alpha-masked, zero rectangular seam).
  - `cliff-right.png` (`719524` B) — cross-hatched right granite cliff wall (alpha-masked).
  - `valley-far.png` (`870594` B) — distant receding misty alpine valley pass.
  - `ridge-left-fg.png` (`720834` B) — lower-left snow-dusted basalt massif.
  - `ridge-right-fg.png` (`720465` B) — lower-right snow-dusted basalt massif.
  - `mist-veil.png` (`24750` B) — high-contrast wispy 2D fBM upper chasm mist (animated).
  - `fog-band.png` (`44557` B) — high-contrast wispy 2D fBM horizon fog band (reused by both `midMist` and `lowerFog` — zero duplicate VRAM).
  - `ink-grain.png` (`120756` B) — 256×256 seamless monochrome manga-paper grain tile.
  - `ink-hatch.png` (`10902` B) — 256×256 seamless diagonal fine-nib pen hatch tile.
  - `mountains-far.svg` (`1658` B), `mountains-mid.svg` (`989` B), `ridge-left.svg` (`530` B) — lightweight QtSvg-safe atmospheric silhouette layers.
- `qml/components/theme/ThemeBackdropHost.qml`
- `qml/components/theme/ThemeGradientLayer.qml`
- `qml/components/theme/ThemeParticleLayer.qml`
- `qml/components/theme/ThemeAtmosphereOverlay.qml`

### Files Deleted
- `themes/dracula.json`, `themes/light.json`, `themes/midnight.json`, `themes/monokai.json`, `themes/nord.json`, `themes/obsidian.json`, `themes/paper.json`.

### Files Modified
| File | What Changed |
|---|---|
| `HighlighterEngine.py` | `DEFAULT_THEME = "glass"`; `load_themes()` supports `properties`/`synProperty`, `variables`/`synVariable`, and optional nested `syntax` dict; `set_theme()` calls `reload_themes()` if missing and clears `formatted_blocks` before `rehighlight()`. |
| `SettingsBackend.py` | Defaults changed from `"nord"` / `"obsidian.json"` to `_DEFAULT_THEME` / `glass.json`; added `_find_theme_file()` and `get_theme_asset_url(theme_id, rel_path)`; `get_available_themes()` supports `data["palette"]`, optional `windowBackdrop`, and removed stale deleted-theme category hardcoding. |
| `main.py` | `apply_window_glass_mode(enabled, blur_level=0.46, tint_rgb=0x141722)` & `set_glass_blur(blur_level, tint_rgb=0x141722)` accept optional theme-driven parameters while preserving Glass defaults; added `_resolve_theme_window_backdrop()` (converts `#RRGGBB` to Windows `ABGR` integer for `ACCENT_POLICY.GradientColor`); added `_get_active_theme_name()`; `register_text_area` / `register_secondary_text_area` initialize/sync highlighters to active theme; `set_theme()` updates all open tab & split highlighters safely; startup uses `_resolve_theme_window_backdrop()`. |
| `qml/Theme.qml` | Defaults changed from `"nord"`/`"obsidian"` to `"glass"`; added `themeVisuals`, `themeChrome`, `themeWindowBackdrop`, `themeAssetUrl()`; `setTheme()` syncs `currentTheme` to resolved `themeData.id`; `applyThemeData()` always resets optional capability dicts before applying keys (and skips them in the property copy loop). |
| `qml/main.qml` | Imported `"components/theme"`; mounted `ThemeBackdropHost` (`z: -1`) and `ThemeAtmosphereOverlay` (`z: 100`) inside `rootWindowFrame`; kept `glassNoiseOverlay` untouched for Glass; updated `rootWindowBorderOverlay` to also show when `theme.themeChrome.windowBorderVisible === true` using `theme.themeChrome.windowBorderColor`. |
| `qml/components/SettingsDialog.qml` | Updated hardcoded fallback `themeList` array to contain only `glass` and `alpine`. |
| `qml/components/TopMenuPopover.qml` | Replaced hardcoded neutral gray/white colors with theme-adaptive translucent vertical glass gradients (`tBase`, `tSurface`, `tAccent`, `tBright`, etc.), subtle horizontal `accent` sheen, top specular rim highlight, `noise.png` grain (`0.048`), subtle `#2e000000` backdrop dim, 3-layer soft drop shadow (`#1a000000`, `#26000000`, `#36000000`), and `#38000000` velvet inner veil so labels stay legible over bright syntax-highlighted code. |
| `ProjectCompletionEngine.py` | Optimized `_index_xml_file()`: streaming `ET.iterparse` + `m.clear()`, `sys.intern()` on repeated strings, `tuple` for `args`, local `seen` set for `type_members`, removed redundant library XML inserts into `_dot_access_counts` / `project_dot_accesses` (both original and `.lower()`), and added `time.sleep(0.006)` GIL yield between XML files. |

### Function / Property Names That Must Be Preserved
- Python: `EditorBackend.set_theme`, `EditorBackend.apply_window_glass_mode`, `EditorBackend.set_glass_blur`, `EditorBackend.register_text_area`, `EditorBackend.register_secondary_text_area`, `SettingsBackend.get_available_themes`, `SettingsBackend.get_theme_data`, `SettingsBackend.get_saved_theme_data`, `SettingsBackend.get_saved_theme_name`, `SettingsBackend.get_theme_asset_url`, `MultiLanguageHighlighter.set_theme`, `load_themes`, `reload_themes`.
- QML: `Theme.setTheme`, `Theme.applyThemeData`, `Theme.refreshAvailableThemes`, `Theme.themeAssetUrl`, `Theme.currentTheme`, `Theme.availableThemes`, `Theme.themeVisuals`, `Theme.themeChrome`, `Theme.themeWindowBackdrop`, `Theme.enableTransparency`, `Theme.enableAnimations`.

### Non-Obvious Code Dependencies & Gotchas
1. **`GradientStop` parent scoping in QML**: Inside `Gradient { GradientStop { color: ... } }`, `parent` refers to the `Gradient` (not the enclosing `Rectangle` or `Item`). Always reference an explicit `id` (e.g., `vigBox.vc`) instead of `parent.parent.vc`, or QML emits `Unable to assign [undefined] to QColor`.
2. **Dynamic `GradientStop` creation**: In `ThemeGradientLayer.qml`, always parent dynamically created `GradientStop` objects to `linGrad` / `radGrad` inside `Component.onCompleted` (never `createObject(null, ...)`), otherwise stops leak when themes switch.
3. **Windows `ACCENT_POLICY.GradientColor` byte order**: Uses `0xAABBGGRR` (ABGR), not RGB. `_resolve_theme_window_backdrop()` handles `#RRGGBB` → ABGR conversion; Glass's hardcoded `0x141722` path stays untouched.
4. **PySide6 `QQmlListProperty<QQuickTransform>`**: Cannot be indexed directly from Python. `layerDrift` has `objectName: "layerDrift"` so tests can query it with `findChild(QObject, "layerDrift")`.
5. **QML root `main.qml` vs `qml/main.qml`**: Only `qml/main.qml` is loaded by `main.py`. Do not edit root `main.qml`.
6. **PowerShell/Qt environment**: Windows shell is PowerShell 5.1 (no `&&`/`||`). When reading `QWindow` screenshots in Python scripts, import `PySide6.QtQuick.QQuickWindow` so `grabWindow()` resolves.

---

## 4. Visual Design System — Alpine / Snowfall

### Philosophy
Inspired by high-contrast monochrome seinen-ink alpine couloir illustration (jagged cross-hatched black rock walls enclosing a vast misty glacial valley with selective snow highlights). The theme is deliberately **NOT** a bright white theme, **NOT** a pasted wallpaper, and **NOT** neon-accented dark mode.

### Color Palette (`themes/alpine.json`)
| Role | Token | Value | Rationale |
|---|---|---|---|
| Window Root | `bgRoot` | `#00000000` | Lets Windows DWM dark acrylic blur (`blur: 0.42`, tint `#090c11`) show behind translucent layers. |
| Editor Surface | `bgEditor` | `#940a0d12` (~58% dark) | Sweet spot: dark and calm enough for effortless code legibility while letting moving mist & cliffs breathe through. |
| Sidebar | `bgSidebar` | `#62090c11` (~38% dark) | Enough contrast for Explorer filenames/icons over bright snow ledges while keeping left cliff vivid. |
| Header / Tab Bar | `bgHeader` | `#68090c10` (~41% dark) | Grounds top tabs while mountain tops peek through subtly. |
| Gutter | `bgPanel` | `#3e090c10` (~24% dark) | Integrates seamlessly into cliff edges without boxy separation. |
| Terminal | `bgTerminal` | `#78080a0e` (~47% dark) | High-contrast dark ink floor for shell output. |
| Popups | `bgPopup` | `#e80e1117` (~91% dark) | Menus/autocomplete remain razor-sharp. |
| Borders | `borderSubtle` / `Normal` / `Focus` | `#1ee2e8f0` / `#34e2e8f0` / `#8fd0e0f0` | Whisper-thin frosted monochrome hairlines (no harsh opaque boxes). |
| Text | `textBright` / `Primary` / `Secondary` / `Muted` | `#f1f5f9` / `#dde3ec` / `#a2adbd` / `#727d8e` | Cool bone-frost white and slate hierarchy. |
| Accent | `accent` / `Hover` / `Active` | `#b7cbe0` / `#d6e3f2` / `#89a3bd` | Restrained glacial frost-steel. |
| Syntax | `synKeyword` / `synFunction` / `synString` / `synNumber` / `synComment` / `synType` / `properties` / `variables` | `#e6eef8` / `#a6d0f2` / `#a8cfc0` / `#d4c7b7` / `#7e8b9e` / `#c8d9e8` / `#b4c6d9` / `#cfd9e6` | Monochrome-plus-mineral harmony: distinguishable at a glance without neon rainbow clash. |

### Layering, Transparency & Assets
Bottom-to-top inside `ThemeBackdropHost` (`z: -1`, behind all translucent IDE panels):
1. **Fallback**: `#080b10` solid rectangle (only visible when `enableTransparency === false`).
2. **Layer 1 (`baseGradients`)**: vertical dark vignette (`#d4080a0e → #8c0b0e14 → #960a0d12 → #de06080b`) prevents a bright desktop wallpaper behind the window from ever creating a flashbang; subtle radial `chasmGlow` (`opacity: 0.26`) provides upper-center glacial depth.
3. **Far snowfall (`targetPlane: "far"`)**: tiny slow specks behind the mid/foreground ridges.
4. **Distant valley & SVG silhouettes**: `mountains-far.svg` (`0.45`), `valley-far.png` (`0.78`).
5. **Upper chasm mist (`chasmMist`)**: `mist-veil.png` drifting `+0.11` X / `+0.025` Y (`12s`), pulsing opacity `0.48–0.74` (`9s`).
6. **Edge granite cliffs**: `cliff-left.png` (`0.80`, `top-left`, `0.45×0.95`) and `cliff-right.png` (`0.84`, `top-right`, `0.45×0.95`), framing the outer margins with ~80–84% ink rock opacity and feathered transparent inner silhouettes.
7. **Foreground snow ridges & dark basalt spurs**: `ridge-left-fg.png` (`0.76`), `ridge-right-fg.png` (`0.76`), `mountains-mid.svg` (`0.62`), `ridge-left.svg` (`0.68`).
8. **Counter-drifting horizon fog** (reuses cached `fog-band.png` — 0 extra VRAM):
   - `midMist`: `widthRatio: 1.32`, `xOffsetRatio: -0.16`, `driftXRatio: -0.12`, `durationMs: 14000`, `opacity: 0.36–0.62`.
   - `lowerFog`: `widthRatio: 1.32`, `xOffsetRatio: -0.16`, `driftXRatio: +0.12`, `durationMs: 11000`, `opacity: 0.48–0.74`.
   - **Why `1.32` / `-0.16`?** Guarantees `0.16 * width` overscan on both sides so `±0.12` horizontal drift never exposes a hard PNG edge.
   - **Why high-contrast fBM wisps?** Early low-contrast fog (`0.17` effective opacity over `58%` dark `bgEditor`) was visually invisible. Sharper `smoothstep(0.38..0.78)` tendrils + higher opacity + `11–14s` breeze make motion clearly readable without washing out code.
9. **Mid & near snowfall (`targetPlane: "mid"` / `"near"`)**: 34 total deterministic flakes (with whisper-faint halo circle on `near` plane — zero shader blur). Placed **inside** `ThemeBackdropHost` (behind IDE text) so particles never obscure code characters or intercept clicks.
10. **Top-level overlay (`ThemeAtmosphereOverlay`, `z: 100`, `enabled: false`)**: `ink-grain.png` (`0.055`), `ink-hatch.png` (`0.032`), and 4-edge vignette (`0.36`).

### Why `TopMenuPopover` Uses Layered Scrim + Shadow + Glass Gradients
Pure transparent gradients (`0.38–0.56` alpha) over syntax-highlighted code made menu text clash with code lines behind it. Raising the card gradient to `0.72 → 0.62 → 0.76`, adding a `#38000000` inner veil, a `#2e000000` backdrop dim, and a 3-rectangle soft drop shadow keeps the **glassy gradient aesthetic** derived from `appTheme` while ensuring crisp readability without expensive blur shaders.

---

## 5. Performance Considerations

### Verified Benchmarks
1. **Isolated 10× theme-switch memory test** (`ThemeBackdropHost` + `ThemeAtmosphereOverlay`, `mipmap` disabled):
   - Glass baseline: `88.1 MB WS / 95.6 MB PRIV`
   - First Alpine load: `131.7 MB WS / 155.2 MB PRIV`
   - After 10× switches (Glass): `118.8 MB WS / 142.2 MB PRIV`
   - After 10× switches (Alpine): `134.6 MB WS / 157.8 MB PRIV` (**`+2.6 MB PRIV` across 10 full switches** — no runaway leak; cached pixmaps make repeat switches instant).
   - Removing `mipmap: true` on `ThemeBackdropHost` `Image` layers dropped Alpine peak `PRIV` from `165.6 → 157.8 MB`.
2. **Startup RAM spike fix (`ProjectCompletionEngine._index_xml_file`)** — measured with `profile_startup_ram.py` on restored 7-tab Unity workspace (`C:\Users\Dgx\Genocide`, `lsp=0`):
   - `after engine.load("qml/main.qml")`: `5.91s · 340.9 WS · 306.5 PRIV · pk 96.7 PY` → **`4.15s · 231.4 WS · 195.0 PRIV · pk 47.7 PY`**
   - `tick 0` (7 tabs restored): `8.84s · 420.9 WS · 440.0 PRIV` → **`5.89s · 367.7 WS · 382.7 PRIV`**
   - `tick 7` (XML indexing): `565.8 WS · 584.5 PRIV · 116.0 PY` → **`451.7 WS · 475.9 PRIV · 77.2 PY`**
   - `tick 10` (settled): `563.9 WS · 585.3 PRIV · pk 119.7 PY` → **`476.1 WS · 501.5 PRIV · pk 89.4 PY`**

### Rules to Keep Memory & CPU Low
- **Do not** use full-viewport `Canvas` items for themes, fog, gradients, or particles (previously caused massive resize memory leaks in POD Studio; see `POD_STUDIO_FINAL_PERFORMANCE_REPORT.md`).
- **Do not** enable `mipmap: true` on large near-1:1 panel artwork layers.
- **Do not** apply `MultiEffect` blur continuously across the live editor or every popover (only `ThemeSettingsModal` uses a one-shot downsampled `live: false` capture).
- **Do not** add JS `Timer` loops for particles or fog; use native GPU `NumberAnimation` / `Translate` and pause when `!visible || !animationsOn || Qt.application.state !== Qt.ApplicationActive`.
- **Keep `Loader` gating** on `ThemeBackdropHost` and `ThemeAtmosphereOverlay` so simple themes pay zero overhead.
- **Reuse cached textures** (like `fog-band.png` used for both `midMist` and `lowerFog`).

---

## 6. Current Project State

### Fully Implemented
- Obsolete themes removed; `glass.json` preserved byte-for-byte; `DEFAULT_THEME` and all missing-theme fallbacks point to `glass`.
- Reusable data-driven theme engine (`ThemeBackdropHost`, `ThemeGradientLayer`, `ThemeParticleLayer`, `ThemeAtmosphereOverlay`, `Theme.qml`, `SettingsBackend.get_theme_asset_url`, `main.py` DWM backdrop resolution).
- **Alpine Snowfall** theme (`themes/alpine.json` + 12 assets in `themes/assets/alpine/`): layered ink rock cliffs, receding misty valley, SVG silhouettes, drifting/pulsing multi-layer fog, 3-plane parallax snowfall, ink grain & hatch overlays, edge vignette, monochrome frost syntax colors.
- Full multi-tab + split-pane syntax highlighting sync across theme switches (including `properties`, `variables`, and optional nested `syntax` dict).
- Theme-adaptive glassy gradient `TopMenuPopover.qml` with dark velvet veil, backdrop dim, and 3-layer soft shadow.
- `ProjectCompletionEngine._index_xml_file()` streaming/interning/dedupe optimization (`-88 to -114 MB WS` during startup indexing).

### Known Limitations & Open Items
- **Qt 6.8 verification gap**: Local machine only has Python 3.15.2 / PySide6 6.12.0; re-verify on the target `PySide6==6.8.*` environment before release.
- **`extensions/csharp/main.py` line 107**: Still creates ~`23,888` `(c.lower(), p_name.lower())` tuples in `engine.member_types` (~`1.6 MB` traced) on Unity workspaces. Not yet trimmed.
- **`ThemeSettingsModal` category tab UX**: `glass.json` has no explicit `"category"` field so it classifies as `"gradients"`, while `alpine.json` has `"category": "theme"`. Opening the Theme modal shows the active category's tab; switching tabs shows the other theme (clicking `Plain` shows both because `filteredThemes` falls back to `allThemes` when empty). `SettingsDialog.qml` shows both themes together in a single grid.
- **Unmodified popups/menus**: Other menus (`ExplorerPanel` context menu, `StatusBar` language menu, `SettingsDialog`) still use their existing `bgPopup` styling; only `TopMenuPopover` was redesigned to the glassy gradient style.
- **Visual/manual smoke test on live Windows desktop blur**: `grabWindow()` tests composite over a simulated dark slate gradient; real DWM acrylic transparency behind `alpine` and `glass` should be visually spot-checked over bright and dark desktop wallpapers.

---

## 7. Rules for Future Development

### Preserve
- Existing IDE layout, editor functionality, and shortcuts.
- `themes/glass.json` untouched and Glass's exact DWM path (`blur_level=0.46`, `tint_rgb=0x141722`) and `glassNoiseOverlay`.
- Existing theme architecture (`themes/*.json` → `SettingsBackend` → `Theme.qml` → `ThemeBackdropHost` / `ThemeAtmosphereOverlay`).
- Existing function/property names listed in Section 3.
- Data-driven separation of theme config (`themes/*.json`), visual assets (`themes/assets/<id>/`), and rendering components (`qml/components/theme/`).

### Avoid
- Hardcoding theme-name checks (like `if (theme.currentTheme === "alpine")`) inside generic IDE or renderer components.
- Creating duplicate theme registries, duplicate loaders, or hardcoded fallback lists of removed themes.
- Using `Canvas`, per-component `MultiEffect` blurs, `mipmap: true` on full-panel images, or JS `Timer`s for visual atmosphere.
- Introducing bright full-window white backgrounds on dark atmospheric themes (always keep a dark translucent base wash / vignette behind bright artwork).
- Relying on `parent.parent` inside `GradientStop` or parenting dynamic QML objects to `null`.
- Double-painting translucent fills on nested chrome (keep `EditorTabBar` inactive tabs, `ExplorerPanel` header, `CodeMinimap`, and `AppHeader` corner fill single-pass/transparent — already fixed across `AppHeader.qml`, `EditorTabBar.qml`, `EditorArea.qml`, `ExplorerPanel.qml`, and `CodeMinimap.qml`).

### User Visual Quality & Layering Preferences (Lessons Established Across 9 Themes)
1. **Generate separate high-resolution layers — NOT a single flat photo and NOT low-res crops**:
   - When building a rich scenic theme (e.g., **Silver Moon / Pampas**, **Misty Sakura**), generate **each depth plane individually** with `image-generator` (e.g., sky/moon bg, distant house, back grass, hero subject, front grass) so every layer has full crisp resolution and genuine parallax depth.
   - Generate **one layer at a time** (sequential subagent calls) to avoid triggering HTTP 503 capacity bursts.
   - Isolate dark foreground subjects (houses, characters, branches, skyscrapers) on a solid flat pale grey background (`#e6e7e5`), and isolate pale/white subjects (*susuki* pampas grass) on a solid flat dark charcoal-slate background (`#182530`). Extract with edge flood-fill (for enclosed subjects) or smoothstep color-distance keying (for wispy grass/feathers), then apply a subtle unified twilight color grade so all layers belong to the same lighting environment.
2. **No cartoony SVGs for high-detail photographic subjects**:
   - Do **not** draw hand-coded SVG houses, trees, people, or detailed pampas plumes to replace a rich photograph — use generated raster layers. Reserve SVGs for simple crisp accents (diagonal rain streaks, single sakura petals, spider-lily sprites, thin minimalist meadow grass silhouettes).
3. **No dizzying duplicate-image sliding & no fake pasted light overlays**:
   - Never slice and horizontally slide copies of the **same** photo on top of itself — that creates double-image ghosting and feels dizzy.
   - Never hand-paint guessed glowing window rectangles or hard-edged triangular lamp cones over real photographs — either match seamlessly in generation or keep the real scene clean and pure.
4. **Scenic opacity vs. IDE opacity**:
   - Render scenic background environments at full visibility (`opacity: 1.0`) unless a specific layer is intentional mist/haze. **Only the IDE panels** (`bgEditor`, `bgSidebar`, `bgHeader`, `bgTerminal`) should be translucent so the artwork breathes clearly through.
5. **Syntax highlighting must reflect the theme's real palette**:
   - Pull authentic accent colors straight from the scene itself (e.g., forest green `#7ec296` + firefly lime `#d4e6a3` in Midnight Meadow, dusty sakura pink `#943456` / `#a64362` in Misty Sakura, crimson traffic light `#e8636d` + streetlamp cyan `#6cc8e8` in NYC / After Hours, monochrome silver/ivory in Orbital Silence).
   - On mid-tone / light themes like **Misty Sakura**, darken syntax colors slightly (~12%) for crisp, comfortable reading.
6. **Calm, natural animation pacing & visibility**:
   - Keep motion peaceful and unhurried (e.g., continuous 360° planet spin at `280s` with opposite sunrise flare at `140s`, gentle grass sway `7.6–11s`, slow drifting valley/canyon mist `18–24s`).
   - For sparse falling particles (like sakura petals or pampas fluff), use `highlightEvery` / `highlightOpacity` (e.g., 1 out of every 5 petals at `0.80` opacity) so particles stay legible without overwhelming the editor.
7. **Developer Reload & Overlays**:
   - `reloadWindow()` in `qml/main.qml` calls `theme.reloadActiveTheme()` (in `qml/Theme.qml`), which increments `assetRevision` (`?v=` cache-busting on `themeAssetUrl`), refreshes `availableThemes`, resets/reapplies `themeVisuals`, and syncs `HighlighterEngine` + DWM backdrop across all open tabs.
   - `FileLauncherOverlay.qml` uses the same theme-adaptive glassy gradients as `TopMenuPopover.qml`, reliable deferred blur capture (`_refreshBackdrop()`), and a subtle 12% 4-edge inner shadow.

---

## 8. Future Theme Development

To add a new theme (e.g., `ember`):

1. **Create `themes/assets/ember/`** with any optional PNG/SVG assets. Keep PNGs reasonably sized (e.g., `<= 1280px` wide) and use true alpha feathering so there are no hard rectangular borders. Ensure SVGs are QtSvg-compatible (no CSS filters, `<feTurbulence>`, or complex `<mask>`).
2. **Create `themes/ember.json`**:
   ```json
   {
     "id": "ember",
     "name": "Ember Night",
     "type": "dark",
     "category": "theme",
     "color": "#120c0a",
     "palette": ["#120c0a", "#5c2b1e", "#f2a679"],
     "bgRoot": "#00000000",
     "bgHeader": "#68120c0a",
     "bgPanel": "#3e120c0a",
     "bgEditor": "#94120c0a",
     "bgSidebar": "#62120c0a",
     "bgTerminal": "#780e0908",
     "bgSurface": "#2e1c1411",
     "bgSurfaceHover": "#1af2c7a8",
     "bgSurfaceActive": "#28f2c7a8",
     "bgSelected": "#32c47a52",
     "bgInput": "#52120c0a",
     "bgPopup": "#e8160f0c",
     "borderSubtle": "#1ef2c7a8",
     "borderNormal": "#34f2c7a8",
     "borderFocus": "#8ff2a679",
     "textPrimary": "#efe4dc",
     "textSecondary": "#b8a396",
     "textMuted": "#847065",
     "textDisabled": "#594b43",
     "textBright": "#fff6f0",
     "accent": "#f2a679",
     "accentHover": "#f7c29f",
     "accentActive": "#c7784c",
     "accentMuted": "#2cf2a679",
     "terminalPrompt": "#f2a679",
     "success": "#a8c4a2",
     "warning": "#e6be7e",
     "error": "#e08479",
     "info": "#9fc0dc",
     "syntax": {
       "keywords": "#f2a679",
       "functions": "#f5c89e",
       "strings": "#b7c9a3",
       "numbers": "#e0b38e",
       "comments": "#877267",
       "types": "#e8c4b0",
       "properties": "#d9b09a",
       "variables": "#efe4dc",
       "operators": "#c9b3a4",
       "preprocessor": "#d99182"
     },
     "windowBackdrop": { "enabled": true, "blur": 0.42, "tint": "#120c0a" },
     "chrome": { "windowBorderVisible": true, "windowBorderColor": "#2ef2c7a8" },
     "visuals": {
       "fallbackColor": "#120c0a",
       "baseGradients": [
         {
           "id": "vignette", "type": "linear", "orientation": "vertical", "opacity": 1.0,
           "stops": [
             { "position": 0.0, "color": "#d4120c0a" },
             { "position": 0.5, "color": "#881a100c" },
             { "position": 1.0, "color": "#de0a0605" }
           ]
         }
       ],
       "layers": [
         {
           "id": "haze", "source": "assets/ember/haze.png",
           "anchor": "bottom-left", "widthRatio": 1.32, "heightRatio": 0.36,
           "xOffsetRatio": -0.16, "yOffsetRatio": -0.01, "fillMode": "stretch", "opacity": 0.5,
           "motion": { "driftXRatio": 0.10, "driftYRatio": 0.01, "durationMs": 14000, "opacityMin": 0.38, "opacityMax": 0.62, "pulseDurationMs": 10000 }
         }
       ],
       "overlays": {
         "grain": { "enabled": true, "source": "assets/ember/grain.png", "opacity": 0.05, "tile": true },
         "vignette": { "enabled": true, "opacity": 0.35, "color": "#080504" }
       },
       "effects": { "blur": { "enabled": false, "amount": 0.0 } },
       "particles": {
         "enabled": true, "type": "embers", "count": 28, "color": "#f2a679",
         "minSize": 1.4, "maxSize": 3.4, "minOpacity": 0.18, "maxOpacity": 0.58,
         "minDurationMs": 11000, "maxDurationMs": 22000, "driftX": 30, "swayX": 14
       }
     }
   }
   ```
3. **No QML or Python edits required.** Restart POD Studio (or trigger theme refresh); `SettingsBackend.get_available_themes()` and `HighlighterEngine.load_themes()` auto-discover the new JSON file, `ThemeBackdropHost` / `ThemeAtmosphereOverlay` render its layers, `TopMenuPopover` adopts its translucent gradient sheen, and `main.py` applies its `windowBackdrop` and syntax colors across all open tabs.

### Current Engine Limitations for New Themes
- `ThemeParticleLayer` currently drifts particles **downward** (`y: -14 → height + 14`) only; upward motion (e.g., rising embers/bubbles) would require adding an optional `direction` field (`"up"` / `"down"`).
- `ThemeGradientLayer` radial gradients use `radius` (circular); elliptical stretching (`radiusX` vs `radiusY`) is not currently applied to the `Shape`.
- `ThemeBackdropHost` `layers[]` support `driftX`/`driftY` oscillation and `opacity` pulsing only (no continuous wrapping scroll or rotation).

---

## 9. Critical Context

- **Asset generation provenance**: Alpine's initial procedural `QPainter` polygon/linework draft looked too geometric and was discarded. The shipped `cliff-left.png`, `cliff-right.png`, `valley-far.png`, `ridge-left-fg.png`, and `ridge-right-fg.png` were extracted via silhouette-aware alpha masking, median/mean vertical edge smoothing, and cool monochrome tone compression (capping snow highlights below blinding `#FFFFFF`) from two bespoke 16:9 monochrome seinen-ink illustrations (`seinen_mountain_chasm_dark_bg_v2_1798124746631.jpg` and `seinen_alpine_ridge_16x9_1798124649586.jpg`). `mist-veil.png` and `fog-band.png` are generated with smooth 2D multi-octave value noise (`smoothstep(0.38..0.78)`), not strokes.
- **Why syntax highlighting previously appeared inconsistent on theme switch**: `main.py`'s `set_theme()` only updated `self.highlighter` and `self.sec_highlighter`, leaving background tabs in `tab_highlighters` / `sec_tab_highlighters` on the old theme, and newly opened tabs always constructed `MultiLanguageHighlighter` with `DEFAULT_THEME` instead of the active theme. Both bugs are now fixed.
- **Why startup RAM spiked 370 → 650 MB even without Alpine**: Confirmed by `tracemalloc` to be `ProjectCompletionEngine._index_xml_file()` eagerly parsing Unity/C# `.xml` docs and duplicating ~400k dicts/strings/Counters across `project_dot_accesses` and `_dot_access_counts`. Fixed in `ProjectCompletionEngine.py` (`-88 to -114 MB WS`, `-30%` faster startup).
- **Verification scratch scripts** (persisted outside repo in `<appDataDir>\brain\cd57bda1-ff6f-412c-90c5-08e6035bc7c5\scratch\`):
  - `extract_alpine_layers.py` — reproducible PNG layer/mist extractor.
  - `verify_alpine.py` — full-app screenshot & RAM capture (restores `~/.pod_studio/settings.json`).
  - `bench_theme_switch.py` — isolated 10× Alpine ↔ Glass memory leak check.
  - `verify_fog_and_syntax.py` — asserts live GPU fog drift and multi-tab + nested `syntax` dict sync.
  - `profile_startup_ram.py` — startup WS/PRIV/Python heap profiler.
