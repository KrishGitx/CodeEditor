import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15

Rectangle {
    id: root

    property bool explorerActive: true
    property bool extensionsActive: false
    property bool settingsActive: false
    property bool musicActive: false
    property bool aiActive: false
    property bool terminalActive: false

    signal toggleExplorerRequested()
    signal searchRequested()
    signal sourceControlRequested()
    signal extensionsRequested()
    signal musicRequested()
    signal aiRequested()
    signal terminalRequested()
    signal settingsRequested()
    signal generalSettingsRequested()
    signal shortcutsRequested()
    signal snippetsRequested()
    signal commandPaletteRequested()
    signal themesRequested()

    component StyledToolTip: ToolTip {
        id: tt
        delay: 350
        timeout: 5000
        contentItem: Text {
            text: tt.text
            color: (typeof theme !== "undefined" && theme && theme.textPrimary) ? theme.textPrimary : "#e0e0e0"
            font.pixelSize: 11
            font.family: (typeof theme !== "undefined" && theme && theme.fontFamilyUi) ? theme.fontFamilyUi : "Segoe UI, sans-serif"
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            color: (typeof theme !== "undefined" && theme && theme.bgPopup && theme.bgPopup !== "#000000") ? theme.bgPopup : "#202126"
            border.color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#3c3c44"
            border.width: 1
            radius: 5
        }
        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
            NumberAnimation { property: "scale"; from: 0.95; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 60; easing.type: Easing.InQuad }
            NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 60; easing.type: Easing.InQuad }
        }
    }


    width: 48
    color: (typeof theme !== "undefined" && theme) ? theme.bgSurface : "#181818"

    // 1px right border divider
    Rectangle {
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.right: parent.right
        width: 1
        color: (typeof theme !== "undefined" && theme) ? theme.borderSubtle : "#2b2b2b"
        visible: !(typeof theme !== "undefined" && theme && theme.currentTheme === "glass")
    }

    // Top Action Icons
    Column {
        id: topGroup
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

        // 1. Explorer
        Rectangle {
            width: 48
            height: 48
            color: expMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

            Rectangle {
                width: 2
                height: 24
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: theme ? theme.accent : "#0078d4"
                visible: root.explorerActive
            }

            VectorIcon {
                anchors.centerIn: parent
                name: "files"
                size: 20
                strokeWidth: 1.1
                color: root.explorerActive ? (theme ? theme.textBright : "#ffffff") : (expMa.containsMouse ? (theme ? theme.textPrimary : "#e0e0e0") : (theme ? theme.textSecondary : "#858585"))
            }

            StyledToolTip { visible: expMa.containsMouse; text: "Explorer (Ctrl+Shift+E / Ctrl+B)" }

            MouseArea {
                id: expMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleExplorerRequested()
            }
        }

        // 2. Extensions
        Rectangle {
            width: 48
            height: 48
            color: extMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

            Rectangle {
                width: 2
                height: 24
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: theme ? theme.accent : "#0078d4"
                visible: root.extensionsActive
            }

            VectorIcon {
                anchors.centerIn: parent
                name: "puzzle"
                size: 20
                strokeWidth: 1.1
                color: root.extensionsActive ? (theme ? theme.textBright : "#ffffff") : (extMa.containsMouse ? (theme ? theme.textPrimary : "#e0e0e0") : (theme ? theme.textSecondary : "#858585"))
            }

            StyledToolTip { visible: extMa.containsMouse; text: "Extensions (Ctrl+Shift+X)" }

            MouseArea {
                id: extMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.extensionsRequested()
            }
        }

        // 5. AI Workspace
        Rectangle {
            width: 48
            height: 48
            color: aiMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

            Rectangle {
                width: 2
                height: 24
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: theme ? theme.accent : "#0078d4"
                visible: root.aiActive
            }

            VectorIcon {
                anchors.centerIn: parent
                name: "sparkles"
                size: 20
                strokeWidth: 1.1
                color: root.aiActive ? (theme ? theme.textBright : "#ffffff") : (aiMa.containsMouse ? (theme ? theme.textPrimary : "#e0e0e0") : (theme ? theme.textSecondary : "#858585"))
            }

            StyledToolTip { visible: aiMa.containsMouse; text: "Pod AI Workspace" }

            MouseArea {
                id: aiMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.aiRequested()
            }
        }

        // 6. Music Studio
        Rectangle {
            width: 48
            height: 48
            color: musicMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

            Rectangle {
                width: 2
                height: 24
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: theme ? theme.accent : "#0078d4"
                visible: root.musicActive
            }

            VectorIcon {
                anchors.centerIn: parent
                name: "vinyl"
                size: 20
                strokeWidth: 1.1
                color: root.musicActive ? (theme ? theme.textBright : "#ffffff") : (musicMa.containsMouse ? (theme ? theme.textPrimary : "#e0e0e0") : (theme ? theme.textSecondary : "#858585"))
            }

            StyledToolTip { visible: musicMa.containsMouse; text: "Pod Music Player" }

            MouseArea {
                id: musicMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.musicRequested()
            }
        }
    }

    // Bottom Pinned Action Icons
    Column {
        id: bottomGroup
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        spacing: 0

        // Settings
        Rectangle {
            id: settingsBtn
            width: 48
            height: 48
            color: (setMa.containsMouse || settingsDropdownMenu.visible) ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

            Rectangle {
                width: 2
                height: 24
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: theme ? theme.accent : "#0078d4"
                visible: root.settingsActive || settingsDropdownMenu.visible
            }

            VectorIcon {
                anchors.centerIn: parent
                name: "settings"
                size: 20
                strokeWidth: 1.1
                color: (root.settingsActive || settingsDropdownMenu.visible) ? (theme ? theme.textBright : "#ffffff") : (setMa.containsMouse ? (theme ? theme.textPrimary : "#e0e0e0") : (theme ? theme.textSecondary : "#858585"))
            }

            StyledToolTip { visible: setMa.containsMouse && !settingsDropdownMenu.visible; text: "Settings (Ctrl+,)" }

            MouseArea {
                id: setMa
                anchors.fill: parent
                hoverEnabled: true
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                cursorShape: Qt.PointingHandCursor
                onClicked: {
                    if (settingsDropdownMenu.visible) {
                        settingsDropdownMenu.close();
                    } else {
                        settingsDropdownMenu.open();
                    }
                }
            }

            Menu {
                id: settingsDropdownMenu
                x: parent.width + 4
                y: -height + parent.height
                enter: Transition {
                    NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                    NumberAnimation { property: "scale"; from: 0.95; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                }
                exit: Transition {
                    NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 60; easing.type: Easing.InQuad }
                    NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 60; easing.type: Easing.InQuad }
                }
                background: Rectangle {
                    implicitWidth: 230
                    color: (typeof theme !== "undefined" && theme && theme.bgPopup && theme.bgPopup !== "#000000") ? theme.bgPopup : "#221e25"
                    border.color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#4a4a52"
                    border.width: 1
                    radius: 5
                }

                Action {
                    text: "Command Palette...\tCtrl+Shift+P"
                    onTriggered: root.commandPaletteRequested()
                }
                MenuSeparator {
                    contentItem: Rectangle {
                        implicitHeight: 1
                        color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#383838"
                    }
                }
                Action {
                    text: "General\tCtrl+,"
                    onTriggered: root.generalSettingsRequested()
                }
                Action {
                    text: "Extensions\tCtrl+Shift+X"
                    onTriggered: root.extensionsRequested()
                }
                Action {
                    text: "Shortcuts\tCtrl+K Ctrl+S"
                    onTriggered: root.shortcutsRequested()
                }
                Action {
                    text: "Snippets"
                    onTriggered: root.snippetsRequested()
                }
                MenuSeparator {
                    contentItem: Rectangle {
                        implicitHeight: 1
                        color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#383838"
                    }
                }
                Menu {
                    id: themesSubMenu
                    title: "Themes"
                    enter: Transition {
                        NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                        NumberAnimation { property: "scale"; from: 0.95; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
                    }
                    exit: Transition {
                        NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 60; easing.type: Easing.InQuad }
                        NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 60; easing.type: Easing.InQuad }
                    }
                    background: Rectangle {
                        implicitWidth: 190
                        color: (typeof theme !== "undefined" && theme && theme.bgPopup && theme.bgPopup !== "#000000") ? theme.bgPopup : "#221e25"
                        border.color: (typeof theme !== "undefined" && theme && theme.borderSubtle) ? theme.borderSubtle : "#4a4a52"
                        border.width: 1
                        radius: 5
                    }
                    Instantiator {
                        model: (typeof theme !== "undefined" && theme && theme.availableThemes) ? theme.availableThemes : []
                        onObjectAdded: function(index, object) { themesSubMenu.insertItem(index, object); }
                        onObjectRemoved: function(index, object) { themesSubMenu.removeItem(object); }
                        delegate: MenuItem {
                            id: themeSubItem
                            implicitHeight: 28
                            implicitWidth: 190
                            text: (modelData && modelData.name) ? modelData.name : ""
                            onTriggered: {
                                if (typeof theme !== "undefined" && theme && modelData) {
                                    theme.setTheme(modelData.id);
                                }
                            }
                            contentItem: RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 8
                                Text {
                                    Layout.fillWidth: true
                                    text: themeSubItem.text
                                    color: themeSubItem.highlighted ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                    font.pixelSize: 12
                                    font.family: (typeof theme !== "undefined" && theme && theme.fontFamilyUi) ? theme.fontFamilyUi : "Segoe UI, sans-serif"
                                    font.bold: (typeof theme !== "undefined" && theme && theme.currentTheme === (modelData ? modelData.id : ""))
                                    verticalAlignment: Text.AlignVCenter
                                }
                                Text {
                                    text: (typeof theme !== "undefined" && theme && theme.currentTheme === (modelData ? modelData.id : "")) ? "✓" : ""
                                    color: theme ? theme.accent : "#38bdf8"
                                    font.pixelSize: 12
                                    font.bold: true
                                    verticalAlignment: Text.AlignVCenter
                                    visible: text.length > 0
                                }
                            }
                            background: Rectangle {
                                anchors.fill: parent
                                anchors.margins: 1
                                radius: 3
                                color: themeSubItem.highlighted ? (theme ? theme.bgSelected : "#04395e") : "transparent"
                            }
                        }
                    }
                }

                delegate: MenuItem {
                    id: mi
                    implicitHeight: 28
                    implicitWidth: 230
                    contentItem: RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8
                        Text {
                            Layout.fillWidth: true
                            text: mi.text.split("\t")[0]
                            color: mi.highlighted ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                            font.pixelSize: 12
                            font.family: (typeof theme !== "undefined" && theme && theme.fontFamilyUi) ? theme.fontFamilyUi : "Segoe UI, sans-serif"
                            verticalAlignment: Text.AlignVCenter
                        }
                        Text {
                            text: mi.subMenu ? "›" : (mi.text.indexOf("\t") !== -1 ? mi.text.split("\t")[1] : "")
                            color: mi.highlighted ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#858585")
                            font.pixelSize: mi.subMenu ? 14 : 11
                            font.family: (typeof theme !== "undefined" && theme && theme.fontFamilyUi) ? theme.fontFamilyUi : "Segoe UI, sans-serif"
                            verticalAlignment: Text.AlignVCenter
                            visible: mi.subMenu || text.length > 0
                        }
                    }
                    background: Rectangle {
                        anchors.fill: parent
                        anchors.margins: 1
                        radius: 3
                        color: mi.highlighted ? (theme ? theme.bgSelected : "#04395e") : "transparent"
                    }
                }
            }
        }
    }
}

