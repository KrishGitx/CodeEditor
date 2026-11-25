import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "."

Rectangle {
    id: root

    property bool isOpen: false
    property string symbol: ""
    property string signature: ""
    property string docText: ""
    property string kind: "function"
    property var argsList: []
    property real targetHeadX: 0
    property real targetHeadY: 0
    property real targetLineH: 18
    readonly property bool isMouseOver: tooltipHoverHandler.hovered

    HoverHandler {
        id: tooltipHoverHandler
        cursorShape: Qt.ArrowCursor
        onHoveredChanged: {
            if (!hovered && isOpen) {
                exitTimer.restart();
            }
        }
    }

    Timer {
        id: exitTimer
        interval: 50
        repeat: false
        onTriggered: {
            if (!tooltipHoverHandler.hovered && isOpen) {
                root.hide();
            }
        }
    }

    function cancelExit() {
        exitTimer.stop();
    }

    function parseArgsFromSignature(sig) {
        if (!sig) return [];
        var startIdx = sig.indexOf("(");
        var endIdx = sig.lastIndexOf(")");
        if (startIdx === -1 || endIdx === -1 || endIdx <= startIdx + 1) return [];
        var inner = sig.substring(startIdx + 1, endIdx).trim();
        if (!inner) return [];
        var result = [];
        var cur = "";
        var depth = 0;
        var inQuote = false;
        var quoteChar = "";
        for (var i = 0; i < inner.length; i++) {
            var c = inner.charAt(i);
            if ((c === '"' || c === "'") && (i === 0 || inner.charAt(i - 1) !== '\\')) {
                if (!inQuote) {
                    inQuote = true;
                    quoteChar = c;
                } else if (c === quoteChar) {
                    inQuote = false;
                }
            }
            if (!inQuote) {
                if (c === '(' || c === '[' || c === '{') depth++;
                else if (c === ')' || c === ']' || c === '}') depth--;
                else if (c === ',' && depth === 0) {
                    var trimmed = cur.trim();
                    if (trimmed.length > 0) result.push(trimmed);
                    cur = "";
                    continue;
                }
            }
            cur += c;
        }
        var lastTrimmed = cur.trim();
        if (lastTrimmed.length > 0) result.push(lastTrimmed);
        return result;
    }

    function showAt(targetX, targetY, sym, sig, doc, symKind, parentW, parentH, targetH, args) {
        targetHeadX = targetX;
        targetHeadY = targetY;
        targetLineH = targetH || 18;
        symbol = sym || "";
        signature = sig || "";
        docText = doc || "";
        kind = symKind || "function";

        if (args && Array.isArray(args)) {
            argsList = args;
        } else if (sig && sig.indexOf("(") !== -1 && sig.indexOf(")") !== -1) {
            argsList = parseArgsFromSignature(sig);
        } else {
            argsList = [];
        }

        exitTimer.stop();
        isOpen = true;
    }

    function hide() {
        exitTimer.stop();
        isOpen = false;
    }

    onOpacityChanged: {
        if (opacity <= 0.001 && !isOpen) {
            symbol = "";
            signature = "";
            docText = "";
            argsList = [];
        }
    }

    readonly property bool effectivelyVisible: isOpen && (signature.length > 0 || docText.length > 0)
    visible: opacity > 0.001
    opacity: effectivelyVisible ? 1.0 : 0.0
    scale: effectivelyVisible ? 1.0 : 0.95
    transformOrigin: (targetHeadY - height - 6 >= 4) ? Item.BottomLeft : Item.TopLeft

    Behavior on opacity {
        NumberAnimation {
            duration: 75
            easing.type: Easing.OutQuad
        }
    }

    Behavior on scale {
        NumberAnimation {
            duration: 75
            easing.type: Easing.OutQuad
        }
    }

    z: 9997
    width: Math.min(Math.max(contentCol.implicitWidth + 36, 420), 760)
    height: Math.max(50, contentCol.implicitHeight + 20)
    x: Math.max(8, Math.min((parent ? parent.width : 800) - width - 12, targetHeadX))
    y: (targetHeadY - height - 6 >= 4) ? (targetHeadY - height - 6) : (targetHeadY + targetLineH + 6)
    radius: 6
    color: (typeof theme !== "undefined" && theme && theme.bgPopup) ? theme.bgPopup : "#1e1e24"
    border.color: (typeof theme !== "undefined" && theme && theme.borderNormal) ? theme.borderNormal : "#333338"
    border.width: 1

    // Drop shadow glow
    Rectangle {
        anchors.fill: parent
        anchors.margins: -2
        radius: 8
        color: "transparent"
        border.color: "#000000"
        opacity: 0.4
        z: -1
    }

    ColumnLayout {
        id: contentCol
        anchors.fill: parent
        anchors.margins: 10
        spacing: 8

        // Header with Signature
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: sigText.implicitHeight + 12
            radius: 4
            color: (typeof theme !== "undefined" && theme && theme.bgEditor) ? theme.bgEditor : "#141417"
            border.color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#2b2b30"
            border.width: 1

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                spacing: 6

                VectorIcon {
                    name: root.kind === "class" ? "box" : (root.kind === "variable" ? "tag" : "code")
                    size: 13
                    color: root.kind === "class" ? "#f59e0b" : "#38bdf8"
                }

                Text {
                    id: sigText
                    Layout.fillWidth: true
                    text: root.signature.length > 0 ? root.signature : root.symbol
                    color: (typeof theme !== "undefined" && theme && theme.textBright) ? theme.textBright : "#ffffff"
                    font.pixelSize: 11
                    font.family: (typeof theme !== "undefined" && theme && (theme.editorFontFamily || theme.fontFamilyMono)) ? (theme.editorFontFamily || theme.fontFamilyMono) : "Consolas, monospace"
                    wrapMode: Text.WrapAnywhere
                }
            }
        }

        // Parameters Section (VS Code style argument chips)
        ColumnLayout {
            Layout.fillWidth: true
            spacing: 5
            visible: root.kind === "function" || (root.argsList && root.argsList.length > 0)

            RowLayout {
                spacing: 6
                Text {
                    text: "Parameters (" + (root.argsList ? root.argsList.length : 0) + "):"
                    color: (typeof theme !== "undefined" && theme && theme.textMuted) ? theme.textMuted : "#94a3b8"
                    font.pixelSize: 10
                    font.bold: true
                }
                Text {
                    visible: !root.argsList || root.argsList.length === 0
                    text: "None"
                    color: (typeof theme !== "undefined" && theme && theme.textSecondary) ? theme.textSecondary : "#64748b"
                    font.pixelSize: 10
                    font.italic: true
                }
            }

            Flow {
                Layout.fillWidth: true
                spacing: 6
                visible: root.argsList && root.argsList.length > 0

                Repeater {
                    model: root.argsList || []
                    Rectangle {
                        height: 22
                        width: paramRow.implicitWidth + 14
                        radius: 4
                        color: (typeof theme !== "undefined" && theme && theme.bgSurface) ? theme.bgSurface : "#25252b"
                        border.color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#383842"
                        border.width: 1

                        RowLayout {
                            id: paramRow
                            anchors.centerIn: parent
                            spacing: 4

                            VectorIcon {
                                name: "tag"
                                size: 9
                                color: (typeof theme !== "undefined" && theme && theme.accent) ? theme.accent : "#38bdf8"
                            }

                            Text {
                                text: modelData
                                color: (typeof theme !== "undefined" && theme && theme.textBright) ? theme.textBright : "#f1f5f9"
                                font.pixelSize: 10
                                font.family: (typeof theme !== "undefined" && theme && (theme.editorFontFamily || theme.fontFamilyMono)) ? (theme.editorFontFamily || theme.fontFamilyMono) : "Consolas, monospace"
                            }
                        }
                    }
                }
            }
        }

        // Divider
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#2b2b30"
            visible: root.docText.length > 0
        }

        // Documentation Body
        Flickable {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.min(docContentText.implicitHeight, 130)
            contentWidth: width
            contentHeight: docContentText.implicitHeight
            clip: true
            visible: root.docText.length > 0
            interactive: docContentText.implicitHeight > 130

            Text {
                id: docContentText
                width: parent.width
                text: root.docText
                color: (typeof theme !== "undefined" && theme && theme.textPrimary) ? theme.textPrimary : "#cbd5e1"
                font.pixelSize: 11
                font.family: (typeof theme !== "undefined" && theme && theme.fontFamilyUi) ? theme.fontFamilyUi : "sans-serif"
                wrapMode: Text.Wrap
                lineHeight: 1.2
            }
        }
    }
}
