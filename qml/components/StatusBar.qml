import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "."

Rectangle {
    id: root

    property string currentLanguage: "Plain Text"
    property int cursorLine: 1
    property int cursorColumn: 1

    signal languageSelected(string lang)
    signal settingsRequested()
    signal themeSelected(string themeName)
    signal toggleMusicRequested()
    signal profilerRequested()

    height: 22
    color: theme ? theme.bgHeader : "#181818"
    radius: 0

    // Fill top corners if radius > 0
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: root.radius
        color: root.color
        visible: root.radius > 0
    }

    // Single 1px top border line separating workspace from status bar
    Rectangle {
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        radius: 0.5
        color: theme ? theme.borderSubtle : "#282828"
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 8
        anchors.rightMargin: 8
        spacing: 14

        // 1. Language Pill / Selector
        Rectangle {
            height: 18
            width: langText.contentWidth + 8
            radius: 2
            color: langMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

            Text {
                id: langText
                anchors.centerIn: parent
                text: root.currentLanguage
                color: theme ? theme.textPrimary : "#cccccc"
                font.pixelSize: 11
                font.family: theme ? theme.fontFamilyUi : "sans-serif"
            }

            MouseArea {
                id: langMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: langMenu.open()
            }

            Menu {
                id: langMenu
                y: -contentHeight - 2
                    enter: Transition {
                        NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                        NumberAnimation { property: "scale"; from: 0.95; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                    }
                    exit: Transition {
                        NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 60; easing.type: Easing.InQuad }
                        NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 60; easing.type: Easing.InQuad }
                    }
                background: Rectangle {
                    implicitWidth: 150
                    color: (theme && theme.bgPopup && theme.bgPopup !== "#130F15" && theme.bgPopup !== "#000000") ? theme.bgPopup : "#221e25"
                    border.color: "#4a4a52"
                    border.width: 1
                    radius: 4
                }

                Action { text: "Python"; onTriggered: root.languageSelected("Python") }
                Action { text: "JavaScript"; onTriggered: root.languageSelected("JavaScript") }
                Action { text: "TypeScript"; onTriggered: root.languageSelected("TypeScript") }
                Action { text: "C++"; onTriggered: root.languageSelected("C++") }
                Action { text: "C"; onTriggered: root.languageSelected("C") }
                Action { text: "HTML"; onTriggered: root.languageSelected("HTML") }
                Action { text: "CSS"; onTriggered: root.languageSelected("CSS") }
                Action { text: "JSON"; onTriggered: root.languageSelected("JSON") }
                Action { text: "QML"; onTriggered: root.languageSelected("QML") }
                Action { text: "Plain Text"; onTriggered: root.languageSelected("Plain Text") }

                delegate: MenuItem {
                    id: langItm
                    implicitHeight: 24
                    contentItem: Text {
                        text: langItm.text
                        color: langItm.highlighted ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                        font.pixelSize: 11
                        verticalAlignment: Text.AlignVCenter
                        leftPadding: 6
                    }
                    background: Rectangle {
                        color: langItm.highlighted ? (theme ? theme.bgSelected : "#04395e") : "transparent"
                    }
                }
            }
        }

        // 2. Cursor Position
        Text {
            text: "Ln " + root.cursorLine + ", Col " + root.cursorColumn
            color: theme ? theme.textSecondary : "#858585"
            font.pixelSize: 11
            font.family: theme ? theme.fontFamilyUi : "sans-serif"
        }

        // 3. Encoding & Spaces
        Text {
            text: "UTF-8"
            color: theme ? theme.textMuted : "#656565"
            font.pixelSize: 11
            font.family: theme ? theme.fontFamilyUi : "sans-serif"
        }

        Text {
            text: "Spaces: " + (theme ? theme.tabSize : 4)
            color: theme ? theme.textMuted : "#656565"
            font.pixelSize: 11
            font.family: theme ? theme.fontFamilyUi : "sans-serif"
        }

        Item {
            Layout.fillWidth: true
        }

        // Music Now-Playing Tab / Indicator (visible while playing or paused)
        Rectangle {
            id: musicStatusPill
            height: 18
            radius: 3
            color: musicStatusMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
            visible: typeof musicPlayer !== "undefined" && musicPlayer && (musicPlayer.playbackState === "playing" || musicPlayer.playbackState === "paused")
            Layout.preferredWidth: musicStatusRow.implicitWidth + 8

            Row {
                id: musicStatusRow
                anchors.centerIn: parent
                spacing: 5

                // Mini animated frequency equalizer bars (4 bars)
                Canvas {
                    id: miniEqCanvas
                    width: 12
                    height: 10
                    anchors.verticalCenter: parent.verticalCenter
                    renderTarget: Canvas.Image

                    property real phase: 0.0
                    property bool isPlaying: typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.playbackState === "playing"

                    onIsPlayingChanged: miniEqCanvas.requestPaint()

                    Timer {
                        interval: 50
                        running: miniEqCanvas.isPlaying && miniEqCanvas.visible && Qt.application.state === Qt.ApplicationActive
                        repeat: true
                        onTriggered: {
                            miniEqCanvas.phase += 0.25;
                            miniEqCanvas.requestPaint();
                        }
                    }

                    onPaint: {
                        var ctx = getContext("2d");
                        ctx.reset();
                        ctx.clearRect(0, 0, width, height);

                        var color = (typeof theme !== "undefined" && theme && theme.accent) ? theme.accent : "#38bdf8";
                        ctx.fillStyle = color;

                        var barW = 2;
                        var gap = 1;
                        var bars = 4;

                        for (var i = 0; i < bars; i++) {
                            var h = 3;
                            if (miniEqCanvas.isPlaying) {
                                var val = Math.sin(miniEqCanvas.phase + i * 0.9) * 0.5 + 0.5;
                                h = Math.max(2, Math.floor(val * (height - 1)) + 1);
                            } else {
                                h = (i % 2 === 0) ? 3 : 5;
                            }
                            ctx.fillRect(i * (barW + gap), height - h, barW, h);
                        }
                    }
                }

                Text {
                    text: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.currentTitle) ? ("Music: " + musicPlayer.currentTitle) : "Music"
                    color: (typeof musicPlayer !== "undefined" && musicPlayer && musicPlayer.playbackState === "playing") ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#888888")
                    font.pixelSize: 11
                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                    anchors.verticalCenter: parent.verticalCenter
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    width: Math.min(180, implicitWidth)
                }
            }

            MouseArea {
                id: musicStatusMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    root.toggleMusicRequested();
                }
            }
        }

        // 4. Live LSP & RAM Resource Profiler Pill (Clickable)
        Rectangle {
            id: profilerPill
            height: 18
            radius: 3
            color: profilerMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
            Layout.preferredWidth: profilerRow.implicitWidth + 10

            property var pStats: (typeof lspManager !== "undefined" && lspManager) ? lspManager.get_profiler_stats() : null

            Connections {
                target: (typeof lspManager !== "undefined" && lspManager) ? lspManager : null
                function onProfilerStatsUpdated(stats) {
                    profilerPill.pStats = stats;
                }
            }

            Row {
                id: profilerRow
                anchors.centerIn: parent
                spacing: 5

                Text {
                    text: "⚡"
                    font.pixelSize: 10
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    text: {
                        if (!profilerPill.pStats) return "RAM: -- MB";
                        var totRam = (profilerPill.pStats.totalRamMb || 0).toFixed(1);
                        var srvRam = (profilerPill.pStats.lspRamMb || 0).toFixed(1);
                        return "RAM: " + totRam + " MB (LSP: " + srvRam + " MB)";
                    }
                    color: profilerMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#888888")
                    font.pixelSize: 11
                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            MouseArea {
                id: profilerMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.profilerRequested()
            }
        }

        // SmartInstall Background Task Pill
        Rectangle {
            id: smartInstallBgPill
            visible: typeof smartInstallDialog !== "undefined" && smartInstallDialog && smartInstallDialog.isBackgrounded && (smartInstallDialog.isInstalling || smartInstallDialog.dialogState === "installing" || smartInstallDialog.dialogState === "executing" || smartInstallDialog.dialogState === "analyzing")
            height: 18
            width: bgSiRow.width + 12
            radius: 3
            color: bgSiMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "#0284c725"
            border.color: "#0284c780"
            border.width: 1

            Row {
                id: bgSiRow
                anchors.centerIn: parent
                spacing: 6
                VectorIcon {
                    name: "download"
                    size: 10
                    color: "#38bdf8"
                    anchors.verticalCenter: parent.verticalCenter
                }
                Text {
                    text: {
                        var t = (smartInstallDialog && smartInstallDialog.toolName) ? smartInstallDialog.toolName : "Package";
                        var pct = (smartInstallDialog && smartInstallDialog.downloadPercentage > 0) ? (" " + smartInstallDialog.downloadPercentage + "%") : "";
                        return "Installing " + t + pct + " [View]";
                    }
                    color: "#38bdf8"
                    font.pixelSize: 10
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            MouseArea {
                id: bgSiMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (smartInstallDialog) {
                        smartInstallDialog.isBackgrounded = false;
                        smartInstallDialog.isOpen = true;
                    }
                }
            }
        }

        // 5. Quick Notification / Ready State
        RowLayout {
            spacing: 4

            Rectangle {
                width: 6
                height: 6
                radius: 3
                color: theme ? theme.success : "#4ec9b0"
            }

            Text {
                text: "Ready"
                color: theme ? theme.textMuted : "#656565"
                font.pixelSize: 11
                font.family: theme ? theme.fontFamilyUi : "sans-serif"
            }
        }
    }
}
