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

    // Subtle drop shadow
    Rectangle {
        x: popoverCard.x - 4
        y: popoverCard.y - 2
        width: popoverCard.width + 8
        height: popoverCard.height + 10
        radius: popoverCard.radius + 3
        color: "#55000000"
        visible: root.visible
    }

    // Compact Frosted-Glass Action Dock
    Rectangle {
        id: popoverCard

        readonly property int targetWidth: root.activeMenu === "view" ? 440 : (root.activeMenu === "edit" ? 390 : 280)
        width: Math.min(root.width - 24, targetWidth)
        height: contentCol.implicitHeight + 24
        x: Math.max(12, Math.min(root.width - width - 12, root.anchorX - 16))
        y: root.visible ? root.topMargin : (root.topMargin - 8)
        radius: 14
        clip: true
        color: Qt.rgba(0.08, 0.08, 0.08, 0.88)
        border.color: "#32ffffff"
        border.width: 1
        opacity: root.visible ? 1.0 : 0.0

        Behavior on y { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
        Behavior on opacity { NumberAnimation { duration: 120; easing.type: Easing.OutQuad } }
        Behavior on width { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }

        // Grain texture using noise.png
        Image {
            anchors.fill: parent
            source: Qt.resolvedUrl("../noise.png")
            fillMode: Image.Tile
            opacity: 0.06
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
                        color: root.activeMenu === modelData.id
                               ? "#24ffffff"
                               : (pillMa.containsMouse ? "#14ffffff" : "transparent")
                        border.color: root.activeMenu === modelData.id ? "#48ffffff" : "transparent"
                        border.width: 1

                        Text {
                            id: pillTxt
                            anchors.centerIn: parent
                            text: modelData.label
                            color: root.activeMenu === modelData.id ? "#ffffff" : "#a3a3a3"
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
                    color: "#737373"
                    font.pixelSize: 10
                    font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                }
            }

            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: "#1effffff"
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
                        color: editTileMa.containsMouse ? "#20ffffff" : "#10ffffff"
                        border.color: editTileMa.containsMouse ? "#60ffffff" : "#20ffffff"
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
                                color: editTileMa.containsMouse ? "#ffffff" : "#d4d4d8"
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.label
                                color: "#ffffff"
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.shortcut
                                color: "#a3a3a3"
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
                        color: viewRowMa.containsMouse
                               ? "#20ffffff"
                               : (isToggled ? "#16ffffff" : "#0cffffff")
                        border.color: viewRowMa.containsMouse
                                      ? "#58ffffff"
                                      : (isToggled ? "#38ffffff" : "#18ffffff")
                        border.width: 1

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            VectorIcon {
                                name: modelData.icon
                                size: 14
                                color: (viewRowMa.containsMouse || isToggled) ? "#ffffff" : "#d4d4d4"
                            }

                            Text {
                                Layout.fillWidth: true
                                text: modelData.label
                                color: (viewRowMa.containsMouse || isToggled) ? "#ffffff" : "#e5e5e5"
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
                                color: isToggled ? "#ffffff" : "#40ffffff"
                            }

                            Text {
                                visible: !modelData.toggle && modelData.shortcut.length > 0
                                text: modelData.shortcut
                                color: "#a3a3a3"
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
                        color: runTileMa.containsMouse ? "#20ffffff" : "#10ffffff"
                        border.color: runTileMa.containsMouse ? "#60ffffff" : "#20ffffff"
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
                                color: runTileMa.containsMouse ? "#ffffff" : "#e5e5e5"
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.label
                                color: "#ffffff"
                                font.pixelSize: 11
                                font.weight: Font.DemiBold
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                            }

                            Text {
                                Layout.alignment: Qt.AlignHCenter
                                text: modelData.shortcut
                                color: "#a3a3a3"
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
