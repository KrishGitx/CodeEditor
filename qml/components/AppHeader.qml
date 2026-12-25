import QtQuick 2.15
import QtQuick.Window 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "."

Rectangle {
    id: root

    property string activeProjectName: ""
    property string activeFilePath: ""
    property string activeFileName: ""
    property bool isDirty: false
    property bool isMaximized: false
    property bool explorerVisible: true
    property bool terminalVisible: false
    property bool aiVisible: false
    property bool fileLauncherOpen: false
    property string activePopoverMenu: ""
    property var theme: (typeof appTheme !== "undefined" && appTheme) ? appTheme : null
    readonly property bool anyMenuOpen: fileLauncherOpen || activePopoverMenu !== ""

    signal fileLauncherRequested()
    signal menuPopoverRequested(string menuName, real anchorX)
    signal newFileRequested()
    signal openFileRequested()
    signal openFolderRequested()
    signal openRecentRequested(string folderPath)
    signal saveRequested()
    signal saveAsRequested()
    signal closeTabRequested()
    signal toggleExplorerRequested()
    signal toggleTerminalRequested()
    signal toggleAiRequested()
    signal toggleMusicRequested()
    signal toggleZenRequested()
    signal toggleSplitEditorRequested()
    signal findRequested()
    signal replaceRequested()
    signal formatRequested()
    signal undoRequested()
    signal redoRequested()
    signal settingsRequested()
    signal extensionsRequested()
    signal openWebPreviewRequested()
    signal openColorPickerRequested()
    signal toggleWhiteboardRequested()
    signal runFileRequested()
    signal presetSelected(string presetName)
    signal themeSelected(string themeName)

    readonly property var fileMenuOptions: [
        { type: "item", label: "New File", shortcut: "Ctrl+N", actionId: "newFile" },
        { type: "item", label: "Open File...", shortcut: "Ctrl+O", actionId: "openFile" },
        { type: "item", label: "Open Folder...", shortcut: "Ctrl+Shift+O", actionId: "openFolder" },
        { type: "recent_submenu", label: "Open Recent" },
        { type: "separator" },
        { type: "item", label: "Save", shortcut: "Ctrl+S", actionId: "save" },
        { type: "item", label: "Save As...", shortcut: "Ctrl+Shift+S", actionId: "saveAs" },
        { type: "separator" },
        { type: "item", label: "Close Tab", shortcut: "Ctrl+W", actionId: "closeTab" },
        { type: "item", label: "Exit", shortcut: "Alt+F4", actionId: "exit" }
    ]

    readonly property var editMenuOptions: [
        { type: "item", label: "Undo", shortcut: "Ctrl+Z", actionId: "undo" },
        { type: "item", label: "Redo", shortcut: "Ctrl+Y", actionId: "redo" },
        { type: "separator" },
        { type: "item", label: "Find", shortcut: "Ctrl+F", actionId: "find" },
        { type: "item", label: "Replace", shortcut: "Ctrl+H", actionId: "replace" },
        { type: "item", label: "Format Document", shortcut: "Shift+Alt+F", actionId: "format" }
    ]

    readonly property var viewMenuOptions: [
        { type: "item", label: "Live Web Preview", shortcut: "Ctrl+Shift+V", actionId: "webPreview" },
        { type: "item", label: "Architecture Whiteboard", shortcut: "Ctrl+Alt+W", actionId: "whiteboard" },
        { type: "item", label: "Split Editor Side-by-Side", shortcut: "Ctrl+\\", actionId: "splitEditor" },
        { type: "item", label: "Inline Color Picker", shortcut: "Ctrl+Shift+C", actionId: "colorPicker" },
        { type: "separator" },
        { type: "item", label: "Toggle Explorer", shortcut: "Ctrl+B", actionId: "toggleExplorer" },
        { type: "item", label: "Toggle Terminal", shortcut: "Ctrl+`", actionId: "toggleTerminal" },
        { type: "item", label: "Toggle AI Panel", shortcut: "", actionId: "toggleAi" },
        { type: "item", label: "Toggle Music Panel", shortcut: "", actionId: "toggleMusic" },
        { type: "item", label: "Zen Mode", shortcut: "Ctrl+Shift+Z", actionId: "toggleZen" },
        { type: "separator" },
        { type: "item", label: "Extensions...", shortcut: "Ctrl+Shift+X", actionId: "extensions" },
        { type: "item", label: "Preferences...", shortcut: "Ctrl+,", actionId: "settings" }
    ]

    readonly property var runMenuOptions: [
        { type: "item", label: "Run Active File", shortcut: "F5", actionId: "runFile" },
        { type: "item", label: "Open Terminal", shortcut: "Ctrl+`", actionId: "toggleTerminal" }
    ]

    function dispatchMenuAction(actionId) {
        if (actionId === "newFile") root.newFileRequested();
        else if (actionId === "openFile") root.openFileRequested();
        else if (actionId === "openFolder") root.openFolderRequested();
        else if (actionId === "save") root.saveRequested();
        else if (actionId === "saveAs") root.saveAsRequested();
        else if (actionId === "closeTab") root.closeTabRequested();
        else if (actionId === "exit") Qt.quit();
        else if (actionId === "undo") root.undoRequested();
        else if (actionId === "redo") root.redoRequested();
        else if (actionId === "find") root.findRequested();
        else if (actionId === "replace") root.replaceRequested();
        else if (actionId === "format") root.formatRequested();
        else if (actionId === "webPreview") root.openWebPreviewRequested();
        else if (actionId === "whiteboard") root.toggleWhiteboardRequested();
        else if (actionId === "splitEditor") root.toggleSplitEditorRequested();
        else if (actionId === "colorPicker") root.openColorPickerRequested();
        else if (actionId === "toggleExplorer") root.toggleExplorerRequested();
        else if (actionId === "toggleTerminal") root.toggleTerminalRequested();
        else if (actionId === "toggleAi") root.toggleAiRequested();
        else if (actionId === "toggleMusic") root.toggleMusicRequested();
        else if (actionId === "toggleZen") root.toggleZenRequested();
        else if (actionId === "extensions") root.extensionsRequested();
        else if (actionId === "settings") root.settingsRequested();
        else if (actionId === "runFile") root.runFileRequested();
    }

    height: 32
    color: "transparent"
    radius: 10

    // Single seamless header fill (rounded top corners, square bottom corners — no overlapping alpha)
    Rectangle {
        anchors.fill: parent
        color: theme ? theme.bgHeader : "#181818"
        topLeftRadius: root.radius
        topRightRadius: root.radius
        bottomLeftRadius: 0
        bottomRightRadius: 0
    }

    // Bottom single border line separating header from workspace
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        radius: 0.5
        color: theme ? theme.borderSubtle : "#282828"
    }

    // Window Dragging Handling with Native Windows Aero Snap
    MouseArea {
        id: dragArea
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton

        onPressed: function(mouse) {
            var win = root.Window.window;
            if (win && win.startSystemMove) {
                win.startSystemMove();
            }
        }

        onDoubleClicked: function(mouse) {
            var win = (root.Window && root.Window.window) ? root.Window.window : null;
            if (typeof backend !== "undefined" && backend && backend.toggle_maximize_window) {
                backend.toggle_maximize_window();
            } else if (win) {
                if (win.visibility === Window.Maximized || win.visibility === Window.FullScreen || root.isMaximized) {
                    win.showNormal();
                } else {
                    win.showMaximized();
                }
            }
        }
    }

    RowLayout {
        anchors.fill: parent
        anchors.leftMargin: 10
        anchors.rightMargin: 6
        spacing: 4

        // 1. POD Studio Branding
        Text {
            text: "Pod Studio"
            color: theme ? theme.textPrimary : "#cccccc"
            font.pixelSize: 12
            font.bold: true
            font.family: theme ? theme.fontFamilyUi : "sans-serif"
            Layout.rightMargin: 6
        }

        // 2. Main Desktop Menu Bar
        Row {
            spacing: 2
            z: 10

            // File Launcher Trigger (Photoshop / Premiere Pro style Start Hub)
            Rectangle {
                id: fileBtn
                width: fileText.contentWidth + 14
                height: 24
                radius: theme ? theme.radiusSm : 2
                color: root.fileLauncherOpen ? (theme ? theme.bgSurfaceActive : "#37373d") : (fileMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                Text {
                    id: fileText
                    anchors.centerIn: parent
                    text: "File"
                    color: theme ? theme.textPrimary : "#cccccc"
                    font.pixelSize: 12
                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                }

                MouseArea {
                    id: fileMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.fileLauncherRequested()
                }
            }

            // Edit Popover Trigger
            Rectangle {
                id: editBtn
                width: editText.contentWidth + 14
                height: 24
                radius: theme ? theme.radiusSm : 2
                color: root.activePopoverMenu === "edit" ? (theme ? theme.bgSurfaceActive : "#37373d") : (editMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                Text {
                    id: editText
                    anchors.centerIn: parent
                    text: "Edit"
                    color: theme ? theme.textPrimary : "#cccccc"
                    font.pixelSize: 12
                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                }

                MouseArea {
                    id: editMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        var pt = editBtn.mapToItem(root, 0, 0);
                        root.menuPopoverRequested("edit", pt.x);
                    }
                }
            }

            // View Popover Trigger
            Rectangle {
                id: viewBtn
                width: viewText.contentWidth + 14
                height: 24
                radius: theme ? theme.radiusSm : 2
                color: root.activePopoverMenu === "view" ? (theme ? theme.bgSurfaceActive : "#37373d") : (viewMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                Text {
                    id: viewText
                    anchors.centerIn: parent
                    text: "View"
                    color: theme ? theme.textPrimary : "#cccccc"
                    font.pixelSize: 12
                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                }

                MouseArea {
                    id: viewMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        var pt = viewBtn.mapToItem(root, 0, 0);
                        root.menuPopoverRequested("view", pt.x);
                    }
                }
            }

            // Run Popover Trigger
            Rectangle {
                id: runBtn
                width: runText.contentWidth + 14
                height: 24
                radius: theme ? theme.radiusSm : 2
                color: root.activePopoverMenu === "run" ? (theme ? theme.bgSurfaceActive : "#37373d") : (runMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

                Text {
                    id: runText
                    anchors.centerIn: parent
                    text: "Run"
                    color: theme ? theme.textPrimary : "#cccccc"
                    font.pixelSize: 12
                    font.family: theme ? theme.fontFamilyUi : "sans-serif"
                }

                MouseArea {
                    id: runMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        var pt = runBtn.mapToItem(root, 0, 0);
                        root.menuPopoverRequested("run", pt.x);
                    }
                }
            }
        }

        // Center Title (Active file or empty)
        Item {
            Layout.fillWidth: true
            height: parent.height

             Text {
                 anchors.centerIn: parent
                 width: Math.min(implicitWidth, Math.max(0, parent.width - 20))
                 visible: parent.width > 100
                     text: root.activeFileName ? (root.activeFileName + (root.isDirty ? " *" : "") + " - Pod Studio") : "Pod Studio"
                 color: theme ? theme.textMuted : "#656565"
                 font.pixelSize: 11
                 font.family: theme ? theme.fontFamilyUi : "sans-serif"
                 elide: Text.ElideMiddle
             }
        }

        // 3. Right Header Actions & Window Controls
        RowLayout {
            spacing: 2
            z: 10

            // 1. Toggle Primary Side Bar (Left Explorer)
            LayoutToggleButton {
                panel: "left"
                active: root.explorerVisible
                toolTipText: "Toggle Primary Side Bar (Ctrl+B)"
                onClicked: root.toggleExplorerRequested()
            }

            // 2. Toggle Panel (Bottom Terminal)
            LayoutToggleButton {
                panel: "bottom"
                active: root.terminalVisible
                toolTipText: "Toggle Panel (Ctrl+`)"
                onClicked: root.toggleTerminalRequested()
            }

            // 3. Toggle Secondary Side Bar (Right AI Workspace)
            LayoutToggleButton {
                panel: "right"
                active: root.aiVisible
                toolTipText: "Toggle Secondary Side Bar"
                onClicked: root.toggleAiRequested()
            }

            Item { width: 4; height: 1 }

            // Minimize
            Rectangle {
                width: 32
                height: 28
                radius: (theme && theme.currentTheme === "glass") ? 6 : 2
                color: minMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                VectorIcon {
                    anchors.centerIn: parent
                    name: "minimize"
                    size: 10
                    color: theme ? theme.textSecondary : "#858585"
                }

                MouseArea {
                    id: minMa
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        var win = (root.Window && root.Window.window) ? root.Window.window : null;
                        if (win) win.showMinimized();
                    }
                }
            }

            // Maximize / Restore
            Rectangle {
                width: 32
                height: 28
                radius: (theme && theme.currentTheme === "glass") ? 6 : 2
                color: maxMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                VectorIcon {
                    anchors.centerIn: parent
                    name: root.isMaximized ? "restore" : "maximize"
                    size: 10
                    color: theme ? theme.textSecondary : "#858585"
                }

                ToolTip.visible: maxMa.containsMouse
                ToolTip.text: root.isMaximized ? "Restore" : "Maximize"

                MouseArea {
                    id: maxMa
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        var win = (root.Window && root.Window.window) ? root.Window.window : null;
                        if (typeof backend !== "undefined" && backend && backend.toggle_maximize_window) {
                            backend.toggle_maximize_window();
                        } else if (win) {
                            if (win.visibility === Window.Maximized || win.visibility === Window.FullScreen || root.isMaximized) {
                                win.showNormal();
                            } else {
                                win.showMaximized();
                            }
                        }
                    }
                }
            }

            // Close Application
            Rectangle {
                width: 36
                height: 28
                radius: (theme && theme.currentTheme === "glass") ? 6 : 2
                color: closeAppMa.containsMouse ? (theme ? theme.error : "#f14c4c") : "transparent"

                VectorIcon {
                    anchors.centerIn: parent
                    name: "close"
                    size: 11
                    color: closeAppMa.containsMouse ? "#ffffff" : (theme ? theme.textSecondary : "#858585")
                }

                MouseArea {
                    id: closeAppMa
                    anchors.fill: parent
                    hoverEnabled: true
                    onClicked: {
                        var win = (root.Window && root.Window.window) ? root.Window.window : null;
                        if (win) {
                            win.close();
                        } else {
                            Qt.quit();
                        }
                    }
                }
            }
        }
    }
}
