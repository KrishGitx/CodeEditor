import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "."

Item {
    id: root

    property var appTheme: (typeof appTheme !== "undefined" && appTheme) ? appTheme : null
    property string activeMenu: "" // "edit" | "view" | "run" | ""
    property real anchorX: 120
    property real topMargin: 40

    // Live toggle states from mainWindow for View indicators
    property bool explorerVisible: true
    property bool terminalVisible: false
    property bool aiVisible: false
    property bool musicVisible: false
    property bool zenMode: false

    signal actionTriggered(string actionId)

    function openMenu(menuName, xPos) {
        if (visible && activeMenu === menuName) {
            close();
            return;
        }
        activeMenu = menuName;
        if (xPos !== undefined && xPos > 0) {
            anchorX = xPos;
        }
        visible = true;
        focusScope.forceActiveFocus();
    }

    function close() {
        visible = false;
        activeMenu = "";
    }

    readonly property var editItems: [
        { id: "undo",    label: "Undo",            shortcut: "Ctrl+Z",      icon: "undo" },
        { id: "redo",    label: "Redo",            shortcut: "Ctrl+Y",      icon: "redo" },
        { id: "find",    label: "Find",            shortcut: "Ctrl+F",      icon: "search" },
        { id: "replace", label: "Replace",         shortcut: "Ctrl+H",      icon: "pencil" },
        { id: "format",  label: "Format Document", shortcut: "Shift+Alt+F", icon: "code" }
    ]

    readonly property var viewItems: [
        { id: "webPreview",     label: "Web Preview",   shortcut: "Ctrl+Shift+V", icon: "code",             toggle: false },
        { id: "whiteboard",     label: "Whiteboard",    shortcut: "Ctrl+Alt+W",   icon: "board",            toggle: false },
        { id: "splitEditor",    label: "Split Editor",  shortcut: "Ctrl+\\",      icon: "split-horizontal", toggle: false },
        { id: "colorPicker",    label: "Color Picker",  shortcut: "Ctrl+Shift+C", icon: "sparkles",         toggle: false },
        { id: "toggleExplorer", label: "Explorer",      shortcut: "Ctrl+B",       icon: "files",            toggle: true, activeKey: "explorer" },
        { id: "toggleTerminal", label: "Terminal",      shortcut: "Ctrl+`",       icon: "terminal",         toggle: true, activeKey: "terminal" },
        { id: "toggleAi",       label: "AI Panel",      shortcut: "",             icon: "sparkles",         toggle: true, activeKey: "ai" },
        { id: "toggleMusic",    label: "Music Panel",   shortcut: "",             icon: "music",            toggle: true, activeKey: "music" },
        { id: "toggleZen",      label: "Zen Mode",      shortcut: "Ctrl+Shift+Z", icon: "zen",              toggle: true, activeKey: "zen" },
        { id: "extensions",     label: "Extensions",    shortcut: "Ctrl+Shift+X", icon: "puzzle",           toggle: false },
        { id: "settings",       label: "Preferences",   shortcut: "Ctrl+,",       icon: "settings",         toggle: false }
    ]

    readonly property var runItems: [
        { id: "runFile",        label: "Run Active File", shortcut: "F5",     icon: "play" },
        { id: "toggleTerminal", label: "Open Terminal",   shortcut: "Ctrl+`", icon: "terminal" }
    ]

    function isToggleActive(activeKey) {
        if (activeKey === "explorer") return root.explorerVisible;
        if (activeKey === "terminal") return root.terminalVisible;
        if (activeKey === "ai") return root.aiVisible;
        if (activeKey === "music") return root.musicVisible;
        if (activeKey === "zen") return root.zenMode;
        return false;
    }

    // Theme-adaptive translucent glass helpers (no flat opaque tint)
    function withAlpha(col, a) {
        return Qt.rgba(col.r, col.g, col.b, Math.max(0.0, Math.min(1.0, a)));
    }
    readonly property color tBase: (appTheme && appTheme.bgPopup) ? appTheme.bgPopup : "#0e1118"
    readonly property color tSurface: (appTheme && appTheme.bgSurface) ? appTheme.bgSurface : "#141822"
    readonly property color tAccent: (appTheme && appTheme.accent) ? appTheme.accent : "#38bdf8"
    readonly property color tBright: (appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff"
    readonly property color tPrimary: (appTheme && appTheme.textPrimary) ? appTheme.textPrimary : "#e2e8f0"
    readonly property color tSecondary: (appTheme && appTheme.textSecondary) ? appTheme.textSecondary : "#94a3b8"
    readonly property color tMuted: (appTheme && appTheme.textMuted) ? appTheme.textMuted : "#737373"
    readonly property color tBorderSubtle: (appTheme && appTheme.borderSubtle) ? appTheme.borderSubtle : "#32ffffff"
    readonly property color tBorderNormal: (appTheme && appTheme.borderNormal) ? appTheme.borderNormal : "#48ffffff"
    readonly property color tBorderFocus: (appTheme && appTheme.borderFocus) ? appTheme.borderFocus : "#88ffffff"

    visible: false
    anchors.fill: parent
    z: 228

    // Click outside to dismiss
    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.AllButtons
        onClicked: root.close()
    }

    FocusScope {
        id: focusScope
        anchors.fill: parent
        focus: root.visible

        Keys.onEscapePressed: function(event) {
            root.close();
            event.accepted = true;
        }
    }

    // Subtle low-opacity full-window dim behind open popover (helps separate glass menu from busy code)
    Rectangle {
        anchors.fill: parent
        color: "#2e000000"
        opacity: root.visible ? 1.0 : 0.0
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
        enabled: false
    }

    // Soft layered glass drop shadow (zero shaders/blur)
    Rectangle {
        x: popoverCard.x - 10
        y: popoverCard.y - 4
        width: popoverCard.width + 20
        height: popoverCard.height + 20
        radius: popoverCard.radius + 9
        color: "#1a000000"
        visible: root.visible
    }
    Rectangle {
        x: popoverCard.x - 6
        y: popoverCard.y - 2
        width: popoverCard.width + 12
        height: popoverCard.height + 12
        radius: popoverCard.radius + 5
        color: "#26000000"
        visible: root.visible
    }
    Rectangle {
        x: popoverCard.x - 2
        y: popoverCard.y - 1
        width: popoverCard.width + 4
        height: popoverCard.height + 6
        radius: popoverCard.radius + 2
        color: "#36000000"
        visible: root.visible
    }

    // Transparent Glassy Gradient Action Dock (adapts dynamically to active theme)
    Rectangle {
        id: popoverCard

        readonly property int targetWidth: root.activeMenu === "view" ? 440 : (root.activeMenu === "edit" ? 390 : 280)
        width: Math.min(root.width - 24, targetWidth)
        height: contentCol.implicitHeight + 24
        x: Math.max(12, Math.min(root.width - width - 12, root.anchorX - 16))
        y: root.visible ? root.topMargin : (root.topMargin - 8)
        radius: 14
        clip: true
        color: "transparent"
        border.color: root.withAlpha(root.tBright, 0.22)
        border.width: 1
        opacity: root.visible ? 1.0 : 0.0

        Behavior on y { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
        Behavior on width { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

        // 1. Primary translucent glass gradient body derived from active theme
        Rectangle {
            anchors.fill: parent
            radius: popoverCard.radius
            gradient: Gradient {
                GradientStop { position: 0.0; color: root.withAlpha(root.tSurface, 0.72) }
                GradientStop { position: 0.48; color: root.withAlpha(root.tBase, 0.62) }
                GradientStop { position: 1.0; color: root.withAlpha(root.tBase, 0.76) }
            }
            enabled: false
        }

        // Subtle dark velvet veil keeps menu labels readable over bright code
        Rectangle {
            anchors.fill: parent
            radius: popoverCard.radius
            color: "#38000000"
            enabled: false
        }

        // 2. Subtle theme-accent diagonal glass sheen (gives depth without tinting solid)
        Rectangle {
            anchors.fill: parent
            radius: popoverCard.radius
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: root.withAlpha(root.tAccent, 0.14) }
                GradientStop { position: 0.42; color: root.withAlpha(root.tBright, 0.05) }
                GradientStop { position: 1.0; color: root.withAlpha(root.tAccent, 0.03) }
            }
            enabled: false
        }

        // 3. Top inner specular glass rim highlight
        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 1
            height: 1
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 0.32; color: root.withAlpha(root.tBright, 0.34) }
                GradientStop { position: 0.72; color: root.withAlpha(root.tAccent, 0.24) }
                GradientStop { position: 1.0; color: "transparent" }
            }
            enabled: false
        }

        // 4. Fine frosted glass grain texture using noise.png
        Image {
            anchors.fill: parent
            source: Qt.resolvedUrl("../noise.png")
            fillMode: Image.Tile
            opacity: 0.048
            enabled: false
        }

        // Absorb clicks inside the card
        MouseArea {
            anchors.fill: parent
            onClicked: function(mouse) { mouse.accepted = true; }
        }

        ColumnLayout {
            id: contentCol
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: 12
            spacing: 10

            // Compact Header Pill Bar (Edit | View | Run quick switcher)
            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: [
                        { id: "edit", label: "Edit" },
                        { id: "view", label: "View" },
                        { id: "run",  label: "Run" }
                    ]

                    delegate: Rectangle {
                        height: 24
                        width: pillTxt.implicitWidth + 18
                        radius: 7
                        color: "transparent"
                        gradient: Gradient {
                            GradientStop {
                                position: 0.0
                                color: root.activeMenu === modelData.id
                                       ? root.withAlpha(root.tAccent, 0.22)
                                       : (pillMa.containsMouse ? root.withAlpha(root.tBright, 0.14) : "transparent")
                            }
                            GradientStop {
                                position: 1.0
                                color: root.activeMenu === modelData.id
                                       ? root.withAlpha(root.tBright, 0.08)
                                       : (pillMa.containsMouse ? root.withAlpha(root.tBright, 0.04) : "transparent")
                            }
                        }
                        border.color: root.activeMenu === modelData.id
                                      ? root.withAlpha(root.tAccent, 0.45)
                                      : "transparent"
                        border.width: 1

                        Text {
                            id: pillTxt
                            anchors.centerIn: parent
                            text: modelData.label
                            color: root.activeMenu === modelData.id
                                   ? ((appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff")
                                   : ((appTheme && appTheme.textSecondary) ? appTheme.textSecondary : "#a3a3a3")
                            font.pixelSize: 11
                            font.weight: root.activeMenu === modelData.id ? Font.DemiBold : Font.Normal
                            font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                        }

                        MouseArea {
                            id: pillMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: root.activeMenu = modelData.id
                        }
                    }
                }

                Item { Layout.fillWidth: true }

                Text {
                    text: "ESC"
                    color: (appTheme && appTheme.textMuted) ? appTheme.textMuted : "#737373"
                    font.pixelSize: 10
                    font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: root.withAlpha(root.tBright, 0.04) }
                    GradientStop { position: 0.5; color: root.withAlpha(root.tBright, 0.18) }
                    GradientStop { position: 1.0; color: root.withAlpha(root.tBright, 0.04) }
                }
            }

            // =================================================================
            // EDIT: Compact 3-column Tile Grid
            // =================================================================
            GridLayout {
                Layout.fillWidth: true
                visible: root.activeMenu === "edit"
                columns: 3
                columnSpacing: 8
                rowSpacing: 8

                Repeater {
                    model: root.editItems
                    delegate: Rectangle {
                        Layout.fillWidth: true
                        height: 64
                        radius: 10
                        clip: true
                        color: "transparent"
                        gradient: Gradient {
                            GradientStop {
                                position: 0.0
                                color: editTileMa.containsMouse
                                       ? root.withAlpha(root.tAccent, 0.20)
                                       : root.withAlpha(root.tBright, 0.08)
                            }
                            GradientStop {
                                position: 1.0
                                color: editTileMa.containsMouse
                                       ? root.withAlpha(root.tBright, 0.08)
                                       : root.withAlpha(root.tBright, 0.02)
                            }
                        }
                        border.color: editTileMa.containsMouse
                                      ? root.withAlpha(root.tAccent, 0.55)
                                      : root.withAlpha(root.tBright, 0.14)
                        border.width: 1
                        scale: editTileMa.pressed ? 0.96 : 1.0
                        Behavior on scale { NumberAnimation { duration: 100 } }

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 4

                            VectorIcon {
                                Layout.alignment: Qt.AlignHCenter
                                name: modelData.icon
                                size: 17
                                color: editTileMa.containsMouse
                                       ? ((appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff")
                                       : ((appTheme && appTheme.textPrimary) ? appTheme.textPrimary : "#d4d4d8")
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.label
                                color: (appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff"
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.shortcut
                                color: (appTheme && appTheme.textMuted) ? appTheme.textMuted : "#a3a3a3"
                                font.pixelSize: 9
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                            }
                        }

                        MouseArea {
                            id: editTileMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.close();
                                root.actionTriggered(modelData.id);
                            }
                        }
                    }
                }
            }

            // =================================================================
            // VIEW: Compact 2-Column Frosted Toggle & Action Grid
            // =================================================================
            GridLayout {
                Layout.fillWidth: true
                visible: root.activeMenu === "view"
                columns: 2
                columnSpacing: 8
                rowSpacing: 6

                Repeater {
                    model: root.viewItems
                    delegate: Rectangle {
                        readonly property bool isToggled: modelData.toggle && root.isToggleActive(modelData.activeKey)
                        Layout.fillWidth: true
                        height: 36
                        radius: 8
                        color: "transparent"
                        gradient: Gradient {
                            GradientStop {
                                position: 0.0
                                color: viewRowMa.containsMouse
                                       ? root.withAlpha(root.tAccent, 0.22)
                                       : (isToggled
                                          ? root.withAlpha(root.tAccent, 0.16)
                                          : root.withAlpha(root.tBright, 0.07))
                            }
                            GradientStop {
                                position: 1.0
                                color: viewRowMa.containsMouse
                                       ? root.withAlpha(root.tBright, 0.09)
                                       : (isToggled
                                          ? root.withAlpha(root.tBright, 0.05)
                                          : root.withAlpha(root.tBright, 0.02))
                            }
                        }
                        border.color: viewRowMa.containsMouse
                                      ? root.withAlpha(root.tAccent, 0.58)
                                      : (isToggled
                                         ? root.withAlpha(root.tAccent, 0.36)
                                         : root.withAlpha(root.tBright, 0.12))
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            VectorIcon {
                                name: modelData.icon
                                size: 14
                                color: (viewRowMa.containsMouse || isToggled)
                                       ? ((appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff")
                                       : ((appTheme && appTheme.textSecondary) ? appTheme.textSecondary : "#d4d4d4")
                            }

                            Text {
                                Layout.fillWidth: true
                                text: modelData.label
                                color: (viewRowMa.containsMouse || isToggled)
                                       ? ((appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff")
                                       : ((appTheme && appTheme.textPrimary) ? appTheme.textPrimary : "#e5e5e5")
                                font.pixelSize: 11
                                font.weight: isToggled ? Font.DemiBold : Font.Normal
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                elide: Text.ElideRight
                            }

                            // Active indicator dot for toggleable panels
                            Rectangle {
                                visible: modelData.toggle
                                width: 6
                                height: 6
                                radius: 3
                                color: isToggled
                                       ? ((appTheme && appTheme.accent) ? appTheme.accent : "#ffffff")
                                       : ((appTheme && appTheme.borderNormal) ? appTheme.borderNormal : "#40ffffff")
                            }

                            Text {
                                visible: !modelData.toggle && modelData.shortcut.length > 0
                                text: modelData.shortcut
                                color: (appTheme && appTheme.textMuted) ? appTheme.textMuted : "#a3a3a3"
                                font.pixelSize: 9
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                            }
                        }

                        MouseArea {
                            id: viewRowMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                if (!modelData.toggle) root.close();
                                root.actionTriggered(modelData.id);
                            }
                        }
                    }
                }
            }

            // =================================================================
            // RUN: Sleek 2-Action Pill Cards
            // =================================================================
            RowLayout {
                Layout.fillWidth: true
                visible: root.activeMenu === "run"
                spacing: 8

                Repeater {
                    model: root.runItems
                    delegate: Rectangle {
                        Layout.fillWidth: true
                        height: 68
                        radius: 10
                        color: "transparent"
                        gradient: Gradient {
                            GradientStop {
                                position: 0.0
                                color: runTileMa.containsMouse
                                       ? root.withAlpha(root.tAccent, 0.22)
                                       : root.withAlpha(root.tBright, 0.08)
                            }
                            GradientStop {
                                position: 1.0
                                color: runTileMa.containsMouse
                                       ? root.withAlpha(root.tBright, 0.09)
                                       : root.withAlpha(root.tBright, 0.02)
                            }
                        }
                        border.color: runTileMa.containsMouse
                                      ? root.withAlpha(root.tAccent, 0.58)
                                      : root.withAlpha(root.tBright, 0.14)
                        border.width: 1
                        scale: runTileMa.pressed ? 0.96 : 1.0
                        Behavior on scale { NumberAnimation { duration: 100 } }

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 5

                            VectorIcon {
                                Layout.alignment: Qt.AlignHCenter
                                name: modelData.icon
                                size: 18
                                color: runTileMa.containsMouse
                                       ? ((appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff")
                                       : ((appTheme && appTheme.textPrimary) ? appTheme.textPrimary : "#e5e5e5")
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.label
                                color: (appTheme && appTheme.textBright) ? appTheme.textBright : "#ffffff"
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.shortcut
                                color: (appTheme && appTheme.textMuted) ? appTheme.textMuted : "#a3a3a3"
                                font.pixelSize: 9
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                            }
                        }

                        MouseArea {
                            id: runTileMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.close();
                                root.actionTriggered(modelData.id);
                            }
                        }
                    }
                }
            }
        }
    }
}
