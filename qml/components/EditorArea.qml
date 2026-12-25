import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "LanguageRegistry.js" as LanguageRegistry
import "SnippetManager.js" as SnippetManager
import "."

Item {
    id: root

    property var theme: null
    readonly property int _defaultEditorFontSize: 13
    readonly property int _uiFontSize: 11
    readonly property int _uiFontSizeSm: 12

    // Tab and Document Model
    // NOTE (QML ListModel role schema): Roles present in the first appended item lock which
    // `model.<role>` names are exposed to Repeater delegates (later roles read as `undefined`
    // via `model.*`, even though `tabModel.get(i).<role>` still works).
    // - Custom extensions (video players, dashboards, etc.) reuse `isCustomExtensionTab` +
    //   `languageId: "extension"` + `extensionTabData` — do NOT add a new bool for them.
    // - If adding a new built-in non-code tab type, add its bool to EVERY `tabModel.append(...)`
    //   call in this file and include it in `tabPane.isSpecialNonCodeTab` (below).
    ListModel {
        id: tabModel
    }
    property alias tabModel: tabModel

    property int activeTabIndex: -1
    onActiveTabIndexChanged: {
        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
            functionHoverTooltip.hide();
        }
        if (tabModel.count > 0 && typeof sessionSaveDebounceTimer !== "undefined" && sessionSaveDebounceTimer) {
            sessionSaveDebounceTimer.restart();
        }
        if (typeof foldAnalysisTimer !== "undefined" && foldAnalysisTimer) {
            foldAnalysisTimer.restart();
        }
    }
    property alias tabCount: tabModel.count
    property int dirtyVersion: 0
    readonly property var currentTab: {
        var _ = dirtyVersion;
        return (activeTabIndex >= 0 && tabModel.count > activeTabIndex) ? tabModel.get(activeTabIndex) : null;
    }
    onCurrentTabChanged: {
        if (root.currentTab && root.currentTab.isExtensionDetails && typeof extensionDetailsView !== "undefined" && extensionDetailsView) {
            extensionDetailsView.extensionData = root.currentTab.extensionData;
        }
    }
    property string activeFilePath: currentTab ? (currentTab.path || "") : ""
    property string activeFileName: currentTab ? (currentTab.title || "") : ""
    readonly property bool isCurrentFileDirty: {
        var _ = dirtyVersion;
        return (currentTab && currentTab.isDirty === true);
    }
    property string currentLanguage: currentTab ? (currentTab.languageName || "Plain Text") : "Plain Text"
    property string currentLanguageId: currentTab ? (currentTab.languageId || "text") : "text"
    property var extraCursors: [] // Array of character indices for Multi-Cursor editing
    property var multiCursorUndoStack: []
    property var multiCursorRedoStack: []
    property bool copiedWholeLine: false
    property string clipboardWholeLineText: ""
    property bool autocompleteDismissed: false

    function handleEditorCopy(area) {
        if (!area) return;
        var sStart = area.selectionStart;
        var sEnd = area.selectionEnd;
        var hasSel = (sStart !== undefined && sEnd !== undefined && sStart !== sEnd);
        if (!hasSel) {
            var docT = area.text;
            var cPos = area.cursorPosition;
            var lStart = docT.lastIndexOf("\n", cPos - 1) + 1;
            var lEnd = docT.indexOf("\n", cPos);
            if (lEnd === -1) lEnd = docT.length;
            var lineCopy = docT.substring(lStart, lEnd) + "\n";
            root.copiedWholeLine = true;
            root.clipboardWholeLineText = lineCopy;
            if (typeof backend !== "undefined" && backend && backend.set_clipboard_text) {
                backend.set_clipboard_text(lineCopy);
            } else {
                area.select(lStart, lEnd < docT.length ? lEnd + 1 : lEnd);
                area.copy();
                area.deselect();
                area.cursorPosition = cPos;
            }
        } else {
            root.copiedWholeLine = false;
            root.clipboardWholeLineText = "";
            area.copy();
        }
    }

    function handleEditorCut(area) {
        if (!area) return;
        var xStart = area.selectionStart;
        var xEnd = area.selectionEnd;
        var hasXSel = (xStart !== undefined && xEnd !== undefined && xStart !== xEnd);
        if (!hasXSel) {
            var docT = area.text;
            var cPos = area.cursorPosition;
            var lStart = docT.lastIndexOf("\n", cPos - 1) + 1;
            var lEnd = docT.indexOf("\n", cPos);
            if (lEnd === -1) lEnd = docT.length;
            var cutEnd = (lEnd < docT.length && docT.charAt(lEnd) === "\n") ? lEnd + 1 : lEnd;
            var lineCut = docT.substring(lStart, cutEnd);
            if (!lineCut.endsWith("\n")) lineCut += "\n";
            root.copiedWholeLine = true;
            root.clipboardWholeLineText = lineCut;
            if (typeof backend !== "undefined" && backend && backend.set_clipboard_text) {
                backend.set_clipboard_text(lineCut);
            } else {
                area.select(lStart, cutEnd);
                area.copy();
            }
            area.remove(lStart, cutEnd);
            area.cursorPosition = Math.min(lStart, area.length);
        } else {
            root.copiedWholeLine = false;
            root.clipboardWholeLineText = "";
            area.cut();
        }
    }

    function handleEditorPaste(area) {
        if (!area) return;
        var selS = area.selectionStart;
        var selE = area.selectionEnd;
        var hasSel = (selS !== undefined && selE !== undefined && selS !== selE);

        var currentSysClipboard = (typeof backend !== "undefined" && backend && backend.get_clipboard_text) ? backend.get_clipboard_text() : "";
        var normSys = (currentSysClipboard || "").replace(/\r\n/g, "\n");
        var normWhole = (root.clipboardWholeLineText || "").replace(/\r\n/g, "\n");
        if (root.copiedWholeLine && normWhole && normSys && normSys !== normWhole) {
            root.copiedWholeLine = false;
            root.clipboardWholeLineText = "";
        }

        if (!hasSel && root.copiedWholeLine && root.clipboardWholeLineText) {
            var dText = area.text;
            var curP = area.cursorPosition;
            var lineSt = dText.lastIndexOf("\n", curP - 1) + 1;
            area.insert(lineSt, root.clipboardWholeLineText);
            area.cursorPosition = lineSt;
        } else {
            area.paste();
        }
    }
    property var activeSnippetStops: []
    property int activeSnippetStopIndex: -1
    property var selectionOccurrences: []

    property alias quickOpenPalette: quickOpenPalette

    function openQuickOpen() {
        if (quickOpenPalette) quickOpenPalette.openQuickOpen();
    }
    function openCommandPalette() {
        if (quickOpenPalette) quickOpenPalette.openCommands();
    }

    Shortcut {
        sequence: "Ctrl+P"
        onActivated: quickOpenPalette.openQuickOpen()
    }

    Shortcut {
        sequence: "Ctrl+Shift+P"
        onActivated: quickOpenPalette.openCommands()
    }

    Shortcut {
        sequence: "Ctrl+G"
        onActivated: quickOpenPalette.openGotoLine(root.cursorLine)
    }

    // Split Window / Dual Editor Properties
    property bool isSplitEditor: false
    onIsSplitEditorChanged: {
        if (!isSplitEditor && typeof backend !== "undefined" && backend && backend.unregister_text_area && typeof secCodeTextArea !== "undefined" && secCodeTextArea) {
            backend.unregister_text_area(secCodeTextArea);
        }
    }
    property real splitRatio: 0.5
    property int secondaryTabIndex: -1
    property var secondaryTabFileIds: []
    readonly property var secondaryTab: (secondaryTabIndex >= 0 && tabModel.count > secondaryTabIndex) ? tabModel.get(secondaryTabIndex) : null

    function isTabInSplitView(fileId) {
        return Boolean(fileId && secondaryTabFileIds && secondaryTabFileIds.indexOf(fileId) !== -1);
    }

    function _findTabIndexByFileId(fid) {
        if (!fid) return -1;
        for (var i = 0; i < tabModel.count; i++) {
            var t = tabModel.get(i);
            if (t && t.fileId === fid) return i;
        }
        return -1;
    }

    function closeSplitTab(index) {
        if (index < 0 || index >= tabModel.count) return;
        var t = tabModel.get(index);
        var fid = t ? (t.fileId || "") : "";
        var nextIds = [];
        var list = root.secondaryTabFileIds || [];
        for (var i = 0; i < list.length; i++) {
            if (list[i] !== fid && root._findTabIndexByFileId(list[i]) !== -1) {
                nextIds.push(list[i]);
            }
        }
        root.secondaryTabFileIds = nextIds;
        if (nextIds.length === 0) {
            root.isSplitEditor = false;
            root.secondaryTabIndex = -1;
            return;
        }
        if (root.secondaryTabIndex === index) {
            var fallbackIdx = root._findTabIndexByFileId(nextIds[0]);
            root.secondaryTabIndex = fallbackIdx;
            root.syncSecondaryEditor();
        }
    }
    property string secondaryLanguageId: secondaryTab ? (secondaryTab.languageId || "text") : "text"
    property int secondaryTotalLineCount: secondaryTab && secondaryTab.content ? Math.max(1, secondaryTab.content.split("\n").length) : 1

    Shortcut {
        sequence: "Ctrl+\\"
        onActivated: root.toggleSplitEditor()
    }

    function getActiveEditorContent() {
        if (root.activeEditorPane && root.activeEditorPane.codeTextArea) {
            return root.activeEditorPane.codeTextArea.text;
        }
        if (root.currentTab) {
            return root.currentTab.content || "";
        }
        return "";
    }
    function setActiveEditorContent(val) {
        if (root.currentTab) {
            root.currentTab.content = val;
            tabModel.setProperty(root.activeTabIndex, "content", val);
        }
        if (root.activeEditorPane && root.activeEditorPane.codeTextArea) {
            root.activeEditorPane.codeTextArea.text = val;
        }
    }
    function dispatchEditorKey(key, modifiers, text) {
        if (root.activeEditorPane && root.activeEditorPane.handleEditorKey) {
            var ev = {
                key: key,
                modifiers: modifiers !== undefined ? modifiers : Qt.NoModifier,
                text: text || "",
                accepted: false
            };
            root.activeEditorPane.handleEditorKey(ev);
            return ev.accepted;
        }
        return false;
    }

    function setActiveEditorCursorPosition(pos) {
        if (root.activeEditorPane && root.activeEditorPane.codeTextArea) {
            root.activeEditorPane.codeTextArea.cursorPosition = pos;
        }
    }

    function setEditorZoom(newSize) {
        if (typeof theme !== "undefined" && theme) {
            theme.editorFontSize = newSize;
        }
    }

    property bool isSyncingSecondary: false
    property bool isFormatting: false
    property int formatRequestSeq: 0
    property string activeFormatReqId: ""
    property int pendingCloseTabIndex: -1
    property var currentDiagnostics: []
    property int diagnosticsVersion: 0
    property int hoverRequestSeq: 0
    property var pendingHoverContext: null
    property var _langKeywordsCache: ({})

    function _applyHoverResult(res, p) {
        if (!p || !p.area) return;
        var area = p.area;
        if (res && res.found) {
            area.hoverWordStart = p.wordStart;
            area.hoverWordEnd = p.wordEnd;
            var r = area.positionToRectangle(p.wordStart);
            var pt = area.mapToItem(p.container, r.x, r.y);
            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
                functionHoverTooltip.showAt(pt.x, pt.y, res.symbol, res.title, res.doc, res.kind, p.container.width, p.container.height, r.height, res.args);
            }
        } else {
            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && !functionHoverTooltip.isMouseOver) {
                functionHoverTooltip.hide();
                area.hoverWordStart = -1;
                area.hoverWordEnd = -1;
            }
        }
    }

    Connections {
        target: (typeof backend !== "undefined" && backend) ? backend : null
        function onDiagnosticsUpdated(problems) {
            root.currentDiagnostics = problems || [];
            root.diagnosticsVersion++;
        }
        function onCompletionsReceived(items) {
            root.showCompletions(items);
        }
        function onHoverInfoReceived(reqId, res) {
            if (reqId !== root.hoverRequestSeq) return;
            var p = root.pendingHoverContext;
            root.pendingHoverContext = null;
            root._applyHoverResult(res, p);
        }
        function onFormattingCompleted(reqId, filePath, success, formattedCode, message, available, extensionId) {
            if (root.activeFormatReqId !== "" && reqId !== root.activeFormatReqId) {
                return;
            }
            root.isFormatting = false;
            root.activeFormatReqId = "";

            if (!root.codeTextArea) return;
            var currentText = root.codeTextArea.text;

            if (available === false) {
                if (typeof smartInstallDialog !== "undefined" && smartInstallDialog && smartInstallDialog.isOpen) {
                    if (smartInstallDialog.dialogState === "retrying" || smartInstallDialog.dialogState === "installing") {
                        smartInstallDialog.reportRetryResult(false, message || ("No formatter installed for " + (root.currentLanguageId || "this language") + "."));
                        return;
                    }
                }

                var langName = root.currentLanguageId || "this language";
                var extStr = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
                var installCtx = null;
                if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.create_smart_install_context) {
                    installCtx = extensionManager.create_smart_install_context(
                        "Format " + (root.currentLanguageId || extStr || "document"),
                        "formatter",
                        root.currentLanguageId,
                        root.activeFilePath || root.activeFileName,
                        "",
                        langName + " formatter",
                        0,
                        "",
                        message || ("No formatter installed for " + (root.currentLanguageId || extStr || "this language") + "."),
                        "No formatter installed for " + (root.currentLanguageId || extStr || "this language") + ".",
                        "Missing formatter tool",
                        langName + " formatter",
                        "format"
                    );
                }

                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification(
                        message || ("No formatter installed for " + (root.currentLanguageId || extStr || "this language") + "."),
                        "warning",
                        "Formatter",
                        10000,
                        "Smart Install",
                        function() {
                            console.log("[SmartInstall] Smart Install clicked");
                            if (typeof smartInstallDialog !== "undefined" && smartInstallDialog) {
                                if (installCtx) {
                                    smartInstallDialog.openContext(installCtx);
                                } else if (extensionManager && extensionManager.suggest_smart_install) {
                                    smartInstallDialog.openProposal(extensionManager.suggest_smart_install("formatter", langName + " formatter", root.currentLanguageId, extStr, root.activeFilePath || root.activeFileName));
                                }
                            }
                        },
                        "Close",
                        function() {}
                    );
                }
                return;
            }

            if (!success) {
                if (typeof smartInstallDialog !== "undefined" && smartInstallDialog && smartInstallDialog.isOpen) {
                    if (smartInstallDialog.dialogState === "retrying" || smartInstallDialog.dialogState === "installing") {
                        smartInstallDialog.reportRetryResult(false, message || "Formatting failed.");
                        return;
                    }
                }
                if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.report_retry_result) {
                    extensionManager.report_retry_result(root.currentLanguageId || "formatter", false, message || "Formatting failed.");
                }

                var errLang = root.currentLanguageId || "this language";
                var errExt = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
                var errCtx = null;
                if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.create_smart_install_context) {
                    errCtx = extensionManager.create_smart_install_context(
                        "Format " + (root.currentLanguageId || errExt || "document"),
                        "formatter",
                        root.currentLanguageId,
                        root.activeFilePath || root.activeFileName,
                        "",
                        errLang + " formatter",
                        1,
                        "",
                        message || "Formatting failed.",
                        message || "Formatting failed.",
                        "Formatter execution failed",
                        errLang + " formatter",
                        "format"
                    );
                }

                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification(
                        message || "Formatting failed.",
                        "error",
                        "Formatter",
                        10000,
                        "Smart Install",
                        function() {
                            console.log("[SmartInstall] Smart Install clicked");
                            if (typeof smartInstallDialog !== "undefined" && smartInstallDialog) {
                                if (errCtx) {
                                    smartInstallDialog.openContext(errCtx);
                                } else if (extensionManager && extensionManager.suggest_smart_install) {
                                    smartInstallDialog.openProposal(extensionManager.suggest_smart_install("formatter", errLang + " formatter", root.currentLanguageId, errExt, root.activeFilePath || root.activeFileName));
                                }
                            }
                        },
                        "Close",
                        function() {}
                    );
                }
                return;
            }

            if (typeof smartInstallDialog !== "undefined" && smartInstallDialog && smartInstallDialog.isOpen) {
                if (smartInstallDialog.dialogState === "retrying" || smartInstallDialog.dialogState === "installing") {
                    smartInstallDialog.reportRetryResult(true, "");
                }
            }
            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.report_retry_result) {
                extensionManager.report_retry_result(root.currentLanguageId || "formatter", true, "");
            }

            var formattedText = formattedCode || currentText;
            if (formattedText === currentText) {
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification(message || "Document is already formatted.", "info", "Formatter", 2500);
                }
                return;
            }

            var curLine = root.cursorLine;
            var curCol = root.cursorColumn;
            var oldScrollX = editorFlickable ? editorFlickable.contentX : 0;
            var oldScrollY = editorFlickable ? editorFlickable.contentY : 0;

            var oldTextBeforeFormat = root.codeTextArea ? root.codeTextArea.text : "";
            var applied = false;
            if (typeof backend !== "undefined" && backend && backend.apply_formatted_text) {
                applied = backend.apply_formatted_text(root.codeTextArea, formattedText);
            }
            if (!applied && root.codeTextArea) {
                root.codeTextArea.text = formattedText;
            }

            // Mark document dirty only if formatting actually changed the text
            if (formattedText !== oldTextBeforeFormat) {
                if (root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count) {
                    tabModel.setProperty(root.activeTabIndex, "isDirty", true);
                }
                root.dirtyVersion++;
            }

            // Restore cursor position by line and column in formatted text
            var newLines = formattedText.split("\n");
            var targetLine = Math.min(curLine, newLines.length);
            var newCharPos = 0;
            for (var l = 0; l < targetLine - 1; l++) {
                newCharPos += newLines[l].length + 1;
            }
            if (targetLine - 1 < newLines.length) {
                newCharPos += Math.min(curCol - 1, newLines[targetLine - 1].length);
            }
            if (root.codeTextArea) {
                root.codeTextArea.cursorPosition = Math.min(newCharPos, formattedText.length);
            }

            // Keep viewport steady
            if (editorFlickable) {
                editorFlickable.contentX = Math.max(0, oldScrollX);
                editorFlickable.contentY = Math.max(0, oldScrollY);
            }
            root.updateCursorPosition();

            // Refresh scopes and folding after format
            if (root.activeEditorPane) {
                root.activeEditorPane.updatePaneScopes();
            }
            root.recalculateFoldableLines();

            if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                mainWindow.showNotification(message || "Formatted successfully.", "success", "Formatter", 2500);
            }
        }
    }

    // Cursor and Line Metrics
    // Active Tab Persistent Editor References
    readonly property var activeEditorPane: (tabEditorRepeater && activeTabIndex >= 0 && activeTabIndex < tabEditorRepeater.count) ? tabEditorRepeater.itemAt(activeTabIndex) : null
    readonly property var codeTextArea: activeEditorPane ? activeEditorPane.codeTextArea : null
    readonly property var floatingAiSelectionPill: activeEditorPane ? activeEditorPane.floatingAiSelectionPill : null
    readonly property var editorFlickable: activeEditorPane ? activeEditorPane.editorFlickable : null
    readonly property var gutterFlickable: activeEditorPane ? activeEditorPane.gutterFlickable : null
    readonly property var indentGuidesCanvas: activeEditorPane ? activeEditorPane.indentGuidesCanvas : null

    property int cursorLine: 1
    property int cursorColumn: 1
    readonly property int totalLineCount: activeEditorPane ? activeEditorPane.paneTotalLineCount : (root.codeTextArea ? countLines(root.codeTextArea.text) : 1)
    property bool isFoldingOperation: false
    property bool isRestoringTab: false
    property bool isInitialTextLoading: false
    readonly property real editorLineHeight: Math.max(fontMetrics.height, fontMetrics.lineSpacing) > 0 ? Math.max(fontMetrics.height, fontMetrics.lineSpacing) : 18.0
    readonly property real charWidth: fontMetrics.advanceWidth(" ") > 0 ? fontMetrics.advanceWidth(" ") : (fontMetrics.width(" ") > 0 ? fontMetrics.width(" ") : 8.0)
    readonly property var cachedIndentLevelWidths: {
        var _dep = (fontMetrics.font.pixelSize || 13) + (fontMetrics.height || 0) + (typeof theme !== "undefined" && theme ? (theme.editorFontSize || 13) : 0);
        var tabSz = (typeof theme !== "undefined" && theme && theme.tabSize) ? theme.tabSize : 4;
        var oneTabWidth = fontMetrics.advanceWidth(" ".repeat(tabSz));
        var arr = [0];
        for (var i = 1; i <= 32; i++) {
            arr.push(i * oneTabWidth);
        }
        return arr;
    }
    property var foldableLinesMap: ({})
    property int scopeDocRevision: 0
    readonly property var activeScopeRanges: activeEditorPane ? activeEditorPane.paneScopeRanges : []
    property string _lastStructDoc: ""
    property int _lastStructFoldLimit: -1
    property int _lastStructTabSize: -1
    property var _lastStructResult: null

    function analyzeDocumentStructure(docText, maxFoldLines) {
        if (!docText) {
            var emptySegs = [];
            emptySegs.lineIndents = [];
            emptySegs.effectiveIndents = [];
            return { scopes: [], segments: emptySegs, foldableMap: {} };
        }
        var tabSize = (typeof theme !== "undefined" && theme && theme.tabSize) ? theme.tabSize : 4;
        var normMax = (maxFoldLines && maxFoldLines > 0) ? maxFoldLines : 5000;
        if (root._lastStructResult && root._lastStructFoldLimit === normMax && root._lastStructTabSize === tabSize && root._lastStructDoc === docText) {
            return root._lastStructResult;
        }
        var lines = docText.split("\n");
        var total = lines.length;
        if (total === 0) {
            var emptySegs0 = [];
            emptySegs0.lineIndents = [];
            emptySegs0.effectiveIndents = [];
            return { scopes: [], segments: emptySegs0, foldableMap: {} };
        }

        var foldLimit = (maxFoldLines && maxFoldLines > 0) ? Math.min(total, maxFoldLines) : Math.min(total, 5000);
        var lineIndents = new Array(total);
        var rawCols = new Array(total);
        var isCommentOrBlank = new Array(total);
        var isFoldSkip = new Array(total);
        var lineHasClosingBrace = new Array(total);
        var lineHasOpeningBrace = new Array(total);
        var lineEndsWithColon = new Array(total);

        var braceStack = [];
        var scopes = [];
        var foldMap = {};
        var inBlockComment = false;
        var inTripleQuote = false;
        var tripleQuoteChar = '';

        // 1. Single-pass lexing: indentation + brace scopes + guide markers + brace folds
        for (var l = 0; l < total; l++) {
            var line = lines[l];
            var len = line.length;
            var cols = 0;
            var firstNonWs = 0;
            while (firstNonWs < len) {
                var wch = line.charAt(firstNonWs);
                if (wch === ' ') cols += 1;
                else if (wch === '\t') cols += tabSize - (cols % tabSize);
                else break;
                firstNonWs++;
            }

            var isEmpty = (firstNonWs >= len);
            var trimmed = isEmpty ? "" : line.trim();
            var isComment = isEmpty || trimmed.startsWith("//") || trimmed.startsWith("#") || trimmed.startsWith("/*") || trimmed.startsWith("*");
            var rawIndent = isEmpty ? -1 : Math.floor(cols / tabSize);

            lineIndents[l] = rawIndent;
            rawCols[l] = cols;
            isCommentOrBlank[l] = isComment;
            isFoldSkip[l] = isEmpty || trimmed.startsWith("#") || trimmed.startsWith("//");
            lineHasClosingBrace[l] = false;
            lineHasOpeningBrace[l] = false;
            lineEndsWithColon[l] = (!isEmpty && trimmed.endsWith(":"));

            var inStr = false;
            var strQuote = '';

            for (var c = 0; c < len; c++) {
                var ch = line.charAt(c);
                var nextChar = (c + 1 < len) ? line.charAt(c + 1) : '';

                if (inBlockComment) {
                    if (ch === '*' && nextChar === '/') {
                        inBlockComment = false;
                        c++;
                    }
                    continue;
                }

                if (inTripleQuote) {
                    if (ch === tripleQuoteChar && nextChar === tripleQuoteChar && c + 2 < len && line.charAt(c + 2) === tripleQuoteChar) {
                        inTripleQuote = false;
                        c += 2;
                    }
                    continue;
                }

                if (inStr) {
                    if (ch === '\\') {
                        c++;
                    } else if (ch === strQuote) {
                        inStr = false;
                    }
                    continue;
                }

                if (ch === '/' && nextChar === '*') {
                    inBlockComment = true;
                    c++;
                    continue;
                }
                if (ch === '/' && nextChar === '/') break;
                if (ch === '#') break;

                if ((ch === '"' || ch === '\'') && nextChar === ch && c + 2 < len && line.charAt(c + 2) === ch) {
                    inTripleQuote = true;
                    tripleQuoteChar = ch;
                    c += 2;
                    continue;
                }

                if (ch === '"' || ch === '\'' || ch === '`') {
                    inStr = true;
                    strQuote = ch;
                    continue;
                }

                if (ch === '{') {
                    lineHasOpeningBrace[l] = true;
                    var blockIndent = Math.max(0, rawIndent >= 0 ? rawIndent : 0);
                    braceStack.push({ startLine: l, level: blockIndent });
                } else if (ch === '}') {
                    lineHasClosingBrace[l] = true;
                    if (braceStack.length > 0) {
                        var top = braceStack.pop();
                        if (l >= top.startLine) {
                            scopes.push({
                                startLine: top.startLine,
                                endLine: l,
                                level: top.level
                            });
                            if (l > top.startLine && l < foldLimit && top.startLine < foldLimit) {
                                var attachedToHeader = false;
                                if (top.startLine > 0 && lines[top.startLine].trim() === "{") {
                                    var prevNonEmpty = top.startLine - 1;
                                    while (prevNonEmpty >= 0 && lines[prevNonEmpty].trim().length === 0) {
                                        prevNonEmpty--;
                                    }
                                    if (prevNonEmpty >= 0 && lines[prevNonEmpty].trim().length > 0 && !lineHasOpeningBrace[prevNonEmpty] && !lineHasClosingBrace[prevNonEmpty]) {
                                        foldMap[prevNonEmpty + 1] = { endLine: l + 1, type: "brace" };
                                        attachedToHeader = true;
                                    }
                                }
                                if (!attachedToHeader) {
                                    foldMap[top.startLine + 1] = { endLine: l + 1, type: "brace" };
                                }
                            }
                        }
                    }
                }
            }
        }

        // 2. O(N) nearest-valid-line precomputation for effective indentation
        var prevValidIdx = new Array(total);
        var lastValid = -1;
        for (var l = 0; l < total; l++) {
            prevValidIdx[l] = lastValid;
            if (lineIndents[l] >= 0 && !isCommentOrBlank[l]) {
                lastValid = l;
            }
        }

        var nextValidIdx = new Array(total);
        var nextValid = -1;
        for (var l = total - 1; l >= 0; l--) {
            nextValidIdx[l] = nextValid;
            if (lineIndents[l] >= 0 && !isCommentOrBlank[l]) {
                nextValid = l;
            }
        }

        var effectiveIndents = new Array(total);
        var maxIndentObserved = 0;
        for (var l = 0; l < total; l++) {
            var ind = lineIndents[l];
            if (ind >= 0 && !isCommentOrBlank[l]) {
                effectiveIndents[l] = ind;
            } else {
                var prevValidLine = prevValidIdx[l];
                var nextValidLine = nextValidIdx[l];
                var prevValidIndent = prevValidLine >= 0 ? lineIndents[prevValidLine] : -1;
                var nextValidIndent = nextValidLine >= 0 ? lineIndents[nextValidLine] : -1;

                if (prevValidIndent === -1 || nextValidIndent === -1) {
                    effectiveIndents[l] = 0;
                } else if (prevValidIndent === nextValidIndent) {
                    effectiveIndents[l] = (lineHasOpeningBrace[prevValidLine] || lineEndsWithColon[prevValidLine]) ? (prevValidIndent + 1) : prevValidIndent;
                } else if (nextValidIndent > prevValidIndent) {
                    effectiveIndents[l] = (lineHasOpeningBrace[prevValidLine] || lineEndsWithColon[prevValidLine]) ? nextValidIndent : prevValidIndent;
                } else {
                    effectiveIndents[l] = lineHasClosingBrace[nextValidLine] ? prevValidIndent : nextValidIndent;
                }
            }
            if (effectiveIndents[l] > maxIndentObserved) {
                maxIndentObserved = effectiveIndents[l];
            }
        }

        // 3. O(N) continuous logical guide segments
        var segments = [];
        maxIndentObserved = Math.min(maxIndentObserved, 32);
        var activeSegments = new Array(maxIndentObserved + 1);
        var lastOpenerForLevel = new Array(maxIndentObserved + 1);
        for (var k = 0; k <= maxIndentObserved; k++) {
            activeSegments[k] = null;
            lastOpenerForLevel[k] = -1;
        }

        for (var l = 0; l < total; l++) {
            var curEff = effectiveIndents[l];
            var isClosingLine = lineHasClosingBrace[l];
            var isOpeningLine = lineHasOpeningBrace[l];
            var rawInd = lineIndents[l];

            for (var k = 0; k <= maxIndentObserved; k++) {
                var isLevelActiveOnLine = (curEff > k);
                var isOpeningThisLevel = (isOpeningLine && rawInd === k);
                var isColonOpeningThisLevel = (lineEndsWithColon[l] && rawInd === k && (l + 1 < total && effectiveIndents[l + 1] > k));
                var isClosingThisLevel = (isClosingLine && rawInd === k);

                if (isOpeningThisLevel || isColonOpeningThisLevel) {
                    if (!activeSegments[k]) {
                        activeSegments[k] = {
                            startLine: l,
                            endLine: l,
                            level: k,
                            hasClosingBrace: false
                        };
                    }
                }

                if (isLevelActiveOnLine) {
                    if (!activeSegments[k]) {
                        var sLine = (lastOpenerForLevel[k] >= 0) ? lastOpenerForLevel[k] : l;
                        activeSegments[k] = {
                            startLine: sLine,
                            endLine: l,
                            level: k,
                            hasClosingBrace: false
                        };
                    } else {
                        activeSegments[k].endLine = l;
                    }
                } else if (isClosingThisLevel) {
                    if (activeSegments[k]) {
                        activeSegments[k].endLine = l;
                        activeSegments[k].hasClosingBrace = true;
                        segments.push(activeSegments[k]);
                        activeSegments[k] = null;
                    }
                } else if (!isOpeningThisLevel && !isColonOpeningThisLevel) {
                    if (activeSegments[k]) {
                        segments.push(activeSegments[k]);
                        activeSegments[k] = null;
                    }
                }
            }

            if ((isOpeningLine || lineEndsWithColon[l]) && rawInd >= 0 && rawInd <= maxIndentObserved) {
                lastOpenerForLevel[rawInd] = l;
            }
        }

        for (var k = 0; k <= maxIndentObserved; k++) {
            if (activeSegments[k]) {
                segments.push(activeSegments[k]);
                activeSegments[k] = null;
            }
        }

        segments.lineIndents = lineIndents;
        segments.effectiveIndents = effectiveIndents;

        // 4. O(N) monotonic indent stack for indentation-based foldable regions
        var indentStack = [];
        for (var l = 0; l < foldLimit; l++) {
            if (isFoldSkip[l]) continue;
            var curCols = rawCols[l];
            while (indentStack.length > 0 && indentStack[indentStack.length - 1].cols >= curCols) {
                var popped = indentStack.pop();
                if (popped.lastInnerLine > popped.lineIdx && !foldMap[popped.lineIdx + 1] && lines[popped.lineIdx].trim() !== "{" && ((popped.lastInnerLine - popped.lineIdx >= 2) || lineEndsWithColon[popped.lineIdx])) {
                    foldMap[popped.lineIdx + 1] = { endLine: popped.lastInnerLine + 1, type: "indent" };
                }
                if (indentStack.length > 0) {
                    var parentEntry = indentStack[indentStack.length - 1];
                    var deepest = Math.max(popped.lastInnerLine, popped.lineIdx);
                    if (deepest > parentEntry.lastInnerLine) {
                        parentEntry.lastInnerLine = deepest;
                    }
                }
            }
            if (indentStack.length > 0) {
                indentStack[indentStack.length - 1].lastInnerLine = l;
            }
            indentStack.push({ lineIdx: l, cols: curCols, lastInnerLine: -1 });
        }
        while (indentStack.length > 0) {
            var poppedTail = indentStack.pop();
            if (poppedTail.lastInnerLine > poppedTail.lineIdx && !foldMap[poppedTail.lineIdx + 1] && lines[poppedTail.lineIdx].trim() !== "{" && ((poppedTail.lastInnerLine - poppedTail.lineIdx >= 2) || lineEndsWithColon[poppedTail.lineIdx])) {
                foldMap[poppedTail.lineIdx + 1] = { endLine: poppedTail.lastInnerLine + 1, type: "indent" };
            }
            if (indentStack.length > 0) {
                var parentTail = indentStack[indentStack.length - 1];
                var deepestTail = Math.max(poppedTail.lastInnerLine, poppedTail.lineIdx);
                if (deepestTail > parentTail.lastInnerLine) {
                    parentTail.lastInnerLine = deepestTail;
                }
            }
        }

        var structRes = { scopes: scopes, segments: segments, foldableMap: foldMap };
        root._lastStructDoc = docText;
        root._lastStructFoldLimit = normMax;
        root._lastStructTabSize = tabSize;
        root._lastStructResult = structRes;
        return structRes;
    }

    function computeScopesForText(docText) {
        return analyzeDocumentStructure(docText).scopes;
    }

    function computeGuideSegmentsForText(docText) {
        return analyzeDocumentStructure(docText).segments;
    }

    function recomputeScopes(docText) {
        root.scopeDocRevision++;
        var text = docText || (root.codeTextArea ? root.codeTextArea.text : "");
        var analysis = analyzeDocumentStructure(text);
        if (root.activeEditorPane) {
            root.activeEditorPane.paneScopeRanges = analysis.scopes;
            root.activeEditorPane.paneGuideSegments = analysis.segments;
            if (root.activeEditorPane.indentGuidesCanvas) {
                root.activeEditorPane.indentGuidesCanvas.requestPaint();
            }
        }
        if (docText === undefined && !root.activeEditorPane) {
            root.foldableLinesMap = analysis.foldableMap;
            root.foldVersion++;
        }
    }

    Timer {
        id: foldAnalysisTimer
        interval: 900
        repeat: false
        onTriggered: {
            root.recalculateFoldableLines();
        }
    }

    // Signals for parent / status bar
    signal fileSaved(string path, bool success)
    onFileSaved: function(path, success) {
        if (!success || !path) return;
        var normSaved = path.replace(/\\/g, "/").toLowerCase();
        for (var i = 0; i < tabModel.count; i++) {
            var t = tabModel.get(i);
            var tPath = (t && t.path) ? t.path.replace(/\\/g, "/").toLowerCase() : "";
            if (tPath === normSaved) {
                tabModel.setProperty(i, "isDirty", false);
                break;
            }
        }
        root.dirtyVersion++;
    }
    signal activeFileChanged(string path, string name, string lang, bool dirty)
    signal cursorPositionChanged(int line, int col)
    signal requestOpenFile()
    signal requestOpenFolder()
    signal requestRunFile()
    signal toggleMaximizeEditorRequested()
    signal saveAsRequested()
    signal whiteboardSaveAsFinished(bool saved)

    property bool pendingCloseAfterSaveAs: false
    property bool isEditorMaximized: false

    signal askAi(string code, int selectionStart, int selectionEnd, string languageId)
    signal sendAiPrompt(string prompt)

    property string pendingAiCode: ""
    property int pendingAiStart: -1
    property int pendingAiEnd: -1
    property string pendingAiOriginalText: ""
    property bool isAiReplacementGenerating: false
    property bool hasPendingAiReplacement: pendingAiStart >= 0 && (isAiReplacementGenerating || pendingAiCode.length > 0)

    function startPendingAiReplacement(startPos, endPos, originalText) {
        pendingAiStart = startPos;
        pendingAiEnd = endPos;
        pendingAiOriginalText = originalText || "";
        pendingAiCode = "";
        isAiReplacementGenerating = true;
    }

    function setPendingAiReplacement(startPos, endPos, code, originalText) {
        pendingAiStart = startPos;
        pendingAiEnd = endPos;
        pendingAiCode = code;
        pendingAiOriginalText = originalText || "";
        isAiReplacementGenerating = false;
        if (codeTextArea && (codeTextArea.selectionStart !== startPos || codeTextArea.selectionEnd !== endPos)) {
            codeTextArea.select(startPos, endPos);
        }
    }

    function clearPendingAiReplacement() {
        pendingAiCode = "";
        pendingAiStart = -1;
        pendingAiEnd = -1;
        pendingAiOriginalText = "";
        isAiReplacementGenerating = false;
    }

    FontMetrics {
        id: fontMetrics
        font.family: (typeof theme !== "undefined" && theme && (theme.editorFontFamily || theme.fontFamilyMono)) ? (theme.editorFontFamily || theme.fontFamilyMono) : "Consolas, 'Cascadia Code', 'JetBrains Mono', 'Courier New', monospace"
        font.pixelSize: (typeof theme !== "undefined" && theme && theme.editorFontSize) ? theme.editorFontSize : 13
    }

    Component.onCompleted: {
        updateCursorPosition();
        Qt.callLater(function() {
            root.restoreWorkspaceSession();
        });
    }

    // Drag & Drop external files onto the editor to open them
    DropArea {
        anchors.fill: parent
        z: 999
        onEntered: function(drag) {
            if (drag.hasUrls) {
                drag.acceptProposedAction();
            }
        }
        onDropped: function(drop) {
            if (drop.hasUrls && drop.urls.length > 0 && typeof backend !== "undefined" && backend && backend.open_file) {
                for (var i = 0; i < drop.urls.length; i++) {
                    backend.open_file(drop.urls[i].toString());
                }
                drop.acceptProposedAction();
            }
        }
    }

    // 1. Welcome Page (Visible when no tabs are open)
    WelcomePage {
        anchors.fill: parent
        visible: tabModel.count === 0
        z: 10

        onNewFileRequested: root.createNewFile()
        onOpenFileRequested: root.requestOpenFile()
        onOpenFolderRequested: root.requestOpenFolder()
        onOpenRecentRequested: function(folderPath) {
            if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.openWorkspaceFolder) {
                mainWindow.openWorkspaceFolder(folderPath);
            } else {
                root.requestOpenFolder();
            }
        }
    }

    // 2. Main Editor Workspace (Visible when at least 1 tab is open)
    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        visible: tabModel.count > 0

        // Editor Tab Bar
        EditorTabBar {
            id: tabBar
            Layout.fillWidth: true
            theme: root.theme
            tabModel: tabModel
            activeIndex: root.activeTabIndex
            isSplit: root.isSplitEditor
            isMaximized: root.isEditorMaximized
            onToggleMaximizeRequested: root.toggleMaximizeEditorRequested()

            onTabSelected: function(index) {
                root.switchToTab(index);
            }

            onTabClosed: function(index) {
                root.closeTab(index);
            }

            onTabMoved: function(fromIndex, toIndex) {
                if (fromIndex === toIndex || fromIndex < 0 || toIndex < 0 || fromIndex >= tabModel.count || toIndex >= tabModel.count) return;
                var wasActive = root.activeTabIndex;
                tabModel.move(fromIndex, toIndex, 1);
                if (wasActive === fromIndex) {
                    root.activeTabIndex = toIndex;
                    if (tabEditorStack) tabEditorStack.currentIndex = toIndex;
                } else if (fromIndex < wasActive && toIndex >= wasActive) {
                    root.activeTabIndex = wasActive - 1;
                    if (tabEditorStack) tabEditorStack.currentIndex = root.activeTabIndex;
                } else if (fromIndex > wasActive && toIndex <= wasActive) {
                    root.activeTabIndex = wasActive + 1;
                    if (tabEditorStack) tabEditorStack.currentIndex = root.activeTabIndex;
                }
            }

            onCloseOtherTabsRequested: function(index) {
                root.closeOtherTabs(index);
            }

            onCloseTabsToTheRightRequested: function(index) {
                root.closeTabsToTheRight(index);
            }

            onCloseAllTabsRequested: function() {
                root.closeAllTabs();
            }

            onCloseSavedTabsRequested: function() {
                root.closeSavedTabs();
            }

            onCopyTabPathRequested: function(index) {
                root.copyTabPath(index);
            }

            onRevealTabInExplorerRequested: function(index) {
                root.revealTabInExplorer(index);
            }

            onNewTabRequested: function() {
                root.createNewFile();
            }

            onSplitEditorRequested: function() {
                root.toggleSplitEditor();
            }
        }

        // Editor Surface (Code Editor OR Whiteboard Canvas Tab, with optional Split Pane)
        Item {
            id: mainEditorSurface
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            RowLayout {
                anchors.fill: parent
                spacing: 0

                // 1. Primary Left Editor Container
                Item {
                    id: primaryEditorContainer
                    Layout.fillHeight: true
                    Layout.fillWidth: !root.isSplitEditor
                    Layout.preferredWidth: root.isSplitEditor ? Math.max(160, (mainEditorSurface.width - 2) * root.splitRatio) : -1
                    clip: true

                    // 1.1 Code Editor Surface (Visible for code files)
                    Item {
                        id: codeEditorContainer
                        anchors.fill: parent
                        visible: !root.currentTab || (!root.currentTab.isWhiteboard && !root.currentTab.isWebPreview && root.currentTab.languageId !== "webpreview" && !root.currentTab.isSettings && root.currentTab.languageId !== "settings" && !root.currentTab.isCustomExtensionTab && !root.currentTab.isExtensionDetails)

                        Rectangle {
                            anchors.fill: parent
                            color: theme ? theme.bgEditor : "#1e1e1e"
                        }

                        // Breadcrumbs Hierarchy & Symbol Bar
                        BreadcrumbsBar {
                            id: breadcrumbsBar
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            filePath: root.activeFilePath
                            z: 20
                            onNavigateToLine: function(line) {
                                root.jumpToLine(line);
                            }
                        }

                        RowLayout {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.top: breadcrumbsBar.bottom
                            spacing: 0

                            StackLayout {
                                id: tabEditorStack
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                currentIndex: (root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count) ? root.activeTabIndex : 0

                                Repeater {
                                    id: tabEditorRepeater
                                    model: tabModel

                                    delegate: Item {
                                        id: tabPane
                                        property int index: (typeof model !== "undefined" && typeof model.index !== "undefined") ? model.index : (typeof index !== "undefined" ? index : 0)
                                        // Keep in sync with `tabModel` schema note above; also checks `languageId`/path
                                        // so non-code payloads never enter `codeTextArea` or `register_text_area`.
                                        property bool isSpecialNonCodeTab: (typeof model !== "undefined" && model) ? Boolean(
                                            model.isWhiteboard || model.isWebPreview || model.isSettings || model.isExtensionDetails || model.isCustomExtensionTab ||
                                            model.languageId === "whiteboard" || model.languageId === "webpreview" || model.languageId === "settings" || model.languageId === "extension" ||
                                            (model.path && (String(model.path).toLowerCase().endsWith(".drwx") || String(model.path).indexOf("whiteboard://") === 0))
                                        ) : false
                                        property string savedContent: (typeof model !== "undefined" && model && model.path && !tabPane.isSpecialNonCodeTab) ? (model.content || "") : ""
                                        property bool isUntitled: (typeof model !== "undefined" && model) ? (!model.path || model.path === "") : true
                                        property string tabKey: (typeof model !== "undefined" && model) ? (model.path || model.fileId || ("tab_" + index)) : ("tab_" + index)
                                        property int windowStartLine: 0
                                        property int windowEndLine: 0
                                        property int paneTotalLineCount: tabPane.isSpecialNonCodeTab ? 1 : ((typeof backend !== "undefined" && backend && backend.get_backing_total_lines) ? backend.get_backing_total_lines(tabPane.tabKey) : (codeTextArea ? Math.max(1, codeTextArea.lineCount) : 1))
                                        property bool isVirtualized: !tabPane.isSpecialNonCodeTab && paneTotalLineCount > 1500
                                        property bool _virtInitialized: false
                                        property bool isShifting: false
                                        property int pendingScrollbarTargetLine: -1
                                        property alias gutter: gutter
                                        property alias gutterCanvas: gutterCanvas
                                        property alias gutterFlickable: dummyGutterFlickable
                                        property alias canvasDebounceTimer: canvasDebounceTimer
                                        property alias textAreaContainer: textAreaContainer
                                        property alias indentGuidesCanvas: indentGuidesCanvas
                                        property alias editorFlickable: editorFlickable
                                        property alias codeTextArea: codeTextArea
                                        property alias floatingAiSelectionPill: floatingAiSelectionPill
                                        property alias currentLineHighlight: currentLineHighlight
                                        property var paneScopeRanges: []
                                        property var paneGuideSegments: []
                                        property int paneFontSize: _defaultEditorFontSize
                                        property real paneCharWidth: 7.8
                                        property real paneLineHeight: root.editorLineHeight > 0 ? root.editorLineHeight : 18.0
                                        property real lastKnownLineHeight: paneLineHeight

                                        Timer {
                                            id: backingSliceDebounceTimer
                                            interval: 250
                                            repeat: false
                                            onTriggered: tabPane.syncBackingSlice()
                                        }

                                        function syncBackingSlice() {
                                            if (tabPane.isVirtualized && typeof backend !== "undefined" && backend && backend.update_backing_slice) {
                                                backend.update_backing_slice(tabPane.tabKey, tabPane.windowStartLine, tabPane.windowEndLine, codeTextArea.text);
                                                var newLineCount = codeTextArea.lineCount;
                                                tabPane.windowEndLine = tabPane.windowStartLine + newLineCount - 1;
                                                tabPane.paneTotalLineCount = backend.get_backing_total_lines(tabPane.tabKey);
                                            } else if (typeof backend !== "undefined" && backend && backend.update_backing_text) {
                                                var backingText = (tabPane === root.activeEditorPane) ? root.getCanonicalText() : codeTextArea.text;
                                                backend.update_backing_text(tabPane.tabKey, backingText);
                                                tabPane.paneTotalLineCount = Math.max(1, codeTextArea.lineCount);
                                            }
                                        }

                                        function flushBackingSlice() {
                                            if (backingSliceDebounceTimer.running) {
                                                backingSliceDebounceTimer.stop();
                                                syncBackingSlice();
                                            }
                                        }

                                        Component.onCompleted: {
                                            if (typeof theme !== "undefined" && theme && theme.editorFontSize) {
                                                paneFontSize = theme.editorFontSize;
                                            }
                                            paneCharWidth = root.charWidth > 0 ? root.charWidth : 7.8;
                                            paneLineHeight = root.editorLineHeight > 0 ? root.editorLineHeight : 18.0;
                                            lastKnownLineHeight = paneLineHeight;
                                            if (!tabPane.isSpecialNonCodeTab && typeof backend !== "undefined" && backend && backend.get_backing_total_lines) {
                                                paneTotalLineCount = backend.get_backing_total_lines(tabKey);
                                                isVirtualized = (paneTotalLineCount > 1500);
                                                if (isVirtualized && tabPane.index === root.activeTabIndex) {
                                                    _virtInitialized = true;
                                                    checkAndShiftWindow(true, "init");
                                                }
                                            }
                                        }

                                        Connections {
                                            target: root
                                            function onActiveTabIndexChanged() {
                                                if (tabPane.index === root.activeTabIndex && tabPane.isVirtualized && !tabPane._virtInitialized) {
                                                    tabPane._virtInitialized = true;
                                                    tabPane.checkAndShiftWindow(true, "init");
                                                }
                                            }
                                        }

                                        Component.onDestruction: {
                                            if (typeof backend !== "undefined" && backend && backend.unregister_text_area && codeTextArea) {
                                                backend.unregister_text_area(codeTextArea);
                                            }
                                        }

                                        function checkAndShiftWindow(force, reason) {
                                            if (!isVirtualized || isShifting || typeof backend === "undefined" || !backend || !backend.get_backing_slice) return;
                                            tabPane.flushBackingSlice();
                                            
                                            var viewTop = editorFlickable.contentY;
                                            var lineH = paneLineHeight > 0 ? paneLineHeight : 18.0;
                                            var viewHeight = (editorFlickable.height > 0) ? editorFlickable.height : 600;
                                            var firstVis = (pendingScrollbarTargetLine >= 0) ? pendingScrollbarTargetLine : Math.max(0, Math.floor(viewTop / lineH));
                                            var visibleCount = Math.ceil(viewHeight / lineH) + 2;
                                            var lastVis = Math.min(paneTotalLineCount - 1, firstVis + visibleCount);
                                            
                                            var buffer = 250;
                                            var cushion = 80;
                                            var needsShift = (force === true) ||
                                                             (firstVis < windowStartLine + cushion && windowStartLine > 0) ||
                                                             (lastVis > windowEndLine - cushion && windowEndLine < paneTotalLineCount - 1) ||
                                                             (firstVis < windowStartLine || lastVis > windowEndLine);
                                            
                                            if (needsShift) {
                                                var newStart = Math.max(0, firstVis - buffer);
                                                var newEnd = Math.min(paneTotalLineCount - 1, lastVis + buffer);
                                                
                                                if (newStart === windowStartLine && newEnd === windowEndLine && reason !== "init") return;
                                                
                                                var sliceObj = backend.get_backing_slice(tabKey, newStart, newEnd);
                                                if (sliceObj && sliceObj.text !== undefined) {
                                                    isShifting = true;
                                                    root.isRestoringTab = true;
                                                    try {
                                                        windowStartLine = sliceObj.startLine;
                                                        windowEndLine = sliceObj.endLine;
                                                        codeTextArea.text = sliceObj.text;
                                                        
                                                        var globalLine = root.cursorLine;
                                                        var globalCol = root.cursorColumn;
                                                        if (globalLine >= windowStartLine + 1 && globalLine <= windowEndLine + 1) {
                                                            var localLine = globalLine - windowStartLine;
                                                            var sliceTxt = sliceObj.text;
                                                            var charPos = 0;
                                                            for (var l = 1; l < localLine; l++) {
                                                                var nlIdx = sliceTxt.indexOf("\n", charPos);
                                                                if (nlIdx === -1) {
                                                                    charPos = sliceTxt.length;
                                                                    break;
                                                                }
                                                                charPos = nlIdx + 1;
                                                            }
                                                            var nextNl = sliceTxt.indexOf("\n", charPos);
                                                            var lineLen = (nextNl === -1 ? sliceTxt.length : nextNl) - charPos;
                                                            charPos += Math.max(0, Math.min(globalCol - 1, lineLen));
                                                            codeTextArea.cursorPosition = Math.min(charPos, sliceTxt.length);
                                                        }
                                                        codeTextArea.cursorVisible = true;
                                                        
                                                        tabPane.updatePaneScopes();
                                                        if (canvasDebounceTimer.running) {
                                                            canvasDebounceTimer.stop();
                                                        }
                                                        if (tabPane.index === root.activeTabIndex && typeof backend !== "undefined" && backend && backend.update_visible_range) {
                                                            var visStart = Math.max(0, firstVis - windowStartLine);
                                                            var visEnd = Math.max(0, lastVis - windowStartLine);
                                                            backend.update_visible_range(visStart, visEnd);
                                                        }
                                                    } finally {
                                                        root.isRestoringTab = false;
                                                        isShifting = false;
                                                    }
                                                }
                                            }
                                        }

                                        function syncFontMetricsAndGeometry() {
                                            var newLineH = root.editorLineHeight > 0 ? root.editorLineHeight : 18.0;
                                            var newCharW = root.charWidth > 0 ? root.charWidth : 7.8;
                                            var newFontSize = (typeof theme !== "undefined" && theme && theme.editorFontSize) ? theme.editorFontSize : 13;

                                            if (tabPane.paneFontSize === newFontSize &&
                                                Math.abs(tabPane.paneLineHeight - newLineH) < 0.001 &&
                                                Math.abs(tabPane.paneCharWidth - newCharW) < 0.001) {
                                                return;
                                            }

                                            var oldLineH = lastKnownLineHeight > 0 ? lastKnownLineHeight : (paneLineHeight > 0 ? paneLineHeight : 18.0);
                                            tabPane.paneFontSize = newFontSize;
                                            tabPane.paneCharWidth = newCharW;
                                            tabPane.paneLineHeight = newLineH;
                                            lastKnownLineHeight = newLineH;

                                            if (editorFlickable && oldLineH > 0 && newLineH > 0 && Math.abs(newLineH - oldLineH) > 0.01) {
                                                var ratio = newLineH / oldLineH;
                                                var newY = editorFlickable.contentY * ratio;
                                                var maxY = Math.max(0, editorFlickable.contentHeight - editorFlickable.height);
                                                editorFlickable.contentY = Math.max(0, Math.min(maxY, newY));
                                            }

                                            if (tabPane.isVirtualized) {
                                                tabPane.checkAndShiftWindow(false, "zoom");
                                            }
                                            if (gutterCanvas) {
                                                gutterCanvas.requestPaint();
                                            }
                                            if (indentGuidesCanvas) {
                                                indentGuidesCanvas.requestPaint();
                                            }
                                        }

                                        Connections {
                                            target: (typeof theme !== "undefined" && theme) ? theme : null
                                            function onEditorFontSizeChanged() {
                                                if (tabPane.index === root.activeTabIndex) {
                                                    tabPane.syncFontMetricsAndGeometry();
                                                }
                                            }
                                        }

                                        Connections {
                                            target: root
                                            function onCharWidthChanged() {
                                                if (tabPane.index === root.activeTabIndex) {
                                                    tabPane.paneCharWidth = root.charWidth;
                                                }
                                            }
                                            function onEditorLineHeightChanged() {
                                                if (tabPane.index === root.activeTabIndex) {
                                                    tabPane.syncFontMetricsAndGeometry();
                                                }
                                            }
                                            function onActiveTabIndexChanged() {
                                                if (tabPane.index === root.activeTabIndex) {
                                                    tabPane.syncFontMetricsAndGeometry();
                                                }
                                            }
                                        }

                                        function handleEditorKey(event) {
                                            if (codeTextArea && codeTextArea.handleKeyPressInternal) {
                                                return codeTextArea.handleKeyPressInternal(event);
                                            }
                                        }

                                        function updatePaneScopes() {
                                            var analysis = root.analyzeDocumentStructure(codeTextArea.text);
                                            paneScopeRanges = analysis.scopes;
                                            paneGuideSegments = analysis.segments;
                                            if (!tabPane.isVirtualized && tabPane.index === root.activeTabIndex) {
                                                root.foldableLinesMap = analysis.foldableMap;
                                                root.foldVersion++;
                                            }
                                            if (tabPane.index === root.activeTabIndex) {
                                                indentGuidesCanvas.requestPaint();
                                            }
                                        }

                                        RowLayout {
                                            anchors.fill: parent
                                            spacing: 0

                                            // Line Numbers Gutter (Canvas 2D-rendered for 60fps scrolling & 0 lag on 5k+ line files)
                                            Rectangle {
                                                id: gutter
                                                Layout.fillWidth: false
                                                Layout.preferredWidth: Math.max(48, (tabPane.paneTotalLineCount.toString().length * 8 + 30))
                                                Layout.minimumWidth: Layout.preferredWidth
                                                Layout.maximumWidth: Layout.preferredWidth
                                                Layout.fillHeight: true
                                                color: theme ? theme.bgPanel : "#181818"
                                                visible: theme ? theme.enableLineNumbers : true
                                                clip: true

                                                // Dummy item for any external property references
                                                Item {
                                                    id: dummyGutterFlickable
                                                    property real contentY: editorFlickable.contentY
                                                    property real contentHeight: editorFlickable.contentHeight
                                                }

                                                Canvas {
                                                    id: gutterCanvas
                                                    anchors.fill: parent
                                                    renderTarget: Canvas.Image
                                                    renderStrategy: Canvas.Cooperative

                                                    Connections {
                                                        target: editorFlickable
                                                        function onContentYChanged() { gutterCanvas.requestPaint(); }
                                                    }
                                                    Connections {
                                                        target: root
                                                        function onCursorLineChanged() { gutterCanvas.requestPaint(); }
                                                        function onFoldVersionChanged() { gutterCanvas.requestPaint(); }
                                                        function onFoldableLinesMapChanged() { gutterCanvas.requestPaint(); }
                                                        function onDiagnosticsVersionChanged() { gutterCanvas.requestPaint(); }
                                                    }
                                                    Connections {
                                                        target: tabPane
                                                        function onPaneTotalLineCountChanged() { gutterCanvas.requestPaint(); }
                                                        function onWindowStartLineChanged() { gutterCanvas.requestPaint(); }
                                                    }

                                                    onPaint: {
                                                        if (width <= 0 || height <= 0 || tabPane.index !== root.activeTabIndex) return;
                                                        var ctx = getContext("2d");
                                                        ctx.clearRect(0, 0, width, height);

                                                        var lineH = tabPane.paneLineHeight > 0 ? tabPane.paneLineHeight : 18.0;
                                                        var scrollY = editorFlickable.contentY;
                                                        var total = tabPane.paneTotalLineCount;
                                                        if (total <= 0) return;

                                                        var startLineIdx = Math.max(0, Math.floor(scrollY / lineH));
                                                        var visibleCount = Math.ceil(height / lineH) + 2;
                                                        var endLineIdx = Math.min(total - 1, startLineIdx + visibleCount);

                                                        var fontPx = tabPane.paneFontSize > 0 ? tabPane.paneFontSize : 13;
                                                        var activeLine = (tabPane.index === root.activeTabIndex) ? root.cursorLine : -1;
                                                        var lineNumColor = (theme && theme.editorLineNumberForeground) ? theme.editorLineNumberForeground : ((theme && theme.textMuted) ? theme.textMuted : "#656565");
                                                        var activeLineNumColor = (theme && theme.editorLineNumberActiveForeground) ? theme.editorLineNumberActiveForeground : ((theme && theme.textBright) ? theme.textBright : "#ffffff");
                                                        var accentColor = (theme && theme.accent) ? theme.accent : "#0078d4";
                                                        var mutedColor = (theme && theme.textMuted) ? theme.textMuted : "#656565";

                                                        var monoFont = (typeof theme !== "undefined" && theme && (theme.editorFontFamily || theme.fontFamilyMono)) ? (theme.editorFontFamily || theme.fontFamilyMono) : "Consolas, monospace";
                                                        ctx.font = fontPx + "px " + monoFont;
                                                        ctx.textBaseline = "middle";

                                                        var topPad = codeTextArea.topPadding;
                                                        var gutterW = width;
                                                        var isGutterHovered = (gutterMouseArea && gutterMouseArea.containsMouse);

                                                        for (var i = startLineIdx; i <= endLineIdx; i++) {
                                                            var lineNum = i + 1;
                                                            var yPos = (i * lineH + topPad - scrollY) + (lineH * 0.5);

                                                            if (yPos < -lineH || yPos > height + lineH) continue;

                                                            // Fold chevron if foldable
                                                            if (root.isFoldableLine(lineNum)) {
                                                                var isFolded = root.isLineFolded(lineNum);
                                                                var chev = root.getFoldChevron(lineNum);
                                                                if (isFolded) {
                                                                    ctx.fillStyle = accentColor;
                                                                    ctx.fillText(chev, 6, yPos);
                                                                } else {
                                                                    ctx.fillStyle = isGutterHovered ? (theme ? theme.textBright : "#ffffff") : mutedColor;
                                                                    ctx.globalAlpha = isGutterHovered ? 1.0 : 0.65;
                                                                    ctx.fillText(chev, 6, yPos);
                                                                    ctx.globalAlpha = 1.0;
                                                                }
                                                            }

                                                            // Line number
                                                            ctx.fillStyle = (lineNum === activeLine) ? activeLineNumColor : lineNumColor;
                                                            var numStr = lineNum.toString();
                                                            var numWidth = ctx.measureText(numStr).width;
                                                            ctx.fillText(numStr, gutterW - numWidth - 10, yPos);

                                                            // Diagnostic gutter marker dot
                                                            if (root.currentDiagnostics && root.currentDiagnostics.length > 0) {
                                                                for (var dgIdx = 0; dgIdx < root.currentDiagnostics.length; dgIdx++) {
                                                                    var dg = root.currentDiagnostics[dgIdx];
                                                                    if (dg && root.canonicalToVisualLine(dg.line || 1) === lineNum) {
                                                                        ctx.beginPath();
                                                                        ctx.fillStyle = (dg.severity === "warning") ? "#cca700" : "#f14c4c";
                                                                        ctx.arc(gutterW - 4, yPos - 1, 2.5, 0, 2 * Math.PI);
                                                                        ctx.fill();
                                                                        break;
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }

                                                    MouseArea {
                                                        id: gutterMouseArea
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onContainsMouseChanged: gutterCanvas.requestPaint()
                                                        onPositionChanged: gutterCanvas.requestPaint()
                                                        onClicked: function(mouse) {
                                                            if (root.extraCursors.length > 0 && !(mouse.modifiers & Qt.AltModifier)) {
                                                                root.extraCursors = [];
                                                            }
                                                            var lineH = tabPane.paneLineHeight > 0 ? tabPane.paneLineHeight : 18.0;
                                                            var scrollY = editorFlickable.contentY;
                                                            var topPad = codeTextArea.topPadding;
                                                            var lineIdx = Math.floor((mouse.y + scrollY - topPad) / lineH);
                                                            var clickedLine = lineIdx + 1;
                                                            if (clickedLine >= 1 && clickedLine <= tabPane.paneTotalLineCount) {
                                                                if (mouse.x <= 20 && root.isFoldableLine(clickedLine)) {
                                                                    root.toggleFoldAtLine(clickedLine);
                                                                    gutterCanvas.requestPaint();
                                                                } else {
                                                                    // Place cursor on clicked line without changing scroll position
                                                                    var flickG = root.editorFlickable;
                                                                    var prevGY = flickG ? flickG.contentY : 0;
                                                                    var prevGX = flickG ? flickG.contentX : 0;
                                                                    if (codeTextArea) {
                                                                        var gText = codeTextArea.text || "";
                                                                        var gLines = gText.split("\n");
                                                                        var gPos = 0;
                                                                        var maxL = Math.min(clickedLine - 1, gLines.length);
                                                                        for (var gi = 0; gi < maxL; gi++) {
                                                                            gPos += gLines[gi].length + 1;
                                                                        }
                                                                        root.isFoldingOperation = true;
                                                                        codeTextArea.cursorPosition = Math.min(gPos, codeTextArea.length);
                                                                        codeTextArea.forceActiveFocus();
                                                                        root.isFoldingOperation = false;
                                                                        root.updateCursorPosition();
                                                                        if (flickG) {
                                                                            flickG.contentY = prevGY;
                                                                            flickG.contentX = prevGX;
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }

                                            // Code Text Area Container
                                            Item {
                                                id: textAreaContainer
                                                Layout.fillWidth: true
                                                Layout.fillHeight: true
                                                clip: true

                                                // Indentation Guide Lines Canvas (Inside textAreaContainer, aligned with viewport)
                                                Canvas {
                                                    id: indentGuidesCanvas
                                                    anchors.fill: parent
                                                    z: 0
                                                    antialiasing: false

                                                    Connections {
                                                        target: editorFlickable
                                                        function onContentXChanged() {
                                                            if (tabPane.index === root.activeTabIndex) indentGuidesCanvas.requestPaint();
                                                        }
                                                        function onContentYChanged() {
                                                            if (tabPane.index === root.activeTabIndex) indentGuidesCanvas.requestPaint();
                                                        }
                                                    }

                                                    Timer {
                                                        id: canvasDebounceTimer
                                                        interval: 32
                                                        repeat: false
                                                        onTriggered: {
                                                            if (tabPane.index !== root.activeTabIndex) return;
                                                            if (codeTextArea) {
                                                                if (!tabPane.isVirtualized) {
                                                                    tabPane.paneTotalLineCount = Math.max(1, codeTextArea.lineCount);
                                                                }
                                                                var analysis = root.analyzeDocumentStructure(codeTextArea.text);
                                                                tabPane.paneScopeRanges = analysis.scopes;
                                                                tabPane.paneGuideSegments = analysis.segments;
                                                                if (!tabPane.isVirtualized) {
                                                                    root.foldableLinesMap = analysis.foldableMap;
                                                                    root.foldVersion++;
                                                                }
                                                            }
                                                            indentGuidesCanvas.requestPaint();
                                                        }
                                                    }

                                                    Connections {
                                                        target: root
                                                        function onActiveTabIndexChanged() {
                                                            if (tabPane.index === root.activeTabIndex) indentGuidesCanvas.requestPaint();
                                                        }
                                                        function onCharWidthChanged() {
                                                            if (tabPane.index === root.activeTabIndex) indentGuidesCanvas.requestPaint();
                                                        }
                                                        function onEditorLineHeightChanged() {
                                                            if (tabPane.index === root.activeTabIndex) indentGuidesCanvas.requestPaint();
                                                        }
                                                        function onCachedIndentLevelWidthsChanged() {
                                                            if (tabPane.index === root.activeTabIndex) indentGuidesCanvas.requestPaint();
                                                        }
                                                    }

                                                    onPaint: {
                                                        if (tabPane.index !== root.activeTabIndex) return;
                                                        var ctx = getContext("2d");
                                                        ctx.clearRect(0, 0, width, height);

                                                        var segments = tabPane.paneGuideSegments;
                                                        if (!segments || segments.length === 0) return;

                                                        var leftPadding = codeTextArea.leftPadding - editorFlickable.contentX;
                                                        var topPadding = codeTextArea.topPadding;
                                                        var lineH = root.editorLineHeight;
                                                        var charW = root.charWidth;
                                                        var cachedWidths = root.cachedIndentLevelWidths;

                                                        var viewTop = editorFlickable.contentY;
                                                        var visibleStartLine = Math.max(0, Math.floor(viewTop / lineH) - 1);
                                                        var visibleEndLine = visibleStartLine + Math.ceil(height / lineH) + 2;

                                                        ctx.lineWidth = 1;
                                                        ctx.strokeStyle = (typeof theme !== "undefined" && theme && theme.editorIndentGuideBackground) ? theme.editorIndentGuideBackground : ((theme && theme.borderSubtle) ? theme.borderSubtle : "#35383d");
                                                        ctx.globalAlpha = 0.35;

                                                        var lineIndents = segments.lineIndents;
                                                        var effectiveIndents = segments.effectiveIndents;

                                                        for (var i = 0; i < segments.length; i++) {
                                                            var seg = segments[i];
                                                            var globalStart = tabPane.isVirtualized ? (tabPane.windowStartLine + seg.startLine) : seg.startLine;
                                                            var globalEnd = tabPane.isVirtualized ? (tabPane.windowStartLine + seg.endLine) : seg.endLine;

                                                            if (globalEnd < visibleStartLine || globalStart > visibleEndLine) continue;

                                                            var lvl = seg.level;
                                                            var lvlWidth = (lvl < cachedWidths.length) ? cachedWidths[lvl] : (lvl * (cachedWidths[1] || (charW * 4)));
                                                            var x = leftPadding + lvlWidth;
                                                            var drawX = Math.round(x) + 0.5;

                                                            if (drawX < -20 || drawX > width + 20) continue;

                                                            if (!lineIndents || !effectiveIndents) {
                                                                var segStart = Math.max(globalStart, visibleStartLine);
                                                                var segEnd = Math.min(globalEnd, visibleEndLine);
                                                                var yStart = topPadding + (segStart * lineH) - viewTop;
                                                                var yEnd = (segEnd === globalEnd && seg.hasClosingBrace) 
                                                                    ? (topPadding + (segEnd * lineH) + (lineH * 0.5) - viewTop) 
                                                                    : (topPadding + ((segEnd + 1) * lineH) - viewTop);

                                                                ctx.beginPath();
                                                                ctx.moveTo(drawX, yStart);
                                                                ctx.lineTo(drawX, yEnd);
                                                                if (segEnd === globalEnd && seg.hasClosingBrace) {
                                                                    ctx.lineTo(drawX + Math.round(charW * 0.45), yEnd);
                                                                }
                                                                ctx.stroke();
                                                                continue;
                                                            }

                                                            var drawStart = -1;
                                                            for (var L = seg.startLine; L <= seg.endLine; L++) {
                                                                var gL = tabPane.isVirtualized ? (tabPane.windowStartLine + L) : L;
                                                                if (gL < visibleStartLine - 1 || gL > visibleEndLine + 1) {
                                                                    if (drawStart !== -1) {
                                                                        var y1 = topPadding + ((tabPane.isVirtualized ? tabPane.windowStartLine + drawStart : drawStart) * lineH) - viewTop;
                                                                        var y2 = topPadding + (gL * lineH) - viewTop;
                                                                        ctx.beginPath();
                                                                        ctx.moveTo(drawX, y1);
                                                                        ctx.lineTo(drawX, y2);
                                                                        ctx.stroke();
                                                                        drawStart = -1;
                                                                    }
                                                                    continue;
                                                                }

                                                                var raw = (L >= 0 && L < lineIndents.length) ? lineIndents[L] : -1;
                                                                var eff = (L >= 0 && L < effectiveIndents.length) ? effectiveIndents[L] : 0;
                                                                var isClosingBraceLine = seg.hasClosingBrace && (L === seg.endLine);
                                                                var canDraw = (raw >= 0) ? (raw > lvl) : (eff > lvl);

                                                                if (canDraw) {
                                                                    if (drawStart === -1) {
                                                                        drawStart = L;
                                                                    }
                                                                } else {
                                                                    if (drawStart !== -1) {
                                                                        var y1 = topPadding + ((tabPane.isVirtualized ? tabPane.windowStartLine + drawStart : drawStart) * lineH) - viewTop;
                                                                        var y2 = isClosingBraceLine 
                                                                            ? (topPadding + (gL * lineH) + (lineH * 0.5) - viewTop) 
                                                                            : (topPadding + (gL * lineH) - viewTop);
                                                                        ctx.beginPath();
                                                                        ctx.moveTo(drawX, y1);
                                                                        ctx.lineTo(drawX, y2);
                                                                        if (isClosingBraceLine) {
                                                                            ctx.lineTo(drawX + Math.round(charW * 0.45), y2);
                                                                        }
                                                                        ctx.stroke();
                                                                        drawStart = -1;
                                                                    } else if (isClosingBraceLine && L > seg.startLine) {
                                                                        var prevRaw = (L - 1 >= 0 && L - 1 < lineIndents.length) ? lineIndents[L - 1] : -1;
                                                                        var prevEff = (L - 1 >= 0 && L - 1 < effectiveIndents.length) ? effectiveIndents[L - 1] : 0;
                                                                        var prevCanDraw = (prevRaw >= 0) ? (prevRaw > lvl) : (prevEff > lvl);
                                                                        if (prevCanDraw) {
                                                                            var y1 = topPadding + (gL * lineH) - viewTop;
                                                                            var y2 = topPadding + (gL * lineH) + (lineH * 0.5) - viewTop;
                                                                            ctx.beginPath();
                                                                            ctx.moveTo(drawX, y1);
                                                                            ctx.lineTo(drawX, y2);
                                                                            ctx.lineTo(drawX + Math.round(charW * 0.45), y2);
                                                                            ctx.stroke();
                                                                        }
                                                                    }
                                                                }
                                                            }

                                                            if (drawStart !== -1) {
                                                                var gStart = tabPane.isVirtualized ? (tabPane.windowStartLine + drawStart) : drawStart;
                                                                var y1 = topPadding + (gStart * lineH) - viewTop;
                                                                var y2 = seg.hasClosingBrace 
                                                                    ? (topPadding + (globalEnd * lineH) + (lineH * 0.5) - viewTop) 
                                                                    : (topPadding + ((globalEnd + 1) * lineH) - viewTop);
                                                                ctx.beginPath();
                                                                ctx.moveTo(drawX, y1);
                                                                ctx.lineTo(drawX, y2);
                                                                if (seg.hasClosingBrace) {
                                                                    ctx.lineTo(drawX + Math.round(charW * 0.45), y2);
                                                                }
                                                                ctx.stroke();
                                                            }
                                                        }
                                                        ctx.globalAlpha = 1.0;
                                                    }
                                                }

                                                Flickable {
                                                    id: editorFlickable
                                                    objectName: "editorFlickable"
                                                    anchors.fill: parent
                                                    interactive: false
                                                    clip: true
                                                    boundsBehavior: Flickable.StopAtBounds
                                                    contentWidth: (theme && theme.enableWordWrap) ? width : Math.max(width, codeTextArea.contentWidth + codeTextArea.leftPadding + codeTextArea.rightPadding + 80)
                                                    contentHeight: (theme && theme.enableWordWrap) ? Math.max(height, codeTextArea.contentHeight + codeTextArea.topPadding + codeTextArea.bottomPadding) : Math.max(height, tabPane.paneTotalLineCount * tabPane.paneLineHeight + codeTextArea.topPadding + codeTextArea.bottomPadding)

                                                    Timer {
                                                        id: windowShiftDebounceTimer
                                                        interval: 25
                                                        repeat: false
                                                        onTriggered: {
                                                            if (tabPane.isVirtualized) {
                                                                tabPane.checkAndShiftWindow(false, "wheel");
                                                            }
                                                        }
                                                    }

                                                    Timer {
                                                        id: scrollbarDragEndTimer
                                                        interval: 35
                                                        repeat: false
                                                        onTriggered: {
                                                            if (tabPane.isVirtualized) {
                                                                tabPane.checkAndShiftWindow(true, "scrollbar");
                                                            }
                                                        }
                                                    }

                                                    Timer {
                                                        id: visibleRangeDebounceTimer
                                                        interval: 100
                                                        repeat: false
                                                        onTriggered: {
                                                            if (tabPane.index === root.activeTabIndex && typeof backend !== "undefined" && backend && backend.update_visible_range) {
                                                                var lineH = tabPane.paneLineHeight > 0 ? tabPane.paneLineHeight : 18;
                                                                var sLine = Math.max(0, Math.floor(editorFlickable.contentY / lineH));
                                                                var eLine = sLine + Math.ceil(editorFlickable.height / lineH) + 4;
                                                                if (tabPane.isVirtualized) {
                                                                    sLine = Math.max(0, sLine - tabPane.windowStartLine);
                                                                    eLine = Math.max(0, eLine - tabPane.windowStartLine);
                                                                }
                                                                backend.update_visible_range(sLine, eLine);
                                                            }
                                                        }
                                                    }

                                                    onContentYChanged: {
                                                        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && functionHoverTooltip.isOpen) {
                                                            functionHoverTooltip.hide();
                                                        }
                                                        visibleRangeDebounceTimer.restart();
                                                        if (diagnosticsSquiggleCanvas && diagnosticsSquiggleCanvas.visible) {
                                                            diagnosticsSquiggleCanvas.requestPaint();
                                                        }
                                                        if (tabPane.isVirtualized) {
                                                            if (vScrollBar && vScrollBar.pressed) {
                                                                scrollbarDragEndTimer.restart();
                                                            } else {
                                                                var lineH = tabPane.paneLineHeight > 0 ? tabPane.paneLineHeight : 18.0;
                                                                var fVis = Math.max(0, Math.floor(editorFlickable.contentY / lineH));
                                                                var vHeight = (editorFlickable.height > 0) ? editorFlickable.height : 600;
                                                                var lVis = Math.min(tabPane.paneTotalLineCount - 1, fVis + Math.ceil(vHeight / lineH) + 2);
                                                                if ((fVis < tabPane.windowStartLine + 8 && tabPane.windowStartLine > 0) ||
                                                                    (lVis > tabPane.windowEndLine - 8 && tabPane.windowEndLine < tabPane.paneTotalLineCount - 1)) {
                                                                    windowShiftDebounceTimer.stop();
                                                                    tabPane.checkAndShiftWindow(false, "wheel");
                                                                } else if ((fVis < tabPane.windowStartLine + 80 && tabPane.windowStartLine > 0) ||
                                                                           (lVis > tabPane.windowEndLine - 80 && tabPane.windowEndLine < tabPane.paneTotalLineCount - 1)) {
                                                                    windowShiftDebounceTimer.restart();
                                                                }
                                                            }
                                                        }
                                                    }

                                                    WheelHandler {
                                                        target: editorFlickable
                                                        acceptedModifiers: Qt.NoModifier
                                                        orientation: Qt.Vertical
                                                        onWheel: function(event) {
                                                            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && functionHoverTooltip.isOpen) {
                                                                functionHoverTooltip.hide();
                                                            }
                                                            var delta = event.angleDelta.y;
                                                            if (delta === 0) return;
                                                            var lines = delta / 120.0;
                                                            var step = lines * tabPane.paneLineHeight * 3.0;
                                                            var maxY = Math.max(0, editorFlickable.contentHeight - editorFlickable.height);
                                                            editorFlickable.contentY = Math.max(0, Math.min(maxY, editorFlickable.contentY - step));
                                                        }
                                                    }

                                                    Timer {
                                                        id: saveZoomTimer
                                                        interval: 400
                                                        repeat: false
                                                        onTriggered: {
                                                            if (typeof theme !== "undefined" && theme) {
                                                                theme.saveSettings();
                                                            }
                                                        }
                                                    }

                                                    Timer {
                                                        id: zoomCoalesceTimer
                                                        interval: 25
                                                        repeat: false
                                                        onTriggered: {
                                                            if (typeof theme === "undefined" || !theme || theme.enableMouseWheelZoom === false) return;
                                                            if (Math.abs(zoomWheelHandler.deltaAccumulator) >= 30) {
                                                                var steps = Math.round(zoomWheelHandler.deltaAccumulator / 120.0);
                                                                if (steps === 0) steps = (zoomWheelHandler.deltaAccumulator > 0) ? 1 : -1;
                                                                zoomWheelHandler.deltaAccumulator = 0.0;
                                                                var currentSize = theme.editorFontSize;
                                                                var newSize = Math.max(8, Math.min(48, currentSize + steps));
                                                                if (newSize !== currentSize) {
                                                                    theme.editorFontSize = newSize;
                                                                    saveZoomTimer.restart();
                                                                }
                                                            } else {
                                                                zoomWheelHandler.deltaAccumulator = 0.0;
                                                            }
                                                        }
                                                    }

                                                    WheelHandler {
                                                        id: zoomWheelHandler
                                                        target: null
                                                        acceptedModifiers: Qt.ControlModifier
                                                        orientation: Qt.Vertical

                                                        property real deltaAccumulator: 0.0

                                                        onWheel: function(event) {
                                                            if (typeof theme === "undefined" || !theme || theme.enableMouseWheelZoom === false) return;
                                                            var delta = event.angleDelta.y;
                                                            if (delta === 0) return;

                                                            deltaAccumulator += delta;
                                                            if (Math.abs(deltaAccumulator) >= 60) {
                                                                zoomCoalesceTimer.stop();
                                                                var steps = Math.round(deltaAccumulator / 120.0);
                                                                if (steps === 0) steps = (deltaAccumulator > 0) ? 1 : -1;
                                                                deltaAccumulator = 0.0;
                                                                var currentSize = theme.editorFontSize;
                                                                var newSize = Math.max(8, Math.min(48, currentSize + steps));
                                                                if (newSize !== currentSize) {
                                                                    theme.editorFontSize = newSize;
                                                                    saveZoomTimer.restart();
                                                                }
                                                            } else {
                                                                zoomCoalesceTimer.restart();
                                                            }
                                                        }
                                                    }

                                                    WheelHandler {
                                                        target: editorFlickable
                                                        acceptedModifiers: Qt.ShiftModifier
                                                        orientation: Qt.Horizontal
                                                        onWheel: function(event) {
                                                            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && functionHoverTooltip.isOpen) {
                                                                functionHoverTooltip.hide();
                                                            }
                                                            var delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x;
                                                            if (delta === 0) return;
                                                            var step = (delta / 120.0) * 80.0;
                                                            var maxX = Math.max(0, editorFlickable.contentWidth - editorFlickable.width);
                                                            editorFlickable.contentX = Math.max(0, Math.min(maxX, editorFlickable.contentX - step));
                                                        }
                                                    }

                                                    ScrollBar.vertical: ScrollBar {
                                                        id: vScrollBar
                                                        policy: ScrollBar.AsNeeded
                                                        width: 10
                                                        active: true

                                                        onPressedChanged: {
                                                            if (!pressed && tabPane.isVirtualized) {
                                                                scrollbarDragEndTimer.stop();
                                                                tabPane.checkAndShiftWindow(true, "scrollbar_release");
                                                            }
                                                        }
                                                    }

                                                    ScrollBar.horizontal: ScrollBar {
                                                        id: hScrollBar
                                                        policy: ScrollBar.AsNeeded
                                                        height: 10
                                                        active: true
                                                    }


                                                    // Current Line Highlight Band
                                                    Rectangle {
                                                        id: currentLineHighlight
                                                        objectName: "currentLineHighlight"
                                                        x: 0
                                                        y: (codeTextArea && codeTextArea.cursorRectangle.height > 0) ? (materializedEditorContainer.y + codeTextArea.cursorRectangle.y) : ((root.cursorLine - 1) * tabPane.paneLineHeight + codeTextArea.topPadding)
                                                        width: Math.max(editorFlickable.contentWidth, editorFlickable.width)
                                                        height: (codeTextArea && codeTextArea.cursorRectangle.height > 0) ? codeTextArea.cursorRectangle.height : tabPane.paneLineHeight
                                                        color: (theme && theme.synCurrentLine) ? theme.synCurrentLine : "transparent"
                                                        border.color: (theme && theme.borderCurrentLine) ? theme.borderCurrentLine : ((theme && theme.borderSubtle) ? theme.borderSubtle : "#282828")
                                                        border.width: (border.color && border.color !== "transparent") ? 1 : 0
                                                        z: 0
                                                        visible: codeTextArea.cursorRectangle.height > 0 && tabPane.index === root.activeTabIndex
                                                    }

                                                    // Viewport Background Click Handler (Ensures focus & places cursor when clicking empty/overscroll space)
                                                    MouseArea {
                                                        anchors.fill: parent
                                                        acceptedButtons: Qt.LeftButton
                                                        hoverEnabled: true
                                                        cursorShape: Qt.IBeamCursor
                                                        z: 0
                                                        onPressed: function(mouse) {
                                                            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
                                                                functionHoverTooltip.hide();
                                                            }
                                                            if (root.extraCursors.length > 0 && !(mouse.modifiers & Qt.AltModifier)) {
                                                                root.extraCursors = [];
                                                            }
                                                            codeTextArea.forceActiveFocus();
                                                            var containerY = tabPane.isVirtualized ? (tabPane.windowStartLine * tabPane.paneLineHeight) : 0;
                                                            var localY = mouse.y - containerY;
                                                            var charPos = codeTextArea.positionAt(mouse.x, localY);
                                                            if (charPos >= 0) {
                                                                codeTextArea.cursorPosition = charPos;
                                                            }
                                                            codeTextArea.cursorVisible = true;
                                                            root.updateCursorPosition();
                                                        }
                                                    }

                                                    Item {
                                                        id: materializedEditorContainer
                                                        x: 0
                                                        y: tabPane.isVirtualized ? (tabPane.windowStartLine * tabPane.paneLineHeight) : 0
                                                        width: (theme && theme.enableWordWrap) ? editorFlickable.width : editorFlickable.contentWidth
                                                        height: tabPane.isVirtualized ? ((tabPane.windowEndLine - tabPane.windowStartLine + 1) * tabPane.paneLineHeight + codeTextArea.topPadding + codeTextArea.bottomPadding) : editorFlickable.contentHeight
                                                        z: 1

                                                        TextArea {
                                                            id: codeTextArea
                                                            objectName: "codeTextArea"
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            topPadding: 6
                                                            bottomPadding: 6
                                                            leftPadding: 10
                                                            rightPadding: 24
                                                            wrapMode: (theme && theme.enableWordWrap) ? TextArea.WrapAtWordBoundaryOrAnywhere : TextArea.NoWrap
                                                            tabStopDistance: (theme ? theme.tabSize : 4) * tabPane.paneCharWidth
                                                            color: theme ? theme.textPrimary : "#cccccc"
                                                            selectionColor: theme ? theme.synSelection : "#264f78"
                                                            selectedTextColor: theme ? theme.textBright : "#ffffff"
                                                            font.pixelSize: tabPane.paneFontSize
                                                            font.family: (typeof theme !== "undefined" && theme && (theme.editorFontFamily || theme.fontFamilyMono)) ? (theme.editorFontFamily || theme.fontFamilyMono) : "Consolas, 'Cascadia Code', 'JetBrains Mono', 'Courier New', monospace"
                                                            selectByMouse: true
                                                            enabled: !(root.currentTab && root.currentTab.isWhiteboard)
                                                            focus: tabPane.index === root.activeTabIndex && !(root.currentTab && root.currentTab.isWhiteboard)
                                                            cursorVisible: true
                                                            cursorDelegate: Item {
                                                                width: 0
                                                                height: 0
                                                                visible: false
                                                            }
                                                            textFormat: TextArea.PlainText
                                                            background: null
                                                            text: (typeof model !== "undefined" && model && model.content && !tabPane.isSpecialNonCodeTab) ? model.content : ""

                                                            // High-Contrast Solid/Blinking Text Insertion Caret (|)
                                                            Rectangle {
                                                                id: activeCaretRect
                                                                objectName: "activeCaretRect"
                                                                x: codeTextArea.cursorRectangle.x
                                                                y: codeTextArea.cursorRectangle.y
                                                                width: 2
                                                                height: codeTextArea.cursorRectangle.height > 0 ? codeTextArea.cursorRectangle.height : tabPane.paneLineHeight
                                                                color: (typeof theme !== "undefined" && theme && theme.accent) ? theme.accent : "#38bdf8"
                                                                visible: (tabPane.index === root.activeTabIndex)
                                                                z: 100
                                                                opacity: 1.0

                                                                Timer {
                                                                    id: caretBlinkTimer
                                                                    interval: 530
                                                                    repeat: true
                                                                    running: activeCaretRect.visible && codeTextArea.activeFocus
                                                                    onTriggered: activeCaretRect.opacity = (activeCaretRect.opacity > 0.5 ? 0.0 : 1.0)
                                                                }

                                                                Connections {
                                                                    target: codeTextArea
                                                                    function onCursorPositionChanged() {
                                                                        activeCaretRect.opacity = 1.0;
                                                                        caretBlinkTimer.restart();
                                                                    }
                                                                    function onActiveFocusChanged() {
                                                                        activeCaretRect.opacity = 1.0;
                                                                        if (codeTextArea.activeFocus) {
                                                                            caretBlinkTimer.restart();
                                                                        }
                                                                    }
                                                                }
                                                            }

                                                            // Left-click MouseArea for Alt+Click multi-cursor and normal click collapse
                                                            MouseArea {
                                                                id: multiCursorLeftClickArea
                                                                anchors.fill: parent
                                                                acceptedButtons: Qt.LeftButton
                                                                propagateComposedEvents: true
                                                                hoverEnabled: false
                                                                z: 20
                                                                cursorShape: Qt.IBeamCursor
                                                                onPressed: function(mouse) {
                                                                    if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
                                                                        functionHoverTooltip.hide();
                                                                    }
                                                                    codeTextArea.forceActiveFocus();
                                                                    codeTextArea.cursorVisible = true;
                                                                    activeCaretRect.opacity = 1.0;
                                                                    caretBlinkTimer.restart();

                                                                    if (mouse.modifiers & Qt.AltModifier) {
                                                                        mouse.accepted = true;
                                                                        var charPos = codeTextArea.positionAt(mouse.x, mouse.y);
                                                                        if (charPos >= 0) {
                                                                            root.toggleExtraCursor(charPos);
                                                                        }
                                                                    } else {
                                                                        if (root.extraCursors.length > 0) {
                                                                            root.extraCursors = [];
                                                                            root.multiCursorUndoStack = [];
                                                                            root.multiCursorRedoStack = [];
                                                                        }
                                                                        mouse.accepted = false;
                                                                    }
                                                                }
                                                            }

                                                            property int hoverWordStart: -1
                                                            property int hoverWordEnd: -1

                                                            Timer {
                                                                id: hoverDebounceTimer
                                                                interval: 200
                                                                repeat: false
                                                                onTriggered: {
                                                                    if (!editorMouseArea.containsMouse || tabPane.index !== root.activeTabIndex || !codeTextArea) {
                                                                        root.hoverRequestSeq++;
                                                                        root.pendingHoverContext = null;
                                                                        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && !functionHoverTooltip.isMouseOver) {
                                                                            functionHoverTooltip.hide();
                                                                            codeTextArea.hoverWordStart = -1;
                                                                            codeTextArea.hoverWordEnd = -1;
                                                                        }
                                                                        return;
                                                                    }
                                                                    var hx = editorMouseArea.lastHoverX;
                                                                    var hy = editorMouseArea.lastHoverY;
                                                                    var charPos = codeTextArea.positionAt(hx, hy);
                                                                    if (charPos < 0 || charPos >= codeTextArea.text.length) {
                                                                        root.hoverRequestSeq++;
                                                                        root.pendingHoverContext = null;
                                                                        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && !functionHoverTooltip.isMouseOver) {
                                                                            functionHoverTooltip.hide();
                                                                            codeTextArea.hoverWordStart = -1;
                                                                            codeTextArea.hoverWordEnd = -1;
                                                                        }
                                                                        return;
                                                                    }

                                                                    var text = codeTextArea.text;

                                                                    // Check if hovering over an active diagnostic problem
                                                                    if (root.currentDiagnostics && root.currentDiagnostics.length > 0) {
                                                                        var curFile = root.activeFilePath || root.activeFileName || "";
                                                                        var curNorm = curFile.replace(/\\/g, "/").toLowerCase();
                                                                        var curBase = curNorm.split("/").pop();
                                                                        var dLine = 1, dCol = 0;
                                                                        for (var ci = 0; ci < charPos; ci++) {
                                                                            if (text.charAt(ci) === '\n') { dLine++; dCol = 0; } else { dCol++; }
                                                                        }
                                                                        if (tabPane.isVirtualized) dLine += tabPane.windowStartLine;

                                                                        for (var di = 0; di < root.currentDiagnostics.length; di++) {
                                                                            var pDiag = root.currentDiagnostics[di];
                                                                            if (!pDiag) continue;
                                                                            var pPath = (pDiag.filePath || pDiag.file || "").replace(/\\/g, "/").toLowerCase();
                                                                            var pBase = pPath.split("/").pop();
                                                                            if (pPath && curNorm !== pPath && curBase !== pBase && !curNorm.endsWith(pPath) && !pPath.endsWith(curBase)) continue;

                                                                            if (pDiag.line === dLine && Math.abs(pDiag.column - (dCol + 1)) <= Math.max(pDiag.length || 1, 4)) {
                                                                                var dr = codeTextArea.positionToRectangle(charPos);
                                                                                var dpt = codeTextArea.mapToItem(codeEditorContainer, dr.x, dr.y);
                                                                                if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
                                                                                    var diagTitle = (pDiag.severity === "error" ? "Error: " : "Warning: ") + pDiag.message;
                                                                                    functionHoverTooltip.showAt(dpt.x, dpt.y, pDiag.source || "Diagnostic", diagTitle, "", pDiag.severity || "error", codeEditorContainer.width, codeEditorContainer.height, dr.height, []);
                                                                                }
                                                                                codeTextArea.hoverWordStart = charPos;
                                                                                codeTextArea.hoverWordEnd = charPos + (pDiag.length || 1);
                                                                                return;
                                                                            }
                                                                        }
                                                                    }
                                                                    var ch = text.charAt(charPos);
                                                                    if (!/[a-zA-Z0-9_]/.test(ch)) {
                                                                        root.hoverRequestSeq++;
                                                                        root.pendingHoverContext = null;
                                                                        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && !functionHoverTooltip.isMouseOver) {
                                                                            functionHoverTooltip.hide();
                                                                            codeTextArea.hoverWordStart = -1;
                                                                            codeTextArea.hoverWordEnd = -1;
                                                                        }
                                                                        return;
                                                                    }

                                                                    var wordStart = charPos;
                                                                    while (wordStart > 0 && /[a-zA-Z0-9_]/.test(text.charAt(wordStart - 1))) {
                                                                        wordStart--;
                                                                    }
                                                                    var wordEnd = charPos;
                                                                    while (wordEnd < text.length && /[a-zA-Z0-9_]/.test(text.charAt(wordEnd))) {
                                                                        wordEnd++;
                                                                    }

                                                                    var line = 1, col = 0;
                                                                    for (var i = 0; i < wordStart; i++) {
                                                                        if (text.charAt(i) === '\n') {
                                                                            line++;
                                                                            col = 0;
                                                                        } else {
                                                                            col++;
                                                                        }
                                                                    }

                                                                    if (tabPane.isVirtualized) {
                                                                        line += tabPane.windowStartLine;
                                                                        tabPane.flushBackingSlice();
                                                                    }

                                                                    var filePath = (model && model.path) ? model.path : "";
                                                                    var hoverPath = filePath || tabPane.tabKey || "";
                                                                    var fallbackText = tabPane.isVirtualized ? "" : text;
                                                                    var reqId = ++root.hoverRequestSeq;
                                                                    root.pendingHoverContext = {
                                                                        area: codeTextArea,
                                                                        container: codeEditorContainer,
                                                                        wordStart: wordStart,
                                                                        wordEnd: wordEnd
                                                                    };

                                                                    if (typeof backend !== "undefined" && backend && backend.request_hover_info) {
                                                                        backend.request_hover_info(reqId, hoverPath, line, col, fallbackText);
                                                                    } else if (typeof backend !== "undefined" && backend && backend.get_hover_info) {
                                                                        var fullText = (tabPane.isVirtualized && backend.get_backing_text) ? backend.get_backing_text(tabPane.tabKey) : text;
                                                                        var res = backend.get_hover_info(filePath, line, col, fullText);
                                                                        if (reqId === root.hoverRequestSeq) {
                                                                            root._applyHoverResult(res, root.pendingHoverContext);
                                                                            root.pendingHoverContext = null;
                                                                        }
                                                                    }
                                                                }
                                                            }

                                                            Component.onCompleted: {
                                                                Qt.callLater(function() {
                                                                    if (tabPane && tabPane.isSpecialNonCodeTab) {
                                                                        return;
                                                                    }
                                                                    if (tabPane && tabPane.index === root.activeTabIndex) {
                                                                        codeTextArea.forceActiveFocus();
                                                                    }
                                                                    if (tabPane && tabPane.index === root.activeTabIndex && typeof backend !== "undefined" && backend && backend.register_text_area) {
                                                                        backend.register_text_area(codeTextArea, (model && model.path) ? model.path : "", (model && model.languageId) ? model.languageId : "text");
                                                                    }
                                                                    if (tabPane) {
                                                                        if (tabPane.isVirtualized) {
                                                                            tabPane.checkAndShiftWindow(true);
                                                                        }
                                                                        if (canvasDebounceTimer) {
                                                                            if (theme && theme.enableAutocomplete) {
                                                                root.autocompleteDismissed = false;
                                                                var curP = codeTextArea.cursorPosition;
                                                                var chBefore = (curP > 0 && curP <= codeTextArea.text.length) ? codeTextArea.text.charAt(curP - 1) : "";
                                                                if (chBefore === "." || (curP < codeTextArea.text.length && codeTextArea.text.charAt(curP) === ".")) {
                                                                    autocompleteTimer.interval = 10;
                                                                    autocompleteTimer.restart();
                                                                }
                                                            }
                                                            canvasDebounceTimer.restart();
                                                                        }
                                                                    }
                                                                });
                                                            }

                                                        signal selection(string code)

                                                        onSelectedTextChanged: {
                                                            selection(codeTextArea.selectedText);
                                                        }

                                                                                                                 // Selection Occurrences Highlight Overlays
                                                         Repeater {
                                                             model: (tabPane.index === root.activeTabIndex) ? root.selectionOccurrences : []
                                                             delegate: Rectangle {
                                                                 property var occRect: codeTextArea.positionToRectangle(modelData.start)
                                                                 property var occEndRect: codeTextArea.positionToRectangle(modelData.end)
                                                                 x: occRect.x
                                                                 y: occRect.y
                                                                 width: Math.max(8, occEndRect.x - occRect.x)
                                                                 height: occRect.height > 0 ? occRect.height : root.editorLineHeight
                                                                 color: "#38bdf8"
                                                                 opacity: 0.28
                                                                 border.color: "#38bdf888"
                                                                 border.width: 1
                                                                 radius: 2
                                                                 z: 5
                                                             }
                                                         }

                                                         // Multi-Cursor Extra Selection Highlights
                                                        Repeater {
                                                            model: (tabPane.index === root.activeTabIndex) ? root.extraCursors : []
                                                            delegate: Rectangle {
                                                                property int sPos: typeof modelData === "object" ? Math.min(modelData.start, modelData.end) : modelData
                                                                property int ePos: typeof modelData === "object" ? Math.max(modelData.start, modelData.end) : modelData
                                                                visible: sPos !== ePos
                                                                property var r1: codeTextArea.positionToRectangle(sPos)
                                                                property var r2: codeTextArea.positionToRectangle(ePos)
                                                                x: r1.x
                                                                y: r1.y
                                                                width: Math.max(4, r2.x - r1.x)
                                                                height: r1.height > 0 ? r1.height : root.editorLineHeight
                                                                color: theme ? theme.synSelection : "#264f78"
                                                                opacity: 0.65
                                                                radius: 2
                                                                z: 4
                                                            }
                                                        }

                                                        // Multi-Cursor Caret Overlays
                                                        Repeater {
                                                            model: (tabPane.index === root.activeTabIndex) ? root.extraCursors : []
                                                            delegate: Rectangle {
                                                                property int cPos: typeof modelData === "object" ? modelData.cursor : modelData
                                                                property var curRect: codeTextArea.positionToRectangle(cPos)
                                                                x: curRect.x
                                                                y: curRect.y
                                                                width: 2
                                                                height: curRect.height > 0 ? curRect.height : root.editorLineHeight
                                                                color: theme ? theme.accent : "#0078d4"
                                                                visible: extraCursorBlinkTimer.blinkOn
                                                                z: 15
                                                            }
                                                        }

                                                        Timer {
                                                            id: extraCursorBlinkTimer
                                                            interval: 500
                                                            running: root.extraCursors.length > 0 && tabPane.index === root.activeTabIndex
                                                            repeat: true
                                                            property bool blinkOn: true
                                                            onTriggered: blinkOn = !blinkOn
                                                        }

                                                        // Floating AI Replace Pill on top of active selection
                                                        Rectangle {
                                                            id: floatingAiSelectionPill
                                                            objectName: "floatingAiSelectionPill"
                                                            z: 90

                                                            readonly property bool hasActiveSelection: codeTextArea.selectionStart !== codeTextArea.selectionEnd
                                                            readonly property int curSelStart: Math.min(codeTextArea.selectionStart, codeTextArea.selectionEnd)
                                                            readonly property int curSelEnd: Math.max(codeTextArea.selectionStart, codeTextArea.selectionEnd)
                                                            readonly property bool matchesPendingSelection: root.hasPendingAiReplacement && (curSelStart === root.pendingAiStart && curSelEnd === root.pendingAiEnd)

                                                            visible: (tabPane.index === root.activeTabIndex) && !findReplaceBar.visible && hasActiveSelection && isReplacementReady && (typeof theme === "undefined" || !theme || theme.enableAI !== false)

                                                            readonly property bool isPendingForCurrent: matchesPendingSelection
                                                            readonly property bool isGenerating: isPendingForCurrent && root.isAiReplacementGenerating
                                                            readonly property bool isReplacementReady: isPendingForCurrent && !root.isAiReplacementGenerating && root.pendingAiCode.length > 0

                                                            enabled: isReplacementReady
                                                            opacity: 1.0

                                                            property var origSelRect: hasActiveSelection ? codeTextArea.positionToRectangle(curSelStart) : null
                                                            x: origSelRect ? Math.max(codeTextArea.leftPadding, Math.min(codeTextArea.width - width - 12, origSelRect.x)) : 0
                                                            y: origSelRect ? (origSelRect.y - height - 6 < 0 ? (origSelRect.y + (origSelRect.height > 0 ? origSelRect.height : root.editorLineHeight) + 4) : (origSelRect.y - height - 6)) : 0

                                                            width: pillRow.implicitWidth + 18
                                                            height: 24
                                                            radius: 4
                                                            color: pillMa.containsMouse ? (theme ? theme.accentHover : "#1084d8") : (theme ? theme.accent : "#0078d4")
                                                            border.color: theme ? theme.borderFocus : "#60a5fa"
                                                            border.width: 1

                                                            RowLayout {
                                                                id: pillRow
                                                                anchors.centerIn: parent
                                                                spacing: 5

                                                                VectorIcon {
                                                                    name: "sparkles"
                                                                    size: 11
                                                                    color: "#ffffff"
                                                                }

                                                                Text {
                                                                    text: "Replace with AI"
                                                                    color: "#ffffff"
                                                                font.pixelSize: _uiFontSize
                                                                font.bold: true
                                                                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                                                }
                                                            }

                                                            MouseArea {
                                                                id: pillMa
                                                                anchors.fill: parent
                                                                hoverEnabled: floatingAiSelectionPill.enabled
                                                                cursorShape: floatingAiSelectionPill.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                                onClicked: {
                                                                    if (!floatingAiSelectionPill.enabled || !floatingAiSelectionPill.isReplacementReady) return;

                                                                    root.replaceSelection(root.pendingAiStart, root.pendingAiEnd, root.pendingAiCode, root.pendingAiOriginalText);
                                                                    root.clearPendingAiReplacement();
                                                                }
                                                            }
                                                        }

                                                                                                                



                                                        // Child right-click and text-hover interceptor
                                                        MouseArea {
                                                            id: editorMouseArea
                                                            anchors.fill: parent
                                                            acceptedButtons: Qt.RightButton
                                                            hoverEnabled: true
                                                            z: 10
                                                            cursorShape: Qt.IBeamCursor

                                                            property real lastHoverX: 0
                                                            property real lastHoverY: 0

                                                            onPressed: function(mouse) {
                                                                if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
                                                                    functionHoverTooltip.hide();
                                                                }
                                                                mouse.accepted = true;
                                                                var containerPos = mapToItem(codeEditorContainer, mouse.x, mouse.y);
                                                                rightClickOverlay.handleRightClickPress(containerPos.x, containerPos.y);
                                                            }

                                                            onReleased: function(mouse) {
                                                                mouse.accepted = true;
                                                                var containerPos = mapToItem(codeEditorContainer, mouse.x, mouse.y);
                                                                rightClickOverlay.handleRightClickRelease(containerPos.x, containerPos.y);
                                                            }

                                                            onCanceled: {
                                                                rightClickOverlay.handleRightClickCancel();
                                                            }

                                                            onPositionChanged: function(mouse) {
                                                                if (mouse.buttons & Qt.RightButton) {
                                                                    if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
                                                                        functionHoverTooltip.hide();
                                                                    }
                                                                    mouse.accepted = true;
                                                                    var containerPos = mapToItem(codeEditorContainer, mouse.x, mouse.y);
                                                                    rightClickOverlay.handleRightClickMove(containerPos.x, containerPos.y);
                                                                    return;
                                                                }

                                                                lastHoverX = mouse.x;
                                                                lastHoverY = mouse.y;

                                                                if (tabPane.index === root.activeTabIndex) {
                                                                    if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && functionHoverTooltip.isOpen) {
                                                                        if (functionHoverTooltip.isMouseOver) {
                                                                            functionHoverTooltip.cancelExit();
                                                                            return;
                                                                        }
                                                                        var pos = codeTextArea.positionAt(mouse.x, mouse.y);
                                                                        if (pos >= codeTextArea.hoverWordStart && pos < codeTextArea.hoverWordEnd) {
                                                                            functionHoverTooltip.cancelExit();
                                                                            return; // Still in hovered word region
                                                                        }

                                                                        // Check bridge corridor between word and tooltip
                                                                        var containerPos = mapToItem(codeEditorContainer, mouse.x, mouse.y);
                                                                        var ttX = functionHoverTooltip.x;
                                                                        var ttY = functionHoverTooltip.y;
                                                                        var ttW = functionHoverTooltip.width;
                                                                        var ttH = functionHoverTooltip.height;
                                                                        var minX = Math.min(functionHoverTooltip.targetHeadX, ttX) - 10;
                                                                        var maxX = Math.max(functionHoverTooltip.targetHeadX + 60, ttX + ttW) + 10;
                                                                        var minY = Math.min(ttY, functionHoverTooltip.targetHeadY) - 6;
                                                                        var maxY = Math.max(ttY + ttH, functionHoverTooltip.targetHeadY + functionHoverTooltip.targetLineH) + 6;

                                                                        if (containerPos.x < minX || containerPos.x > maxX || containerPos.y < minY || containerPos.y > maxY) {
                                                                            functionHoverTooltip.hide();
                                                                            codeTextArea.hoverWordStart = -1;
                                                                            codeTextArea.hoverWordEnd = -1;
                                                                        }
                                                                    }
                                                                    hoverDebounceTimer.restart();
                                                                }
                                                            }

                                                            onExited: {
                                                                hoverDebounceTimer.stop();
                                                                if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && !functionHoverTooltip.isMouseOver) {
                                                                    functionHoverTooltip.hide();
                                                                    codeTextArea.hoverWordStart = -1;
                                                                    codeTextArea.hoverWordEnd = -1;
                                                                }
                                                            }
                                                        }

                                                        onActiveFocusChanged: {
                                                            if (codeTextArea.activeFocus) {
                                                                root.updateCursorPosition();
                                                            }
                                                        }

                                                        onCursorPositionChanged: {
                                                            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && functionHoverTooltip.isOpen) {
                                                                functionHoverTooltip.hide();
                                                            }
                                                            if (tabPane.index === root.activeTabIndex) {
                                                                if (!root.isRestoringTab && !tabPane.isShifting && !root.isInitialTextLoading) {
                                                                    root.updateCursorPosition();
                                                                    root.ensureCursorVisible();
                                                                }
                                                                
                                                                if (codeTextArea.selectedText && codeTextArea.selectedText.length >= 2) {
                                                                    selectionOccurrenceDebounceTimer.restart();
                                                                } else if (root.selectionOccurrences && root.selectionOccurrences.length > 0) {
                                                                    selectionOccurrenceDebounceTimer.stop();
                                                                    root.selectionOccurrences = [];
                                                                }
                                                                if (breadcrumbsBar && typeof breadcrumbsBar.updateActiveSymbolForLine === "function") {
                                                                    breadcrumbsBar.updateActiveSymbolForLine(root.cursorLine);
                                                                }
                                                                if (suggestionModel.count > 0 && !autocompleteTimer.running) {
                                                                    var curPos = codeTextArea.cursorPosition;
                                                                    var chAtCur = (curPos > 0 && curPos <= codeTextArea.text.length) ? codeTextArea.text.charAt(curPos - 1) : "";
                                                                    if (chAtCur !== "." && !/[a-zA-Z0-9_]/.test(chAtCur)) {
                                                                        suggestionModel.clear();
                                                                    }
                                                                }
                                                            }
                                                        }

                                                        Timer {
                                                            id: selectionOccurrenceDebounceTimer
                                                            interval: 120
                                                            repeat: false
                                                            onTriggered: {
                                                                if (codeTextArea && codeTextArea.selectedText && codeTextArea.selectedText.length >= 2) {
                                                                    root.updateSelectionOccurrences();
                                                                }
                                                            }
                                                        }

                                                        property int prevLineCountForFold: 1
                                                        onLineCountChanged: {
                                                            var newLC = Math.max(1, codeTextArea.lineCount);
                                                            if (!tabPane.isVirtualized) {
                                                                tabPane.paneTotalLineCount = newLC;
                                                            }
                                                            var prevLC = codeTextArea.prevLineCountForFold;
                                                            codeTextArea.prevLineCountForFold = newLC;
                                                            if (!root.isFoldingOperation && !root.isInitialTextLoading && !root.isRestoringTab && !tabPane.isShifting && newLC !== prevLC) {
                                                                var fKeys = Object.keys(root.foldedMap || {});
                                                                if (fKeys.length > 0) {
                                                                    var lDelta = newLC - prevLC;
                                                                    var curL = root.cursorLine || 1;
                                                                    var threshold = lDelta > 0 ? (curL - lDelta) : curL;
                                                                    var shiftedMap = {};
                                                                    var changedFolds = false;
                                                                    for (var fk in root.foldedMap) {
                                                                        var fNum = parseInt(fk);
                                                                        if (fNum >= threshold) {
                                                                            shiftedMap[Math.max(1, fNum + lDelta)] = root.foldedMap[fk];
                                                                            changedFolds = true;
                                                                        } else {
                                                                            shiftedMap[fNum] = root.foldedMap[fk];
                                                                        }
                                                                    }
                                                                    if (changedFolds) {
                                                                        root.foldedMap = shiftedMap;
                                                                        root._resyncFoldedMapWithText(codeTextArea.text);
                                                                        if (typeof foldAnalysisTimer !== "undefined" && foldAnalysisTimer) {
                                                                            foldAnalysisTimer.restart();
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }

                                                        onTextEdited: {
                                                            if (tabPane && tabPane.isSpecialNonCodeTab) return;
                                                            if (root.isInitialTextLoading || root.isRestoringTab || tabPane.isShifting || root.isFoldingOperation) return;
                                                            if (index !== root.activeTabIndex) return;
                                                            root.clearDiagnosticsOnCurrentLine();
                                                            if (index >= 0 && index < tabModel.count) {
                                                                var curTab = tabModel.get(index);
                                                                if (curTab && !curTab.isDirty) {
                                                                    tabModel.setProperty(index, "isDirty", true);
                                                                    root.dirtyVersion++;
                                                                    if (index === root.activeTabIndex) {
                                                                        root.activeFileChanged(curTab.path || "", curTab.title || "", root.currentLanguage, true);
                                                                    }
                                                                }
                                                            }
                                                        }

                                                        onTextChanged: {
                                                            if (tabPane && tabPane.isSpecialNonCodeTab) return;
                                                            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && functionHoverTooltip.isOpen) {
                                                                functionHoverTooltip.hide();
                                                            }
                                                            if (root.isInitialTextLoading || root.isRestoringTab || tabPane.isShifting || root.isFoldingOperation) return;
                                                            if (index >= 0 && index < tabModel.count) {
                                                                var curTab = tabModel.get(index);
                                                                if (curTab) {
                                                                    // Coalesce backing slice update (60ms debounce) so typing has 0ms overhead
                                                                    backingSliceDebounceTimer.restart();
                                                                }
                                                            }
                                                            if (root.isSplitEditor && root.secondaryTabIndex === index && typeof secCodeTextArea !== "undefined" && secCodeTextArea && secCodeTextArea.text !== codeTextArea.text) {
                                                                root.isSyncingSecondary = true;
                                                                try {
                                                                    secCodeTextArea.text = codeTextArea.text;
                                                                } finally {
                                                                    root.isSyncingSecondary = false;
                                                                }
                                                            }
                                                            if (theme && theme.enableAutocomplete) {
                                                                root.autocompleteDismissed = false;
                                                                var curP = codeTextArea.cursorPosition;
                                                                var chBefore = (curP > 0 && curP <= codeTextArea.text.length) ? codeTextArea.text.charAt(curP - 1) : "";
                                                                if (chBefore === "." || (curP < codeTextArea.text.length && codeTextArea.text.charAt(curP) === ".")) {
                                                                    autocompleteTimer.interval = 10;
                                                                    autocompleteTimer.restart();
                                                                }
                                                            }
                                                            canvasDebounceTimer.restart();
                                                            textChangeDebounceTimer.restart();
                                                            foldAnalysisTimer.restart();
                                                            diagnosticsTimer.restart();
                                                            minimapDeferredUpdateTimer.restart();
                                                        }

                                                        Keys.onShortcutOverride: function(event) {
                                                            if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ShiftModifier)) {
                                                                if (event.key === Qt.Key_C || event.key === Qt.Key_X || event.key === Qt.Key_V) {
                                                                    event.accepted = true;
                                                                }
                                                            }
                                                        }

                                                        Keys.onPressed: function(event) { handleKeyPressInternal(event); }

                                                        function handleKeyPressInternal(event) {
                                                            if (root.currentTab && (root.currentTab.isWhiteboard || root.currentTab.isWebPreview || root.currentTab.isSettings || root.currentTab.isExtensionDetails)) {
                                                                return;
                                                            }
                                                            if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip && functionHoverTooltip.isOpen) {
                                                                functionHoverTooltip.hide();
                                                            }
                                                            // Whole-line copy / cut / paste behavior
                                                            if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.ShiftModifier) && !(event.modifiers & Qt.AltModifier) && root.extraCursors.length === 0) {
                                                                if (event.key === Qt.Key_C) {
                                                                    root.handleEditorCopy(codeTextArea);
                                                                    event.accepted = true;
                                                                    return;
                                                                }
                                                                if (event.key === Qt.Key_X) {
                                                                    root.handleEditorCut(codeTextArea);
                                                                    event.accepted = true;
                                                                    return;
                                                                }
                                                                if (event.key === Qt.Key_V) {
                                                                    root.handleEditorPaste(codeTextArea);
                                                                    event.accepted = true;
                                                                    return;
                                                                }
                                                            }

                                                            // Snippet Placeholders Tab Navigation
                                                            if (root.activeSnippetStops && root.activeSnippetStops.length > 0) {
                                                                if (event.key === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier)) {
                                                                    root.activeSnippetStopIndex += 1;
                                                                    if (root.activeSnippetStopIndex < root.activeSnippetStops.length) {
                                                                        var nStop = root.activeSnippetStops[root.activeSnippetStopIndex];
                                                                        codeTextArea.select(nStop.start, nStop.end);
                                                                        event.accepted = true;
                                                                        return;
                                                                    } else {
                                                                        root.activeSnippetStops = [];
                                                                        root.activeSnippetStopIndex = -1;
                                                                    }
                                                                } else if (event.key === Qt.Key_Backtab || ((event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_Tab)) {
                                                                    if (root.activeSnippetStopIndex > 0) {
                                                                        root.activeSnippetStopIndex -= 1;
                                                                        var pStop = root.activeSnippetStops[root.activeSnippetStopIndex];
                                                                        codeTextArea.select(pStop.start, pStop.end);
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                } else if (event.key === Qt.Key_Escape) {
                                                                    root.activeSnippetStops = [];
                                                                    root.activeSnippetStopIndex = -1;
                                                                }
                                                            }

                                                            // F2 Rename File shortcut
                                                            if (event.key === Qt.Key_F2) {
                                                                if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.renameActiveOrSelectedFile) {
                                                                    mainWindow.renameActiveOrSelectedFile();
                                                                }
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 0. Multi-Cursor Next Occurrence: Ctrl+D
                                                            if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_D)) {
                                                                root.addNextOccurrenceCursor();
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 0.05 Find & Replace shortcuts
                                                            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
                                                                root.showFind(false);
                                                                event.accepted = true;
                                                                return;
                                                            }
                                                            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_H) {
                                                                root.showFind(true);
                                                                event.accepted = true;
                                                                return;
                                                            }
                                                            if (event.key === Qt.Key_F3) {
                                                                if (event.modifiers & Qt.ShiftModifier) {
                                                                    root.findPrev(findReplaceBar.findText, findReplaceBar.matchCase);
                                                                } else {
                                                                    root.findNext(findReplaceBar.findText, findReplaceBar.matchCase);
                                                                }
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 0.1 Inline Color Picker: Ctrl+Shift+C
                                                            if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier) && (event.key === Qt.Key_C)) {
                                                                root.openColorPickerAtCursor();
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 0.2 Live Web / Markdown Preview: Ctrl+Shift+V
                                                            if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier) && (event.key === Qt.Key_V)) {
                                                                root.openWebPreviewTab();
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 0.25 Ctrl+Down: Duplicate selected lines (or current line) below | Alt+Up / Alt+Down: Move line up/down
                                                            if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_Down && !(autocompletePopup.visible && suggestionModel.count > 0)) {
                                                                var dText = codeTextArea.text;
                                                                var cPos = codeTextArea.cursorPosition;
                                                                var dStart = codeTextArea.selectionStart;
                                                                var dEnd = codeTextArea.selectionEnd;
                                                                var hasSelD = (dStart !== undefined && dEnd !== undefined && dStart !== dEnd);
                                                                if (hasSelD) {
                                                                    var selLoD = Math.min(dStart, dEnd);
                                                                    var selHiD = Math.max(dStart, dEnd);
                                                                    var effHiD = (selHiD > selLoD && dText.charAt(selHiD - 1) === "\n") ? (selHiD - 1) : selHiD;
                                                                    var lStartD = dText.lastIndexOf("\n", selLoD - 1) + 1;
                                                                    var lEndD = dText.indexOf("\n", effHiD);
                                                                    if (lEndD === -1) lEndD = dText.length;
                                                                    var dupBlock = dText.substring(lStartD, lEndD);
                                                                    codeTextArea.insert(lEndD, "\n" + dupBlock);
                                                                    codeTextArea.select(lEndD + 1, lEndD + 1 + dupBlock.length);
                                                                } else {
                                                                    var lStart = dText.lastIndexOf("\n", cPos - 1) + 1;
                                                                    var lEnd = dText.indexOf("\n", cPos);
                                                                    if (lEnd === -1) lEnd = dText.length;
                                                                    var curLine = dText.substring(lStart, lEnd);
                                                                    codeTextArea.insert(lEnd, "\n" + curLine);
                                                                    codeTextArea.cursorPosition = lEnd + 1 + (cPos - lStart);
                                                                }
                                                                event.accepted = true;
                                                                return;
                                                            }
                                                            if ((event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.ShiftModifier) && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
                                                                var mText = codeTextArea.text;
                                                                var mPos = codeTextArea.cursorPosition;
                                                                var sStart = codeTextArea.selectionStart;
                                                                var sEnd = codeTextArea.selectionEnd;
                                                                var hasSel = (sStart !== undefined && sEnd !== undefined && sStart !== sEnd);
                                                                var selLo = hasSel ? Math.min(sStart, sEnd) : mPos;
                                                                var selHi = hasSel ? Math.max(sStart, sEnd) : mPos;
                                                                var effectiveHi = (hasSel && selHi > selLo && mText.charAt(selHi - 1) === "\n") ? (selHi - 1) : selHi;
                                                                var curStart = mText.lastIndexOf("\n", selLo - 1) + 1;
                                                                var curEnd = mText.indexOf("\n", effectiveHi);
                                                                if (curEnd === -1) curEnd = mText.length;
                                                                var colOff = mPos - curStart;
                                                                var curLineStr = mText.substring(curStart, curEnd);
                                                                if (event.key === Qt.Key_Up && curStart > 0) {
                                                                    var prevEnd = curStart - 1;
                                                                    var prevStart = mText.lastIndexOf("\n", prevEnd - 1) + 1;
                                                                    var prevLineStr = mText.substring(prevStart, prevEnd);
                                                                    var swappedUp = curLineStr + "\n" + prevLineStr;
                                                                    var deltaUp = -(prevLineStr.length + 1);
                                                                    codeTextArea.remove(prevStart, curEnd);
                                                                    codeTextArea.insert(prevStart, swappedUp);
                                                                    if (hasSel) {
                                                                        codeTextArea.select(sStart + deltaUp, sEnd + deltaUp);
                                                                    } else {
                                                                        codeTextArea.cursorPosition = prevStart + Math.min(colOff, curLineStr.length);
                                                                    }
                                                                } else if (event.key === Qt.Key_Down && curEnd < mText.length) {
                                                                    var nextStart = curEnd + 1;
                                                                    var nextEnd = mText.indexOf("\n", nextStart);
                                                                    if (nextEnd === -1) nextEnd = mText.length;
                                                                    var nextLineStr = mText.substring(nextStart, nextEnd);
                                                                    var swappedDown = nextLineStr + "\n" + curLineStr;
                                                                    var deltaDown = nextLineStr.length + 1;
                                                                    codeTextArea.remove(curStart, nextEnd);
                                                                    codeTextArea.insert(curStart, swappedDown);
                                                                    if (hasSel) {
                                                                        codeTextArea.select(sStart + deltaDown, sEnd + deltaDown);
                                                                    } else {
                                                                        codeTextArea.cursorPosition = curStart + nextLineStr.length + 1 + Math.min(colOff, curLineStr.length);
                                                                    }
                                                                }
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 0.3 Escape: Clear multi-cursors and suggestions
                                                            if (event.key === Qt.Key_Escape) {
                                                                var handledEsc = false;
                                                                if (root.extraCursors.length > 0) {
                                                                    root.extraCursors = [];
                                                                    handledEsc = true;
                                                                }
                                                                if (suggestionModel.count > 0) {
                                                                    suggestionModel.clear();
                                                                    handledEsc = true;
                                                                }
                                                                if (colorPickerPopup.visible) {
                                                                    colorPickerPopup.visible = false;
                                                                    handledEsc = true;
                                                                }
                                                                if (handledEsc) {
                                                                    event.accepted = true;
                                                                    return;
                                                                }
                                                            }

                                                            // 0.4 Multi-Cursor Copy & Paste & Undo/Redo Handling
                                                            if (root.extraCursors.length > 0 && (event.modifiers & Qt.ControlModifier)) {
                                                                if (event.key === Qt.Key_C) {
                                                                    var textDoc = codeTextArea.text;
                                                                    var selPieces = [];
                                                                    for (var ci = 0; ci < root.extraCursors.length; ci++) {
                                                                        var curObj = root.extraCursors[ci];
                                                                        var cStart = typeof curObj === "object" ? Math.min(curObj.start, curObj.end) : curObj;
                                                                        var cEnd = typeof curObj === "object" ? Math.max(curObj.start, curObj.end) : curObj;
                                                                        if (cStart !== cEnd) {
                                                                            selPieces.push(textDoc.substring(cStart, cEnd));
                                                                        }
                                                                    }
                                                                    if (selPieces.length > 0 && typeof backend !== "undefined" && backend && backend.set_clipboard_text) {
                                                                        root.copiedWholeLine = false;
                                                                        root.clipboardWholeLineText = "";
                                                                        backend.set_clipboard_text(selPieces.join("\n"));
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                } else if (event.key === Qt.Key_V) {
                                                                    var pasteText = "";
                                                                    if (typeof backend !== "undefined" && backend && backend.get_clipboard_text) {
                                                                        pasteText = backend.get_clipboard_text() || "";
                                                                    }
                                                                    if (pasteText.length > 0) {
                                                                        var snapUndo = root.multiCursorUndoStack.slice();
                                                                        snapUndo.push({ text: codeTextArea.text, cursors: JSON.parse(JSON.stringify(root.extraCursors)) });
                                                                        if (snapUndo.length > 50) snapUndo.shift();
                                                                        root.multiCursorUndoStack = snapUndo;
                                                                        root.multiCursorRedoStack = [];

                                                                        var pasteLines = pasteText.split("\n");
                                                                        var cursors = getNormalizedCursors();
                                                                        var isLineMatch = (pasteLines.length === cursors.length);
                                                                        var deltas = [];
                                                                        var localPos = [];

                                                                        for (var i = 0; i < cursors.length; i++) {
                                                                            var cur = cursors[i];
                                                                            var minP = Math.min(cur.start, cur.end);
                                                                            var maxP = Math.max(cur.start, cur.end);
                                                                            var curPaste = isLineMatch ? pasteLines[i] : pasteText;
                                                                            deltas.push(curPaste.length - (maxP - minP));
                                                                            localPos.push(minP + curPaste.length);
                                                                        }

                                                                        for (var pi = cursors.length - 1; pi >= 0; pi--) {
                                                                            var cur = cursors[pi];
                                                                            var minP = Math.min(cur.start, cur.end);
                                                                            var maxP = Math.max(cur.start, cur.end);
                                                                            var curPaste = isLineMatch ? pasteLines[pi] : pasteText;
                                                                            if (minP !== maxP) {
                                                                                codeTextArea.remove(minP, maxP);
                                                                            }
                                                                            codeTextArea.insert(minP, curPaste);
                                                                        }

                                                                        var newCursors = [];
                                                                        var cumShift = 0;
                                                                        for (var k = 0; k < cursors.length; k++) {
                                                                            var finalPos = localPos[k] + cumShift;
                                                                            newCursors.push({ start: finalPos, end: finalPos, cursor: finalPos });
                                                                            cumShift += deltas[k];
                                                                        }

                                                                        root.extraCursors = newCursors;
                                                                        if (newCursors.length > 0) {
                                                                            codeTextArea.cursorPosition = newCursors[newCursors.length - 1].cursor;
                                                                        }
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                } else if (event.key === Qt.Key_Z && !(event.modifiers & Qt.ShiftModifier)) {
                                                                    if (root.multiCursorUndoStack.length > 0) {
                                                                        var undoArr = root.multiCursorUndoStack.slice();
                                                                        var prevSnap = undoArr.pop();
                                                                        root.multiCursorUndoStack = undoArr;

                                                                        var redoArr = root.multiCursorRedoStack.slice();
                                                                        redoArr.push({ text: codeTextArea.text, cursors: JSON.parse(JSON.stringify(root.extraCursors)) });
                                                                        root.multiCursorRedoStack = redoArr;

                                                                        codeTextArea.text = prevSnap.text;
                                                                        root.extraCursors = prevSnap.cursors;
                                                                        if (prevSnap.cursors && prevSnap.cursors.length > 0) {
                                                                            var lastC = prevSnap.cursors[prevSnap.cursors.length - 1];
                                                                            codeTextArea.cursorPosition = (typeof lastC === "object") ? lastC.cursor : lastC;
                                                                        }
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                } else if (event.key === Qt.Key_Y || ((event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_Z)) {
                                                                    if (root.multiCursorRedoStack.length > 0) {
                                                                        var redoArr2 = root.multiCursorRedoStack.slice();
                                                                        var nextSnap = redoArr2.pop();
                                                                        root.multiCursorRedoStack = redoArr2;

                                                                        var undoArr2 = root.multiCursorUndoStack.slice();
                                                                        undoArr2.push({ text: codeTextArea.text, cursors: JSON.parse(JSON.stringify(root.extraCursors)) });
                                                                        root.multiCursorUndoStack = undoArr2;

                                                                        codeTextArea.text = nextSnap.text;
                                                                        root.extraCursors = nextSnap.cursors;
                                                                        if (nextSnap.cursors && nextSnap.cursors.length > 0) {
                                                                            var lastC2 = nextSnap.cursors[nextSnap.cursors.length - 1];
                                                                            codeTextArea.cursorPosition = (typeof lastC2 === "object") ? lastC2.cursor : lastC2;
                                                                        }
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                }
                                                            }

                                                            // 0.42 Multi-Cursor Escape key cancels multi-cursor mode
                                                            if (event.key === Qt.Key_Escape && root.extraCursors.length > 0) {
                                                                root.extraCursors = [];
                                                                root.multiCursorUndoStack = [];
                                                                root.multiCursorRedoStack = [];
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 0.45 Multi-Cursor Typing, Backspacing, Deleting & Enter
                                                            if (root.extraCursors.length > 0) {
                                                                // Normalize all cursor positions/ranges
                                                                function getNormalizedCursors() {
                                                                    var list = [];
                                                                    for (var i = 0; i < root.extraCursors.length; i++) {
                                                                        var item = root.extraCursors[i];
                                                                        if (typeof item === "object") {
                                                                            list.push({ start: item.start, end: item.end, cursor: item.cursor });
                                                                        } else {
                                                                            list.push({ start: item, end: item, cursor: item });
                                                                        }
                                                                    }
                                                                    var unique = [];
                                                                    for (var u = 0; u < list.length; u++) {
                                                                        var it = list[u];
                                                                        var dup = false;
                                                                        for (var k = 0; k < unique.length; k++) {
                                                                            if (unique[k].start === it.start && unique[k].end === it.end) {
                                                                                dup = true;
                                                                                break;
                                                                            }
                                                                        }
                                                                        if (!dup) unique.push(it);
                                                                    }
                                                                    return unique;
                                                                }

                                                                function recordMultiCursorEditSnapshot() {
                                                                    var stack = root.multiCursorUndoStack.slice();
                                                                    stack.push({ text: codeTextArea.text, cursors: JSON.parse(JSON.stringify(root.extraCursors)) });
                                                                    if (stack.length > 50) stack.shift();
                                                                    root.multiCursorUndoStack = stack;
                                                                    root.multiCursorRedoStack = [];
                                                                }

                                                                if (event.key === Qt.Key_Backspace) {
                                                                    recordMultiCursorEditSnapshot();
                                                                    var cursors = getNormalizedCursors();
                                                                    var isCtrl = !!(event.modifiers & Qt.ControlModifier);
                                                                    var docT = codeTextArea.text;
                                                                    var deltas = [];
                                                                    var localPos = [];
                                                                    var removeRanges = [];

                                                                    for (var i = 0; i < cursors.length; i++) {
                                                                        var cur = cursors[i];
                                                                        var minP = Math.min(cur.start, cur.end);
                                                                        var maxP = Math.max(cur.start, cur.end);
                                                                        if (minP !== maxP) {
                                                                            deltas.push(-(maxP - minP));
                                                                            localPos.push(minP);
                                                                            removeRanges.push({ start: minP, end: maxP });
                                                                        } else if (minP > 0) {
                                                                            if (isCtrl) {
                                                                                var pos = minP;
                                                                                while (pos > 0 && docT.charAt(pos - 1) !== '\n' && /\s/.test(docT.charAt(pos - 1))) {
                                                                                    pos--;
                                                                                }
                                                                                if (pos > 0 && /[a-zA-Z0-9_]/.test(docT.charAt(pos - 1))) {
                                                                                    while (pos > 0 && /[a-zA-Z0-9_]/.test(docT.charAt(pos - 1))) {
                                                                                        pos--;
                                                                                    }
                                                                                } else if (pos > 0 && docT.charAt(pos - 1) !== '\n' && !/\s/.test(docT.charAt(pos - 1))) {
                                                                                    while (pos > 0 && docT.charAt(pos - 1) !== '\n' && !/\s|[a-zA-Z0-9_]/.test(docT.charAt(pos - 1))) {
                                                                                        pos--;
                                                                                    }
                                                                                } else if (pos === minP && pos > 0) {
                                                                                    pos--;
                                                                                }
                                                                                deltas.push(-(minP - pos));
                                                                                localPos.push(pos);
                                                                                removeRanges.push({ start: pos, end: minP });
                                                                            } else {
                                                                                deltas.push(-1);
                                                                                localPos.push(minP - 1);
                                                                                removeRanges.push({ start: minP - 1, end: minP });
                                                                            }
                                                                        } else {
                                                                            deltas.push(0);
                                                                            localPos.push(0);
                                                                            removeRanges.push({ start: 0, end: 0 });
                                                                        }
                                                                    }

                                                                    for (var bi = cursors.length - 1; bi >= 0; bi--) {
                                                                        var rngB = removeRanges[bi];
                                                                        if (rngB && rngB.start !== rngB.end) {
                                                                            codeTextArea.remove(rngB.start, rngB.end);
                                                                        }
                                                                    }

                                                                    var newCursors = [];
                                                                    var cumShift = 0;
                                                                    for (var k = 0; k < cursors.length; k++) {
                                                                        var finalPos = localPos[k] + cumShift;
                                                                        newCursors.push({ start: finalPos, end: finalPos, cursor: finalPos });
                                                                        cumShift += deltas[k];
                                                                    }

                                                                    root.extraCursors = newCursors;
                                                                    if (newCursors.length > 0) {
                                                                        codeTextArea.cursorPosition = newCursors[newCursors.length - 1].cursor;
                                                                    }
                                                                    event.accepted = true;
                                                                    return;
                                                                } else if (event.key === Qt.Key_Delete) {
                                                                    recordMultiCursorEditSnapshot();
                                                                    var cursors = getNormalizedCursors();
                                                                    var isCtrl = !!(event.modifiers & Qt.ControlModifier);
                                                                    var docT = codeTextArea.text;
                                                                    var docLen = docT.length;
                                                                    var deltas = [];
                                                                    var localPos = [];
                                                                    var removeRanges = [];

                                                                    for (var i = 0; i < cursors.length; i++) {
                                                                        var cur = cursors[i];
                                                                        var minP = Math.min(cur.start, cur.end);
                                                                        var maxP = Math.max(cur.start, cur.end);
                                                                        if (minP !== maxP) {
                                                                            deltas.push(-(maxP - minP));
                                                                            localPos.push(minP);
                                                                            removeRanges.push({ start: minP, end: maxP });
                                                                        } else if (minP < docLen) {
                                                                            if (isCtrl) {
                                                                                var pos = minP;
                                                                                while (pos < docLen && docT.charAt(pos) !== '\n' && /\s/.test(docT.charAt(pos))) {
                                                                                    pos++;
                                                                                }
                                                                                if (pos < docLen && docT.charAt(pos) === '\n' && pos === minP) {
                                                                                    pos++;
                                                                                } else if (pos < docLen && /[a-zA-Z0-9_]/.test(docT.charAt(pos))) {
                                                                                    while (pos < docLen && /[a-zA-Z0-9_]/.test(docT.charAt(pos))) {
                                                                                        pos++;
                                                                                    }
                                                                                } else if (pos < docLen && docT.charAt(pos) !== '\n') {
                                                                                    while (pos < docLen && docT.charAt(pos) !== '\n' && !/\s|[a-zA-Z0-9_]/.test(docT.charAt(pos))) {
                                                                                        pos++;
                                                                                    }
                                                                                }
                                                                                if (pos === minP && pos < docLen) pos = minP + 1;
                                                                                deltas.push(-(pos - minP));
                                                                                localPos.push(minP);
                                                                                removeRanges.push({ start: minP, end: pos });
                                                                            } else {
                                                                                deltas.push(-1);
                                                                                localPos.push(minP);
                                                                                removeRanges.push({ start: minP, end: minP + 1 });
                                                                            }
                                                                        } else {
                                                                            deltas.push(0);
                                                                            localPos.push(minP);
                                                                            removeRanges.push({ start: minP, end: minP });
                                                                        }
                                                                    }

                                                                    for (var di = cursors.length - 1; di >= 0; di--) {
                                                                        var rngD = removeRanges[di];
                                                                        if (rngD && rngD.start !== rngD.end) {
                                                                            codeTextArea.remove(rngD.start, rngD.end);
                                                                        }
                                                                    }

                                                                    var newCursors = [];
                                                                    var cumShift = 0;
                                                                    for (var k = 0; k < cursors.length; k++) {
                                                                        var finalPos = localPos[k] + cumShift;
                                                                        newCursors.push({ start: finalPos, end: finalPos, cursor: finalPos });
                                                                        cumShift += deltas[k];
                                                                    }

                                                                    root.extraCursors = newCursors;
                                                                    if (newCursors.length > 0) {
                                                                        codeTextArea.cursorPosition = newCursors[newCursors.length - 1].cursor;
                                                                    }
                                                                    event.accepted = true;
                                                                    return;
                                                                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                                    recordMultiCursorEditSnapshot();
                                                                    var cursors = getNormalizedCursors();
                                                                    var deltas = [];
                                                                    var localPos = [];

                                                                    for (var i = 0; i < cursors.length; i++) {
                                                                        var cur = cursors[i];
                                                                        var minP = Math.min(cur.start, cur.end);
                                                                        var maxP = Math.max(cur.start, cur.end);
                                                                        deltas.push(1 - (maxP - minP));
                                                                        localPos.push(minP + 1);
                                                                    }

                                                                    for (var ei = cursors.length - 1; ei >= 0; ei--) {
                                                                        var cur = cursors[ei];
                                                                        var minP = Math.min(cur.start, cur.end);
                                                                        var maxP = Math.max(cur.start, cur.end);
                                                                        if (minP !== maxP) {
                                                                            codeTextArea.remove(minP, maxP);
                                                                        }
                                                                        codeTextArea.insert(minP, "\n");
                                                                    }

                                                                    var newCursors = [];
                                                                    var cumShift = 0;
                                                                    for (var k = 0; k < cursors.length; k++) {
                                                                        var finalPos = localPos[k] + cumShift;
                                                                        newCursors.push({ start: finalPos, end: finalPos, cursor: finalPos });
                                                                        cumShift += deltas[k];
                                                                    }

                                                                    root.extraCursors = newCursors;
                                                                    if (newCursors.length > 0) {
                                                                        codeTextArea.cursorPosition = newCursors[newCursors.length - 1].cursor;
                                                                    }
                                                                    event.accepted = true;
                                                                    return;
                                                                } else if (event.text && event.text.length === 1 && !(event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier) && event.key !== Qt.Key_Tab) {
                                                                    recordMultiCursorEditSnapshot();
                                                                    var charTyped = event.text;
                                                                    var cursors = getNormalizedCursors();
                                                                    var deltas = [];
                                                                    var localPos = [];

                                                                    for (var i = 0; i < cursors.length; i++) {
                                                                        var cur = cursors[i];
                                                                        var minP = Math.min(cur.start, cur.end);
                                                                        var maxP = Math.max(cur.start, cur.end);
                                                                        deltas.push(charTyped.length - (maxP - minP));
                                                                        localPos.push(minP + charTyped.length);
                                                                    }

                                                                    for (var ci = cursors.length - 1; ci >= 0; ci--) {
                                                                        var cur = cursors[ci];
                                                                        var minP = Math.min(cur.start, cur.end);
                                                                        var maxP = Math.max(cur.start, cur.end);
                                                                        if (minP !== maxP) {
                                                                            codeTextArea.remove(minP, maxP);
                                                                        }
                                                                        codeTextArea.insert(minP, charTyped);
                                                                    }

                                                                    var newCursors = [];
                                                                    var cumShift = 0;
                                                                    for (var k = 0; k < cursors.length; k++) {
                                                                        var finalPos = localPos[k] + cumShift;
                                                                        newCursors.push({ start: finalPos, end: finalPos, cursor: finalPos });
                                                                        cumShift += deltas[k];
                                                                    }

                                                                    root.extraCursors = newCursors;
                                                                    if (newCursors.length > 0) {
                                                                        codeTextArea.cursorPosition = newCursors[newCursors.length - 1].cursor;
                                                                    }
                                                                    event.accepted = true;
                                                                    return;
                                                                }
                                                            }
                                                            // 0.5 Ctrl+Space: Manually Trigger Autocomplete
                                                            if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Space) {
                                                                root.autocompleteDismissed = false;
                                                                root.triggerCompletionRequest();
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 1. Autocomplete navigation when popup is visible
                                                            if (autocompletePopup.visible && suggestionModel.count > 0) {
                                                                if (event.key === Qt.Key_Down) {
                                                                    autocompletePopup.selectedSuggestionIndex = (autocompletePopup.selectedSuggestionIndex + 1) % suggestionModel.count;
                                                                    suggestionListView.positionViewAtIndex(autocompletePopup.selectedSuggestionIndex, ListView.Contain);
                                                                    event.accepted = true;
                                                                    return;
                                                                } else if (event.key === Qt.Key_Up) {
                                                                    autocompletePopup.selectedSuggestionIndex = (autocompletePopup.selectedSuggestionIndex - 1 + suggestionModel.count) % suggestionModel.count;
                                                                    suggestionListView.positionViewAtIndex(autocompletePopup.selectedSuggestionIndex, ListView.Contain);
                                                                    event.accepted = true;
                                                                    return;
                                                                } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                                    var selected = suggestionModel.get(autocompletePopup.selectedSuggestionIndex);
                                                                    if (selected) {
                                                                        root.applySuggestion(selected.insertText || selected.label, selected.kind, selected.autoImport || "");
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                } else if (event.key === Qt.Key_Escape) {
                                                                    root.autocompleteDismissed = true;
                                                                    autocompleteTimer.stop();
                                                                    suggestionModel.clear();
                                                                    event.accepted = true;
                                                                    return;
                                                                } else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right || event.key === Qt.Key_Home || event.key === Qt.Key_End || event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown) {
                                                                    root.autocompleteDismissed = true;
                                                                    autocompleteTimer.stop();
                                                                    suggestionModel.clear();
                                                                }
                                                            }

                                                            // 2. Tab and Shift+Tab Indentation / Unindentation
                                                            if (event.key === Qt.Key_Backtab || ((event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_Tab)) {
                                                                root.unindentSelectedText();
                                                                event.accepted = true;
                                                                return;
                                                            } else if (event.key === Qt.Key_Tab) {
                                                                root.indentSelectedText();
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 3. Ctrl+/ : Toggle Line Comment
                                                            if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Slash || event.key === Qt.Key_Question)) {
                                                                root.toggleComment();
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 4. Shift+Alt+F: Format Document
                                                            if ((event.modifiers & Qt.ShiftModifier) && (event.modifiers & Qt.AltModifier) && event.key === Qt.Key_F) {
                                                                root.formatDocument();
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 4. Wrap Selected Text in Quotes / Brackets
                                                            var selStart = codeTextArea.selectionStart;
                                                            var selEnd = codeTextArea.selectionEnd;
                                                            var hasSelection = (selStart !== undefined && selEnd !== undefined && selStart !== selEnd);

                                                            if (hasSelection && event.text && event.text.length === 1 && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
                                                                var wrapPairs = {
                                                                    "\"": ["\"", "\""],
                                                                    "'": ["'", "'"],
                                                                    "`": ["`", "`"],
                                                                    "(": ["(", ")"],
                                                                    "[": ["[", "]"],
                                                                    "{": ["{", "}"],
                                                                    "<": ["<", ">"]
                                                                };
                                                                if (wrapPairs[event.text]) {
                                                                    var pair = wrapPairs[event.text];
                                                                    var minP = Math.min(selStart, selEnd);
                                                                    var maxP = Math.max(selStart, selEnd);
                                                                    var selected = codeTextArea.text.substring(minP, maxP);
                                                                    var wrapped = pair[0] + selected + pair[1];
                                                                    codeTextArea.remove(minP, maxP);
                                                                    codeTextArea.insert(minP, wrapped);
                                                                    codeTextArea.select(minP + 1, minP + 1 + selected.length);
                                                                    event.accepted = true;
                                                                    return;
                                                                }
                                                            }

                                                            // 4.1 Auto Bracket & Quote Closing
                                                            if (theme && theme.autoCloseBracketsQuotes && !hasSelection) {
                                                                var pos = codeTextArea.cursorPosition;
                                                                var docT = codeTextArea.text;
                                                                var charMap = {
                                                                    "(": ")",
                                                                    "[": "]",
                                                                    "{": "}",
                                                                    "\"": "\"",
                                                                    "'": "'",
                                                                    "`": "`"
                                                                };
                                                                var closingChars = [")", "]", "}", "\"", "'", "`", ">"];

                                                                // Over-type existing closing character (including generic '>')
                                                                if (closingChars.indexOf(event.text) !== -1 && pos < docT.length && docT.charAt(pos) === event.text) {
                                                                    codeTextArea.cursorPosition = pos + 1;
                                                                    event.accepted = true;
                                                                    return;
                                                                }

                                                                // Auto complete <> generic brackets after identifiers (e.g. GetComponent<T>, List<T>)
                                                                if (event.text === "<") {
                                                                    var charBefore = pos > 0 ? docT.charAt(pos - 1) : "";
                                                                    var nextCh = pos < docT.length ? docT.charAt(pos) : "";
                                                                    if (charBefore && /[a-zA-Z0-9_]/.test(charBefore)) {
                                                                        if (!nextCh || /\s|[)\]};:,\(]/.test(nextCh)) {
                                                                            codeTextArea.insert(pos, "<>");
                                                                            codeTextArea.cursorPosition = pos + 1;
                                                                            event.accepted = true;
                                                                            return;
                                                                        }
                                                                    }
                                                                }

                                                                // Auto insert pair
                                                                if (charMap[event.text]) {
                                                                    var nextCh = pos < docT.length ? docT.charAt(pos) : "";
                                                                    if (!nextCh || /\s|[)\]};:,]/.test(nextCh)) {
                                                                        codeTextArea.insert(pos, event.text + charMap[event.text]);
                                                                        codeTextArea.cursorPosition = pos + 1;
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                }
                                                            }

                                                            // 4.2 HTML / XML Auto Close Tag on '>' (Strictly restricted to markup languages)
                                                            var curLang = (root.currentLanguageId || "").toLowerCase();
                                                            var isHtmlXmlLang = (curLang === "html" || curLang === "htm" || curLang === "xml" || curLang === "xhtml" || curLang === "svg" || curLang === "vue" || curLang === "jsx" || curLang === "tsx");
                                                            if (isHtmlXmlLang && event.text === ">") {
                                                                var curPosTag = codeTextArea.cursorPosition;
                                                                var fullDocTag = codeTextArea.text;
                                                                var lineStartTag = fullDocTag.lastIndexOf("\n", curPosTag - 1) + 1;
                                                                var textBeforeTag = fullDocTag.substring(lineStartTag, curPosTag);
                                                                var tagMatch = textBeforeTag.match(/<([a-zA-Z0-9_\-]+)(?:\s+[^<>]*)?$/);
                                                                if (tagMatch && !textBeforeTag.endsWith("/")) {
                                                                    var tagName = tagMatch[1].toLowerCase();
                                                                    var voidTags = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr", "!doctype"];
                                                                    if (voidTags.indexOf(tagName) === -1 && !tagName.startsWith("!")) {
                                                                        var closeTag = ">" + "</" + tagMatch[1] + ">";
                                                                        codeTextArea.insert(curPosTag, closeTag);
                                                                        codeTextArea.cursorPosition = curPosTag + 1;
                                                                        event.accepted = true;
                                                                        return;
                                                                    }
                                                                }
                                                            }

                                                            // 5. Smart Auto Indentation & Bracket Formatting on Enter
                                                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                                var curPos = codeTextArea.cursorPosition;
                                                                var docText = codeTextArea.text;
                                                                var lineStart = docText.lastIndexOf("\n", curPos - 1) + 1;
                                                                var currentLineContent = docText.substring(lineStart, curPos);

                                                                var match = currentLineContent.match(/^(\s*)/);
                                                                var baseIndent = match ? match[1] : "";
                                                                var tabSize = (theme && theme.tabSize) ? theme.tabSize : 4;
                                                                var tabSpaces = " ".repeat(tabSize);

                                                                var charBefore = curPos > 0 ? docText.charAt(curPos - 1) : "";
                                                                var charAfter = curPos < docText.length ? docText.charAt(curPos) : "";

                                                                if ((charBefore === "{" && charAfter === "}") ||
                                                                    (charBefore === "(" && charAfter === ")") ||
                                                                    (charBefore === "[" && charAfter === "]")) {
                                                                    var insertBlock = "\n" + baseIndent + tabSpaces + "\n" + baseIndent;
                                                                    codeTextArea.insert(curPos, insertBlock);
                                                                    codeTextArea.cursorPosition = curPos + 1 + baseIndent.length + tabSpaces.length;
                                                                    event.accepted = true;
                                                                    return;
                                                                }

                                                                var trimmed = currentLineContent.trim();
                                                                var indent = baseIndent;
                                                                if (trimmed.endsWith(":") || trimmed.endsWith("{") || trimmed.endsWith("(") || trimmed.endsWith("[")) {
                                                                    indent += tabSpaces;
                                                                }

                                                                codeTextArea.insert(curPos, "\n" + indent);
                                                                codeTextArea.cursorPosition = curPos + 1 + indent.length;
                                                                event.accepted = true;
                                                                return;
                                                            }

                                                            // 6. Trigger Autocomplete on typing word characters, backspacing, or dot
                                                            if (theme && theme.enableAutocomplete) {
                                                                if (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete || event.key === Qt.Key_Period || (event.text && event.text.length === 1 && /[a-zA-Z0-9_\.]/.test(event.text))) {
                                                                    if (event.text === "." || event.key === Qt.Key_Period) {
                                                                        autocompleteTimer.interval = 25;
                                                                    } else {
                                                                        autocompleteTimer.interval = 110;
                                                                    }
                                                                    autocompleteTimer.restart();
                                                                }
                                                            }
                                                        }

                                                        Keys.onReleased: function(event) {
                                                            root.ensureCursorVisible();
                                                        }
                                                    }

                                                    // Real-time VS Code wavy red squiggly underlines for syntax problems & diagnostics
                                                    Canvas {
                                                        id: diagnosticsSquiggleCanvas
                                                        anchors.fill: parent
                                                        z: 2
                                                        enabled: false
                                                        visible: (root.currentDiagnostics && root.currentDiagnostics.length > 0 && tabPane.index === root.activeTabIndex)
                                                        renderTarget: Canvas.Image
                                                        renderStrategy: Canvas.Cooperative

                                                        Connections {
                                                            target: root
                                                            function onDiagnosticsVersionChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                            function onActiveTabIndexChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                            function onFoldVersionChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                        }
                                                        Connections {
                                                            target: codeTextArea
                                                            function onWidthChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                            function onHeightChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                        }
                                                        Connections {
                                                            target: editorFlickable
                                                            function onContentYChanged() {
                                                                if (diagnosticsSquiggleCanvas.visible) {
                                                                    diagnosticsSquiggleCanvas.requestPaint();
                                                                }
                                                            }
                                                        }
                                                        Connections {
                                                            target: tabPane
                                                            function onPaneFontSizeChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                            function onPaneLineHeightChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                            function onPaneCharWidthChanged() { diagnosticsSquiggleCanvas.requestPaint(); }
                                                        }

                                                        onPaint: {
                                                            var ctx = getContext("2d");
                                                            ctx.reset();
                                                            ctx.clearRect(0, 0, width, height);

                                                            if (!root.currentDiagnostics || root.currentDiagnostics.length === 0) return;
                                                            var curFile = root.activeFilePath || root.activeFileName || "";
                                                            if (!curFile) return;

                                                            var curFileNorm = curFile.replace(/\\/g, "/").toLowerCase();
                                                            var curBaseName = curFileNorm.split("/").pop();

                                                            var lineH = tabPane.paneLineHeight > 0 ? tabPane.paneLineHeight : 18.0;
                                                            var charW = tabPane.paneCharWidth > 0 ? tabPane.paneCharWidth : 7.8;
                                                            var textStr = codeTextArea.text || "";
                                                            var viewTopLine = Math.max(1, Math.floor(editorFlickable.contentY / lineH) + 1);
                                                            var viewH = editorFlickable.height > 0 ? editorFlickable.height : 800;
                                                            var viewBottomLine = Math.ceil((editorFlickable.contentY + viewH) / lineH) + 2;
                                                            var winStart = tabPane.isVirtualized ? tabPane.windowStartLine : 0;

                                                            for (var d = 0; d < root.currentDiagnostics.length; d++) {
                                                                var diag = root.currentDiagnostics[d];
                                                                if (!diag) continue;

                                                                var line = root.canonicalToVisualLine(diag.line || 1);
                                                                if (line < 1 || line < viewTopLine - 2 || line > viewBottomLine + 2) {
                                                                    continue;
                                                                }
                                                                var localLine = line - winStart;
                                                                if (localLine < 1) {
                                                                    continue;
                                                                }

                                                                var diagPath = (diag.filePath || diag.file || "").replace(/\\/g, "/").toLowerCase();
                                                                var diagBase = diagPath.split("/").pop();
                                                                if (diagPath && curFileNorm !== diagPath && curBaseName !== diagBase && !curFileNorm.endsWith(diagPath) && !diagPath.endsWith(curBaseName)) {
                                                                    continue;
                                                                }

                                                                var col = diag.column || 1;
                                                                var len = diag.length || 1;
                                                                var sev = (diag.severity || "error").toLowerCase();

                                                                var lineY = codeTextArea.topPadding + (localLine - 1) * lineH;
                                                                var underlineY = lineY + lineH - 2;

                                                                var startX = codeTextArea.leftPadding + Math.max(0, col - 1) * charW;
                                                                var tokenLen = Math.max(1, len);
                                                                var endX = startX + tokenLen * charW;

                                                                if (typeof codeTextArea.positionToRectangle === "function" && textStr.length > 0) {
                                                                    var charIdx = 0;
                                                                    var cl = 1;
                                                                    while (cl < localLine && charIdx < textStr.length) {
                                                                        var nl = textStr.indexOf('\n', charIdx);
                                                                        if (nl === -1) { charIdx = textStr.length; break; }
                                                                        charIdx = nl + 1;
                                                                        cl++;
                                                                    }
                                                                    var targetChar = charIdx + Math.max(0, col - 1);
                                                                    if (targetChar >= 0 && targetChar < textStr.length) {
                                                                        var r1 = codeTextArea.positionToRectangle(targetChar);
                                                                        var r2 = codeTextArea.positionToRectangle(Math.min(textStr.length, targetChar + tokenLen));
                                                                        if (r1 && r1.height > 0) {
                                                                            startX = r1.x;
                                                                            endX = (r2 && r2.x > r1.x) ? r2.x : (startX + Math.max(charW * tokenLen, 8));
                                                                            underlineY = r1.y + r1.height - 2;
                                                                        }
                                                                    }
                                                                }

                                                                if (endX <= startX) endX = startX + Math.max(charW, 8);

                                                                // Draw high-contrast wavy squiggly line + subtle token tint
                                                                if (sev === "error") {
                                                                    ctx.fillStyle = "rgba(255, 59, 48, 0.12)";
                                                                    ctx.fillRect(startX - 1, underlineY - lineH + 3, Math.max(8, endX - startX + 2), lineH);
                                                                }
                                                                ctx.beginPath();
                                                                ctx.strokeStyle = (sev === "warning") ? "#f59e0b" : (sev === "info" ? "#3794ff" : "#ff3b30");
                                                                ctx.lineWidth = (sev === "error") ? 1.9 : 1.5;
                                                                ctx.lineCap = "round";

                                                                var waveW = 4;
                                                                var waveH = 2.3;
                                                                var curX = startX;
                                                                var up = true;
                                                                ctx.moveTo(startX, underlineY);

                                                                while (curX < endX) {
                                                                    var nextX = Math.min(curX + waveW, endX);
                                                                    var midX = curX + (nextX - curX) / 2;
                                                                    var ctrlY = up ? (underlineY - waveH) : (underlineY + waveH);
                                                                    ctx.quadraticCurveTo(midX, ctrlY, nextX, underlineY);
                                                                    curX = nextX;
                                                                    up = !up;
                                                                }
                                                                ctx.stroke();
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    }
                                }
                            }

                            // Minimap on right edge
                            CodeMinimap {
                                id: codeMinimap
                                objectName: "codeMinimap"
                                Layout.fillHeight: true
                                visible: (theme ? theme.enableMinimap : true) && (!root.currentTab || (!root.currentTab.isWhiteboard && !root.currentTab.isWebPreview && !root.currentTab.isSettings && root.currentTab.languageId !== "settings" && !root.currentTab.isCustomExtensionTab && !root.currentTab.isExtensionDetails))
                                documentText: ""
                                totalLineCount: root.activeEditorPane ? root.activeEditorPane.paneTotalLineCount : 1
                                visibleRatio: root.editorFlickable ? (root.editorFlickable.height / Math.max(1, root.editorFlickable.contentHeight)) : 1.0
                                scrollRatio: root.editorFlickable ? (root.editorFlickable.contentY / Math.max(1, (root.editorFlickable.contentHeight - root.editorFlickable.height))) : 0.0

                                onScrollRequested: function(ratio) {
                                    if (root.editorFlickable) {
                                        root.editorFlickable.contentY = ratio * Math.max(0, root.editorFlickable.contentHeight - root.editorFlickable.height);
                                        if (root.activeEditorPane && root.activeEditorPane.isVirtualized) {
                                            root.activeEditorPane.checkAndShiftWindow(false, "minimap");
                                        }
                                    }
                                }
                            }

                            Timer {
                                id: minimapDeferredUpdateTimer
                                interval: 5000
                                repeat: false
                                onTriggered: {
                                    if (codeMinimap && root.currentTab && !root.currentTab.isWhiteboard && !root.currentTab.isWebPreview && !root.currentTab.isSettings && !root.currentTab.isExtensionDetails && !root.currentTab.isCustomExtensionTab) {
                                        var tabKey = root.getActiveTabKey();
                                        var text = root.getEffectiveTabText(root.currentTab);
                                        codeMinimap.setTabAndText(tabKey, text);
                                    }
                                }
                            }

                            Connections {
                                target: root
                                function onActiveTabIndexChanged() {
                                    if (codeMinimap && root.currentTab) {
                                        if (root.currentTab.isWhiteboard || root.currentTab.isWebPreview || root.currentTab.isSettings || root.currentTab.isExtensionDetails || root.currentTab.isCustomExtensionTab) {
                                            return;
                                        }
                                        var tabKey = root.getActiveTabKey();
                                        var text = root.getEffectiveTabText(root.currentTab);
                                        codeMinimap.setTabAndText(tabKey, text);
                                    } else {
                                        minimapDeferredUpdateTimer.restart();
                                    }
                                }
                            }
                        }

                        // Top-Level Right-Click Interceptor Overlay (Blocks Native Qt Context Menu 100%)
                        MouseArea {
                            id: rightClickOverlay
                            anchors.fill: parent
                            acceptedButtons: Qt.RightButton
                            hoverEnabled: false
                            visible: isHolding
                            z: 50

                            property real pressX: 0
                            property real pressY: 0
                            property bool isHolding: false

                            function handleRightClickPress(posX, posY) {
                                if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) {
                                    functionHoverTooltip.hide();
                                }
                                pressX = posX;
                                pressY = posY;
                                var useRadial = !theme || theme.contextMenuStyle !== "standard";
                                var selText = (root.codeTextArea && root.codeTextArea.selectedText) ? root.codeTextArea.selectedText : "";
                                radialContextMenu.hasSelectedCode = (selText.trim().length > 0);
                                radialContextMenu.selectedCode = selText;

                                if (useRadial) {
                                    isHolding = true;
                                    radialContextMenu.x = Math.max(10, Math.min(codeEditorContainer.width - radialContextMenu.width - 10, posX - (radialContextMenu.width / 2)));
                                    radialContextMenu.y = Math.max(10, Math.min(codeEditorContainer.height - radialContextMenu.height - 10, posY - (radialContextMenu.height / 2)));
                                    radialContextMenu.selectedIndex = -1;
                                    radialContextMenu.visible = true;
                                } else {
                                    isHolding = false;
                                    radialContextMenu.visible = false;
                                    standardContextMenu.popup(posX, posY);
                                }
                            }

                            function handleRightClickMove(posX, posY) {
                                if (isHolding && radialContextMenu.visible) {
                                    var localX = posX - radialContextMenu.x;
                                    var localY = posY - radialContextMenu.y;
                                    radialContextMenu.handleDrag(localX, localY);
                                }
                            }

                            function handleRightClickRelease(posX, posY) {
                                if (isHolding && radialContextMenu.visible) {
                                    isHolding = false;
                                    var localX = posX - radialContextMenu.x;
                                    var localY = posY - radialContextMenu.y;
                                    var handled = radialContextMenu.handleRelease(localX, localY);
                                    if (!handled) {
                                        radialContextMenu.visible = false;
                                    }
                                }
                            }

                            function handleRightClickCancel() {
                                isHolding = false;
                                radialContextMenu.visible = false;
                            }

                            onPressed: function(mouse) {
                                mouse.accepted = true;
                                handleRightClickPress(mouse.x, mouse.y);
                            }

                            onPositionChanged: function(mouse) {
                                mouse.accepted = true;
                                handleRightClickMove(mouse.x, mouse.y);
                            }

                            onReleased: function(mouse) {
                                mouse.accepted = true;
                                handleRightClickRelease(mouse.x, mouse.y);
                            }

                            onCanceled: {
                                handleRightClickCancel();
                            }
                        }

                        // Radial Context Menu (Shown only while holding right-click)
                        RadialContextMenu {
                            id: radialContextMenu
                            visible: false
                            z: 110

                            onActionSelected: function(actionId, customAction, actionType, commands) {
                                radialContextMenu.visible = false;
                                root.executeEditorAction(actionId, customAction, actionType, commands);
                            }

                            onCloseRequested: radialContextMenu.visible = false
                        }

                        // Standard VS Code Styled Context Menu
                        Menu {
                            id: standardContextMenu
                            z: 115
                            enter: Transition {
                                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                                NumberAnimation { property: "scale"; from: 0.95; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                            }
                            exit: Transition {
                                NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 60; easing.type: Easing.InQuad }
                                NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 60; easing.type: Easing.InQuad }
                            }

                            background: Rectangle {
                                implicitWidth: 240
                                color: (theme && theme.bgPopup && theme.bgPopup !== "#130F15" && theme.bgPopup !== "#000000") ? theme.bgPopup : "#221e25"
                                border.color: "#4a4a52"
                                border.width: 1
                                radius: 4
                            }

                            Action {
                                text: "Format Document\tShift+Alt+F"
                                onTriggered: root.formatDocument()
                            }
                            Action {
                                text: (root.codeTextArea && root.codeTextArea.selectedText) ? "Ask AI": "Run File\tF5"
                                onTriggered: (root.codeTextArea && root.codeTextArea.selectedText) ? root.askAi(root.codeTextArea.selectedText, root.codeTextArea.selectionStart, root.codeTextArea.selectionEnd, root.currentLanguageId) : root.requestRunFile()
                            }

                            MenuSeparator {
                                contentItem: Rectangle {
                                    implicitHeight: 1
                                    color: theme ? theme.borderSubtle : "#282828"
                                }
                            }
                            Action {
                                text: "Cut\tCtrl+X"
                                onTriggered: root.handleEditorCut(root.codeTextArea)
                            }
                            Action {
                                text: "Copy\tCtrl+C"
                                onTriggered: root.handleEditorCopy(root.codeTextArea)
                            }
                            Action {
                                text: "Paste\tCtrl+V"
                                onTriggered: root.handleEditorPaste(root.codeTextArea)
                            }
                            MenuSeparator {
                                contentItem: Rectangle {
                                    implicitHeight: 1
                                    color: theme ? theme.borderSubtle : "#282828"
                                }
                            }
                            Action {
                                text: "Find\tCtrl+F"
                                onTriggered: root.showFind(false)
                            }
                            Action {
                                text: "Replace\tCtrl+H"
                                onTriggered: root.showFind(true)
                            }

                            delegate: MenuItem {
                                id: stdItm
                                implicitHeight: 26
                                implicitWidth: 240
                                contentItem: RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 12
                                    Text {
                                        Layout.fillWidth: true
                                        text: stdItm.text.split("\t")[0]
                                        color: stdItm.highlighted ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                        font.pixelSize: _uiFontSizeSm
                                        font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamilyUi : "sans-serif"
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                    Text {
                                        text: stdItm.text.indexOf("\t") !== -1 ? stdItm.text.split("\t")[1] : ""
                                        color: stdItm.highlighted ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#858585")
                                        font.pixelSize: _uiFontSize
                                        font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamilyUi : "sans-serif"
                                        verticalAlignment: Text.AlignVCenter
                                        visible: text.length > 0
                                    }
                                }
                                background: Rectangle {
                                    anchors.fill: parent
                                    anchors.margins: 1
                                    radius: 2
                                    color: stdItm.highlighted ? (theme ? theme.bgSelected : "#04395e") : "transparent"
                                }
                            }
                        }

                        // Unsaved Changes Confirmation Dialog
                        Dialog {
                            id: unsavedChangesDialog
                            modal: true
                            enter: Transition {
                                NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                                NumberAnimation { property: "scale"; from: 0.95; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                            }
                            exit: Transition {
                                NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 60; easing.type: Easing.InQuad }
                                NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 60; easing.type: Easing.InQuad }
                            }
                            focus: true
                            anchors.centerIn: parent
                            width: 460
                            padding: 24
                            topPadding: 22
                            bottomPadding: 24
                            leftPadding: 24
                            rightPadding: 24
                            standardButtons: Dialog.NoButton
                            closePolicy: Popup.CloseOnEscape
                            onClosed: root.pendingCloseTabIndex = -1

                            Overlay.modal: Rectangle {
                                color: "#d9000000"
                            }

                            readonly property string tabTitle: (root.pendingCloseTabIndex >= 0 && root.pendingCloseTabIndex < tabModel.count) ? (tabModel.get(root.pendingCloseTabIndex).title || "Untitled") : ""

                            background: Rectangle {
                                color: theme ? theme.bgPopup : "#1f1f23"
                                border.color: theme ? theme.borderNormal : "#3c3c44"
                                border.width: 1
                                radius: theme ? theme.radiusMd : 8

                                // Drop shadow glow
                                Rectangle {
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    radius: 12
                                    color: "transparent"
                                    border.color: "#000000"
                                    opacity: 0.6
                                    z: -1
                                }
                            }

                            contentItem: ColumnLayout {
                                id: unsavedDialogContentCol
                                spacing: 14
                                Layout.fillWidth: true

                                RowLayout {
                                    spacing: 8
                                    Layout.fillWidth: true

                                    Text {
                                        text: "Pod Studio"
                                        font.bold: true
                                        font.pixelSize: _defaultEditorFontSize
                                        color: theme ? theme.textBright : "#ffffff"
                                    }
                                }

                                Text {
                                    text: "Do you want to save the changes you made to " + unsavedChangesDialog.tabTitle + "?"
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: _defaultEditorFontSize
                                    font.bold: true
                                    wrapMode: Text.WordWrap
                                    Layout.fillWidth: true
                                }

                                Text {
                                    text: "Your changes will be lost if you don't save them."
                                    color: theme ? theme.textSecondary : "#999999"
                                    font.pixelSize: _uiFontSize
                                    wrapMode: Text.WordWrap
                                    Layout.fillWidth: true
                                }

                                Item { Layout.preferredHeight: 6 }

                                RowLayout {
                                    Layout.alignment: Qt.AlignRight
                                    spacing: 10

                                    // Save button
                                    Rectangle {
                                        width: 86
                                        height: 32
                                        radius: 4
                                        color: saveMa.pressed ? Qt.darker(theme ? theme.accent : "#0078d4", 1.15) : (saveMa.containsMouse ? Qt.lighter(theme ? theme.accent : "#0078d4", 1.18) : (theme ? theme.accent : "#0078d4"))
                                        border.color: saveMa.containsMouse ? "#ffffff" : "transparent"
                                        border.width: 1
                                        scale: saveMa.pressed ? 0.96 : (saveMa.containsMouse ? 1.03 : 1.0)

                                        Behavior on color { ColorAnimation { duration: 120 } }
                                        Behavior on border.color { ColorAnimation { duration: 120 } }
                                        Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutQuad } }

                                        // Subtle hover accent shadow glow
                                        Rectangle {
                                            anchors.fill: parent
                                            anchors.margins: -2
                                            radius: 6
                                            color: "transparent"
                                            border.color: theme ? theme.accent : "#0078d4"
                                            opacity: saveMa.containsMouse ? 0.45 : 0.0
                                            z: -1
                                            Behavior on opacity { NumberAnimation { duration: 120 } }
                                        }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Save"
                                            color: "#ffffff"
                                            font.pixelSize: _uiFontSize
                                            font.bold: true
                                        }
                                        MouseArea {
                                            id: saveMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                var idx = root.pendingCloseTabIndex;
                                                root.pendingCloseTabIndex = -1;
                                                unsavedChangesDialog.close();
                                                if (idx >= 0 && idx < tabModel.count) {
                                                    root.switchToTab(idx);
                                                    var tab = tabModel.get(idx);
                                                    if (tab && tab.path) {
                                                        root.saveCurrentFile();
                                                        root.closeTab(idx, true);
                                                    } else {
                                                        root.pendingCloseAfterSaveAs = true;
                                                        root.saveAsRequested();
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Don't Save button
                                    Rectangle {
                                        width: 102
                                        height: 32
                                        radius: 4
                                        color: dontSaveMa.pressed ? Qt.darker(theme ? theme.bgSurfaceActive : "#37373d", 1.1) : (dontSaveMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#37373d") : (theme ? theme.bgSurface : "#2a2d2e"))
                                        border.color: dontSaveMa.containsMouse ? (theme ? theme.error : "#f87171") : (theme ? theme.borderNormal : "#3c3c3c")
                                        border.width: 1
                                        scale: dontSaveMa.pressed ? 0.96 : (dontSaveMa.containsMouse ? 1.03 : 1.0)

                                        Behavior on color { ColorAnimation { duration: 120 } }
                                        Behavior on border.color { ColorAnimation { duration: 120 } }
                                        Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutQuad } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Don't Save"
                                            color: dontSaveMa.containsMouse ? (theme ? theme.error : "#f87171") : (theme ? theme.textBright : "#ffffff")
                                            font.pixelSize: _uiFontSize
                                            font.bold: dontSaveMa.containsMouse
                                            Behavior on color { ColorAnimation { duration: 120 } }
                                        }
                                        MouseArea {
                                            id: dontSaveMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                var idx = root.pendingCloseTabIndex;
                                                root.pendingCloseTabIndex = -1;
                                                unsavedChangesDialog.close();
                                                if (idx >= 0 && idx < tabModel.count) {
                                                    root.closeTab(idx, true);
                                                }
                                            }
                                        }
                                    }

                                    // Cancel button
                                    Rectangle {
                                        width: 82
                                        height: 32
                                        radius: 4
                                        color: cancelMa.pressed ? Qt.darker(theme ? theme.bgSurfaceActive : "#37373d", 1.1) : (cancelMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#37373d") : (theme ? theme.bgSurface : "#2a2d2e"))
                                        border.color: cancelMa.containsMouse ? (theme ? theme.accent : "#38bdf8") : (theme ? theme.borderNormal : "#3c3c3c")
                                        border.width: 1
                                        scale: cancelMa.pressed ? 0.96 : (cancelMa.containsMouse ? 1.03 : 1.0)

                                        Behavior on color { ColorAnimation { duration: 120 } }
                                        Behavior on border.color { ColorAnimation { duration: 120 } }
                                        Behavior on scale { NumberAnimation { duration: 100; easing.type: Easing.OutQuad } }

                                        Text {
                                            anchors.centerIn: parent
                                            text: "Cancel"
                                            color: cancelMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                            font.pixelSize: _uiFontSize
                                            font.bold: cancelMa.containsMouse
                                            Behavior on color { ColorAnimation { duration: 120 } }
                                        }
                                        MouseArea {
                                            id: cancelMa
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                root.pendingCloseTabIndex = -1;
                                                unsavedChangesDialog.close();
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Autocomplete Popup Menu (Positioned exactly below typing cursor)
                        Rectangle {
                            id: autocompletePopup
                            objectName: "autocompletePopup"
                            width: 220
                            readonly property real maxPopupHeight: 220
                            height: Math.min(maxPopupHeight, suggestionModel.count * 24 + 8)
                            visible: suggestionModel.count > 0
                            opacity: 1.0
                            scale: 1.0
                            radius: theme ? theme.radiusSm : 3
                            color: theme ? theme.bgPopup : "#252526"
                            border.color: theme ? theme.borderNormal : "#333333"
                            border.width: 1
                            z: 100

                            property int selectedSuggestionIndex: 0

                            readonly property point cursorPt: {
                                if (!root.codeTextArea) return Qt.point(0, 0);
                                var r = root.codeTextArea.cursorRectangle;
                                return root.codeTextArea.mapToItem(codeEditorContainer, r.x, r.y + r.height + 2);
                            }

                            readonly property bool placeAbove: (cursorPt.y + maxPopupHeight > codeEditorContainer.height - 10) && (cursorPt.y - maxPopupHeight > 10)

                            x: Math.min(codeEditorContainer.width - width - 10, Math.max(10, cursorPt.x))
                            y: placeAbove ? Math.max(10, cursorPt.y - height - (root.codeTextArea ? root.codeTextArea.cursorRectangle.height : 18) - 4) : Math.max(10, cursorPt.y)

                            ListModel { id: suggestionModel; objectName: "suggestionModel" }

                            ListView {
                                id: suggestionListView
                                anchors.fill: parent
                                anchors.margins: 4
                                model: suggestionModel
                                clip: true
                                currentIndex: autocompletePopup.selectedSuggestionIndex

                                delegate: Rectangle {
                                    width: suggestionListView.width
                                    height: 22
                                    radius: 2
                                    color: index === autocompletePopup.selectedSuggestionIndex ? (theme ? theme.bgSelected : "#04395e") : (sugMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        spacing: 6

                                        VectorIcon {
                                            name: (model.kind === "keyword") ? "sparkles" : ((model.kind === "method" || model.kind === "function") ? "play" : "file")
                                            size: 10
                                            color: index === autocompletePopup.selectedSuggestionIndex ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textMuted : "#656565")
                                        }

                                        Text {
                                            Layout.fillWidth: true
                                            text: model.label || ""
                                            color: index === autocompletePopup.selectedSuggestionIndex ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                            font.pixelSize: _uiFontSize
                                            font.family: theme ? theme.fontFamilyMono : "monospace"
                                            elide: Text.ElideRight
                                        }

                                        Text {
                                            text: model.kind || ""
                                            color: theme ? theme.textMuted : "#656565"
                                            font.pixelSize: 9
                                            visible: model.kind ? true : false
                                        }
                                    }

                                    MouseArea {
                                        id: sugMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            autocompletePopup.selectedSuggestionIndex = index;
                                            root.applySuggestion(model.insertText || model.label, model.kind, model.autoImport || "");
                                        }
                                    }
                                }
                            }
                        }

                        // Floating Find & Replace Bar
                        FindReplaceBar {
                            id: findReplaceBar
                            objectName: "findReplaceBar"
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.topMargin: 6
                            anchors.rightMargin: 16
                            visible: false
                            z: 90

                            onFindNextRequested: root.findNext(findReplaceBar.findText, findReplaceBar.matchCase)
                            onFindPrevRequested: root.findPrev(findReplaceBar.findText, findReplaceBar.matchCase)
                            onReplaceRequested: root.replaceNext(findReplaceBar.findText, findReplaceBar.replaceText, findReplaceBar.matchCase)
                            onReplaceAllRequested: root.replaceAll(findReplaceBar.findText, findReplaceBar.replaceText, findReplaceBar.matchCase)
                            onCloseRequested: {
                                findReplaceBar.visible = false;
                                if (root.codeTextArea) root.codeTextArea.forceActiveFocus();
                            }
                        }

                        // Floating Color Picker Popup
                        ColorPickerPopup {
                            id: colorPickerPopup
                            visible: false
                            z: 120
                            onColorChosen: function(hex) {
                                if (colorPickerPopup.targetStart >= 0 && colorPickerPopup.targetEnd > colorPickerPopup.targetStart && root.codeTextArea) {
                                    root.codeTextArea.remove(colorPickerPopup.targetStart, colorPickerPopup.targetEnd);
                                    root.codeTextArea.insert(colorPickerPopup.targetStart, hex);
                                    colorPickerPopup.targetEnd = colorPickerPopup.targetStart + hex.length;
                                }
                            }
                            onCloseRequested: {
                                colorPickerPopup.visible = false;
                                if (root.codeTextArea) root.codeTextArea.forceActiveFocus();
                            }
                        }

                        // Function & Symbol Hover Tooltip (VS Code style argument inspection)
                        FunctionHoverTooltip {
                            id: functionHoverTooltip
                            objectName: "functionHoverTooltip"
                            z: 130
                        }

                        // Pure-Python Extension Floating Mascot / Screen Widgets
                        DynamicFloatingHost {
                            id: dynamicFloatingHost
                            anchors.fill: parent
                            z: 110
                        }
                    }

                    // 1.2 Whiteboard Canvas Tab View (Lazy-loaded: WB-002)
                    Loader {
                        id: whiteboardCanvasTabLoader
                        anchors.fill: parent
                        active: Boolean(root.currentTab && root.currentTab.isWhiteboard)
                        visible: active
                        onLoaded: {
                            if (item && root.currentTab && root.currentTab.isWhiteboard) {
                                root.isRestoringTab = true;
                                try {
                                    item.currentFilePath = root.currentTab.path || "";
                                    var wbKey = root.currentTab.path || root.currentTab.fileId || "";
                                    item._loadedTabKey = wbKey;
                                    if (root.currentTab.content && String(root.currentTab.content).trim().length > 0 && item.loadDrwxJson) {
                                        item.loadDrwxJson(root.currentTab.content, false);
                                    } else if (item.resetBlank) {
                                        item.resetBlank();
                                    }
                                } finally {
                                    root.isRestoringTab = false;
                                }
                            }
                        }
                        sourceComponent: WhiteboardView {
                            anchors.fill: parent
                            onModified: {
                                if (root.isInitialTextLoading || root.isRestoringTab) return;
                                if (root.activeTabIndex >= 0 && root.currentTab && root.currentTab.isWhiteboard) {
                                    tabModel.setProperty(root.activeTabIndex, "content", serializeDrwx());
                                    if (!root.currentTab.isDirty) {
                                        tabModel.setProperty(root.activeTabIndex, "isDirty", true);
                                        root.dirtyVersion++;
                                        root.activeFileChanged(root.activeFilePath, root.activeFileName, "Whiteboard", true);
                                    }
                                }
                            }
                            onDirectSaveRequested: {
                                root.saveCurrentFile();
                            }
                            onFileSaved: function(filePath) {
                                if (root.currentTab && root.currentTab.isWhiteboard) {
                                    var fn = filePath.split("/").pop().split("\\").pop();
                                    currentFilePath = filePath;
                                    tabModel.setProperty(root.activeTabIndex, "path", filePath);
                                    tabModel.setProperty(root.activeTabIndex, "title", fn);
                                    tabModel.setProperty(root.activeTabIndex, "content", serializeDrwx());
                                    tabModel.setProperty(root.activeTabIndex, "isDirty", false);
                                    root.dirtyVersion++;
                                    root.activeFileChanged(filePath, fn, "Whiteboard", false);
                                    if (root.pendingCloseAfterSaveAs) {
                                        root.pendingCloseAfterSaveAs = false;
                                        root.closeTab(root.activeTabIndex, true);
                                    }
                                    root.whiteboardSaveAsFinished(true);
                                }
                            }
                            onSaveCancelled: {
                                root.pendingCloseAfterSaveAs = false;
                                root.whiteboardSaveAsFinished(false);
                            }
                            onCloseRequested: {
                                if (root.activeTabIndex >= 0) {
                                    root.closeTab(root.activeTabIndex);
                                }
                            }
                        }
                    }

                    // 1.3 Web & Markdown Live Preview Tab View (Lazy-loaded: MEM-002)
                    Loader {
                        id: webPreviewTabLoader
                        anchors.fill: parent
                        active: Boolean(root.currentTab && (root.currentTab.isWebPreview || root.currentTab.languageId === "webpreview"))
                        visible: active
                        sourceComponent: WebPreviewView {
                            anchors.fill: parent
                            htmlContent: root.currentTab ? (root.currentTab.content || "") : ""
                            sourcePath: root.currentTab ? (root.currentTab.sourcePath || root.currentTab.path || "") : ""
                            isMarkdown: root.currentTab ? (root.currentTab.isMarkdown || false) : false
                            onCloseRequested: {
                                if (root.activeTabIndex >= 0) {
                                    root.closeTab(root.activeTabIndex);
                                }
                            }
                        }
                    }

                    // 1.4 Settings Tab View (Lazy-loaded: PERF-003)
                    Loader {
                        id: settingsTabLoader
                        anchors.fill: parent
                        active: Boolean(root.currentTab && (root.currentTab.isSettings || root.currentTab.languageId === "settings"))
                        visible: active
                        sourceComponent: SettingsDialog {
                            anchors.fill: parent
                            isTabMode: true
                            onCloseRequested: {
                                if (root.activeTabIndex >= 0) {
                                    root.closeTab(root.activeTabIndex);
                                }
                            }
                            onOpenAsPopupRequested: {
                                if (root.activeTabIndex >= 0) {
                                    root.closeTab(root.activeTabIndex);
                                }
                                if (typeof settingsOverlay !== "undefined" && settingsOverlay) {
                                    settingsOverlay.visible = true;
                                }
                            }
                            onExtensionsRequested: {
                                mainWindow.showExtensions();
                            }
                            onThemeSelected: function(tName) {
                                if (theme) theme.setTheme(tName);
                            }
                        }
                    }

                    // 1.5 Custom Extension Tab View
                    DynamicTabHost {
                        id: customExtensionTabHost
                        anchors.fill: parent
                        tabData: root.currentTab ? root.currentTab.extensionTabData : null
                        visible: Boolean(root.currentTab && root.currentTab.isCustomExtensionTab)
                        onCloseRequested: {
                            if (root.activeTabIndex >= 0) {
                                root.closeTab(root.activeTabIndex);
                            }
                        }
                    }

                    // 1.6 Extension Details Page
                    ExtensionDetailsView {
                        id: extensionDetailsView
                        anchors.fill: parent
                        extensionData: root.currentTab ? root.currentTab.extensionData : null
                        visible: Boolean(root.currentTab && root.currentTab.isExtensionDetails)
                        onCloseRequested: {
                            if (root.activeTabIndex >= 0) {
                                root.closeTab(root.activeTabIndex);
                            }
                        }
                    }
                }

                // 2. SplitHandle (1px movable horizontal splitter between Left & Right panes)
                SplitHandle {
                    id: editorSplitDivider
                    orientation: Qt.Horizontal
                    visible: root.isSplitEditor
                    enabled: root.isSplitEditor
                    onMoved: function(delta) {
                        var newW = ((mainEditorSurface.width - 2) * root.splitRatio) + delta;
                        root.splitRatio = Math.max(0.18, Math.min(0.82, newW / Math.max(1, mainEditorSurface.width - 2)));
                    }
                }

                // 3. Secondary Right Editor Container
                Item {
                    id: secondaryEditorContainer
                    Layout.fillHeight: true
                    Layout.fillWidth: true
                    visible: root.isSplitEditor
                    clip: true

                    Rectangle {
                        anchors.fill: parent
                        color: theme ? theme.bgEditor : "#1e1e1e"
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: 0

                        // Secondary Pane Header Bar (VS Code style Tab Bar + Close Split Pane)
                        Rectangle {
                            Layout.fillWidth: true
                            height: 30
                            color: theme ? theme.bgHeader : "#181818"

                            Rectangle {
                                anchors.bottom: parent.bottom
                                anchors.left: parent.left
                                anchors.right: parent.right
                                height: 1
                                color: theme ? theme.borderSubtle : "#282828"
                            }

                            RowLayout {
                                anchors.fill: parent
                                spacing: 0

                                // Secondary Tabs Scrollable Row
                                ScrollView {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    ScrollBar.horizontal.policy: ScrollBar.AsNeeded
                                    ScrollBar.vertical.policy: ScrollBar.AlwaysOff
                                    clip: true

                                    Row {
                                        height: parent.height
                                        spacing: 1

                                        Repeater {
                                            model: root.tabModel

                                            delegate: Rectangle {
                                                id: secTabItem
                                                readonly property bool inSplit: root.isTabInSplitView(model.fileId || "")
                                                visible: inSplit
                                                height: 29
                                                width: inSplit ? Math.min(170, Math.max(90, secTabTitleText.contentWidth + 48)) : 0
                                                color: index === root.secondaryTabIndex
                                                       ? (theme ? theme.bgSurfaceActive : "#2a2d2e")
                                                       : (secTabMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#252526") : "transparent")

                                                Rectangle {
                                                    anchors.right: parent.right
                                                    anchors.top: parent.top
                                                    anchors.bottom: parent.bottom
                                                    width: 1
                                                    color: theme ? theme.borderSubtle : "#282828"
                                                }

                                                Rectangle {
                                                    anchors.top: parent.top
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    height: 2
                                                    color: theme ? theme.accent : "#0078d4"
                                                    visible: index === root.secondaryTabIndex
                                                }

                                                RowLayout {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 8
                                                    anchors.rightMargin: 4
                                                    spacing: 4

                                                    VectorIcon {
                                                        name: (model.isSettings || model.languageId === "settings") ? "settings" : ((model.isWhiteboard || model.languageId === "whiteboard") ? "board" : ((model.isWebPreview || model.languageId === "webpreview") ? "sparkles" : "file"))
                                                        size: 10
                                                        color: index === root.secondaryTabIndex ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textMuted : "#656565")
                                                    }

                                                        Text {
                                                        id: secTabTitleText
                                                        text: model.title || "Untitled"
                                                        color: index === root.secondaryTabIndex ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                                        font.pixelSize: _uiFontSize
                                                        font.italic: model.isDirty === true && !(model.isSettings || model.languageId === "settings" || model.isExtensionDetails || model.isCustomExtensionTab || model.languageId === "extension" || model.isWebPreview || model.languageId === "webpreview")
                                                        font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                                        elide: Text.ElideRight
                                                        Layout.fillWidth: true
                                                    }

                                                    // Close tab button
                                                    Rectangle {
                                                        Layout.preferredWidth: 16
                                                        Layout.preferredHeight: 16
                                                        radius: 2
                                                        color: secCloseMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#333333") : "transparent"
                                                        visible: secTabMa.containsMouse || index === root.secondaryTabIndex

                                                        VectorIcon {
                                                            anchors.centerIn: parent
                                                            name: "close"
                                                            size: 8
                                                            color: secCloseMa.containsMouse ? (theme ? theme.error : "#ef4444") : (theme ? theme.textMuted : "#656565")
                                                        }

                                                        MouseArea {
                                                            id: secCloseMa
                                                            anchors.fill: parent
                                                            hoverEnabled: true
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: {
                                                                root.closeSplitTab(index);
                                                            }
                                                        }
                                                    }
                                                }

                                                MouseArea {
                                                    id: secTabMa
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    z: -1
                                                    onClicked: {
                                                        root.secondaryTabIndex = index;
                                                        root.syncSecondaryEditor();
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Secondary Active File Indicator / Breadcrumb
                                RowLayout {
                                    Layout.alignment: Qt.AlignVCenter
                                    Layout.rightMargin: 8
                                    spacing: 6
                                    visible: root.secondaryTab !== null

                                    VectorIcon {
                                        name: (root.secondaryTab && (root.secondaryTab.isSettings || root.secondaryTab.languageId === "settings")) ? "settings" : ((root.secondaryTab && (root.secondaryTab.isWhiteboard || root.secondaryTab.languageId === "whiteboard")) ? "board" : ((root.secondaryTab && (root.secondaryTab.isWebPreview || root.secondaryTab.languageId === "webpreview")) ? "sparkles" : "file"))
                                        size: 11
                                        color: theme ? theme.accent : "#0078d4"
                                    }

                                    Text {
                                        text: root.secondaryTab ? (root.secondaryTab.title || (root.secondaryTab.path ? root.secondaryTab.path.split("/").pop().split("\\").pop() : "Untitled")) : ""
                                        color: theme ? theme.textBright : "#ffffff"
                                        font.pixelSize: _uiFontSize
                                        font.bold: true
                                        font.family: theme ? theme.fontFamilyUi : "sans-serif"
                                    }
                                }

                                // Close Split Editor Pane Button (X)
                                Rectangle {
                                    Layout.preferredWidth: 28
                                    Layout.preferredHeight: 28
                                    Layout.alignment: Qt.AlignVCenter
                                    Layout.rightMargin: 4
                                    radius: 2
                                    color: closeSplitMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                                    VectorIcon {
                                        anchors.centerIn: parent
                                        name: "close"
                                        size: 10
                                        color: closeSplitMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#656565")
                                    }

                                    ToolTip.visible: closeSplitMa.containsMouse
                                    ToolTip.text: "Close Split Pane (Ctrl+\\)"

                                    MouseArea {
                                        id: closeSplitMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            root.isSplitEditor = false;
                                            root.secondaryTabFileIds = [];
                                            root.secondaryTabIndex = -1;
                                        }
                                    }
                                }
                            }
                        }

                        // Secondary Content Surface
                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true

                            // Secondary Code Editor Surface
                            Item {
                                anchors.fill: parent
                                visible: Boolean(!root.secondaryTab || (!root.secondaryTab.isWhiteboard && !root.secondaryTab.isWebPreview && root.secondaryTab.languageId !== "webpreview" && !root.secondaryTab.isSettings && root.secondaryTab.languageId !== "settings"))

                                RowLayout {
                                    anchors.fill: parent
                                    spacing: 0

                                    // Secondary Gutter (Virtualized)
                                    Rectangle {
                                        id: secGutter
                                        Layout.preferredWidth: Math.max(38, (root.secondaryTotalLineCount.toString().length * 8 + 22))
                                        Layout.fillHeight: true
                                        color: theme ? theme.bgPanel : "#181818"
                                        visible: theme ? theme.enableLineNumbers : true
                                        clip: true

                                        readonly property int visibleStartLine: Math.max(0, Math.floor(secGutterFlickable.contentY / root.editorLineHeight))
                                        readonly property int visibleLineCount: Math.min(root.secondaryTotalLineCount - visibleStartLine, Math.ceil(secGutter.height / root.editorLineHeight) + 12)

                                        Flickable {
                                            id: secGutterFlickable
                                            anchors.fill: parent
                                            contentHeight: secEditorFlickable.contentHeight
                                            contentY: secEditorFlickable.contentY
                                            interactive: false
                                            boundsBehavior: Flickable.StopAtBounds

                                            Item {
                                                width: secGutter.width
                                                height: Math.max(secGutterFlickable.height, root.secondaryTotalLineCount * root.editorLineHeight + secCodeTextArea.topPadding + secCodeTextArea.bottomPadding)

                                                Repeater {
                                                    model: secGutter.visibleLineCount > 0 ? secGutter.visibleLineCount : 0

                                                    delegate: Item {
                                                        readonly property int lineNum: secGutter.visibleStartLine + index + 1
                                                        width: secGutter.width
                                                        height: root.editorLineHeight
                                                        y: (lineNum - 1) * root.editorLineHeight + secCodeTextArea.topPadding

                                                        Text {
                                                            anchors.right: parent.right
                                                            anchors.rightMargin: 8
                                                            anchors.verticalCenter: parent.verticalCenter
                                                            text: lineNum.toString()
                                                            font.pixelSize: secCodeTextArea.font.pixelSize
                                                            font.family: secCodeTextArea.font.family
                                                            color: theme ? theme.textMuted : "#656565"
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    // Secondary Text Area Container
                                    Item {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        clip: true

                                        // Indentation Guide Lines Canvas (Secondary Editor)
                                        Canvas {
                                            id: secIndentGuidesCanvas
                                            anchors.fill: parent
                                            z: 0
                                            antialiasing: false
                                            property var secGuideSegments: []

                                            Timer {
                                                id: secCanvasScrollTimer
                                                interval: 16
                                                repeat: false
                                                onTriggered: secIndentGuidesCanvas.requestPaint()
                                            }

                                            Connections {
                                                target: secEditorFlickable
                                                function onContentXChanged() { secCanvasScrollTimer.restart(); }
                                                function onContentYChanged() { secCanvasScrollTimer.restart(); }
                                            }

                                            Timer {
                                                id: secCanvasDebounceTimer
                                                interval: 32
                                                repeat: false
                                                onTriggered: {
                                                    if (secCodeTextArea) {
                                                        secIndentGuidesCanvas.secGuideSegments = root.computeGuideSegmentsForText(secCodeTextArea.text);
                                                    }
                                                    secIndentGuidesCanvas.requestPaint();
                                                }
                                            }

                                            Connections {
                                                target: secCodeTextArea
                                                function onTextChanged() { secCanvasDebounceTimer.restart(); }
                                            }

                                            Connections {
                                                target: root
                                                function onActiveTabIndexChanged() { secCanvasDebounceTimer.restart(); }
                                                function onSecondaryTabIndexChanged() { secCanvasDebounceTimer.restart(); }
                                                function onCharWidthChanged() { secIndentGuidesCanvas.requestPaint(); }
                                                function onEditorLineHeightChanged() { secIndentGuidesCanvas.requestPaint(); }
                                                function onCachedIndentLevelWidthsChanged() { secIndentGuidesCanvas.requestPaint(); }
                                            }

                                            onPaint: {
                                                var ctx = getContext("2d");
                                                ctx.clearRect(0, 0, width, height);

                                                var segments = secIndentGuidesCanvas.secGuideSegments;
                                                if (!segments || segments.length === 0) return;

                                                var leftPadding = secCodeTextArea.leftPadding - secEditorFlickable.contentX;
                                                var topPadding = secCodeTextArea.topPadding;
                                                var lineH = root.editorLineHeight;
                                                var charW = root.charWidth;
                                                var cachedWidths = root.cachedIndentLevelWidths;

                                                var viewTop = secEditorFlickable.contentY;
                                                var visibleStartLine = Math.max(0, Math.floor(viewTop / lineH) - 1);
                                                var visibleEndLine = visibleStartLine + Math.ceil(height / lineH) + 4;
                                                ctx.lineWidth = 1;
                                                ctx.strokeStyle = (typeof theme !== "undefined" && theme && theme.editorIndentGuideBackground) ? theme.editorIndentGuideBackground : ((theme && theme.borderSubtle) ? theme.borderSubtle : "#35383d");
                                                ctx.globalAlpha = 0.35;

                                                var lineIndents = segments.lineIndents;
                                                var effectiveIndents = segments.effectiveIndents;

                                                for (var i = 0; i < segments.length; i++) {
                                                    var seg = segments[i];
                                                    if (seg.endLine < visibleStartLine || seg.startLine > visibleEndLine) continue;

                                                    var lvl = seg.level;
                                                    var lvlWidth = (lvl < cachedWidths.length) ? cachedWidths[lvl] : (lvl * cachedWidths[1]);
                                                    var x = leftPadding + lvlWidth;
                                                    var drawX = Math.round(x) + 0.5;

                                                    if (drawX < -20 || drawX > width + 20) continue;

                                                    ctx.strokeStyle = (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#35383d";
                                                    ctx.globalAlpha = 0.35;

                                                    if (!lineIndents || !effectiveIndents) {
                                                        var yStart = topPadding + (seg.startLine * lineH) - viewTop;
                                                        var yEnd = seg.hasClosingBrace ? (topPadding + (seg.endLine * lineH) + (lineH * 0.5) - viewTop) : (topPadding + ((seg.endLine + 1) * lineH) - viewTop);

                                                        ctx.beginPath();
                                                        ctx.moveTo(drawX, yStart);
                                                        ctx.lineTo(drawX, yEnd);
                                                        if (seg.hasClosingBrace) {
                                                            ctx.lineTo(drawX + Math.round(charW * 0.45), yEnd);
                                                        }
                                                        ctx.stroke();
                                                        continue;
                                                    }

                                                    var drawStart = -1;
                                                    for (var L = seg.startLine; L <= seg.endLine; L++) {
                                                        var raw = (L >= 0 && L < lineIndents.length) ? lineIndents[L] : -1;
                                                        var eff = (L >= 0 && L < effectiveIndents.length) ? effectiveIndents[L] : 0;

                                                        var isClosingBraceLine = seg.hasClosingBrace && (L === seg.endLine);
                                                        var canDraw = (raw >= 0) ? (raw > lvl) : (eff > lvl);

                                                        if (canDraw) {
                                                            if (drawStart === -1) {
                                                                 drawStart = L;
                                                            }
                                                        } else {
                                                            if (drawStart !== -1) {
                                                                var y1 = topPadding + (drawStart * lineH) - viewTop;
                                                                var y2 = isClosingBraceLine ? (topPadding + (L * lineH) + (lineH * 0.5) - viewTop) : (topPadding + (L * lineH) - viewTop);
                                                                ctx.beginPath();
                                                                ctx.moveTo(drawX, y1);
                                                                ctx.lineTo(drawX, y2);
                                                                if (isClosingBraceLine) {
                                                                    ctx.lineTo(drawX + Math.round(charW * 0.45), y2);
                                                                }
                                                                ctx.stroke();
                                                                drawStart = -1;
                                                            } else if (isClosingBraceLine && L > seg.startLine) {
                                                                var prevRaw = (L - 1 >= 0 && L - 1 < lineIndents.length) ? lineIndents[L - 1] : -1;
                                                                var prevEff = (L - 1 >= 0 && L - 1 < effectiveIndents.length) ? effectiveIndents[L - 1] : 0;
                                                                var prevCanDraw = (prevRaw >= 0) ? (prevRaw > lvl) : (prevEff > lvl);
                                                                if (prevCanDraw) {
                                                                    var y1 = topPadding + (L * lineH) - viewTop;
                                                                    var y2 = topPadding + (L * lineH) + (lineH * 0.5) - viewTop;
                                                                    ctx.beginPath();
                                                                    ctx.moveTo(drawX, y1);
                                                                    ctx.lineTo(drawX, y2);
                                                                    ctx.lineTo(drawX + Math.round(charW * 0.45), y2);
                                                                    ctx.stroke();
                                                                }
                                                            }
                                                        }
                                                    }

                                                    if (drawStart !== -1) {
                                                        var y1 = topPadding + (drawStart * lineH) - viewTop;
                                                        var y2 = seg.hasClosingBrace ? (topPadding + (seg.endLine * lineH) + (lineH * 0.5) - viewTop) : (topPadding + ((seg.endLine + 1) * lineH) - viewTop);
                                                        ctx.beginPath();
                                                        ctx.moveTo(drawX, y1);
                                                        ctx.lineTo(drawX, y2);
                                                        if (seg.hasClosingBrace) {
                                                            ctx.lineTo(drawX + Math.round(charW * 0.45), y2);
                                                        }
                                                        ctx.stroke();
                                                    }
                                                }
                                                ctx.globalAlpha = 1.0;
                                            }
                                        }

                                        Flickable {
                                            id: secEditorFlickable
                                            anchors.fill: parent
                                            interactive: false
                                            clip: true
                                            boundsBehavior: Flickable.StopAtBounds
                                            contentWidth: (theme && theme.enableWordWrap) ? width : Math.max(width, secCodeTextArea.contentWidth + secCodeTextArea.leftPadding + secCodeTextArea.rightPadding + 60)
                                            contentHeight: (theme && theme.enableWordWrap) ? Math.max(height, secCodeTextArea.contentHeight + secCodeTextArea.topPadding + secCodeTextArea.bottomPadding + 220) : Math.max(height, secCodeTextArea.height + Math.max(250, height * 0.5))

                                            WheelHandler {
                                                target: secEditorFlickable
                                                acceptedModifiers: Qt.NoModifier
                                                orientation: Qt.Vertical
                                                onWheel: function(event) {
                                                    var delta = event.angleDelta.y;
                                                    if (delta === 0) return;
                                                    var lines = delta / 120.0;
                                                    var step = lines * root.editorLineHeight * 3.0;
                                                    var maxY = Math.max(0, secEditorFlickable.contentHeight - secEditorFlickable.height);
                                                    secEditorFlickable.contentY = Math.max(0, Math.min(maxY, secEditorFlickable.contentY - step));
                                                }
                                            }

                                            WheelHandler {
                                                target: secEditorFlickable
                                                acceptedModifiers: Qt.ShiftModifier
                                                orientation: Qt.Horizontal
                                                onWheel: function(event) {
                                                    var delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x;
                                                    if (delta === 0) return;
                                                    var step = (delta / 120.0) * 80.0;
                                                    var maxX = Math.max(0, secEditorFlickable.contentWidth - secEditorFlickable.width);
                                                    secEditorFlickable.contentX = Math.max(0, Math.min(maxX, secEditorFlickable.contentX - step));
                                                }
                                            }

                                            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 8; active: true }
                                            ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded; height: 8; active: true }

                                            TextArea {
                                                id: secCodeTextArea
                                                z: 1
                                                cursorVisible: true
                                                tabStopDistance: (theme ? theme.tabSize : 4) * root.charWidth
                                                width: (theme && theme.enableWordWrap) ? secEditorFlickable.width : Math.max(secEditorFlickable.width, secEditorFlickable.contentWidth)
                                                height: Math.max(secEditorFlickable.height, secCodeTextArea.implicitHeight + 24)
                                                topPadding: 6
                                                bottomPadding: 16
                                                leftPadding: 10
                                                rightPadding: 16
                                                wrapMode: (theme && theme.enableWordWrap) ? TextArea.WrapAtWordBoundaryOrAnywhere : TextArea.NoWrap
                                                color: theme ? theme.textPrimary : "#cccccc"
                                                selectionColor: theme ? theme.synSelection : "#264f78"
                                                selectedTextColor: theme ? theme.textBright : "#ffffff"
                                                font.pixelSize: (typeof theme !== "undefined" && theme && theme.editorFontSize) ? theme.editorFontSize : 13
                                                font.family: (typeof theme !== "undefined" && theme && (theme.editorFontFamily || theme.fontFamilyMono)) ? (theme.editorFontFamily || theme.fontFamilyMono) : "Consolas, 'Cascadia Code', 'JetBrains Mono', 'Courier New', monospace"
                                                selectByMouse: true
                                                textFormat: TextArea.PlainText
                                                background: null

                                                Component.onCompleted: {
                                                    if (typeof backend !== "undefined" && backend && backend.register_secondary_text_area) {
                                                        backend.register_secondary_text_area(secCodeTextArea);
                                                    }
                                                    root.syncSecondaryEditor();
                                                }

                                                Keys.onShortcutOverride: function(event) {
                                                    if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.AltModifier) && !(event.modifiers & Qt.ShiftModifier)) {
                                                        if (event.key === Qt.Key_C || event.key === Qt.Key_X || event.key === Qt.Key_V) {
                                                            event.accepted = true;
                                                        }
                                                    }
                                                }

                                                Keys.onPressed: function(event) {
                                                    if ((event.modifiers & Qt.ControlModifier) && !(event.modifiers & Qt.ShiftModifier) && !(event.modifiers & Qt.AltModifier)) {
                                                        if (event.key === Qt.Key_C) {
                                                            root.handleEditorCopy(secCodeTextArea);
                                                            event.accepted = true;
                                                            return;
                                                        }
                                                        if (event.key === Qt.Key_X) {
                                                            root.handleEditorCut(secCodeTextArea);
                                                            event.accepted = true;
                                                            return;
                                                        }
                                                        if (event.key === Qt.Key_V) {
                                                            root.handleEditorPaste(secCodeTextArea);
                                                            event.accepted = true;
                                                            return;
                                                        }
                                                    }
                                                }

                                                onTextEdited: {
                                                    if (root.isSyncingSecondary || root.isInitialTextLoading || root.isRestoringTab || root.isFoldingOperation) return;
                                                    if (root.secondaryTab && root.secondaryTabIndex >= 0 && root.secondaryTabIndex < tabModel.count) {
                                                        tabModel.setProperty(root.secondaryTabIndex, "content", secCodeTextArea.text);
                                                        var curTab = tabModel.get(root.secondaryTabIndex);
                                                        if (curTab && !curTab.isDirty) {
                                                            tabModel.setProperty(root.secondaryTabIndex, "isDirty", true);
                                                            root.dirtyVersion++;
                                                        }
                                                        if (root.secondaryTabIndex === root.activeTabIndex && codeTextArea && codeTextArea.text !== secCodeTextArea.text) {
                                                            codeTextArea.text = secCodeTextArea.text;
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            // Secondary Whiteboard Surface (Lazy-loaded: WB-002)
                            Loader {
                                id: secWhiteboardCanvasLoader
                                anchors.fill: parent
                                active: Boolean(root.isSplitEditor && root.secondaryTab && root.secondaryTab.isWhiteboard)
                                visible: active
                                onLoaded: {
                                    if (item && root.secondaryTab && root.secondaryTab.isWhiteboard) {
                                        item.currentFilePath = root.secondaryTab.path || "";
                                        if (root.secondaryTab.content && String(root.secondaryTab.content).trim().length > 0 && item.loadDrwxJson) {
                                            item.loadDrwxJson(root.secondaryTab.content, false);
                                        } else if (item.resetBlank) {
                                            item.resetBlank();
                                        }
                                    }
                                }
                                sourceComponent: WhiteboardView {
                                    anchors.fill: parent
                                }
                            }

                            // Secondary Web Preview Surface (Lazy-loaded: MEM-002)
                            Loader {
                                anchors.fill: parent
                                active: Boolean(root.isSplitEditor && root.secondaryTab && (root.secondaryTab.isWebPreview || root.secondaryTab.languageId === "webpreview"))
                                visible: active
                                sourceComponent: WebPreviewView {
                                    anchors.fill: parent
                                    htmlContent: root.secondaryTab ? (root.secondaryTab.content || "") : ""
                                    sourcePath: root.secondaryTab ? (root.secondaryTab.sourcePath || root.secondaryTab.path || "") : ""
                                    isMarkdown: root.secondaryTab ? (root.secondaryTab.isMarkdown || false) : false
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Timer {
        id: autocompleteTimer
        interval: 250
        repeat: false
        onTriggered: {
            root.triggerCompletionRequest();
        }
    }

    function executeEditorAction(actionId, customAction, actionType, commands) {
        if (actionId === "format") {
            root.formatDocument();
        } else if (actionId === "ask_ai") {
            // 1. Selected Code -> Ask AI: Direct selection-based workflow (Never opens prompt popup)
            if (typeof mainWindow !== "undefined" && mainWindow) {
                if (!mainWindow.rightPanelVisible) mainWindow.rightPanelVisible = true;
                mainWindow.aiVisible = true;
            }
            var code = (codeTextArea && codeTextArea.selectedText) ? codeTextArea.selectedText : "";
            if (code.length > 0) {
                if (typeof aiBackend !== "undefined" && aiBackend && aiBackend.aiDebugEnabled === true) {
                    var sFirst10 = code.substring(0, 10);
                    var sLast10 = code.length > 10 ? code.substring(code.length - 10) : code;
                    console.log("[AI_DIAGNOSTIC_STAGE_1] === EXACT ORIGINAL SELECTION CAPTURED FROM EDITOR ===");
                    console.log("[AI_DIAGNOSTIC_STAGE_1] Length: " + code.length);
                    console.log("[AI_DIAGNOSTIC_STAGE_1] Start: " + codeTextArea.selectionStart + ", End: " + codeTextArea.selectionEnd);
                    console.log("[AI_DIAGNOSTIC_STAGE_1] First 10 chars: " + JSON.stringify(sFirst10));
                    console.log("[AI_DIAGNOSTIC_STAGE_1] Last 10 chars: " + JSON.stringify(sLast10));
                    console.log("[AI_DIAGNOSTIC_STAGE_1] Full selection text (with whitespace visible): " + JSON.stringify(code));
                }
                root.askAi(code, codeTextArea.selectionStart, codeTextArea.selectionEnd, root.currentLanguageId);
            }
        } else if (actionId === "ai" || actionId === "radial_ai") {
            // 2. Radial Menu -> AI: ONLY this action opens the compact Ctrl+P prompt popup
            if (typeof aiQuickPromptPopup !== "undefined" && aiQuickPromptPopup) {
                aiQuickPromptPopup.open();
            }
        } else if (actionId === "comment") {
            root.toggleComment();
        } else if (actionId === "music") {
            if (typeof mainWindow !== "undefined" && mainWindow) {
                if (!mainWindow.rightPanelVisible) mainWindow.rightPanelVisible = true;
                mainWindow.musicVisible = !mainWindow.musicVisible;
            }
        } else if (actionId === "zen") {
            if (typeof mainWindow !== "undefined" && mainWindow) {
                mainWindow.zenMode = !mainWindow.zenMode;
            }
        } else if (actionId === "terminal") {
            if (typeof mainWindow !== "undefined" && mainWindow) {
                mainWindow.terminalVisible = !mainWindow.terminalVisible;
            }
        } else if (actionId === "settings") {
            if (typeof settingsOverlay !== "undefined" && settingsOverlay) {
                settingsOverlay.visible = true;
            }
        } else if (actionId === "rename") {
            root.triggerRenameSymbol();
        } else if (actionId === "quickopen") {
            if (typeof quickOpenPalette !== "undefined" && quickOpenPalette) {
                quickOpenPalette.open();
            }
        } else if (actionId === "run") {
            if (codeTextArea && codeTextArea.selectedText && codeTextArea.selectedText.trim().length > 0) {
                root.askAi(codeTextArea.selectedText, codeTextArea.selectionStart, codeTextArea.selectionEnd, root.currentLanguageId);
                return;
            }
            var ext = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
            if (ext === "html" || ext === "htm") {
                var target = (theme && theme.htmlRunTarget) ? theme.htmlRunTarget : "built_in";
                if (target === "built_in") {
                    root.openWebPreviewTab();
                    return;
                }
            }
            root.requestRunFile();
        } else if (actionId === "save") {
            root.saveActiveFile();
        } else if (actionId === "copy") {
            root.copiedWholeLine = false;
            root.clipboardWholeLineText = "";
            if (codeTextArea) codeTextArea.copy();
        } else if (actionId === "cut") {
            root.copiedWholeLine = false;
            root.clipboardWholeLineText = "";
            if (codeTextArea) codeTextArea.cut();
        } else if (actionId === "paste") {
            if (codeTextArea) codeTextArea.paste();
        } else if (actionId === "undo") {
            if (codeTextArea) codeTextArea.undo();
        } else if (actionId === "redo") {
            if (codeTextArea) codeTextArea.redo();
        } else if (actionId === "find") {
            root.showFind(false);
        } else if (actionType === "extension" && customAction && customAction.length > 0) {
            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.execute_command) {
                extensionManager.execute_command(customAction);
            }
        } else if ((customAction && customAction.length > 0) || (commands && commands.length > 0)) {
            if (typeof mainWindow !== "undefined" && mainWindow) {
                mainWindow.terminalVisible = true;
            }
            Qt.callLater(function() {
                if (typeof terminalPanel !== "undefined" && terminalPanel) {
                    terminalPanel.activeTab = "TERMINAL";
                    if (terminalPanel.executeCustomAction) {
                        terminalPanel.executeCustomAction(customAction, actionType, commands);
                    } else if (terminalPanel.executeCommand) {
                        terminalPanel.executeCommand(customAction);
                    }
                }
            });
        }
    }

    // =========================================================================
    // ACCURATE MULTI-LANGUAGE CODE FORMATTER (Non-blocking & Asynchronous)
    // =========================================================================
    function formatDocument() {
        if (!codeTextArea) return;
        var text = root.getCanonicalText();
        if (!text || text.trim().length === 0) return;
        if (root.isFormatting) return;
        if (Object.keys(root.foldedMap || {}).length > 0) {
            root.foldedMap = ({});
            var fk = root.getActiveTabKey();
            if (root._foldedMapByTab) root._foldedMapByTab[fk] = ({});
            root.foldVersion++;
        }

        var lang = root.currentLanguageId;
        var ext = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
        var tabSize = theme ? theme.tabSize : 4;
        var effectivePath = root.activeFilePath || root.activeFileName || "";

        // Dispatch asynchronously to prevent freezing or locking the Qt UI thread
        if (typeof backend !== "undefined" && backend && backend.request_format_code) {
            root.formatRequestSeq++;
            root.activeFormatReqId = "fmt_" + Date.now() + "_" + root.formatRequestSeq;
            root.isFormatting = true;
            try {
                backend.request_format_code(root.activeFormatReqId, lang, effectivePath, text, tabSize);
                return;
            } catch (e) {
                console.log("[EditorArea] Backend async format notice:", e);
                root.isFormatting = false;
                root.activeFormatReqId = "";
            }
        }

        // Local JSON fallback if backend is unavailable
        if (lang === "json" || ext === "json") {
            try {
                var parsed = JSON.parse(text);
                var formattedText = JSON.stringify(parsed, null, tabSize);
                if (formattedText === text) {
                    if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                        mainWindow.showNotification("Document is already formatted.", "info", "Formatter", 2500);
                    }
                    return;
                }
                codeTextArea.text = formattedText;
                if (root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count) {
                    tabModel.setProperty(root.activeTabIndex, "isDirty", true);
                }
                root.dirtyVersion++;
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification("JSON formatted successfully", "success", "Formatter", 2500);
                }
                return;
            } catch (e) {
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification("JSON syntax error: " + e.message, "error", "Formatter");
                }
                return;
            }
        }

        // Synchronous fallback if backend only supports format_code
        if (typeof backend !== "undefined" && backend && backend.format_code) {
            var formatResult = null;
            try {
                formatResult = backend.format_code(lang, effectivePath, text, tabSize);
            } catch (e) {
                console.log("[EditorArea] Backend format fallback error:", e);
            }
            if (formatResult) {
                if (formatResult.available === false) {
                    if (typeof smartInstallDialog !== "undefined" && smartInstallDialog && smartInstallDialog.isOpen) {
                        if (smartInstallDialog.dialogState === "retrying" || smartInstallDialog.dialogState === "installing") {
                            smartInstallDialog.reportRetryResult(false, formatResult.message || ("No formatter installed for " + (root.currentLanguageId || "this language") + "."));
                            return;
                        }
                    }

                    var langNameSync = root.currentLanguageId || "this language";
                    var extStrSync = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
                    var syncCtx = null;
                    if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.create_smart_install_context) {
                        syncCtx = extensionManager.create_smart_install_context(
                            "Format " + (root.currentLanguageId || extStrSync || "document"),
                            "formatter",
                            root.currentLanguageId,
                            effectivePath,
                            "",
                            langNameSync + " formatter",
                            0,
                            "",
                            formatResult.message || ("No formatter installed for " + (root.currentLanguageId || extStrSync || "this language") + "."),
                            "No formatter installed for " + (root.currentLanguageId || extStrSync || "this language") + ".",
                            "Missing formatter tool",
                            langNameSync + " formatter",
                            "format"
                        );
                    }

                    if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                        mainWindow.showNotification(
                            formatResult.message || ("No formatter installed for " + (root.currentLanguageId || extStrSync || "this language") + "."),
                            "warning",
                            "Formatter",
                            10000,
                            "Smart Install",
                            function() {
                                console.log("[SmartInstall] Smart Install clicked");
                                if (typeof smartInstallDialog !== "undefined" && smartInstallDialog) {
                                    if (syncCtx) {
                                        smartInstallDialog.openContext(syncCtx);
                                    } else if (extensionManager && extensionManager.suggest_smart_install) {
                                        smartInstallDialog.openProposal(extensionManager.suggest_smart_install("formatter", langNameSync + " formatter", root.currentLanguageId, extStrSync, effectivePath));
                                    }
                                }
                            },
                            "Close",
                            function() {}
                        );
                    }
                    return;
                }
                if (!formatResult.success) {
                    if (typeof smartInstallDialog !== "undefined" && smartInstallDialog && smartInstallDialog.isOpen) {
                        if (smartInstallDialog.dialogState === "retrying" || smartInstallDialog.dialogState === "installing") {
                            smartInstallDialog.reportRetryResult(false, formatResult.message || "Formatting failed.");
                            return;
                        }
                    }

                    if (typeof backend !== "undefined" && backend && backend.log_output) {
                        backend.log_output("Formatter", formatResult.message || "Formatting failed.");
                    }

                    var needsInstall = (formatResult.available === false);
                    if (needsInstall) {
                        var syncErrLang = root.currentLanguageId || "this language";
                        var syncErrExt = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
                        var syncErrCtx = null;
                        if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.create_smart_install_context) {
                            syncErrCtx = extensionManager.create_smart_install_context(
                                "Format " + (root.currentLanguageId || syncErrExt || "document"),
                                "formatter",
                                root.currentLanguageId,
                                effectivePath,
                                "",
                                syncErrLang + " formatter",
                                1,
                                "",
                                formatResult.message || "Formatting failed.",
                                formatResult.message || "Formatting failed.",
                                "Formatter execution failed",
                                syncErrLang + " formatter",
                                "format"
                            );
                        }

                        if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                            mainWindow.showNotification(
                                formatResult.message || "Formatting failed.",
                                "error",
                                "Formatter",
                                10000,
                                "Smart Install",
                                function() {
                                    console.log("[SmartInstall] Smart Install clicked");
                                    if (typeof smartInstallDialog !== "undefined" && smartInstallDialog) {
                                        if (syncErrCtx) {
                                            smartInstallDialog.openContext(syncErrCtx);
                                        } else if (extensionManager && extensionManager.suggest_smart_install) {
                                            smartInstallDialog.openProposal(extensionManager.suggest_smart_install("formatter", syncErrLang + " formatter", root.currentLanguageId, syncErrExt, effectivePath));
                                        }
                                    }
                                },
                                "Close",
                                function() {}
                            );
                        }
                    } else if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                        mainWindow.showNotification(
                            formatResult.message || "Formatting failed.",
                            "error",
                            "Formatter",
                            8000
                        );
                    }
                    return;
                }

                if (typeof smartInstallDialog !== "undefined" && smartInstallDialog && smartInstallDialog.isOpen) {
                    if (smartInstallDialog.dialogState === "retrying" || smartInstallDialog.dialogState === "installing") {
                        smartInstallDialog.reportRetryResult(true, formatResult.message || "Formatted successfully.");
                    }
                }

                var resFormatted = formatResult.formatted || text;
                if (resFormatted === text) {
                    if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                        mainWindow.showNotification(formatResult.message || "Document is already formatted.", "info", "Formatter", 2500);
                    }
                    return;
                }
                codeTextArea.text = resFormatted;
                if (root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count) {
                    tabModel.setProperty(root.activeTabIndex, "isDirty", true);
                }
                root.dirtyVersion++;
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification(formatResult.message || "Formatted successfully.", "success", "Formatter", 2500);
                }
                return;
            }
        }

        var warnLang = lang || ext || "this file";
        var trailingCtx = null;
        if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.create_smart_install_context) {
            trailingCtx = extensionManager.create_smart_install_context(
                "Format " + (root.currentLanguageId || warnLang || "document"),
                "formatter",
                root.currentLanguageId,
                effectivePath,
                "",
                warnLang + " formatter",
                0,
                "",
                "No formatter installed for " + warnLang + ".",
                "No formatter installed for " + warnLang + ".",
                "Missing formatter tool",
                warnLang + " formatter",
                "format"
            );
        }
        if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
            mainWindow.showNotification(
                "No formatter installed for " + warnLang + ".",
                "warning",
                "Formatter",
                10000,
                "Smart Install",
                function() {
                    console.log("[SmartInstall] Smart Install clicked");
                    if (typeof smartInstallDialog !== "undefined" && smartInstallDialog) {
                        if (trailingCtx) {
                            smartInstallDialog.openContext(trailingCtx);
                        } else if (extensionManager && extensionManager.suggest_smart_install) {
                            smartInstallDialog.openProposal(extensionManager.suggest_smart_install("formatter", warnLang + " formatter", root.currentLanguageId, ext, effectivePath));
                        }
                    }
                },
                "Close",
                function() {}
            );
        }
    }

    // =========================================================================
    // SMART TAB & INDENTATION ENGINE
    // =========================================================================
    function indentSelectedText() {
        var tabSize = (theme && theme.tabSize) ? theme.tabSize : 4;
        var tabSpaces = " ".repeat(tabSize);
        var fullText = codeTextArea.text;
        var start = codeTextArea.selectionStart;
        var end = codeTextArea.selectionEnd;

        // 1. Multi-line selection: indent each selected line by tabSpaces
        if (start !== end) {
            var minPos = Math.min(start, end);
            var maxPos = Math.max(start, end);

            var firstLineStart = fullText.lastIndexOf("\n", minPos - 1) + 1;
            var lastLineEnd = fullText.indexOf("\n", maxPos);
            if (lastLineEnd === -1) lastLineEnd = fullText.length;

            var targetBlock = fullText.substring(firstLineStart, lastLineEnd);
            var lines = targetBlock.split("\n");
            var modifiedLines = [];
            var addedChars = 0;

            for (var i = 0; i < lines.length; i++) {
                modifiedLines.push(tabSpaces + lines[i]);
                addedChars += tabSpaces.length;
            }

            var newBlock = modifiedLines.join("\n");
            if (typeof backend !== "undefined" && backend && backend.apply_text_range_edit) {
                backend.apply_text_range_edit(codeTextArea, firstLineStart, lastLineEnd, newBlock);
            } else {
                codeTextArea.text = fullText.substring(0, firstLineStart) + newBlock + fullText.substring(lastLineEnd);
            }
            codeTextArea.select(minPos + tabSpaces.length, maxPos + addedChars);
            return;
        }

        // 2. Single cursor position (Smart Tab)
        var cur = codeTextArea.cursorPosition;
        var lineStart = fullText.lastIndexOf("\n", cur - 1) + 1;
        var textBeforeCursor = fullText.substring(lineStart, cur);
        var isLeadingWhitespace = /^\s*$/.test(textBeforeCursor);

        if (isLeadingWhitespace) {
            // Find previous non-empty line to determine context-aware smart indent
            var prevText = fullText.substring(0, lineStart > 0 ? lineStart - 1 : 0);
            var prevLines = prevText.split("\n");
            var prevNonEmpty = "";
            for (var p = prevLines.length - 1; p >= 0; p--) {
                if (prevLines[p].trim().length > 0) {
                    prevNonEmpty = prevLines[p];
                    break;
                }
            }

            var expectedIndent = "";
            if (prevNonEmpty.length > 0) {
                var prevIndentMatch = prevNonEmpty.match(/^(\s*)/);
                var prevIndent = prevIndentMatch ? prevIndentMatch[1] : "";
                var prevTrimmed = prevNonEmpty.trim();

                if (prevTrimmed.endsWith(":") || prevTrimmed.endsWith("{") || prevTrimmed.endsWith("(") || prevTrimmed.endsWith("[")) {
                    expectedIndent = prevIndent + tabSpaces;
                } else if (/^(case\b|default:)/.test(prevTrimmed) && !prevTrimmed.endsWith(";")) {
                    expectedIndent = prevIndent + tabSpaces;
                } else {
                    expectedIndent = prevIndent;
                }
            }

            // If current line indent is less than expected indent, jump directly to expected indent
            if (expectedIndent.length > textBeforeCursor.length && expectedIndent.startsWith(textBeforeCursor)) {
                var missingSpaces = expectedIndent.substring(textBeforeCursor.length);
                codeTextArea.insert(cur, missingSpaces);
                codeTextArea.cursorPosition = cur + missingSpaces.length;
            } else {
                // Otherwise add standard tabSpaces or align to next tab stop
                var col = textBeforeCursor.length;
                var count = tabSize - (col % tabSize);
                if (count === 0) count = tabSize;
                var insertStr = " ".repeat(count);
                codeTextArea.insert(cur, insertStr);
                codeTextArea.cursorPosition = cur + insertStr.length;
            }
        } else {
            // Cursor is after code on the line: align to next tab stop multiple of tabSize
            var colAfter = textBeforeCursor.length;
            var spacesNeeded = tabSize - (colAfter % tabSize);
            if (spacesNeeded === 0) spacesNeeded = tabSize;
            var addSpaces = " ".repeat(spacesNeeded);
            codeTextArea.insert(cur, addSpaces);
            codeTextArea.cursorPosition = cur + addSpaces.length;
        }

        root.updateCursorPosition();
    }

    function unindentSelectedText() {
        var tabSize = (theme && theme.tabSize) ? theme.tabSize : 4;
        var fullText = codeTextArea.text;
        var start = codeTextArea.selectionStart;
        var end = codeTextArea.selectionEnd;

        if (start === end) {
            var cur = codeTextArea.cursorPosition;
            var lineStart = fullText.lastIndexOf("\n", cur - 1) + 1;
            var lineEnd = fullText.indexOf("\n", cur);
            if (lineEnd === -1) lineEnd = fullText.length;
            var lineContent = fullText.substring(lineStart, lineEnd);
            var textBeforeCursor = fullText.substring(lineStart, cur);

            // If cursor is in leading whitespace or at start of line
            if (/^\s*$/.test(textBeforeCursor)) {
                var matchLeading = lineContent.match(/^ +/);
                if (matchLeading) {
                    var spacesToRemove = Math.min(tabSize, matchLeading[0].length);
                    codeTextArea.remove(lineStart, lineStart + spacesToRemove);
                    codeTextArea.cursorPosition = Math.max(lineStart, cur - spacesToRemove);
                }
            } else {
                // If cursor is after spaces
                var matchTrail = textBeforeCursor.match(/ +$/);
                if (matchTrail) {
                    var removeCount = Math.min(tabSize, matchTrail[0].length);
                    codeTextArea.remove(cur - removeCount, cur);
                    codeTextArea.cursorPosition = cur - removeCount;
                }
            }
            root.updateCursorPosition();
            return;
        }

        var minPos = Math.min(start, end);
        var maxPos = Math.max(start, end);

        var firstLineStart = fullText.lastIndexOf("\n", minPos - 1) + 1;
        var lastLineEnd = fullText.indexOf("\n", maxPos);
        if (lastLineEnd === -1) lastLineEnd = fullText.length;

        var targetBlock = fullText.substring(firstLineStart, lastLineEnd);
        var lines = targetBlock.split("\n");
        var modifiedLines = [];
        var removedChars = 0;

        for (var i = 0; i < lines.length; i++) {
            var line = lines[i];
            var spacesToRemove = 0;
            if (line.startsWith("\t")) {
                spacesToRemove = 1;
            } else {
                while (spacesToRemove < tabSize && line.charAt(spacesToRemove) === ' ') {
                    spacesToRemove++;
                }
            }
            modifiedLines.push(line.substring(spacesToRemove));
            removedChars += spacesToRemove;
        }

        var newBlock = modifiedLines.join("\n");
        if (typeof backend !== "undefined" && backend && backend.apply_text_range_edit) {
            backend.apply_text_range_edit(codeTextArea, firstLineStart, lastLineEnd, newBlock);
        } else {
            codeTextArea.text = fullText.substring(0, firstLineStart) + newBlock + fullText.substring(lastLineEnd);
        }
        codeTextArea.select(firstLineStart, Math.max(firstLineStart, maxPos - removedChars));
        root.updateCursorPosition();
    }

    function toggleComment() {
        var ext = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
        var delimiter = "// ";
        if (ext === "py" || ext === "pyw" || ext === "sh" || ext === "bash" || ext === "ps1" || ext === "yaml" || ext === "yml" || ext === "toml" || ext === "rb") {
            delimiter = "# ";
        } else if (ext === "sql" || ext === "lua") {
            delimiter = "-- ";
        } else if (ext === "html" || ext === "htm" || ext === "xml") {
            delimiter = "<!-- ";
        }

        var fullText = codeTextArea.text;
        var start = codeTextArea.selectionStart;
        var end = codeTextArea.selectionEnd;
        var minPos = Math.min(start, end);
        var maxPos = Math.max(start, end);

        var firstLineStart = fullText.lastIndexOf("\n", minPos - 1) + 1;
        var lastLineEnd = fullText.indexOf("\n", maxPos);
        if (lastLineEnd === -1) lastLineEnd = fullText.length;

        var targetBlock = fullText.substring(firstLineStart, lastLineEnd);
        var lines = targetBlock.split("\n");
        var rawDelim = delimiter.trim();

        // Check if all non-empty lines already have comment
        var allCommented = true;
        for (var i = 0; i < lines.length; i++) {
            var trimmed = lines[i].trim();
            if (trimmed.length > 0 && !trimmed.startsWith(rawDelim)) {
                allCommented = false;
                break;
            }
        }

        var modifiedLines = [];
        for (var j = 0; j < lines.length; j++) {
            var line = lines[j];
            if (allCommented) {
                var idx = line.indexOf(rawDelim);
                if (idx !== -1) {
                    var before = line.substring(0, idx);
                    var after = line.substring(idx + rawDelim.length);
                    if (after.startsWith(" ")) after = after.substring(1);
                    modifiedLines.push(before + after);
                } else {
                    modifiedLines.push(line);
                }
            } else {
                var matchIndent = line.match(/^(\s*)/);
                var leadSpaces = matchIndent ? matchIndent[1] : "";
                var rest = line.substring(leadSpaces.length);
                modifiedLines.push(leadSpaces + delimiter + rest);
            }
        }

        var newBlock = modifiedLines.join("\n");
        if (typeof backend !== "undefined" && backend && backend.apply_text_range_edit) {
            backend.apply_text_range_edit(codeTextArea, firstLineStart, lastLineEnd, newBlock);
        } else {
            codeTextArea.text = fullText.substring(0, firstLineStart) + newBlock + fullText.substring(lastLineEnd);
        }
        codeTextArea.select(firstLineStart, firstLineStart + newBlock.length);
    }

    function ensureCursorVisible() {
        if (!codeTextArea || root.isRestoringTab || root.isInitialTextLoading || root.isFoldingOperation) return;
        var pane = root.activeEditorPane;
        if (pane && pane.isShifting) return;
        var r = codeTextArea.positionToRectangle(codeTextArea.cursorPosition);
        if (!r || r.height <= 0) {
            r = codeTextArea.cursorRectangle;
        }
        if (!r || r.height <= 0) return;

        var pane = root.activeEditorPane;
        var containerY = (pane && pane.isVirtualized) ? (pane.windowStartLine * pane.paneLineHeight) : 0;
        var curY = containerY + r.y;
        var curH = r.height > 0 ? r.height : (pane ? pane.paneLineHeight : 18.0);
        var curX = r.x;
        var viewTop = editorFlickable.contentY;
        var viewLeft = editorFlickable.contentX;
        var viewHeight = editorFlickable.height;
        var viewWidth = editorFlickable.width;
        if (viewHeight <= 0 || viewWidth <= 0) return;

        var paddingY = 24;
        var paddingX = 40;

        if (curY < viewTop + paddingY) {
            editorFlickable.contentY = Math.max(0, curY - paddingY);
        } else if (curY + curH > viewTop + viewHeight - paddingY) {
            var maxY = Math.max(0, editorFlickable.contentHeight - editorFlickable.height);
            editorFlickable.contentY = Math.min(maxY, curY + curH + paddingY - viewHeight);
        }

        if (curX < viewLeft + paddingX) {
            editorFlickable.contentX = Math.max(0, curX - paddingX);
        } else if (curX > viewLeft + viewWidth - paddingX) {
            var maxX = Math.max(0, editorFlickable.contentWidth - editorFlickable.width);
            editorFlickable.contentX = Math.min(maxX, curX + paddingX - viewWidth);
        }
    }

    function countLines(str) {
        if (!str) return 1;
        var cnt = 1;
        var len = str.length;
        for (var i = 0; i < len; i++) {
            if (str.charCodeAt(i) === 10) cnt++;
        }
        return cnt;
    }

    function updateCursorPosition() {
        if (!codeTextArea) return;
        var r = codeTextArea.positionToRectangle(codeTextArea.cursorPosition);
        if (!r || r.height <= 0) {
            r = codeTextArea.cursorRectangle;
        }
        var pane = root.activeEditorPane;
        var lineH = (pane && pane.paneLineHeight > 0) ? pane.paneLineHeight : (root.editorLineHeight > 0 ? root.editorLineHeight : 18.0);
        var charW = (pane && pane.paneCharWidth > 0) ? pane.paneCharWidth : (root.charWidth > 0 ? root.charWidth : 7.8);
        var localLine = Math.max(1, Math.floor((r.y - codeTextArea.topPadding) / lineH) + 1);
        var globalLine = (pane && pane.isVirtualized) ? (pane.windowStartLine + localLine) : localLine;
        var col = Math.max(1, Math.floor((r.x - codeTextArea.leftPadding) / charW) + 1);
        root.cursorLine = globalLine;
        root.cursorColumn = col;
        root.cursorPositionChanged(globalLine, col);
    }

    Timer {
        id: diagnosticsTimer
        interval: (root.currentDiagnostics && root.currentDiagnostics.length > 0) ? 180 : 320
        repeat: false
        onTriggered: {
            var fp = root.activeFilePath || root.activeFileName || "";
            var isVirt = root.activeEditorPane && root.activeEditorPane.isVirtualized;
            if (isVirt) {
                root.activeEditorPane.flushBackingSlice();
            }
            var diagText = isVirt ? "" : root.getCanonicalText();
            if (typeof backend !== "undefined" && backend && backend.request_diagnostics) {
                backend.request_diagnostics(fp, diagText, root.currentLanguageId);
            } else if (typeof backend !== "undefined" && backend && backend.check_diagnostics) {
                backend.check_diagnostics(fp, root.getCanonicalText(), root.currentLanguageId);
            }
        }
    }

    Timer {
        id: sessionSaveDebounceTimer
        interval: 5000
        repeat: false
        onTriggered: {
            root.saveWorkspaceSession();
        }
    }

    function getActiveTabKey() {
        if (!root.currentTab) return "tab";
        return root.currentTab.path || root.currentTab.fileId || ("tab_" + root.activeTabIndex);
    }

    function getEffectiveTabText(tab) {
        if (!tab) return "";
        if (tab.path && typeof backend !== "undefined" && backend && backend.get_backing_text) {
            var backing = backend.get_backing_text(tab.path);
            if (backing && backing.length > 0) return backing;
        }
        if (tab.content && tab.content.length > 0) return tab.content;
        return root.getCanonicalText();
    }

    function jumpToLineAndCol(line, col) {
        root.jumpToLine(line, col);
    }

    Timer {
        id: textChangeDebounceTimer
        interval: (root.currentDiagnostics && root.currentDiagnostics.length > 0) ? 180 : 280
        repeat: false
        onTriggered: {
            var pane = root.activeEditorPane;
            var isVirt = pane && pane.isVirtualized;
            if (pane && codeTextArea && !isVirt) {
                pane.paneTotalLineCount = codeTextArea.lineCount > 0 ? codeTextArea.lineCount : countLines(codeTextArea.text);
            }
            if (isVirt && pane.flushBackingSlice) {
                pane.flushBackingSlice();
            }
            if (root.currentTab && !isVirt && codeTextArea) {
                root.currentTab.content = root.getCanonicalText();
            }
            var hasWebPreview = false;
            for (var t = 0; t < tabModel.count; t++) {
                var tab = tabModel.get(t);
                if (tab && (tab.isWebPreview || tab.languageId === "webpreview")) {
                    hasWebPreview = true;
                    break;
                }
            }
            if (hasWebPreview) {
                var canonical = root.getCanonicalText();
                for (var t2 = 0; t2 < tabModel.count; t2++) {
                    var tab2 = tabModel.get(t2);
                    if (tab2 && (tab2.isWebPreview || tab2.languageId === "webpreview")) {
                        tabModel.setProperty(t2, "content", canonical);
                    }
                }
            }
            if (typeof backend !== "undefined" && backend && backend.notify_change) {
                var notifyText = isVirt ? "" : root.getCanonicalText();
                backend.notify_change(root.activeFilePath || (pane ? pane.tabKey : "") || "untitled.txt", notifyText);
            }
        }
    }

    Timer {
        id: scopeDebounceTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (root.activeEditorPane && root.activeEditorPane.updatePaneScopes) {
                root.activeEditorPane.updatePaneScopes();
            }
        }
    }

    function clearDiagnosticsOnCurrentLine() {
        if (!root.currentDiagnostics || root.currentDiagnostics.length === 0) return;
        var curFile = (root.activeFilePath || root.activeFileName || "").replace(/\\/g, "/").toLowerCase();
        var curBase = curFile.split("/").pop();
        var targetLine = root.cursorLine;
        var filtered = [];
        var removed = false;
        for (var i = 0; i < root.currentDiagnostics.length; i++) {
            var d = root.currentDiagnostics[i];
            if (!d) continue;
            var dPath = (d.filePath || d.file || "").replace(/\\/g, "/").toLowerCase();
            var dBase = dPath.split("/").pop();
            var sameFile = (!dPath || curFile === dPath || curBase === dBase || curFile.endsWith(dPath) || dPath.endsWith(curBase));
            if (sameFile && root.canonicalToVisualLine(d.line || 1) === targetLine) {
                removed = true;
                continue;
            }
            filtered.push(d);
        }
        if (removed) {
            root.currentDiagnostics = filtered;
            root.diagnosticsVersion++;
        }
    }

    function handleEditorContentChanged() {
        if (root.isRestoringTab || root.isFoldingOperation) return;
        if (root.currentTab && (root.currentTab.isSettings || root.currentTab.isWebPreview || root.currentTab.isExtensionDetails || root.currentTab.isCustomExtensionTab || root.currentTab.languageId === "settings" || root.currentTab.languageId === "extension" || root.currentTab.languageId === "webpreview")) {
            return;
        }
        root.clearDiagnosticsOnCurrentLine();
        if (root.currentTab && root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count) {
            if (!root.currentTab.isDirty) {
                tabModel.setProperty(root.activeTabIndex, "isDirty", true);
                root.dirtyVersion++;
                root.activeFileChanged(root.activeFilePath, root.activeFileName, root.currentLanguage, true);
            }
        }
        scopeDebounceTimer.restart();
        if (typeof textChangeDebounceTimer !== "undefined" && textChangeDebounceTimer) textChangeDebounceTimer.restart();
        if (typeof diagnosticsTimer !== "undefined" && diagnosticsTimer) diagnosticsTimer.restart();
    }

    function createNewFile() {
        var newNum = tabModel.count + 1;
        var title = "Untitled-" + newNum;
        var newIdx = tabModel.count;
        var fileId = "tab_" + Date.now() + "_" + newNum;

        if (typeof backend !== "undefined" && backend && backend.init_backing_document) {
            backend.init_backing_document(fileId, "");
        }

        tabModel.append({
                fileId: fileId,
                title: title,
                path: "",
                content: "",
                isDirty: false,
                languageName: "Plain Text",
                languageId: "text",
                isWhiteboard: false,
                isWebPreview: false,
                isSettings: false,
                isCustomExtensionTab: false,
                isExtensionDetails: false,
                cursorPos: 0,
                scrollX: 0,
                scrollY: 0
            });

        switchToTab(newIdx);
        if (root.activeEditorPane) {
            root.activeEditorPane.savedContent = "";
            root.activeEditorPane.isUntitled = true;
        }
        tabModel.setProperty(newIdx, "isDirty", true);
        root.dirtyVersion++;
        root.activeFileChanged("", title, "Plain Text", true);
    }

    function loadFile(path, content) {
        for (var i = 0; i < tabModel.count; i++) {
            if (tabModel.get(i).path === path) {
                switchToTab(i);
                return;
            }
        }

        if (path && path.toLowerCase().endsWith(".drwx")) {
            openWhiteboardTab(path, content || "");
            return;
        }

        var fileName = path.split("/").pop().split("\\").pop();
        var langObj = LanguageRegistry.detectLanguage(fileName);
        var newIdx = tabModel.count;
        var fileId = "file_" + Date.now() + "_" + newIdx;

        if (typeof backend !== "undefined" && backend && backend.init_backing_document) {
            backend.init_backing_document(path, content || "");
        }

        var initialContent = content || "";
        var totLines = (typeof backend !== "undefined" && backend && backend.get_backing_total_lines) ? backend.get_backing_total_lines(path) : 1;
        if (totLines > 1500 && typeof backend !== "undefined" && backend && backend.get_backing_slice) {
            var initSlice = backend.get_backing_slice(path, 0, Math.min(totLines - 1, 100));
            if (initSlice && initSlice.text !== undefined) {
                initialContent = initSlice.text;
            }
        }

        root.isInitialTextLoading = true;
        try {
            tabModel.append({
                    fileId: fileId,
                    title: fileName,
                    path: path,
                    content: initialContent,
                    isDirty: false,
                    languageName: langObj.name,
                    languageId: langObj.id,
                    isWhiteboard: false,
                    isWebPreview: false,
                    isSettings: false,
                    isCustomExtensionTab: false,
                    isExtensionDetails: false,
                    cursorPos: 0,
                    scrollX: 0,
                    scrollY: 0
                });

            switchToTab(newIdx);

            if (root.activeEditorPane) {
                root.activeEditorPane.savedContent = content || "";
                root.activeEditorPane.isUntitled = false;
            }
            tabModel.setProperty(newIdx, "isDirty", false);
            root.dirtyVersion++;
            root.activeFileChanged(path, fileName, langObj.name, false);
            console.log("[Timing] File visible");
        } finally {
            Qt.callLater(function() {
                root.isInitialTextLoading = false;
                if (root.activeEditorPane) {
                    root.activeEditorPane.savedContent = content || "";
                    root.activeEditorPane.isUntitled = false;
                    if (root.activeEditorPane.canvasDebounceTimer) {
                        root.activeEditorPane.canvasDebounceTimer.restart();
                    }
                }
                if (newIdx >= 0 && newIdx < tabModel.count) {
                    tabModel.setProperty(newIdx, "isDirty", false);
                    if (newIdx === root.activeTabIndex) {
                        root.dirtyVersion++;
                    }
                }
                if (codeMinimap) {
                    codeMinimap.setTabAndText(path, content || initialContent);
                }
                minimapDeferredUpdateTimer.restart();
                if (typeof sessionSaveDebounceTimer !== "undefined" && sessionSaveDebounceTimer) {
                    sessionSaveDebounceTimer.restart();
                }
                console.log("[Timing] Editor fully responsive");
            });
        }
    }

    function openWhiteboardTab(filePath, initialJson) {
        var hasRealPath = Boolean(filePath && String(filePath).length > 0 && String(filePath).indexOf("whiteboard://") !== 0);
        var targetPath = hasRealPath ? String(filePath) : "whiteboard://plan";
        var normTarget = targetPath.replace(/\\/g, "/").toLowerCase();

        for (var i = 0; i < tabModel.count; i++) {
            var existing = tabModel.get(i);
            if (existing && existing.isWhiteboard) {
                var exNorm = (existing.path || "").replace(/\\/g, "/").toLowerCase();
                if ((hasRealPath && exNorm === normTarget) || (!hasRealPath && exNorm.indexOf("whiteboard://") === 0)) {
                    switchToTab(i);
                    return;
                }
            }
        }

        var tabTitle = hasRealPath ? targetPath.split("/").pop().split("\\").pop() : "Architecture Plan";
        var newIdx = tabModel.count;
        root.isInitialTextLoading = true;
        try {
            tabModel.append({
                    fileId: "whiteboard_" + Date.now() + "_" + newIdx,
                    title: tabTitle,
                    path: targetPath,
                    content: initialJson || "",
                    isDirty: false,
                    languageName: "Whiteboard Canvas",
                    languageId: "whiteboard",
                    isWhiteboard: true,
                    isWebPreview: false,
                    isSettings: false,
                    isCustomExtensionTab: false,
                    isExtensionDetails: false,
                    cursorPos: 0
                });

            switchToTab(newIdx);
            tabModel.setProperty(newIdx, "isDirty", false);
            root.dirtyVersion++;
            root.activeFileChanged(targetPath, tabTitle, "Whiteboard Canvas", false);
        } finally {
            Qt.callLater(function() {
                root.isInitialTextLoading = false;
            });
        }
    }

    function openWebPreviewTab() {
        var currentContent = codeTextArea ? (codeTextArea.text || "") : "";
        var currentExt = root.activeFileName ? root.activeFileName.split(".").pop().toLowerCase() : "";
        var isMd = (root.currentLanguageId === "markdown" || currentExt === "md");
        var activePath = root.activeFilePath || "";

        for (var i = 0; i < tabModel.count; i++) {
            var t = tabModel.get(i);
            if (t && (t.isWebPreview || t.languageId === "webpreview")) {
                t.content = currentContent;
                t.isMarkdown = isMd;
                t.sourcePath = activePath;
                switchToTab(i);
                return;
            }
        }

        var newIdx = tabModel.count;
        tabModel.append({
                fileId: "webpreview_" + Date.now(),
                title: isMd ? "Markdown Preview" : "Live HTML Preview",
                path: activePath ? activePath : "preview://live",
                sourcePath: activePath,
                content: currentContent,
                isDirty: false,
                languageName: isMd ? "Markdown Preview" : "Live HTML Preview",
                languageId: "webpreview",
                isWhiteboard: false,
                isWebPreview: true,
                isSettings: false,
                isCustomExtensionTab: false,
                isExtensionDetails: false,
                isMarkdown: isMd,
                cursorPos: 0
            });

        switchToTab(newIdx);
    }

    signal settingsPopupRequested()

    function openSettingsTab() {
        root.settingsPopupRequested();
    }

    function openCustomExtensionTab(tabData) {
        if (!tabData) return;
        var existingIdx = -1;
        for (var i = 0; i < tabModel.count; i++) {
            var cur = tabModel.get(i);
            if (cur && cur.fileId === ("custom_tab_" + tabData.id)) {
                existingIdx = i;
                break;
            }
        }
        if (existingIdx !== -1) {
            tabModel.setProperty(existingIdx, "extensionTabData", tabData);
            switchToTab(existingIdx);
            return;
        }

        var newIdx = tabModel.count;
        tabModel.append({
            title: tabData.title || "Extension View",
            fileName: tabData.title || "Extension View",
            path: "",
            fileId: "custom_tab_" + tabData.id,
            content: "",
            isDirty: false,
            languageName: "Extension View",
            languageId: "extension",
            isWhiteboard: false,
            isWebPreview: false,
            isSettings: false,
            isCustomExtensionTab: true,
            isExtensionDetails: false,
            extensionTabData: tabData,
            cursorPos: 0
        });
        switchToTab(newIdx);
    }

    function openExtensionDetailsTab(extData) {
        if (!extData) return;
        var extId = extData.id || extData.name || "ext";
        for (var i = 0; i < tabModel.count; i++) {
            var cur = tabModel.get(i);
            if (cur && cur.fileId === ("ext_details_" + extId)) {
                tabModel.setProperty(i, "extensionData", extData);
                tabModel.setProperty(i, "isDirty", false);
                switchToTab(i);
                if (typeof extensionDetailsView !== "undefined" && extensionDetailsView) {
                    extensionDetailsView.extensionData = extData;
                }
                return;
            }
        }
        var newIdx = tabModel.count;
        tabModel.append({
            title: "Extension: " + (extData.name || extId),
            fileName: extData.name || extId,
            path: "",
            fileId: "ext_details_" + extId,
            content: "",
            isDirty: false,
            languageName: "Extension",
            languageId: "extension",
            isWhiteboard: false,
            isWebPreview: false,
            isSettings: false,
            isCustomExtensionTab: false,
            isExtensionDetails: true,
            extensionData: extData,
            cursorPos: 0
        });
        switchToTab(newIdx);
        if (typeof extensionDetailsView !== "undefined" && extensionDetailsView) {
            extensionDetailsView.extensionData = extData;
        }
    }

    Connections {
        target: (typeof extensionManager !== "undefined" && extensionManager) ? extensionManager : null
        function onCustomTabsChanged() {
            var tabs = extensionManager.customTabs;
            if (!tabs) return;
            var activeIds = {};
            for (var i = 0; i < tabs.length; i++) {
                activeIds["custom_tab_" + tabs[i].id] = true;
                root.openCustomExtensionTab(tabs[i]);
            }
            // Close any custom tabs whose extension was disabled or closed
            for (var j = tabModel.count - 1; j >= 0; j--) {
                var item = tabModel.get(j);
                if (item && item.isCustomExtensionTab && !activeIds[item.fileId]) {
                    root.closeTab(j);
                }
            }
        }
    }

    // =========================================================================
    // CODE FOLDING / WARP FUNCTIONS (VS CODE STYLE - HIGH PERFORMANCE)
    // =========================================================================
    property var foldedMap: ({})
    property var _foldedMapByTab: ({})
    property int foldVersion: 0

    function isLineFolded(lineNum) {
        return foldedMap[lineNum] !== undefined;
    }

    function isFoldableLine(lineNum) {
        return (root.foldableLinesMap && root.foldableLinesMap[lineNum] !== undefined) || (foldedMap && foldedMap[lineNum] !== undefined);
    }

    function getCanonicalText() {
        var pane = root.activeEditorPane;
        if (pane && pane.isVirtualized && typeof backend !== "undefined" && backend && backend.get_backing_text) {
            var fullDoc = backend.get_backing_text(pane.tabKey);
            if (fullDoc !== undefined && fullDoc !== null && fullDoc.length > 0) return fullDoc;
        }
        var activeArea = root.codeTextArea;
        if (!activeArea) return "";
        root._resyncFoldedMapWithText(activeArea.text);
        var keys = Object.keys(root.foldedMap);
        if (keys.length === 0) {
            return activeArea.text;
        }
        var lines = activeArea.text.split("\n");
        var reconstructed = [];
        for (var i = 0; i < lines.length; i++) {
            var curLine = lines[i];
            var lineNum = i + 1;
            if (curLine.endsWith(" /* ... */") || curLine.endsWith(" ...")) {
                var cleanLine = curLine.replace(/ \/\* \.\.\. \*\/$/, "").replace(/ \.\.\.$/, "");
                reconstructed.push(cleanLine);
                var fold = root.foldedMap[lineNum];
                if (!fold) {
                    for (var fk in root.foldedMap) {
                        var cand = root.foldedMap[fk];
                        if (cand && cand.headerText && cand.headerText.trim() === cleanLine.trim()) {
                            fold = cand;
                            break;
                        }
                    }
                }
                if (fold && fold.hiddenLines) {
                    for (var h = 0; h < fold.hiddenLines.length; h++) {
                        reconstructed.push(fold.hiddenLines[h]);
                    }
                }
            } else {
                reconstructed.push(curLine);
            }
        }
        return reconstructed.join("\n");
    }

    function _resyncFoldedMapWithText(text) {
        if (!text) return;
        var keys = Object.keys(root.foldedMap || {});
        if (keys.length === 0) return;
        var lines = text.split("\n");
        var markerLines = [];
        for (var i = 0; i < lines.length; i++) {
            var ln = lines[i];
            if (ln.endsWith(" /* ... */") || ln.endsWith(" ...")) {
                markerLines.push({
                    lineNum: i + 1,
                    cleanTrim: ln.replace(/ \/\* \.\.\. \*\/$/, "").replace(/ \.\.\.$/, "").trim()
                });
            }
        }
        if (markerLines.length === 0) return;
        var entries = keys.map(function(k) { return { key: parseInt(k), obj: root.foldedMap[k] }; })
                          .filter(function(e) { return e.obj && e.obj.hiddenLines; })
                          .sort(function(a, b) { return a.key - b.key; });
        if (entries.length === 0) return;

        var usedMarkers = {};
        var synced = {};
        var changed = false;
        // 1. Exact match where key and headerText already agree
        for (var ei = 0; ei < entries.length; ei++) {
            var ent = entries[ei];
            var hdrTrim = (ent.obj.headerText || "").trim();
            for (var mi = 0; mi < markerLines.length; mi++) {
                if (usedMarkers[mi]) continue;
                if (markerLines[mi].lineNum === ent.key && (!hdrTrim || markerLines[mi].cleanTrim === hdrTrim)) {
                    usedMarkers[mi] = true;
                    ent.obj.startLine = ent.key;
                    synced[ent.key] = ent.obj;
                    ent._matched = true;
                    break;
                }
            }
        }
        // 2. Relocate any shifted entries by headerText (nearest line)
        for (var ei2 = 0; ei2 < entries.length; ei2++) {
            var ent2 = entries[ei2];
            if (ent2._matched) continue;
            var hdrTrim2 = (ent2.obj.headerText || "").trim();
            var bestMi = -1;
            var bestDist = 1e9;
            for (var mi2 = 0; mi2 < markerLines.length; mi2++) {
                if (usedMarkers[mi2]) continue;
                if (!hdrTrim2 || markerLines[mi2].cleanTrim === hdrTrim2) {
                    var dist = Math.abs(markerLines[mi2].lineNum - ent2.key);
                    if (dist < bestDist) {
                        bestDist = dist;
                        bestMi = mi2;
                    }
                }
            }
            if (bestMi !== -1) {
                usedMarkers[bestMi] = true;
                var newLn = markerLines[bestMi].lineNum;
                ent2.obj.startLine = newLn;
                synced[newLn] = ent2.obj;
                changed = true;
            }
        }
        if (changed) {
            root.foldedMap = synced;
            var tabKey = root.getActiveTabKey();
            if (root._foldedMapByTab) root._foldedMapByTab[tabKey] = synced;
            root.foldVersion++;
        }
    }

    function canonicalToVisualLine(canonLine) {
        var cLine = canonLine || 1;
        var foldedKeys = Object.keys(root.foldedMap || {});
        if (foldedKeys.length === 0) return cLine;
        var sortedVis = foldedKeys.map(function(k) { return parseInt(k); }).sort(function(a, b) { return a - b; });
        var offset = 0;
        for (var i = 0; i < sortedVis.length; i++) {
            var vLine = sortedVis[i];
            var fObj = root.foldedMap[vLine];
            var hLen = (fObj && fObj.hiddenLines) ? fObj.hiddenLines.length : 0;
            if (hLen <= 0) continue;
            var canonStart = vLine + offset;
            var canonEnd = canonStart + hLen;
            if (cLine <= canonStart) {
                break;
            }
            if (cLine <= canonEnd) {
                return -1;
            }
            offset += hLen;
        }
        return cLine - offset;
    }

    function recalculateFoldableLines() {
        var foldedKeys = Object.keys(root.foldedMap || {});
        var text = foldedKeys.length > 0 ? root.getCanonicalText() : root.getActiveEditorContent();
        if (!text) {
            root.foldableLinesMap = {};
            root.foldVersion++;
            return;
        }
        var analysis = analyzeDocumentStructure(text, 5000);
        if (foldedKeys.length === 0) {
            root.foldableLinesMap = analysis.foldableMap;
            root.foldVersion++;
            return;
        }
        // Map canonical line numbers back to currently visible line numbers
        var sortedVis = foldedKeys.map(function(k) { return parseInt(k); }).sort(function(a, b) { return a - b; });
        var foldRanges = [];
        var cumHidden = 0;
        for (var si = 0; si < sortedVis.length; si++) {
            var vLine = sortedVis[si];
            var fObj = root.foldedMap[vLine];
            var hLen = (fObj && fObj.hiddenLines) ? fObj.hiddenLines.length : 0;
            var cStart = vLine + cumHidden;
            foldRanges.push({ canonStart: cStart, hiddenLen: hLen });
            cumHidden += hLen;
        }
        var mapCanonToVis = function(cLine) {
            var off = 0;
            for (var ri = 0; ri < foldRanges.length; ri++) {
                var rg = foldRanges[ri];
                if (cLine <= rg.canonStart) return cLine - off;
                if (cLine <= rg.canonStart + rg.hiddenLen) return -1;
                off += rg.hiddenLen;
            }
            return cLine - off;
        };
        var mapped = {};
        var rawMap = analysis.foldableMap || {};
        for (var ck in rawMap) {
            var cStartLine = parseInt(ck);
            var vStartLine = mapCanonToVis(cStartLine);
            if (vStartLine < 1) continue;
            var rawEntry = rawMap[ck];
            var vEndLine = mapCanonToVis(rawEntry.endLine);
            if (vEndLine < 1) {
                vEndLine = vStartLine + 1;
            }
            if (vEndLine > vStartLine) {
                mapped[vStartLine] = { endLine: vEndLine, type: rawEntry.type };
            }
        }
        root.foldableLinesMap = mapped;
        root.foldVersion++;
    }

    function getFoldChevron(lineNum) {
        if (isLineFolded(lineNum)) return "›";
        if (isFoldableLine(lineNum)) return "⌄";
        return "";
    }

    property var pendingFoldScroll: null
    Timer {
        id: foldScrollRestoreTimer
        interval: 25
        repeat: false
        onTriggered: {
            var p = root.pendingFoldScroll;
            if (p && p.flick) {
                p.flick.contentY = Math.min(p.y, Math.max(0, p.flick.contentHeight - p.flick.height));
                p.flick.contentX = Math.min(p.x, Math.max(0, p.flick.contentWidth - p.flick.width));
            }
            root.pendingFoldScroll = null;
            root.isFoldingOperation = false;
        }
    }

    function toggleFoldAtLine(lineNum) {
        var activeArea = root.codeTextArea;
        if (lineNum < 1 || !activeArea) return;
        var text = activeArea.text;
        if (!text) return;
        var lines = text.split("\n");
        if (lineNum > lines.length) return;

        var startIdx = lineNum - 1;
        var curLine = lines[startIdx];
        var flick = root.editorFlickable;
        var savedScrollY = flick ? flick.contentY : 0;
        var savedScrollX = flick ? flick.contentX : 0;
        var lineCharOffset = 0;
        for (var lo = 0; lo < startIdx; lo++) {
            lineCharOffset += lines[lo].length + 1;
        }

        root.isFoldingOperation = true;

        if (root.isLineFolded(lineNum)) {
            // UNFOLD: Restore hidden lines
            var foldInfo = root.foldedMap[lineNum];
            var restoredCount = 0;
            if (foldInfo && foldInfo.hiddenLines) {
                restoredCount = foldInfo.hiddenLines.length;
                var cleanHeader = curLine.replace(/ \/\* \.\.\. \*\/$/, "").replace(/ \.\.\.$/, "");
                lines[startIdx] = cleanHeader;
                var before = lines.slice(0, startIdx + 1);
                var after = lines.slice(startIdx + 1);
                lines = before.concat(foldInfo.hiddenLines).concat(after);
            }
            var newMap = {};
            for (var k in root.foldedMap) {
                var kn = parseInt(k);
                if (kn === lineNum) continue;
                var uEntry = root.foldedMap[k];
                if (kn > lineNum) {
                    if (uEntry) uEntry.startLine = kn + restoredCount;
                    newMap[kn + restoredCount] = uEntry;
                } else {
                    newMap[kn] = uEntry;
                }
            }
            root.foldedMap = newMap;
            if (root._foldedMapByTab) root._foldedMapByTab[root.getActiveTabKey()] = newMap;
            activeArea.text = lines.join("\n");
        } else {
            // FOLD: Find block boundary from foldableLinesMap or compute boundary
            var foldData = root.foldableLinesMap ? root.foldableLinesMap[lineNum] : null;
            var endIdx = -1;

            if (foldData && foldData.endLine && foldData.endLine > lineNum) {
                endIdx = Math.min(foldData.endLine, lines.length);
                if (foldData.type === "brace" && endIdx > startIdx + 1 && lines[endIdx - 1].trim().startsWith("}")) {
                    // Keep closing brace line visible: collapse up to endIdx - 1
                    endIdx = endIdx - 1;
                }
            } else {
                // Fallback boundary scanner
                var tabSize = (theme && theme.tabSize) ? theme.tabSize : 4;
                var curLeadMatch = curLine.match(/^(\s*)/);
                var baseLead = curLeadMatch ? curLeadMatch[1].replace(/\t/g, " ".repeat(tabSize)).length : 0;
                endIdx = startIdx + 1;

                while (endIdx < lines.length) {
                    var nextL = lines[endIdx];
                    if (nextL.trim().length > 0) {
                        var nextLeadMatch = nextL.match(/^(\s*)/);
                        var nextLead = nextLeadMatch ? nextLeadMatch[1].replace(/\t/g, " ".repeat(tabSize)).length : 0;
                        var trimmedNext = nextL.trim();
                        if (nextLead <= baseLead && !trimmedNext.startsWith("}") && !trimmedNext.startsWith(")") && !trimmedNext.startsWith("]")) {
                            break;
                        }
                        if (nextLead <= baseLead && (trimmedNext.startsWith("}") || trimmedNext.startsWith(")") || trimmedNext.startsWith("]"))) {
                            break;
                        }
                    }
                    endIdx++;
                }
            }

            while (endIdx > startIdx + 1 && lines[endIdx - 1].trim().length === 0) {
                endIdx--;
            }

            if (endIdx > startIdx + 1) {
                // Unfold any inner folded blocks inside [lineNum + 1 .. endIdx] first so foldedMap never corrupts
                var innerKeys = [];
                for (var ik in root.foldedMap) {
                    var ikn = parseInt(ik);
                    if (ikn > lineNum && ikn <= endIdx) {
                        innerKeys.push(ikn);
                    }
                }
                innerKeys.sort(function(a, b) { return b - a; });
                for (var ii = 0; ii < innerKeys.length; ii++) {
                    var innerLine = innerKeys[ii];
                    var innerFold = root.foldedMap[innerLine];
                    if (innerFold && innerFold.hiddenLines) {
                        var innerIdx = innerLine - 1;
                        lines[innerIdx] = lines[innerIdx].replace(/ \/\* \.\.\. \*\/$/, "").replace(/ \.\.\.$/, "");
                        var beforeIn = lines.slice(0, innerIdx + 1);
                        var afterIn = lines.slice(innerIdx + 1);
                        lines = beforeIn.concat(innerFold.hiddenLines).concat(afterIn);
                        endIdx += innerFold.hiddenLines.length;
                    }
                    delete root.foldedMap[innerLine];
                }

                var hidden = lines.slice(startIdx + 1, endIdx);
                var foldObj = {
                    startLine: lineNum,
                    endLine: endIdx,
                    lineCount: endIdx - lineNum,
                    headerText: curLine,
                    hiddenLines: hidden
                };
                var hiddenCount = hidden.length;
                var newFoldMap = {};
                for (var fKey in root.foldedMap) {
                    var fkn = parseInt(fKey);
                    var fEntry = root.foldedMap[fKey];
                    if (fkn > lineNum) {
                        if (fEntry) fEntry.startLine = fkn - hiddenCount;
                        newFoldMap[fkn - hiddenCount] = fEntry;
                    } else {
                        newFoldMap[fkn] = fEntry;
                    }
                }
                newFoldMap[lineNum] = foldObj;
                root.foldedMap = newFoldMap;
                if (root._foldedMapByTab) root._foldedMapByTab[root.getActiveTabKey()] = newFoldMap;

                lines[startIdx] = curLine + " /* ... */";
                lines.splice(startIdx + 1, hidden.length);
                activeArea.text = lines.join("\n");
            }
        }

        activeArea.cursorPosition = Math.min(lineCharOffset, activeArea.length);
        if (flick) {
            var maxScrollY = Math.max(0, flick.contentHeight - flick.height);
            var maxScrollX = Math.max(0, flick.contentWidth - flick.width);
            flick.contentY = Math.min(savedScrollY, maxScrollY);
            flick.contentX = Math.min(savedScrollX, maxScrollX);
            root.pendingFoldScroll = { flick: flick, x: savedScrollX, y: savedScrollY };
            Qt.callLater(function() {
                if (flick) {
                    flick.contentY = Math.min(savedScrollY, Math.max(0, flick.contentHeight - flick.height));
                    flick.contentX = Math.min(savedScrollX, Math.max(0, flick.contentWidth - flick.width));
                }
            });
            foldScrollRestoreTimer.restart();
        } else {
            root.isFoldingOperation = false;
        }
        if (root.activeEditorPane && !root.activeEditorPane.isVirtualized) {
            root.activeEditorPane.paneTotalLineCount = lines.length;
        }
        root.recalculateFoldableLines();
    }

    function switchToTab(index) {
        if (index < 0 || index >= tabModel.count) {
            return;
        }

        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) functionHoverTooltip.hide();

        if (root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count && root.activeTabIndex !== index) {
            var prevTab = tabModel.get(root.activeTabIndex);
            if (prevTab) {
                var prevFoldKey = prevTab.path || prevTab.fileId || ("tab_" + root.activeTabIndex);
                root._foldedMapByTab[prevFoldKey] = root.foldedMap || ({});
            }
            if (prevTab && prevTab.isWhiteboard && whiteboardCanvasTabLoader.item && whiteboardCanvasTabLoader.item.serializeDrwx) {
                tabModel.setProperty(root.activeTabIndex, "content", whiteboardCanvasTabLoader.item.serializeDrwx());
            }
        }

        if (typeof autocompleteTimer !== "undefined" && autocompleteTimer) autocompleteTimer.stop();
        if (typeof textChangeDebounceTimer !== "undefined" && textChangeDebounceTimer) textChangeDebounceTimer.stop();
        if (typeof diagnosticsTimer !== "undefined" && diagnosticsTimer) diagnosticsTimer.stop();
        if (typeof suggestionModel !== "undefined" && suggestionModel) suggestionModel.clear();

        root.activeTabIndex = index;
        if (tabEditorStack) {
            tabEditorStack.currentIndex = index;
        }

        var newTab = tabModel.get(index);
        if (!newTab) return;

        var newFoldKey = newTab.path || newTab.fileId || ("tab_" + index);
        root.foldedMap = root._foldedMapByTab[newFoldKey] || ({});
        root.foldVersion++;

        if (newTab.isWhiteboard && whiteboardCanvasTabLoader.status === Loader.Ready && whiteboardCanvasTabLoader.item) {
            if (whiteboardCanvasTabLoader.item._loadedTabKey !== newFoldKey) {
                root.isRestoringTab = true;
                try {
                    whiteboardCanvasTabLoader.item._loadedTabKey = newFoldKey;
                    whiteboardCanvasTabLoader.item.currentFilePath = newTab.path || "";
                    if (newTab.content && String(newTab.content).trim().length > 0 && whiteboardCanvasTabLoader.item.loadDrwxJson) {
                        whiteboardCanvasTabLoader.item.loadDrwxJson(newTab.content, false);
                    } else if (whiteboardCanvasTabLoader.item.resetBlank) {
                        whiteboardCanvasTabLoader.item.resetBlank();
                    }
                } finally {
                    root.isRestoringTab = false;
                }
            }
        }

        if (newTab.isExtensionDetails && typeof extensionDetailsView !== "undefined" && extensionDetailsView) {
            extensionDetailsView.extensionData = newTab.extensionData;
        }

        root.currentLanguage = newTab.languageName || "Plain Text";
        root.currentLanguageId = newTab.languageId || "text";

        if (!newTab.isWhiteboard && typeof backend !== "undefined" && backend && backend.set_active_file) {
            backend.set_active_file(newTab.path || newTab.title || "", newTab.languageId || "text");
        }

        if (!newTab.isWhiteboard && !newTab.isWebPreview && !newTab.isSettings && newTab.languageId !== "settings" && !newTab.isExtensionDetails && !newTab.isCustomExtensionTab && newTab.languageId !== "extension") {
            if (root.codeTextArea) {
                if (typeof backend !== "undefined" && backend && backend.register_text_area) {
                    backend.register_text_area(root.codeTextArea, newTab.path || "", newTab.languageId || "text");
                }
                if (!(typeof explorerPanel !== "undefined" && explorerPanel && (explorerPanel.editingFilePath !== "" || (explorerPanel.fileListView && explorerPanel.fileListView.activeFocus)))) {
                    root.codeTextArea.forceActiveFocus();
                }
                root.updateCursorPosition();
                root.ensureCursorVisible();
            }
            if (root.indentGuidesCanvas) {
                root.indentGuidesCanvas.requestPaint();
            }
            if (codeMinimap) {
                var tabKey = newTab.path || newTab.fileId || ("tab_" + index);
                var text = root.getEffectiveTabText(newTab);
                codeMinimap.setTabAndText(tabKey, text);
            }
        }

        root.dirtyVersion++;
        root.activeFileChanged(newTab.path || "", newTab.title || "", root.currentLanguage, newTab.isDirty || false);
        if (!newTab.isWhiteboard) {
            diagnosticsTimer.restart();
        }
    }

    function syncSecondaryEditor() {
        if (!root.secondaryTab) return;
        if (root.secondaryTab.isWhiteboard && secWhiteboardCanvasLoader.item) {
            secWhiteboardCanvasLoader.item.currentFilePath = root.secondaryTab.path || "";
            if (root.secondaryTab.content && String(root.secondaryTab.content).trim().length > 0 && secWhiteboardCanvasLoader.item.loadDrwxJson) {
                secWhiteboardCanvasLoader.item.loadDrwxJson(root.secondaryTab.content, false);
            } else if (secWhiteboardCanvasLoader.item.resetBlank) {
                secWhiteboardCanvasLoader.item.resetBlank();
            }
            return;
        }
        if (typeof secCodeTextArea !== "undefined" && secCodeTextArea) {
            root.isSyncingSecondary = true;
            try {
                var targetContent = root.secondaryTab.content || "";
                if (secCodeTextArea.text !== targetContent) {
                    secCodeTextArea.text = targetContent;
                }
                if (typeof backend !== "undefined" && backend) {
                    if (backend.register_secondary_text_area) {
                        backend.register_secondary_text_area(secCodeTextArea);
                    }
                    if (backend.set_secondary_file) {
                        backend.set_secondary_file(root.secondaryTab.path || root.secondaryTab.title || "main.py");
                    }
                }
            } finally {
                root.isSyncingSecondary = false;
            }
        }
    }

    function toggleSplitEditor() {
        if (root.isSplitEditor) {
            root.isSplitEditor = false;
            root.secondaryTabFileIds = [];
        } else {
            var splitIds = [];
            var preferredSec = -1;
            if (tabModel.count > 1) {
                preferredSec = (root.activeTabIndex === 0 ? 1 : 0);
                for (var i = 0; i < tabModel.count; i++) {
                    if (i !== root.activeTabIndex) {
                        var t = tabModel.get(i);
                        if (t && t.fileId) splitIds.push(t.fileId);
                    }
                }
            } else if (tabModel.count === 1) {
                preferredSec = 0;
                var onlyTab = tabModel.get(0);
                if (onlyTab && onlyTab.fileId) splitIds.push(onlyTab.fileId);
            }
            root.secondaryTabIndex = preferredSec;
            root.secondaryTabFileIds = splitIds;
            root.isSplitEditor = true;
            syncSecondaryEditor();
        }
    }

    function closeActiveTab() {
        if (root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count) {
            root.closeTab(root.activeTabIndex);
        }
    }

    function closeTab(index, force) {
        if (index < 0 || index >= tabModel.count) return;
        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) functionHoverTooltip.hide();

        var tab = tabModel.get(index);
        if (tab && tab.isDirty && force !== true) {
            if (typeof backend !== "undefined" && backend && backend.confirm_save_changes) {
                var res = backend.confirm_save_changes(tab.title || "Untitled");
                if (res === "save") {
                    root.switchToTab(index);
                    var refreshed = tabModel.get(index);
                    var hasRealPath = Boolean(refreshed && refreshed.path && refreshed.path.indexOf("whiteboard://") !== 0);
                    if (hasRealPath) {
                        root.saveCurrentFile();
                        root.closeTab(index, true);
                    } else {
                        root.pendingCloseAfterSaveAs = true;
                        if (refreshed && refreshed.isWhiteboard) {
                            root.openWhiteboardSaveDialog();
                        } else {
                            root.saveAsRequested();
                        }
                    }
                    return;
                } else if (res === "discard") {
                    root.closeTab(index, true);
                    return;
                } else {
                    return;
                }
            }
            root.pendingCloseTabIndex = index;
            unsavedChangesDialog.open();
            return;
        }

        var wasActive = (index === root.activeTabIndex);
        var wasSecondary = (index === root.secondaryTabIndex);
        var closedPath = tab ? (tab.path || "") : "";
        var closedKey = tab ? (tab.path || tab.fileId || ("tab_" + index)) : "";
        var closedFileId = tab ? (tab.fileId || "") : "";

        root.isRestoringTab = true;
        try {
            tabModel.remove(index);

            if (closedFileId && root.secondaryTabFileIds && root.secondaryTabFileIds.length > 0) {
                var filteredSplit = [];
                for (var s = 0; s < root.secondaryTabFileIds.length; s++) {
                    if (root.secondaryTabFileIds[s] !== closedFileId) {
                        filteredSplit.push(root.secondaryTabFileIds[s]);
                    }
                }
                root.secondaryTabFileIds = filteredSplit;
            }

            if (tabModel.count === 0) {
                root.isSplitEditor = false;
                root.secondaryTabFileIds = [];
                root.activeTabIndex = -1;
                root.secondaryTabIndex = -1;
                if (codeTextArea) {
                    codeTextArea.text = "";
                }
                if (root.activeEditorPane) {
                    root.activeEditorPane.paneTotalLineCount = 0;
                }
                if (codeMinimap) {
                    codeMinimap.documentText = "";
                }
                root.currentLanguage = "Plain Text";
                root.currentLanguageId = "text";
                if (typeof backend !== "undefined" && backend && backend.set_active_file) {
                    backend.set_active_file("", "text");
                }
                if (typeof indentGuidesCanvas !== "undefined" && indentGuidesCanvas) {
                    indentGuidesCanvas.requestPaint();
                }
                return;
            }

            // Adjust activeTabIndex for primary pane
            if (wasActive) {
                var newActive = Math.min(index, tabModel.count - 1);
                // In split mode, prefer picking an active tab that doesn't collapse to secondaryTabIndex if another tab is available
                if (root.isSplitEditor && tabModel.count > 1) {
                    var secAfter = wasSecondary ? Math.min(index, tabModel.count - 1) : (root.secondaryTabIndex > index ? root.secondaryTabIndex - 1 : root.secondaryTabIndex);
                    if (newActive === secAfter) {
                        for (var c1 = 0; c1 < tabModel.count; c1++) {
                            if (c1 !== secAfter) {
                                newActive = c1;
                                break;
                            }
                        }
                    }
                }
                switchToTab(newActive);
            } else if (root.activeTabIndex > index) {
                root.activeTabIndex--;
            }

            // Adjust secondaryTabIndex for secondary split pane
            if (root.isSplitEditor) {
                if (!root.secondaryTabFileIds || root.secondaryTabFileIds.length === 0) {
                    root.isSplitEditor = false;
                    root.secondaryTabIndex = -1;
                } else if (wasSecondary) {
                    var newSec = root._findTabIndexByFileId(root.secondaryTabFileIds[0]);
                    root.secondaryTabIndex = newSec;
                    if (newSec >= 0) {
                        syncSecondaryEditor();
                    } else {
                        root.isSplitEditor = false;
                    }
                } else if (root.secondaryTabIndex > index) {
                    root.secondaryTabIndex--;
                }
            }
        } finally {
            root.isRestoringTab = false;
            if (typeof sessionSaveDebounceTimer !== "undefined" && sessionSaveDebounceTimer) {
                sessionSaveDebounceTimer.restart();
            }
            if (closedKey) {
                var stillOpen = false;
                for (var rem = 0; rem < tabModel.count; rem++) {
                    var remTab = tabModel.get(rem);
                    var remKey = remTab ? (remTab.path || remTab.fileId || "") : "";
                    if (remKey === closedKey) {
                        stillOpen = true;
                        break;
                    }
                }
                if (!stillOpen) {
                    if (tab && tab.isWhiteboard && whiteboardCanvasTabLoader.item && whiteboardCanvasTabLoader.item.resetBlank) {
                        whiteboardCanvasTabLoader.item.resetBlank();
                    }
                    if (typeof backend !== "undefined" && backend && backend.cleanup_closed_tab) {
                        backend.cleanup_closed_tab(closedKey);
                    }
                    if (typeof codeMinimap !== "undefined" && codeMinimap && codeMinimap.evictTab) {
                        codeMinimap.evictTab(closedKey);
                    }
                }
            }
        }
    }

    function closeOtherTabs(targetIndex) {
        if (targetIndex < 0 || targetIndex >= tabModel.count) return;
        for (var i = tabModel.count - 1; i > targetIndex; i--) {
            closeTab(i);
        }
        for (var j = targetIndex - 1; j >= 0; j--) {
            closeTab(j);
        }
    }

    function closeTabsToTheRight(targetIndex) {
        if (targetIndex < 0 || targetIndex >= tabModel.count) return;
        for (var i = tabModel.count - 1; i > targetIndex; i--) {
            closeTab(i);
        }
    }

    function closeAllTabs() {
        for (var i = tabModel.count - 1; i >= 0; i--) {
            closeTab(i);
        }
    }

    function closeSavedTabs() {
        for (var i = tabModel.count - 1; i >= 0; i--) {
            var t = tabModel.get(i);
            if (t && !t.isDirty) {
                closeTab(i);
            }
        }
    }

    function copyTabPath(index) {
        if (index < 0 || index >= tabModel.count) return;
        var t = tabModel.get(index);
        if (t && t.path && typeof backend !== "undefined" && backend && backend.copy_path_to_clipboard) {
            backend.copy_path_to_clipboard(t.path);
        }
    }

    function revealTabInExplorer(index) {
        if (index < 0 || index >= tabModel.count) return;
        var t = tabModel.get(index);
        if (t && t.path && typeof backend !== "undefined" && backend && backend.reveal_in_explorer) {
            backend.reveal_in_explorer(t.path);
        }
    }

    function isTabDirty(index) {
        return (index >= 0 && index < tabModel.count && tabModel.get(index)) ? (tabModel.get(index).isDirty === true) : false;
    }

    function setTabDirty(index, dirty) {
        if (index >= 0 && index < tabModel.count) {
            tabModel.setProperty(index, "isDirty", dirty);
            root.dirtyVersion++;
        }
    }

    function getTabPath(index) {
        return (index >= 0 && index < tabModel.count && tabModel.get(index)) ? (tabModel.get(index).path || "") : "";
    }

    function closeTabByPath(targetPath) {
        if (!targetPath) return;
        var normTarget = targetPath.replace(/\\/g, "/");
        for (var i = 0; i < tabModel.count; i++) {
            var t = tabModel.get(i);
            if (t && t.path && t.path.replace(/\\/g, "/") === normTarget) {
                closeTab(i);
                return;
            }
        }
    }

    function renameTabByPath(oldPath, newPath) {
        if (!oldPath || !newPath) return;
        var normOld = oldPath.replace(/\\/g, "/");
        var normNew = newPath.replace(/\\/g, "/");
        for (var i = 0; i < tabModel.count; i++) {
            var t = tabModel.get(i);
            if (t && t.path && t.path.replace(/\\/g, "/") === normOld) {
                var newFileName = normNew.split("/").pop();
                var langObj = LanguageRegistry.detectLanguage(newFileName);
                tabModel.setProperty(i, "path", normNew);
                tabModel.setProperty(i, "title", newFileName);
                tabModel.setProperty(i, "languageName", langObj.name);
                tabModel.setProperty(i, "languageId", langObj.id);
                if (i === root.activeTabIndex) {
                    root.currentLanguage = langObj.name;
                    root.currentLanguageId = langObj.id;
                    if (typeof backend !== "undefined" && backend) {
                        if (backend.set_active_file) {
                            backend.set_active_file(normNew, langObj.id);
                        }
                        if (backend.register_text_area && root.codeTextArea) {
                            backend.register_text_area(root.codeTextArea, normNew, langObj.id);
                        }
                    }
                    root.activeFileChanged(normNew, newFileName, langObj.name, t.isDirty || false);
                }
                return;
            }
        }
    }

    function openWhiteboardSaveDialog() {
        if (whiteboardCanvasTabLoader.item && whiteboardCanvasTabLoader.item.openSaveDialog) {
            whiteboardCanvasTabLoader.item.openSaveDialog();
        }
    }

    function saveFile() {
        return saveCurrentFile();
    }

    function saveCurrentFile() {
        if (root.isSplitEditor && typeof secCodeTextArea !== "undefined" && secCodeTextArea && secCodeTextArea.activeFocus && root.secondaryTab && root.secondaryTabIndex >= 0) {
            var secTab = root.secondaryTab;
            if (!secTab.isWhiteboard) {
                if (!secTab.path) return false;
                if (typeof backend !== "undefined" && backend) {
                    var secText = secCodeTextArea.text;
                    backend.save_file(secTab.path, secText);
                    if (backend.mark_backing_document_saved) {
                        backend.mark_backing_document_saved(secTab.path);
                    }
                    if (backend.mark_document_saved) {
                        backend.mark_document_saved(secCodeTextArea);
                    }
                    tabModel.setProperty(root.secondaryTabIndex, "content", secText);
                    tabModel.setProperty(root.secondaryTabIndex, "isDirty", false);
                    root.dirtyVersion++;
                    if (root.secondaryTabIndex === root.activeTabIndex) {
                        root.activeFileChanged(root.activeFilePath, root.activeFileName, root.currentLanguage, false);
                    }
                    return true;
                }
                return false;
            }
        }

        if (!root.currentTab) return false;

        if (root.currentTab.isWhiteboard) {
            if (root.currentTab.path && root.currentTab.path.indexOf("whiteboard://") !== 0) {
                if (typeof backend !== "undefined" && backend && backend.save_file && whiteboardCanvasTabLoader.item) {
                    var drwxPayload = whiteboardCanvasTabLoader.item.serializeDrwx();
                    backend.save_file(root.currentTab.path, drwxPayload);
                    tabModel.setProperty(root.activeTabIndex, "content", drwxPayload);
                    tabModel.setProperty(root.activeTabIndex, "isDirty", false);
                    root.dirtyVersion++;
                    root.activeFileChanged(root.activeFilePath, root.activeFileName, "Whiteboard", false);
                    return true;
                }
            } else {
                openWhiteboardSaveDialog();
                return true;
            }
        }

        if (!root.currentTab.path) {
            return false;
        }

        if (typeof backend !== "undefined" && backend) {
            var pane = root.activeEditorPane;
            if (pane && pane.flushBackingSlice) {
                pane.flushBackingSlice();
            }
            var tabKey = (pane && pane.tabKey) ? pane.tabKey : (root.currentTab.path || root.currentTab.fileId || "");
            var canonical = (pane && pane.isVirtualized && backend.get_backing_text) ? backend.get_backing_text(tabKey) : root.getCanonicalText();
            backend.save_file(root.currentTab.path, canonical);
            if (backend.mark_backing_document_saved) {
                backend.mark_backing_document_saved(tabKey);
            }
            if (backend.mark_document_saved && codeTextArea) {
                backend.mark_document_saved(codeTextArea);
            }
            if (root.activeEditorPane) {
                root.activeEditorPane.savedContent = canonical;
                root.activeEditorPane.isUntitled = false;
            }
            tabModel.setProperty(root.activeTabIndex, "isDirty", false);
            root.dirtyVersion++;
            root.activeFileChanged(root.activeFilePath, root.activeFileName, root.currentLanguage, false);
            return true;
        }
        return false;
    }

    function saveAsCurrentFile(newPath) {
        if (!newPath) return;

        var cleanPath = newPath;
        if (cleanPath.startsWith("file:///")) {
            cleanPath = cleanPath.replace("file:///", "");
        }

        var fileName = cleanPath.split("/").pop().split("\\").pop();
        var langObj = LanguageRegistry.detectLanguage(fileName);
        var pane = root.activeEditorPane;
        if (pane && pane.flushBackingSlice) {
            pane.flushBackingSlice();
        }
        var tabKey = (pane && pane.tabKey) ? pane.tabKey : (root.currentTab ? (root.currentTab.path || root.currentTab.fileId || "") : "");
        var canonical = (pane && pane.isVirtualized && backend.get_backing_text) ? backend.get_backing_text(tabKey) : root.getCanonicalText();

        if (root.currentTab) {
            root.currentTab.path = cleanPath;
            root.currentTab.title = fileName;
            root.currentTab.languageName = langObj.name;
            root.currentTab.languageId = langObj.id;
            if (typeof backend !== "undefined" && backend) {
                if (backend.init_backing_document) {
                    backend.init_backing_document(cleanPath, canonical);
                }
                if (backend.mark_backing_document_saved) {
                    backend.mark_backing_document_saved(cleanPath);
                }
                if (backend.mark_document_saved && codeTextArea) {
                    backend.mark_document_saved(codeTextArea);
                }
            }
            if (root.activeEditorPane) {
                root.activeEditorPane.savedContent = canonical;
                root.activeEditorPane.isUntitled = false;
            }
            tabModel.setProperty(root.activeTabIndex, "isDirty", false);
            root.dirtyVersion++;
            root.currentLanguage = langObj.name;
            root.currentLanguageId = langObj.id;
        }
        if (root.activeEditorPane) {
            root.activeEditorPane.savedContent = canonical;
            root.activeEditorPane.isUntitled = false;
        }

        if (typeof backend !== "undefined" && backend) {
            backend.save_file(cleanPath, canonical);
            if (backend.set_active_file) {
                backend.set_active_file(cleanPath, langObj.id);
            }
            if (backend.register_text_area && root.codeTextArea) {
                backend.register_text_area(root.codeTextArea, cleanPath, langObj.id);
            }
            root.activeFileChanged(cleanPath, fileName, root.currentLanguage, false);
        }

        if (root.pendingCloseAfterSaveAs) {
            root.pendingCloseAfterSaveAs = false;
            root.closeTab(root.activeTabIndex, true);
        }
    }

    function undo() {
        if (root.currentTab && root.currentTab.isWhiteboard && whiteboardCanvasTabLoader.item && whiteboardCanvasTabLoader.item.undo) {
            whiteboardCanvasTabLoader.item.undo();
            return;
        }
        if (root.activeEditorPane && root.activeEditorPane.codeTextArea) {
            var ta = root.activeEditorPane.codeTextArea;
            if (ta.canUndo) {
                ta.undo();
                root.updateCursorPosition();
                root.ensureCursorVisible();
                if (root.activeEditorPane.updatePaneScopes) {
                    root.activeEditorPane.updatePaneScopes();
                }
            }
        }
    }

    function redo() {
        if (root.activeEditorPane && root.activeEditorPane.codeTextArea) {
            var ta = root.activeEditorPane.codeTextArea;
            if (ta.canRedo) {
                ta.redo();
                root.updateCursorPosition();
                root.ensureCursorVisible();
                if (root.activeEditorPane.updatePaneScopes) {
                    root.activeEditorPane.updatePaneScopes();
                }
            }
        }
    }

    function insertSnippet(code) {
        if (!codeTextArea) return;
        var cleanCode = code || "";
        var start = codeTextArea.selectionStart;
        var end = codeTextArea.selectionEnd;
        if (start !== end) {
            var minPos = Math.min(start, end);
            var maxPos = Math.max(start, end);
            codeTextArea.remove(minPos, maxPos);
            codeTextArea.insert(minPos, cleanCode);
            codeTextArea.cursorPosition = minPos + cleanCode.length;
        } else {
            var cur = codeTextArea.cursorPosition;
            codeTextArea.insert(cur, cleanCode);
            codeTextArea.cursorPosition = cur + cleanCode.length;
        }
        codeTextArea.forceActiveFocus();
        root.updateCursorPosition();
        root.ensureCursorVisible();
        if (root.activeEditorPane && root.activeEditorPane.updatePaneScopes) {
            root.activeEditorPane.updatePaneScopes();
        }
    }

    function insertCode(code) {
        insertSnippet(code);
    }

    function replaceSelection(startPos, endPos, newCode, originalText) {
        var aiDbg = (typeof aiBackend !== "undefined" && aiBackend && aiBackend.aiDebugEnabled === true);
        if (!codeTextArea) {
            if (aiDbg) console.log("[AIReplacement] Replacement applied: false");
            return false;
        }
        var docText = codeTextArea.text;
        var textLen = docText.length;
        if (startPos === undefined || startPos < 0 || endPos === undefined || endPos < startPos) {
            if (aiDbg) console.log("[AIReplacement] Replacement applied: false");
            return false;
        }
        var s = Math.min(startPos, textLen);
        var e = Math.min(endPos, textLen);

        // Safety check: verify original selected boundaries and text have not changed
        if (originalText && originalText.length > 0) {
            var currentRangeText = codeTextArea.getText(s, e);
            if (currentRangeText !== originalText) {
                if (aiDbg) {
                    console.warn("[EditorArea] Selection text or boundaries changed during AI processing, skipping replace to avoid altering wrong code.");
                    console.log("[AIReplacement] Replacement applied: false");
                }
                return false;
            }

            // Severe scope hazard check: Prevent replacing large selection with a tiny partial snippet
            var origLines = originalText.trim().split(/\r?\n/).filter(function(l) { return l.trim().length > 0; });
            var newLines = (newCode || "").trim().split(/\r?\n/).filter(function(l) { return l.trim().length > 0; });
            if (origLines.length >= 8 && newLines.length <= 3) {
                console.warn("[EditorArea] Aborting replacement: replacement has only " + newLines.length + " lines for a " + origLines.length + "-line selection.");
                if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                    mainWindow.showNotification("AI returned a partial snippet instead of the complete selected scope. Replacement was safely blocked.", "warning", "AI Replacement");
                }
                if (aiDbg) console.log("[AIReplacement] Replacement applied: false");
                return false;
            }
        }

        // Stage 5 diagnostic: Replacement text immediately before it is sent to the editor
        var repText = newCode || "";
        if (aiDbg) {
            var repFirst10 = repText.length > 10 ? repText.substring(0, 10) : repText;
            var repLast10 = repText.length > 10 ? repText.substring(repText.length - 10) : repText;
            console.log("[AI_DIAGNOSTIC_STAGE_5] === REPLACEMENT TEXT IMMEDIATELY BEFORE EDITOR INSERTION ===");
            console.log("[AI_DIAGNOSTIC_STAGE_5] Target Range: [" + s + ", " + e + "], Length: " + repText.length);
            console.log("[AI_DIAGNOSTIC_STAGE_5] First 10 chars: " + JSON.stringify(repFirst10));
            console.log("[AI_DIAGNOSTIC_STAGE_5] Last 10 chars: " + JSON.stringify(repLast10));
            console.log("[AI_DIAGNOSTIC_STAGE_5] Full replacement text (with whitespace visible): " + JSON.stringify(repText));
        }

        // Replace ONLY the saved selection range using native remove & insert to preserve undo/redo history
        codeTextArea.remove(s, e);
        codeTextArea.insert(s, repText);

        // Stage 6 diagnostic: Actual document text immediately after replacement
        if (aiDbg) {
            var postDocText = codeTextArea.text || "";
            var insLen = repText.length;
            var insertedSlice = postDocText.substring(s, s + insLen);
            var docFirst10 = insertedSlice.length > 10 ? insertedSlice.substring(0, 10) : insertedSlice;
            var docLast10 = insertedSlice.length > 10 ? insertedSlice.substring(insertedSlice.length - 10) : insertedSlice;
            console.log("[AI_DIAGNOSTIC_STAGE_6] === ACTUAL DOCUMENT TEXT IMMEDIATELY AFTER REPLACEMENT ===");
            console.log("[AI_DIAGNOSTIC_STAGE_6] Post-doc Length: " + postDocText.length + ", Inserted Range: [" + s + ", " + (s + insLen) + "], Inserted Length: " + insLen);
            console.log("[AI_DIAGNOSTIC_STAGE_6] First 10 chars of inserted text: " + JSON.stringify(docFirst10));
            console.log("[AI_DIAGNOSTIC_STAGE_6] Last 10 chars of inserted text: " + JSON.stringify(docLast10));
            console.log("[AI_DIAGNOSTIC_STAGE_6] Full inserted text in document (with whitespace visible): " + JSON.stringify(insertedSlice));
        }

        codeTextArea.select(s, s + repText.length);
        codeTextArea.cursorPosition = s + repText.length;
        codeTextArea.forceActiveFocus();
        root.clearPendingAiReplacement();
        root.updateCursorPosition();
        root.ensureCursorVisible();
        if (aiDbg) console.log("[AIReplacement] Replacement applied: true");
        return true;
    }

    function showFind(showReplace) {
        if (typeof functionHoverTooltip !== "undefined" && functionHoverTooltip) functionHoverTooltip.hide();
        findReplaceBar.isReplaceMode = showReplace;
        // Strictly search ONLY the actual editor document (codeTextArea)
        if (root.codeTextArea && root.codeTextArea.selectedText && root.codeTextArea.selectedText.indexOf("\n") === -1) {
            findReplaceBar.setFindText(root.codeTextArea.selectedText);
        }
        findReplaceBar.visible = true;
        findReplaceBar.focusInput();
        updateFindMatches(findReplaceBar.findText, findReplaceBar.matchCase);
    }

    property var globalFindMatches: []

    function updateFindMatches(pattern, matchCase) {
        var pane = root.activeEditorPane;
        if (!pattern || !codeTextArea) {
            findReplaceBar.totalMatches = 0;
            findReplaceBar.currentMatchIndex = 0;
            root.globalFindMatches = [];
            return [];
        }

        if (pane && pane.isVirtualized && typeof backend !== "undefined" && backend && backend.search_backing_document) {
            var matches = backend.search_backing_document(pane.tabKey, pattern, matchCase, false);
            root.globalFindMatches = matches || [];
            findReplaceBar.totalMatches = root.globalFindMatches.length;
            return root.globalFindMatches;
        }

        var text = codeTextArea.text;
        var searchPattern = matchCase ? pattern : pattern.toLowerCase();
        var searchText = matchCase ? text : text.toLowerCase();
        var localMatches = [];
        var pos = 0;
        while ((pos = searchText.indexOf(searchPattern, pos)) !== -1) {
            localMatches.push(pos);
            pos += searchPattern.length;
        }
        findReplaceBar.totalMatches = localMatches.length;
        return localMatches;
    }

    function findNext(pattern, matchCase) {
        if (!pattern || !codeTextArea) return;
        var pane = root.activeEditorPane;

        if (pane && pane.isVirtualized && typeof backend !== "undefined" && backend && backend.search_backing_document) {
            var gMatches = updateFindMatches(pattern, matchCase);
            console.log("[FindNext Debug] query:", pattern, "matchCase:", matchCase, "count:", gMatches ? gMatches.length : 0);
            if (!gMatches || gMatches.length === 0) return;

            var curLine = root.cursorLine;
            var curCol = root.cursorColumn;
            var nextMatch = null;
            var matchIdx = 0;

            for (var i = 0; i < gMatches.length; i++) {
                var m = gMatches[i];
                if (m.startLine > curLine || (m.startLine === curLine && m.startCol > curCol)) {
                    nextMatch = m;
                    matchIdx = i;
                    break;
                }
            }
            if (!nextMatch) {
                nextMatch = gMatches[0];
                matchIdx = 0;
            }

            console.log("[FindNext Match]", "matchIdx:", matchIdx, "startLine:", nextMatch.startLine, "startCol:", nextMatch.startCol);
            findReplaceBar.currentMatchIndex = matchIdx;
            root.jumpToLine(nextMatch.startLine, nextMatch.startCol);
            var localPos = codeTextArea.cursorPosition;
            codeTextArea.select(localPos, localPos + pattern.length);
            root.updateCursorPosition();
            root.ensureCursorVisible();
            return;
        }

        var text = codeTextArea.text;
        var startPos = codeTextArea.selectionEnd || codeTextArea.cursorPosition;
        var matches = updateFindMatches(pattern, matchCase);
        if (matches.length === 0) return;

        var nextIdx = -1;
        var matchIndex = 0;
        for (var i = 0; i < matches.length; i++) {
            if (matches[i] >= startPos) {
                nextIdx = matches[i];
                matchIndex = i;
                break;
            }
        }
        if (nextIdx === -1) {
            nextIdx = matches[0];
            matchIndex = 0;
        }

        findReplaceBar.currentMatchIndex = matchIndex;
        codeTextArea.select(nextIdx, nextIdx + pattern.length);
        root.updateCursorPosition();
        root.ensureCursorVisible();
    }

    function findPrev(pattern, matchCase) {
        if (!pattern || !codeTextArea) return;
        var pane = root.activeEditorPane;

        if (pane && pane.isVirtualized && typeof backend !== "undefined" && backend && backend.search_backing_document) {
            var gMatches = updateFindMatches(pattern, matchCase);
            if (!gMatches || gMatches.length === 0) return;

            var curLine = root.cursorLine;
            var curCol = root.cursorColumn;
            var prevMatch = null;
            var matchIdx = 0;

            for (var i = gMatches.length - 1; i >= 0; i--) {
                var m = gMatches[i];
                if (m.startLine < curLine || (m.startLine === curLine && m.startCol < curCol)) {
                    prevMatch = m;
                    matchIdx = i;
                    break;
                }
            }
            if (!prevMatch) {
                prevMatch = gMatches[gMatches.length - 1];
                matchIdx = gMatches.length - 1;
            }

            findReplaceBar.currentMatchIndex = matchIdx;
            root.jumpToLine(prevMatch.startLine, prevMatch.startCol);
            var localPos = codeTextArea.cursorPosition;
            codeTextArea.select(localPos, localPos + pattern.length);
            root.updateCursorPosition();
            root.ensureCursorVisible();
            return;
        }

        var text = codeTextArea.text;
        var startPos = codeTextArea.selectionStart !== undefined ? codeTextArea.selectionStart : codeTextArea.cursorPosition;
        var matches = updateFindMatches(pattern, matchCase);
        if (matches.length === 0) return;

        var prevIdx = -1;
        var matchIndex = 0;
        for (var i = matches.length - 1; i >= 0; i--) {
            if (matches[i] < startPos) {
                prevIdx = matches[i];
                matchIndex = i;
                break;
            }
        }
        if (prevIdx === -1) {
            prevIdx = matches[matches.length - 1];
            matchIndex = matches.length - 1;
        }

        findReplaceBar.currentMatchIndex = matchIndex;
        codeTextArea.select(prevIdx, prevIdx + pattern.length);
        root.updateCursorPosition();
        root.ensureCursorVisible();
    }

    function replaceNext(pattern, replacement, matchCase) {
        if (!pattern || !codeTextArea) return;
        if (codeTextArea.selectedText && (matchCase ? codeTextArea.selectedText === pattern : codeTextArea.selectedText.toLowerCase() === pattern.toLowerCase())) {
            var start = codeTextArea.selectionStart;
            codeTextArea.remove(start, codeTextArea.selectionEnd);
            codeTextArea.insert(start, replacement || "");
            codeTextArea.select(start, start + (replacement ? replacement.length : 0));
        }
        findNext(pattern, matchCase);
    }

    function replaceAll(pattern, replacement, matchCase) {
        if (!pattern || !codeTextArea) return;
        var pane = root.activeEditorPane;
        if (pane && pane.isVirtualized && typeof backend !== "undefined" && backend && backend.get_backing_text && backend.update_backing_text) {
            var fullText = backend.get_backing_text(pane.tabKey);
            var regex = new RegExp(escapeRegExp(pattern), matchCase ? "g" : "gi");
            var newFullText = fullText.replace(regex, replacement || "");
            backend.update_backing_text(pane.tabKey, newFullText);
            pane.paneTotalLineCount = backend.get_backing_total_lines(pane.tabKey);
            pane.checkAndShiftWindow(true);
            tabModel.setProperty(root.activeTabIndex, "isDirty", true);
            root.dirtyVersion++;
            updateFindMatches(pattern, matchCase);
            return;
        }
        var text = codeTextArea.text;
        var regex = new RegExp(escapeRegExp(pattern), matchCase ? "g" : "gi");
        if (typeof backend !== "undefined" && backend && backend.apply_text_range_edits) {
            var replStr = replacement || "";
            var edits = [];
            var match;
            while ((match = regex.exec(text)) !== null) {
                if (match[0].length === 0) {
                    regex.lastIndex++;
                    continue;
                }
                edits.push({
                    start: match.index,
                    end: match.index + match[0].length,
                    text: replStr
                });
            }
            if (edits.length > 0) {
                backend.apply_text_range_edits(codeTextArea, edits);
            }
        } else {
            codeTextArea.text = text.replace(regex, replacement || "");
        }
        updateFindMatches(pattern, matchCase);
    }

    function escapeRegExp(string) {
        return string.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
    }

    // =========================================================================
    // INTELLIGENT LANGUAGE-AWARE AUTOCOMPLETE
    // =========================================================================
    function fuzzyMatchScore(label, prefixLower) {
        if (!label) return -1;
        if (!prefixLower) return 0;
        var ll = label.toLowerCase();
        if (ll.indexOf(prefixLower) === 0) return 45;
        var pLen = prefixLower.length;
        // CamelCase / word-boundary initials + typo/transposition tolerance (e.g. NMAegnt -> NavMeshAgent)
        var words = label.match(/[A-Z]+(?=[A-Z][a-z]|\d|$)|[A-Z]?[a-z]+|\d+/g) || [];
        if (words.length >= 2) {
            var initials = "";
            for (var w = 0; w < words.length; w++) initials += words[w].charAt(0).toLowerCase();
            if (initials.indexOf(prefixLower) === 0) return 32;
            var wi = 0, pi = 0;
            while (wi < words.length && pi < pLen) {
                var wl = words[wi].toLowerCase();
                if (wl.charAt(0) === prefixLower.charAt(pi)) {
                    var ci = 0;
                    while (ci < wl.length && pi < pLen) {
                        if (wl.charAt(ci) === prefixLower.charAt(pi)) {
                            ci++; pi++;
                        } else if (ci + 1 < wl.length && pi + 1 < pLen && wl.charAt(ci) === prefixLower.charAt(pi + 1) && wl.charAt(ci + 1) === prefixLower.charAt(pi)) {
                            ci += 2; pi += 2;
                        } else {
                            break;
                        }
                    }
                }
                wi++;
            }
            if (pi === pLen) return 28;
        }
        if (pLen >= 3 && ll.indexOf(prefixLower) !== -1) return 16;
        var pIdx = 0, camelHits = 0, firstHit = -1;
        for (var i = 0; i < ll.length && pIdx < pLen; i++) {
            if (ll.charAt(i) === prefixLower.charAt(pIdx)) {
                if (firstHit === -1) firstHit = i;
                var ch = label.charAt(i);
                if (i === 0 || (ch >= "A" && ch <= "Z") || label.charAt(i - 1) === "_") camelHits++;
                pIdx++;
            }
        }
        if (pIdx === pLen && (firstHit === 0 || camelHits >= 2)) {
            return camelHits >= 2 ? 18 : 10;
        }
        return -1;
    }

    function isCursorInComment(pos) {
        var winStart = Math.max(0, pos - 240);
        var chunk = codeTextArea.getText(winStart, pos);
        var nl = chunk.lastIndexOf("\n");
        var lineBefore = nl >= 0 ? chunk.substring(nl + 1) : chunk;
        var trimmed = lineBefore.trim();
        if (trimmed.indexOf("//") === 0 || trimmed.indexOf("#") === 0 || trimmed.indexOf("--") === 0 || trimmed.indexOf("/*") === 0 || trimmed.indexOf("* ") === 0) {
            return true;
        }
        // Inline // comment before cursor (outside quotes)
        var slashIdx = lineBefore.indexOf("//");
        if (slashIdx !== -1) {
            var qBefore = (lineBefore.substring(0, slashIdx).match(/["'`]/g) || []).length;
            if (qBefore % 2 === 0) return true;
        }
        return false;
    }

    function triggerCompletionRequest() {
        var pos = codeTextArea.cursorPosition;
        if (pos <= 0 || root.isCursorInComment(pos)) {
            suggestionModel.clear();
            return;
        }

        // Fast O(1) local substring extraction
        var chunk = codeTextArea.getText(Math.max(0, pos - 160), pos);
        var dotMatch = chunk.match(/([a-zA-Z_][a-zA-Z0-9_\.]*(?:<[^<>\n]+>)?(?:\([^()\n]*\))?(?:\.[a-zA-Z_][a-zA-Z0-9_]*(?:<[^<>\n]+>)?(?:\([^()\n]*\))?)*)\.([a-zA-Z0-9_]*)$/);
        var match = chunk.match(/[a-zA-Z0-9_]+$/);
        var prefix = dotMatch ? dotMatch[2] : (match ? match[0] : "");
        var targetObj = dotMatch ? dotMatch[1] : "";

        // If not after a dot, require at least 1 character typed
        if (!dotMatch && (!prefix || prefix.length < 1)) {
            suggestionModel.clear();
            return;
        }

        var prefixLower = prefix.toLowerCase();
        var matches = [];
        var seen = {};

        // 0. Match Snippets for active programming language (only when not doing member dot-access)
        if (!dotMatch) {
            var snippets = SnippetManager.getSnippetsForLanguage(root.currentLanguageId) || [];
            for (var s = 0; s < snippets.length; s++) {
                var snip = snippets[s];
                var sScore = root.fuzzyMatchScore(snip.label, prefixLower);
                if (sScore >= 0 && snip.label !== prefix) {
                    matches.push({ label: snip.label, insertText: snip.insertText, kind: "snippet", priority: 25 + sScore });
                    seen[snip.label] = true;
                }
            }

            // 1. Match Keywords for active programming language (dynamically fetched from backend & cached)
            var langIdKey = root.currentLanguageId || "";
            if (!root._langKeywordsCache) root._langKeywordsCache = {};
            var langKeywords = root._langKeywordsCache[langIdKey];
            if (langKeywords === undefined) {
                langKeywords = (typeof backend !== "undefined" && backend && backend.get_language_keywords)
                    ? (backend.get_language_keywords(langIdKey) || [])
                    : LanguageRegistry.getKeywords(langIdKey);
                root._langKeywordsCache[langIdKey] = langKeywords;
            }
            for (var k = 0; k < langKeywords.length; k++) {
                var kw = langKeywords[k];
                var kScore = root.fuzzyMatchScore(kw, prefixLower);
                if (kScore >= 0 && kw !== prefix && !seen[kw]) {
                    matches.push({ label: kw, insertText: kw, kind: "keyword", priority: 10 + kScore });
                    seen[kw] = true;
                }
            }

            // 2. Fast local neighborhood symbol extraction (+/- 1000 chars)
            var nearbyText = codeTextArea.getText(Math.max(0, pos - 1000), Math.min(codeTextArea.length, pos + 1000));
            var docWords = nearbyText.match(/[a-zA-Z_][a-zA-Z0-9_]{2,}/g) || [];
            for (var w = 0; w < docWords.length; w++) {
                var word = docWords[w];
                var wScore = !seen[word] ? root.fuzzyMatchScore(word, prefixLower) : -1;
                if (wScore >= 0 && word !== prefix) {
                    matches.push({ label: word, insertText: word, kind: "identifier", priority: 5 + wScore });
                    seen[word] = true;
                }
            }
        } else {
            // Instant POD Extension Context member completion on typing dot
            var sdkMembers = {
                "ctx": ["audio", "shortcuts", "notifications", "ui", "theme", "editor", "system", "terminal", "dialogs", "settings", "clipboard", "timers", "particles"],
                "_ctx": ["audio", "shortcuts", "notifications", "ui", "theme", "editor", "system", "terminal", "dialogs", "settings", "clipboard", "timers", "particles"],
                "audio": ["set_music_volume", "get_music_volume", "volume_up", "volume_down", "play_sound", "beep"],
                "ctx.audio": ["set_music_volume", "get_music_volume", "volume_up", "volume_down", "play_sound", "beep"],
                "shortcuts": ["register"],
                "ctx.shortcuts": ["register"],
                "notifications": ["show"],
                "ctx.notifications": ["show"],
                "theme": ["get_color", "get_theme_name", "is_dark"],
                "ctx.theme": ["get_color", "get_theme_name", "is_dark"],
                "editor": ["get_active_text", "set_active_text", "get_cursor_position", "insert_text"],
                "ctx.editor": ["get_active_text", "set_active_text", "get_cursor_position", "insert_text"],
                "system": ["get_platform", "get_hostname", "get_memory_usage", "get_cpu_usage"],
                "ctx.system": ["get_platform", "get_hostname", "get_memory_usage", "get_cpu_usage"],
                "terminal": ["execute", "clear", "write"],
                "ctx.terminal": ["execute", "clear", "write"],
                "clipboard": ["get_text", "set_text"],
                "ctx.clipboard": ["get_text", "set_text"],
                "dialogs": ["alert", "confirm", "open_file", "save_file", "select_folder"],
                "ctx.dialogs": ["alert", "confirm", "open_file", "save_file", "select_folder"],
                "console": ["log", "warn", "error", "info", "debug", "trace"],
                "math": ["abs", "ceil", "floor", "round", "max", "min", "pow", "sqrt", "random"]
            };
            var targetLower = targetObj.toLowerCase();
            var lastSegment = targetLower.split(".").pop();
            var members = sdkMembers[targetLower] || sdkMembers[lastSegment] || sdkMembers[targetObj] || [];

            // Dynamically harvest dot accesses for targetObj from surrounding text buffer (excluding active cursor token)
            if (members.length === 0) {
                var escapedTarget = escapeRegExp(targetObj);
                var dynDotRegex = new RegExp("\\b" + escapedTarget + "\\.([a-zA-Z_][a-zA-Z0-9_]*)", "g");
                var winStart = Math.max(0, pos - 4000);
                var winEnd = Math.min(codeTextArea.length, pos + 4000);
                var tokenStart = Math.max(winStart, pos - dotMatch[0].length);
                var beforeToken = codeTextArea.getText(winStart, tokenStart);
                var afterCursor = codeTextArea.getText(pos, winEnd).replace(/^[a-zA-Z0-9_]*/, "");
                var surroundingText = beforeToken + " " + afterCursor;
                var matchHarvest;
                while ((matchHarvest = dynDotRegex.exec(surroundingText)) !== null) {
                    var harvMember = matchHarvest[1];
                    if (harvMember && members.indexOf(harvMember) === -1) {
                        members.push(harvMember);
                    }
                }
            }
            for (var mIdx = 0; mIdx < members.length; mIdx++) {
                var mem = members[mIdx];
                var mScore = !seen[mem] ? root.fuzzyMatchScore(mem, prefixLower) : -1;
                if (mScore >= 0 && mem !== prefix) {
                    matches.push({ label: mem, insertText: mem, kind: "property", priority: 80 + mScore });
                    seen[mem] = true;
                }
            }
        }

        // Sort: exact prefix starts first, then shorter lengths
        matches.sort(function(a, b) {
                if (b.priority !== a.priority) return b.priority - a.priority;
                return a.label.length - b.label.length;
            });

        var wasVisible = autocompletePopup.visible && suggestionModel.count > 0;
        var prevIdx = autocompletePopup.selectedSuggestionIndex;
        suggestionModel.clear();
        var maxSuggestions = Math.min(50, matches.length);
        for (var m = 0; m < maxSuggestions; m++) {
            var matchItem = matches[m];
            if (matchItem.autoImport === undefined) matchItem.autoImport = "";
            suggestionModel.append(matchItem);
        }
        autocompletePopup.selectedSuggestionIndex = (wasVisible && prevIdx >= 0 && prevIdx < suggestionModel.count) ? prevIdx : 0;

        // Query Backend LSP & Symbol Engine asynchronously with targetObj and prefix
        if (typeof backend !== "undefined" && backend && typeof backend.request_completion === "function") {
            var compIsVirt = root.activeEditorPane && root.activeEditorPane.isVirtualized;
            if (compIsVirt && root.activeEditorPane.flushBackingSlice) {
                root.activeEditorPane.flushBackingSlice();
            }
            var compText = compIsVirt ? "" : root.getCanonicalText();
            backend.request_completion(root.activeFilePath || "untitled.txt", root.cursorLine - 1, root.cursorColumn - 1, compText, targetObj, prefix, root.currentLanguageId);
        }
    }

    function showCompletions(suggestions) {
        if (root.autocompleteDismissed) return;
        if (!suggestions || suggestions.length === 0) return;
        var pos = codeTextArea.cursorPosition;
        if (pos <= 0 || root.isCursorInComment(pos)) return;

        var chunk = codeTextArea.getText(Math.max(0, pos - 160), pos);
        var dotMatch = chunk.match(/([a-zA-Z_][a-zA-Z0-9_\.]*(?:<[^<>\n]+>)?(?:\([^()\n]*\))?(?:\.[a-zA-Z_][a-zA-Z0-9_]*(?:<[^<>\n]+>)?(?:\([^()\n]*\))?)*)\.([a-zA-Z0-9_]*)$/);
        var match = chunk.match(/[a-zA-Z0-9_]+$/);
        var prefix = dotMatch ? dotMatch[2] : (match ? match[0] : "");

        if (!dotMatch && (!prefix || prefix.length < 1)) return;
        var prefixLower = prefix.toLowerCase();

        var seen = {};
        var toAppend = [];

        var prevCount = suggestionModel.count;
        var prevIdx = autocompletePopup.selectedSuggestionIndex;
        var seenIdx = {};

        if (dotMatch && prefix === "") {
            // Right after dot with empty prefix: clear previous stale suggestions so dot completions repopulate cleanly
            suggestionModel.clear();
        } else {
            for (var s = 0; s < suggestionModel.count; s++) {
                var existingLabel = suggestionModel.get(s).label;
                seen[existingLabel] = true;
                seenIdx[existingLabel] = s;
            }
        }

        for (var i = 0; i < suggestions.length && (suggestionModel.count + toAppend.length) < 100; i++) {
            var item = suggestions[i];
            var label = item.label || item;
            var ins = item.insertText || label;
            var itemKind = item.type || item.kind || "property";
            var itemAutoImport = item.autoImport || "";
            var matchesPrefix = (prefixLower === "" || root.fuzzyMatchScore(label, prefixLower) >= 0);

            if (seen[label]) {
                // Upgrade existing local suggestion with backend autoImport/kind if it lacks one
                if (itemAutoImport && seenIdx[label] !== undefined && !(suggestionModel.get(seenIdx[label]).autoImport)) {
                    suggestionModel.setProperty(seenIdx[label], "autoImport", itemAutoImport);
                    if (itemKind === "class") {
                        suggestionModel.setProperty(seenIdx[label], "kind", itemKind);
                    }
                }
            } else if (matchesPrefix && (label !== prefix || itemAutoImport !== "")) {
                seen[label] = true;
                toAppend.push({
                    label: label,
                    insertText: ins,
                    kind: itemKind,
                    autoImport: itemAutoImport
                });
            }
        }

        for (var a = 0; a < toAppend.length; a++) {
            suggestionModel.append(toAppend[a]);
        }
        if (suggestionModel.count > 0) {
            autocompletePopup.selectedSuggestionIndex = (prevCount > 0 && prevIdx >= 0 && prevIdx < suggestionModel.count) ? prevIdx : 0;
        }
    }

    function applySuggestion(word, kind, explicitAutoImport) {
        if (!word) return;

        // VS Code style auto-import on Tab / Enter / Click completion
        var selIdx = autocompletePopup.selectedSuggestionIndex;
        var selItem = (selIdx >= 0 && selIdx < suggestionModel.count) ? suggestionModel.get(selIdx) : null;
        var autoImport = explicitAutoImport || (selItem ? (selItem.autoImport || "") : "");
        var isCsFile = (root.currentLanguageId === "csharp" || (root.activeFileName && /\.(cs|csx)$/i.test(root.activeFileName)));
        if (autoImport && isCsFile) {
            var usingStmt = "using " + autoImport + ";";
            var textBefore = codeTextArea.text;
            var escNs = autoImport.replace(/\./g, "\\.");
            var alreadyImportedRe = new RegExp("^[ \\t]*using[ \\t]+(?:static[ \\t]+)?" + escNs + "[ \\t]*;", "m");
            if (!alreadyImportedRe.test(textBefore)) {
                // Find the last top-level using directive (not a `using (...)` block inside a method)
                var usingLineRe = /^[ \t]*using[ \t]+(?:static[ \t]+)?[A-Za-z0-9_\.]+[ \t]*;/gm;
                var lastUsingEnd = -1;
                var mUsing;
                while ((mUsing = usingLineRe.exec(textBefore)) !== null) {
                    lastUsingEnd = mUsing.index + mUsing[0].length;
                }
                if (lastUsingEnd !== -1) {
                    var endOfUsingLine = textBefore.indexOf("\n", lastUsingEnd - 1);
                    if (endOfUsingLine !== -1) {
                        codeTextArea.insert(endOfUsingLine + 1, usingStmt + "\n");
                    } else {
                        codeTextArea.insert(lastUsingEnd, "\n" + usingStmt);
                    }
                } else {
                    codeTextArea.insert(0, usingStmt + "\n\n");
                }
            }
        }

        var pos = codeTextArea.cursorPosition;
        var text = codeTextArea.text;
        var prefixStart = pos;
        while (prefixStart > 0 && /[a-zA-Z0-9_]/.test(text[prefixStart - 1])) {
            prefixStart--;
        }

        var lineStart = text.lastIndexOf("\n", prefixStart - 1) + 1;
        var currentLine = text.substring(lineStart, prefixStart);
        var indentMatch = currentLine.match(/^(\s*)/);
        var baseIndent = indentMatch ? indentMatch[1] : "";

        var isSnippet = kind === "snippet" || word.indexOf("${") !== -1 || word.indexOf("$0") !== -1 || word.indexOf("$1") !== -1;
        var expanded = isSnippet ? SnippetManager.expandSnippetTemplate(word, baseIndent) : { text: word, cursorOffset: word.length, tabstops: [] };
        var insertStr = expanded.text;
        var targetOffset = expanded.cursorOffset;

        var removeStart = prefixStart;
        var removeEnd = pos;

        // Check if there is a leading '<' right before prefixStart
        var hasLeadingAngle = (prefixStart > 0 && text[prefixStart - 1] === "<");
        // Check if there is a trailing '>' right after current pos
        var hasTrailingAngle = (pos < text.length && text[pos] === ">");

        if (hasLeadingAngle && insertStr.startsWith("<")) {
            removeStart = prefixStart - 1;
        } else if (hasLeadingAngle && !insertStr.startsWith("<")) {
            var isHtmlContext = (root.currentLanguageId === "html" || root.currentLanguageId === "xml" || root.currentLanguageId === "qml" || (root.activeFileName && (root.activeFileName.endsWith(".html") || root.activeFileName.endsWith(".htm") || root.activeFileName.endsWith(".jsx") || root.activeFileName.endsWith(".tsx"))));
            if (isHtmlContext) {
                removeStart = prefixStart - 1;
                insertStr = "<" + insertStr + ">\n" + baseIndent + "    \n" + baseIndent + "</" + insertStr + ">";
                targetOffset = insertStr.indexOf("\n" + baseIndent + "    ") + (baseIndent.length + 5);
            }
        }

        if (hasTrailingAngle && insertStr.startsWith("<")) {
            removeEnd = pos + 1;
        }

        codeTextArea.remove(removeStart, removeEnd);
        codeTextArea.insert(removeStart, insertStr);

        if (isSnippet && expanded.tabstops && expanded.tabstops.length > 0) {
            root.activeSnippetStops = expanded.tabstops.map(function(s) {
                return {
                    tabstop: s.tabstop,
                    start: removeStart + s.start,
                    end: removeStart + s.end,
                    placeholder: s.placeholder
                };
            });
            root.activeSnippetStopIndex = 0;
            var firstStop = root.activeSnippetStops[0];
            codeTextArea.cursorPosition = firstStop.start;
            if (firstStop.end > firstStop.start) {
                codeTextArea.select(firstStop.start, firstStop.end);
            }
        } else {
            root.activeSnippetStops = [];
            root.activeSnippetStopIndex = -1;
            codeTextArea.cursorPosition = removeStart + targetOffset;
        }

        suggestionModel.clear();
        codeTextArea.forceActiveFocus();
    }

    function toggleExtraCursor(charPos) {
        if (!codeTextArea || charPos < 0 || charPos > codeTextArea.text.length) return;
        var arr = root.extraCursors.slice();
        var existingIdx = -1;
        for (var i = 0; i < arr.length; i++) {
            var c = arr[i];
            var cPos = (typeof c === "object") ? c.cursor : c;
            if (cPos === charPos) {
                existingIdx = i;
                break;
            }
        }
        if (existingIdx !== -1) {
            arr.splice(existingIdx, 1);
            if (arr.length === 1) {
                var single = arr[0];
                codeTextArea.cursorPosition = (typeof single === "object") ? single.cursor : single;
                arr = [];
            }
        } else {
            if (arr.length === 0) {
                var mainPos = codeTextArea.cursorPosition;
                arr.push({ start: mainPos, end: mainPos, cursor: mainPos });
            }
            arr.push({ start: charPos, end: charPos, cursor: charPos });
            arr.sort(function(a, b) {
                var aP = (typeof a === "object") ? a.start : a;
                var bP = (typeof b === "object") ? b.start : b;
                return aP - bP;
            });
        }
        root.extraCursors = arr;
    }

    function addNextOccurrenceCursor() {
        if (!codeTextArea) return;
        var text = codeTextArea.text;
        var sStart = codeTextArea.selectionStart;
        var sEnd = codeTextArea.selectionEnd;
        var curPos = codeTextArea.cursorPosition;
        var arr = root.extraCursors.slice();

        var selText = "";
        if (arr.length > 0 && arr[0].start !== undefined && arr[0].end !== undefined && arr[0].start !== arr[0].end) {
            selText = text.substring(arr[0].start, arr[0].end);
        } else if (sStart !== undefined && sEnd !== undefined && sStart !== sEnd) {
            selText = text.substring(Math.min(sStart, sEnd), Math.max(sStart, sEnd));
        }

        if (!selText || selText.length === 0) {
            var wordStart = curPos;
            while (wordStart > 0 && /[a-zA-Z0-9_]/.test(text.charAt(wordStart - 1))) wordStart--;
            var wordEnd = curPos;
            while (wordEnd < text.length && /[a-zA-Z0-9_]/.test(text.charAt(wordEnd))) wordEnd++;
            if (wordEnd > wordStart) {
                codeTextArea.select(wordStart, wordEnd);
                selText = text.substring(wordStart, wordEnd);
                root.extraCursors = [{ start: wordStart, end: wordEnd, cursor: wordEnd }];
                return;
            } else {
                return;
            }
        }

        if (arr.length === 0) {
            var minS = (sStart !== undefined && sEnd !== undefined) ? Math.min(sStart, sEnd) : curPos;
            var maxS = (sStart !== undefined && sEnd !== undefined) ? Math.max(sStart, sEnd) : curPos;
            arr.push({ start: minS, end: maxS, cursor: maxS });
        }

        var searchStart = 0;
        for (var i = 0; i < arr.length; i++) {
            var c = arr[i];
            var cMax = Math.max(c.start, c.end);
            if (cMax > searchStart) searchStart = cMax;
        }

        var nextIdx = text.indexOf(selText, searchStart);
        if (nextIdx === -1) {
            nextIdx = text.indexOf(selText, 0);
        }

        if (nextIdx !== -1) {
            var alreadyPresent = false;
            for (var j = 0; j < arr.length; j++) {
                if (arr[j].start === nextIdx && arr[j].end === nextIdx + selText.length) {
                    alreadyPresent = true;
                    break;
                }
            }
            if (!alreadyPresent) {
                arr.push({ start: nextIdx, end: nextIdx + selText.length, cursor: nextIdx + selText.length });
                arr.sort(function(a, b) { return a.start - b.start; });
                root.extraCursors = arr;
                var lastItem = arr[arr.length - 1];
                codeTextArea.select(lastItem.start, lastItem.end);
                codeTextArea.cursorPosition = lastItem.cursor;
            }
        }
    }

    function openColorPickerAtCursor() {
        var pos = codeTextArea.cursorPosition;
        var text = codeTextArea.text;
        var lineStart = text.lastIndexOf("\n", pos - 1) + 1;
        var lineEnd = text.indexOf("\n", pos);
        if (lineEnd === -1) lineEnd = text.length;
        var lineText = text.substring(lineStart, lineEnd);

        var hexMatch = lineText.match(/#([0-9a-fA-F]{3,8})/);
        var initialHex = "#0078d4";
        var colorStart = -1;
        var colorEnd = -1;

        if (hexMatch) {
            var idx = lineText.indexOf(hexMatch[0]);
            colorStart = lineStart + idx;
            colorEnd = colorStart + hexMatch[0].length;
            initialHex = hexMatch[0];
        }

        colorPickerPopup.targetStart = colorStart;
        colorPickerPopup.targetEnd = colorEnd;
        colorPickerPopup.openAtColor(initialHex);

        var r = codeTextArea.cursorRectangle;
        var pt = codeTextArea.mapToItem(textAreaContainer, r.x, r.y + r.height + 4);
        colorPickerPopup.x = Math.min(textAreaContainer.width - colorPickerPopup.width - 10, Math.max(10, pt.x));
        colorPickerPopup.y = (pt.y + colorPickerPopup.height > textAreaContainer.height - 10) ? Math.max(10, pt.y - colorPickerPopup.height - codeTextArea.cursorRectangle.height - 8) : Math.max(10, pt.y);
        colorPickerPopup.visible = true;
    }

    // =========================================================================
    // VS CODE ADVANCED NAVIGATION, HOVER, RENAME & QUICK OPEN OVERLAYS
    // =========================================================================
    

    RenameSymbolDialog {
        id: renameSymbolDialog
        onRenameConfirmed: function(oldName, newName) {
            if (!codeTextArea) return;
            if (typeof backend !== "undefined" && backend && backend.rename_symbol) {
                var oldCode = codeTextArea.text;
                var res = backend.rename_symbol(root.activeFilePath, root.cursorLine, root.cursorColumn, oldName, newName, oldCode);
                if (res && res.success) {
                    var newCode = res.new_code;
                    if (newCode !== oldCode) {
                        if (typeof backend.apply_text_range_edit === "function") {
                            var oldLen = oldCode.length;
                            var newLen = newCode.length;
                            var minLen = Math.min(oldLen, newLen);
                            var pLen = 0;
                            while (pLen < minLen && oldCode.charCodeAt(pLen) === newCode.charCodeAt(pLen)) {
                                pLen++;
                            }
                            var sLen = 0;
                            var maxSuf = minLen - pLen;
                            while (sLen < maxSuf && oldCode.charCodeAt(oldLen - 1 - sLen) === newCode.charCodeAt(newLen - 1 - sLen)) {
                                sLen++;
                            }
                            backend.apply_text_range_edit(codeTextArea, pLen, oldLen - sLen, newCode.substring(pLen, newLen - sLen));
                        } else {
                            codeTextArea.text = newCode;
                        }
                    }
                    if (root.activeTabIndex >= 0 && root.activeTabIndex < tabModel.count) {
                        tabModel.setProperty(root.activeTabIndex, "isDirty", true);
                    }
                    root.dirtyVersion++;
                    if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                        mainWindow.showNotification(res.message || "Renamed successfully.", "success", "Rename Symbol");
                    }
                } else {
                    if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                        mainWindow.showNotification((res && res.message) ? res.message : "Rename failed.", "error", "Rename Symbol");
                    }
                }
            }
        }
    }

    QuickOpenPalette {
        id: quickOpenPalette
        objectName: "quickOpenPalette"
        onFileSelected: function(filePath) {
            if (typeof backend !== "undefined" && backend && backend.open_file) {
                backend.open_file(filePath);
            }
        }
        onLineSelected: function(lineNum) {
            root.jumpToLine(lineNum);
        }
        onReloadWindowRequested: {
            if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.reloadWindow) {
                mainWindow.reloadWindow();
            }
        }
        onCreateCustomExtensionRequested: {
            if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.create_custom_extension) {
                var newPy = extensionManager.create_custom_extension("");
                if (newPy) {
                    if (typeof backend !== "undefined" && backend && backend.open_file) {
                        backend.open_file(newPy);
                    }
                    if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.showNotification) {
                        mainWindow.showNotification("Scaffolded new custom extension at " + newPy, "info", "Extensions");
                    }
                }
            }
        }
        onCommandSelected: function(cmdId) {
            if (cmdId === "workbench.action.terminal.toggleTerminal") {
                if (typeof mainWindow !== "undefined" && mainWindow) {
                    mainWindow.terminalVisible = !mainWindow.terminalVisible;
                }
            } else if (cmdId === "workbench.action.files.save") {
                root.saveCurrentFile();
            } else if (cmdId === "workbench.action.files.saveAs") {
                root.saveAsRequested();
            } else if (cmdId === "workbench.action.files.newFile") {
                root.createNewFile();
            } else if (cmdId === "workbench.action.files.openFile") {
                root.openFileRequested();
            } else if (cmdId === "workbench.action.files.openFolder") {
                root.openFolderRequested();
            } else if (cmdId === "editor.action.formatDocument") {
                root.formatDocument();
            } else if (cmdId === "workbench.action.toggleZenMode") {
                if (typeof mainWindow !== "undefined" && mainWindow && mainWindow.toggleMaximizeEditor) {
                    mainWindow.toggleMaximizeEditor();
                }
            } else if (cmdId === "workbench.action.splitEditor") {
                root.toggleSplitEditor();
            } else if (cmdId === "workbench.action.openWhiteboard") {
                root.openWhiteboardTab();
            } else if (cmdId === "workbench.action.openWebPreview") {
                root.openWebPreviewTab();
            } else if (cmdId === "workbench.action.openSettings") {
                root.openSettingsTab();
            } else if (cmdId === "workbench.action.openExtensions") {
                if (typeof mainWindow !== "undefined" && mainWindow) {
                    mainWindow.explorerVisible = true;
                    mainWindow.currentSidebarView = "extensions";
                }
            } else if (cmdId === "workbench.action.toggleMusic") {
                if (typeof mainWindow !== "undefined" && mainWindow) {
                    mainWindow.musicVisible = !mainWindow.musicVisible;
                }
            } else if (cmdId === "terminal.runFile") {
                root.requestRunFile();
            } else if (cmdId === "terminal.clear") {
                if (typeof terminalBackend !== "undefined" && terminalBackend && terminalBackend.clear) {
                    terminalBackend.clear();
                }
            } else if (typeof extensionManager !== "undefined" && extensionManager && extensionManager.execute_command) {
                extensionManager.execute_command(cmdId);
            }
        }
    }

    AIQuickPromptPopup {
        id: aiQuickPromptPopup
        onPromptSubmitted: function(prompt) {
            root.sendAiPrompt(prompt);
        }
    }

    function jumpToLine(targetLine, targetCol) {
        var pane = root.activeEditorPane;
        if (!pane || !pane.codeTextArea) return;
        var ta = pane.codeTextArea;
        var col = targetCol !== undefined ? Math.max(1, targetCol) : 1;

        if (pane.isVirtualized && typeof backend !== "undefined" && backend && backend.get_backing_slice) {
            var totalLines = pane.paneTotalLineCount;
            var tLine = Math.max(1, Math.min(targetLine, totalLines));
            var zeroBasedLine = tLine - 1;

            var buffer = 30;
            if (zeroBasedLine < pane.windowStartLine || zeroBasedLine > pane.windowEndLine) {
                var newStart = Math.max(0, zeroBasedLine - buffer);
                var newEnd = Math.min(totalLines - 1, zeroBasedLine + buffer);

                var sliceObj = backend.get_backing_slice(pane.tabKey, newStart, newEnd);
                if (sliceObj && sliceObj.text !== undefined) {
                    pane.isShifting = true;
                    console.log("[Virtualization Shift]", "reason: goto", "from:", pane.windowStartLine, "-", pane.windowEndLine, "to:", sliceObj.startLine, "-", sliceObj.endLine, "targetLine:", tLine);
                    root.isRestoringTab = true;
                    try {
                        pane.windowStartLine = sliceObj.startLine;
                        pane.windowEndLine = sliceObj.endLine;
                        ta.text = sliceObj.text;
                        if (pane.canvasDebounceTimer) {
                            pane.canvasDebounceTimer.restart();
                        } else {
                            if (pane.indentGuidesCanvas) pane.indentGuidesCanvas.requestPaint();
                        }
                        if (typeof backend !== "undefined" && backend && backend.rehighlight_current) {
                            backend.rehighlight_current();
                        }
                    } finally {
                        root.isRestoringTab = false;
                        pane.isShifting = false;
                    }
                }
            }

            var localLine = Math.max(1, tLine - pane.windowStartLine);
            var lines = ta.text.split("\n");
            var targetLocalLine = Math.min(localLine, lines.length);
            var charPos = 0;
            for (var l = 0; l < targetLocalLine - 1; l++) {
                charPos += lines[l].length + 1;
            }
            if (targetLocalLine - 1 < lines.length) {
                charPos += Math.min(col - 1, lines[targetLocalLine - 1].length);
            }
            ta.cursorPosition = Math.min(charPos, ta.text.length);
            ta.forceActiveFocus();
            if (pane.editorFlickable) {
                var targetY = (tLine - 1) * pane.paneLineHeight;
                pane.editorFlickable.contentY = Math.max(0, targetY - (pane.editorFlickable.height / 2));
            }
            root.updateCursorPosition();
            return;
        }

        var lines = ta.text.split("\n");
        var line = Math.max(1, Math.min(targetLine, lines.length));
        var charPos = 0;
        for (var l = 0; l < line - 1; l++) {
            charPos += lines[l].length + 1;
        }
        charPos += Math.min(col - 1, lines[line - 1].length);
        ta.cursorPosition = Math.min(charPos, ta.text.length);
        ta.forceActiveFocus();
        if (pane.editorFlickable) {
            var targetY = (line - 1) * root.editorLineHeight;
            pane.editorFlickable.contentY = Math.max(0, targetY - (pane.editorFlickable.height / 2));
        }
        root.updateCursorPosition();
    }

    function triggerRenameSymbol() {
        if (!codeTextArea) return;
        var text = codeTextArea.text;
        var curPos = codeTextArea.cursorPosition;
        var sel = codeTextArea.selectedText ? codeTextArea.selectedText.trim() : "";
        var sym = "";
        var wStart = curPos;

        if (sel && /^[a-zA-Z0-9_]+$/.test(sel)) {
            sym = sel;
            wStart = Math.min(codeTextArea.selectionStart, codeTextArea.selectionEnd);
        } else {
            while (wStart > 0 && /[a-zA-Z0-9_]/.test(text[wStart - 1])) wStart--;
            var wEnd = curPos;
            while (wEnd < text.length && /[a-zA-Z0-9_]/.test(text[wEnd])) wEnd++;
            sym = text.substring(wStart, wEnd).trim();
        }

        if (!sym) {
            if (typeof mainWindow !== "undefined" && mainWindow.showNotification) {
                mainWindow.showNotification("Place cursor on a symbol or highlight a word to rename.", "info", "Rename");
            }
            return;
        }

        var r = codeTextArea.positionToRectangle(wStart);
        var pt = codeTextArea.mapToItem(root, r.x, r.y);
        renameSymbolDialog.openAt(pt.x, pt.y, sym, root.cursorLine, root.cursorColumn);
    }

    function updateSelectionOccurrences() {
        if (!codeTextArea) {
            root.selectionOccurrences = [];
            return;
        }
        var sel = codeTextArea.selectedText;
        if (!sel || sel.trim().length < 2 || sel.indexOf("\n") !== -1) {
            root.selectionOccurrences = [];
            return;
        }
        var doc = codeTextArea.text;
        var selStart = Math.min(codeTextArea.selectionStart, codeTextArea.selectionEnd);
        var selEnd = Math.max(codeTextArea.selectionStart, codeTextArea.selectionEnd);
        var occs = [];
        var idx = 0;
        var maxOcc = 100;
        var isWord = /^[a-zA-Z0-9_]+$/.test(sel);

        while ((idx = doc.indexOf(sel, idx)) !== -1) {
            if (idx !== selStart) {
                // If it's a word, enforce word boundary so substrings aren't highlighted
                var valid = true;
                if (isWord) {
                    if (idx > 0 && /[a-zA-Z0-9_]/.test(doc.charAt(idx - 1))) valid = false;
                    if (idx + sel.length < doc.length && /[a-zA-Z0-9_]/.test(doc.charAt(idx + sel.length))) valid = false;
                }
                if (valid) {
                    occs.push({ start: idx, end: idx + sel.length });
                    if (occs.length >= maxOcc) break;
                }
            }
            idx += sel.length;
        }
        root.selectionOccurrences = occs;
    }

    property string currentWorkspacePath: ""

    function saveWorkspaceSession() {
        if (typeof settingsBackend === "undefined" || !settingsBackend) return;
        var tabsData = [];
        for (var i = 0; i < tabModel.count; i++) {
            var t = tabModel.get(i);
            if (t && t.path && !t.isWhiteboard && !t.isWebPreview && !t.isSettings && !t.isExtensionDetails) {
                var pane = (tabEditorRepeater && i < tabEditorRepeater.count) ? tabEditorRepeater.itemAt(i) : null;
                var cursorPos = (pane && pane.codeTextArea) ? pane.codeTextArea.cursorPosition : 0;
                var scrollY = (pane && pane.editorFlickable) ? pane.editorFlickable.contentY : 0;
                tabsData.push({
                    path: t.path,
                    title: t.title,
                    isDirty: t.isDirty || false,
                    draftContent: t.isDirty ? ((i === root.activeTabIndex) ? root.getCanonicalText() : (t.content || (pane && pane.codeTextArea ? pane.codeTextArea.text : ""))) : "",
                    cursorPosition: cursorPos,
                    scrollY: scrollY
                });
            }
        }
        if (tabsData.length === 0) {
            // Guard: don't overwrite saved project session with empty tabs list
            return;
        }
        var currentWs = root.currentWorkspacePath || (typeof backend !== "undefined" && backend && backend.folder_path ? backend.folder_path : "");
        var sessionObj = {
            projectPath: currentWs,
            activeTabIndex: root.activeTabIndex,
            isSplitEditor: root.isSplitEditor,
            splitRatio: root.splitRatio,
            secondaryTabIndex: root.secondaryTabIndex,
            tabs: tabsData
        };
        var sJson = JSON.stringify(sessionObj);
        if (settingsBackend.save_session_state) {
            settingsBackend.save_session_state(sJson);
        }
        if (currentWs && settingsBackend.save_project_session) {
            settingsBackend.save_project_session(currentWs, sJson);
        }
    }

    function restoreWorkspaceSession(forProjectPath) {
        if (typeof settingsBackend === "undefined" || !settingsBackend) return;
        var isProjectSwitch = Boolean(forProjectPath);
        var stateJson = "";
        var reqPath = forProjectPath || root.currentWorkspacePath || (typeof backend !== "undefined" && backend && backend.folder_path ? backend.folder_path : "");
        if (!reqPath && settingsBackend.get_recent_projects) {
            var recents = settingsBackend.get_recent_projects();
            if (recents && recents.length > 0 && recents[0].path) {
                reqPath = recents[0].path;
            }
        }
        if (isProjectSwitch) {
            if (typeof sessionSaveDebounceTimer !== "undefined" && sessionSaveDebounceTimer) {
                sessionSaveDebounceTimer.stop();
            }
            if (tabModel.count > 0) {
                root.closeAllTabs();
            }
        }
        if (reqPath && settingsBackend.get_project_session) {
            stateJson = settingsBackend.get_project_session(reqPath);
        }
        if (!isProjectSwitch && (!stateJson || stateJson === "{}" || stateJson === "null")) {
            if (settingsBackend.get_session_state) {
                stateJson = settingsBackend.get_session_state();
            }
        }
        if (!stateJson || stateJson === "{}" || stateJson === "null") return;
        try {
            var session = JSON.parse(stateJson);
            if (session && session.tabs && Array.isArray(session.tabs) && session.tabs.length > 0) {
                if (reqPath) {
                    root.currentWorkspacePath = reqPath;
                    if (typeof backend !== "undefined" && backend && backend.open_Workspace && (!backend.folder_path || backend.folder_path !== reqPath)) {
                        backend.open_Workspace(reqPath);
                    }
                }
                for (var i = 0; i < session.tabs.length; i++) {
                    var tabInfo = session.tabs[i];
                    if (tabInfo && tabInfo.path) {
                        var cleanPath = tabInfo.path.replace(/^file:\/\/\//, "");
                        if (typeof backend !== "undefined" && backend && backend.open_file) {
                            backend.open_file(cleanPath);
                        }
                    }
                }
                if (session.activeTabIndex !== undefined && session.activeTabIndex >= 0 && session.activeTabIndex < tabModel.count) {
                    root.switchToTab(session.activeTabIndex);
                }
                if (session.splitRatio !== undefined) {
                    root.splitRatio = session.splitRatio;
                }
                if (session.isSplitEditor === true && tabModel.count > 0) {
                    var restoredSplit = [];
                    for (var si = 0; si < tabModel.count; si++) {
                        if (si !== root.activeTabIndex || tabModel.count === 1) {
                            var st = tabModel.get(si);
                            if (st && st.fileId) restoredSplit.push(st.fileId);
                        }
                    }
                    root.secondaryTabFileIds = restoredSplit;
                    var reqSec = (session.secondaryTabIndex !== undefined && session.secondaryTabIndex >= 0 && session.secondaryTabIndex < tabModel.count) ? session.secondaryTabIndex : -1;
                    root.secondaryTabIndex = (reqSec >= 0) ? reqSec : (restoredSplit.length > 0 ? root._findTabIndexByFileId(restoredSplit[0]) : -1);
                    root.isSplitEditor = (root.secondaryTabIndex >= 0);
                    if (root.isSplitEditor) {
                        syncSecondaryEditor();
                    }
                }
            }
        } catch (e) {
            console.log("Error restoring workspace session:", e);
        }
    }
}

