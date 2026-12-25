import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import "."

Rectangle {
    id: root

    property var tabModel: null
    property int activeIndex: 0
    property bool isSplit: false
    property bool isMaximized: false
    property var theme: (typeof appTheme !== "undefined" && appTheme) ? appTheme : null
    property int iconThemeVersion: 0
    property bool isTabDragging: false
    property real dragGhostX: 0
    property string dragGhostTitle: ""

    Connections {
        target: typeof extensionManager !== "undefined" ? extensionManager : null
        ignoreUnknownSignals: true
        function onIconThemeChanged() {
            root.iconThemeVersion++;
        }
    }

    signal tabSelected(int index)
    signal tabClosed(int index)
    signal tabMoved(int fromIndex, int toIndex)
    signal newTabRequested()
    signal splitEditorRequested()
    signal toggleMaximizeRequested()
    signal closeOtherTabsRequested(int index)
    signal closeTabsToTheRightRequested(int index)
    signal closeAllTabsRequested()
    signal closeSavedTabsRequested()
    signal copyTabPathRequested(int index)
    signal revealTabInExplorerRequested(int index)

    height: 30
    color: theme ? theme.bgHeader : "#181818"

    // Floating Tab Drag Indicator (hand holding file icon + title)
    Rectangle {
        id: tabDragGhost
        visible: root.isTabDragging
        x: Math.max(4, Math.min(root.width - width - 4, root.dragGhostX - width * 0.5))
        y: 3
        height: 24
        width: ghostRow.implicitWidth + 16
        radius: 5
        z: 200
        color: theme ? theme.bgPopup : "#252526"
        border.color: theme ? theme.accent : "#38bdf8"
        border.width: 1
        opacity: 0.94

        RowLayout {
            id: ghostRow
            anchors.centerIn: parent
            spacing: 5

            VectorIcon {
                name: "hand"
                size: 12
                color: theme ? theme.accent : "#38bdf8"
            }

            VectorIcon {
                name: "file"
                size: 12
                color: theme ? theme.textBright : "#ffffff"
            }

            Text {
                text: root.dragGhostTitle
                color: theme ? theme.textBright : "#ffffff"
                font.pixelSize: 11
                font.bold: true
                font.family: theme ? theme.fontFamilyUi : "sans-serif"
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }

    // Single bottom border line with rounded ends
    Rectangle {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        radius: 0.5
        color: theme ? theme.borderSubtle : "#282828"
    }

    Flickable {
        id: tabScrollView
        anchors.left: parent.left
        anchors.right: actionsRow.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        clip: true
        interactive: false
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: tabsRow.width
        contentHeight: height

        WheelHandler {
            target: null
            onWheel: function(event) {
                if (tabScrollView.contentWidth <= tabScrollView.width) return;
                var delta = event.angleDelta.y !== 0 ? event.angleDelta.y : event.angleDelta.x;
                var maxX = Math.max(0, tabScrollView.contentWidth - tabScrollView.width);
                tabScrollView.contentX = Math.max(0, Math.min(maxX, tabScrollView.contentX - (delta * 0.6)));
                event.accepted = true;
            }
        }

        Row {
            id: tabsRow
            height: tabScrollView.height
            spacing: 1

            Repeater {
                model: root.tabModel

                delegate: Rectangle {
                    id: tabItem
                    height: root.height - 1
                    width: Math.min(190, Math.max(90, tabTitleText.implicitWidth + 46))
                    color: index === root.activeIndex
                           ? (theme ? theme.bgSurfaceActive : "#2a2d2e")
                           : (tabMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#252526") : "transparent")

                    readonly property bool isNonSavableTab: Boolean(model.isSettings || model.languageId === "settings" || model.isExtensionDetails || model.isCustomExtensionTab || model.languageId === "extension" || model.isWebPreview || model.languageId === "webpreview")
                    readonly property bool isDirty: !isNonSavableTab && model.isDirty === true
                    readonly property bool isHovered: tabMa.containsMouse || closeTabMa.containsMouse

                    // Right tab divider line with rounded ends
                    Rectangle {
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.topMargin: 4
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 4
                        width: 1
                        radius: 0.5
                        color: theme ? theme.borderSubtle : "#282828"
                        visible: index !== root.activeIndex && (index + 1) !== root.activeIndex
                    }

                    // Top active line with rounded ends
                    Rectangle {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 2
                        radius: 1
                        color: theme ? theme.accent : "#0078d4"
                        visible: index === root.activeIndex
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 6
                        spacing: 6

                        // File Icon
                        Item {
                            id: tabIconBox
                            width: 14
                            height: 14
                            Layout.alignment: Qt.AlignVCenter
                            readonly property bool isSpecialTab: Boolean(model.isSettings || model.languageId === "settings" || model.isExtensionDetails || model.isCustomExtensionTab || model.languageId === "extension" || model.isWhiteboard || model.languageId === "whiteboard" || model.isWebPreview || model.languageId === "webpreview")
                            readonly property int themeVer: root.iconThemeVersion
                            readonly property string tabSvgUrl: {
                                var _ = themeVer;
                                if (isSpecialTab || typeof extensionManager === "undefined" || !extensionManager) return "";
                                return extensionManager.get_file_icon(model.path || model.title || "") || "";
                            }

                            Image {
                                id: tabSvgIcon
                                anchors.centerIn: parent
                                width: 14
                                height: 14
                                source: tabIconBox.tabSvgUrl
                                sourceSize.width: 14
                                sourceSize.height: 14
                                fillMode: Image.PreserveAspectFit
                                visible: tabIconBox.tabSvgUrl !== "" && status === Image.Ready
                                asynchronous: true
                                smooth: true
                            }

                            VectorIcon {
                                anchors.centerIn: parent
                                visible: !tabSvgIcon.visible
                                name: (model.isSettings || model.languageId === "settings") ? "settings" : ((model.isExtensionDetails || model.isCustomExtensionTab || model.languageId === "extension") ? "puzzle" : ((model.isWhiteboard || model.languageId === "whiteboard") ? "board" : ((model.isWebPreview || model.languageId === "webpreview") ? "sparkles" : "file")))
                                size: 11
                                color: index === root.activeIndex ? (theme ? theme.accent : "#0078d4") : (theme ? theme.textMuted : "#656565")
                            }
                        }

                        // Tab Title
                        Text {
                            id: tabTitleText
                            text: model.title || "Untitled"
                            color: index === root.activeIndex ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                            font.pixelSize: 12
                            font.family: theme ? theme.fontFamilyUi : "Segoe UI, sans-serif"
                            font.italic: tabItem.isDirty
                            elide: Text.ElideRight
                            Layout.fillWidth: true
                        }

                        // Close Button / Unsaved Dirty Dot Indicator (VS Code Style)
                        Rectangle {
                            width: 16
                            height: 16
                            radius: 2
                            color: closeTabMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"

                            // 1. Unsaved dirty circle indicator (shown when modified and not hovered)
                            Rectangle {
                                anchors.centerIn: parent
                                width: 7
                                height: 7
                                radius: 3.5
                                color: theme ? theme.textBright : "#ffffff"
                                opacity: 0.85
                                visible: tabItem.isDirty && !tabItem.isHovered
                            }

                            // 2. Close 'x' icon (shown when hovered or when file is clean)
                            VectorIcon {
                                anchors.centerIn: parent
                                name: "close"
                                size: 8
                                color: closeTabMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#656565")
                                visible: !tabItem.isDirty || tabItem.isHovered
                            }

                            MouseArea {
                                id: closeTabMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.tabClosed(index);
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: tabMa
                        anchors.fill: parent
                        hoverEnabled: true
                        preventStealing: true
                        cursorShape: isDraggingTab ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                        z: -1
                        property real dragStartX: 0
                        property bool isDraggingTab: false

                        onPressed: function(mouse) {
                            if (mouse.button === Qt.LeftButton) {
                                dragStartX = mapToItem(tabsRow, mouse.x, 0).x;
                                isDraggingTab = false;
                            }
                        }

                        onPositionChanged: function(mouse) {
                            if (pressed && (mouse.buttons & Qt.LeftButton) && root.tabModel && root.tabModel.count > 1) {
                                var curX = mapToItem(tabsRow, mouse.x, 0).x;
                                var dx = curX - dragStartX;
                                if (!isDraggingTab && Math.abs(dx) > 10) {
                                    isDraggingTab = true;
                                    root.isTabDragging = true;
                                    root.dragGhostTitle = model.title || "File";
                                    root.tabSelected(index);
                                }
                                if (isDraggingTab) {
                                    root.dragGhostX = mapToItem(root, mouse.x, 0).x;
                                    if (dx > tabItem.width * 0.55 && index < root.tabModel.count - 1) {
                                        root.tabMoved(index, index + 1);
                                        dragStartX = curX;
                                    } else if (dx < -tabItem.width * 0.55 && index > 0) {
                                        root.tabMoved(index, index - 1);
                                        dragStartX = curX;
                                    }
                                }
                            }
                        }

                        onClicked: function(mouse) {
                            if (isDraggingTab) {
                                isDraggingTab = false;
                                root.isTabDragging = false;
                                return;
                            }
                            if (mouse.button === Qt.LeftButton) {
                                root.tabSelected(index);
                            } else if (mouse.button === Qt.MiddleButton) {
                                root.tabClosed(index);
                            } else if (mouse.button === Qt.RightButton) {
                                var pt = tabMa.mapToItem(root, mouse.x, mouse.y);
                                tabContextMenu.openAt(pt.x, pt.y, index, model.path || "", model.title || "", model.isDirty === true);
                            }
                        }

                        onReleased: {
                            isDraggingTab = false;
                            root.isTabDragging = false;
                        }
                        onCanceled: {
                            isDraggingTab = false;
                            root.isTabDragging = false;
                        }
                    }
                }
            }
        }
    }

    // Left Overflow Shadow Drop-Off (indicates more tabs scrolled off to the left)
    Item {
        id: leftOverflowFade
        anchors.left: tabScrollView.left
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 1
        width: 38
        z: 10
        opacity: tabScrollView.contentX > 1 ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
        }

        // Smooth edge fade into header color
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(root.color.r, root.color.g, root.color.b, 1.0) }
                GradientStop { position: 0.42; color: Qt.rgba(root.color.r, root.color.g, root.color.b, 0.78) }
                GradientStop { position: 1.0; color: Qt.rgba(root.color.r, root.color.g, root.color.b, 0.0) }
            }
        }

        // Subtle recessed drop-shadow edge
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 12
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.34) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.0) }
            }
        }
    }

    // Right Overflow Shadow Drop-Off (indicates more tabs off to the right)
    Item {
        id: rightOverflowFade
        anchors.right: tabScrollView.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 1
        width: 42
        z: 10
        opacity: (tabScrollView.contentWidth - tabScrollView.width - tabScrollView.contentX) > 1 ? 1.0 : 0.0
        visible: opacity > 0.01

        Behavior on opacity {
            NumberAnimation { duration: 120; easing.type: Easing.OutQuad }
        }

        // Smooth edge fade into header color
        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(root.color.r, root.color.g, root.color.b, 0.0) }
                GradientStop { position: 0.56; color: Qt.rgba(root.color.r, root.color.g, root.color.b, 0.80) }
                GradientStop { position: 1.0; color: Qt.rgba(root.color.r, root.color.g, root.color.b, 1.0) }
            }
        }

        // Subtle cast shadow separating scrolling tabs from fixed action buttons
        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 12
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.0) }
                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.38) }
            }
        }

        // Hairline edge cue next to action buttons while overflowing right
        Rectangle {
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.topMargin: 5
            anchors.bottomMargin: 5
            width: 1
            color: theme ? theme.borderSubtle : "#303030"
        }
    }

    // Action Buttons Row (New Tab + Split Editor)
    Row {
        id: actionsRow
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        anchors.rightMargin: 4
        spacing: 2

        // Split Editor Button
        Rectangle {
            id: splitBtn
            width: 24
            height: 24
            radius: (theme && theme.currentTheme === "glass") ? 6 : 2
            color: root.isSplit ? (theme ? theme.bgSurfaceActive : "#37373d") : (splitMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

            VectorIcon {
                anchors.centerIn: parent
                name: "split-horizontal"
                size: 12
                color: root.isSplit ? (theme ? theme.accent : "#0078d4") : (splitMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textSecondary : "#858585"))
            }

            ToolTip.visible: splitMa.containsMouse
            ToolTip.text: root.isSplit ? "Close Split Editor (Ctrl+\\)" : "Split Editor Right (Ctrl+\\)"

            MouseArea {
                id: splitMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.splitEditorRequested()
            }
        }

        // Maximize / Restore Editor Button
        Rectangle {
            id: maxEditorBtn
            width: 24
            height: 24
            radius: (theme && theme.currentTheme === "glass") ? 6 : 2
            color: root.isMaximized ? (theme ? theme.bgSurfaceActive : "#37373d") : (maxEditorMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent")

            VectorIcon {
                anchors.centerIn: parent
                name: root.isMaximized ? "restore" : "maximize"
                size: 11
                color: root.isMaximized ? (theme ? theme.accent : "#0078d4") : (maxEditorMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textSecondary : "#858585"))
            }

            ToolTip.visible: maxEditorMa.containsMouse
            ToolTip.text: root.isMaximized ? "Restore Editor Group" : "Maximize Editor Group"

            MouseArea {
                id: maxEditorMa
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.toggleMaximizeRequested()
            }
        }
    }

    // =========================================================================
    // TAB RIGHT-CLICK CONTEXT MENU (VS Code Native Style)
    // =========================================================================
    Popup {
        id: tabContextMenu
        objectName: "tabContextMenu"
        width: 180
        padding: 4
        modal: false
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        enter: Transition {
            NumberAnimation { property: "opacity"; from: 0.0; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
            NumberAnimation { property: "scale"; from: 0.95; to: 1.0; duration: 75; easing.type: Easing.OutQuad }
        }
        exit: Transition {
            NumberAnimation { property: "opacity"; from: 1.0; to: 0.0; duration: 60; easing.type: Easing.InQuad }
            NumberAnimation { property: "scale"; from: 1.0; to: 0.96; duration: 60; easing.type: Easing.InQuad }
        }

        property int targetIndex: -1
        property string targetPath: ""
        property string targetTitle: ""
        property bool targetIsDirty: false

        background: Rectangle {
            id: tabContextMenuBg
            readonly property color baseColor: (typeof theme !== "undefined" && theme && theme.bgPopup)
                ? theme.bgPopup
                : ((typeof theme !== "undefined" && theme && theme.bgSurface) ? theme.bgSurface : "#14161a")
            color: Qt.rgba(baseColor.r, baseColor.g, baseColor.b, 0.35)
            border.color: (typeof theme !== "undefined" && theme && theme.borderNormal)
                ? Qt.rgba(theme.borderNormal.r, theme.borderNormal.g, theme.borderNormal.b, 0.45)
                : Qt.rgba(1, 1, 1, 0.16)
            border.width: 1
            radius: 6
            clip: true

            // 4-edge inner shadow / vignette
            Rectangle {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 22
                gradient: Gradient {
                    GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.12) }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }
            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: 22
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.16) }
                }
            }
            Rectangle {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                width: 22
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: Qt.rgba(0, 0, 0, 0.14) }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }
            Rectangle {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                width: 22
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.14) }
                }
            }
        }

        function openAt(targetX, targetY, idx, path, title, isDirty) {
            targetIndex = idx;
            targetPath = path || "";
            targetTitle = title || "";
            targetIsDirty = isDirty || false;

            tabContextMenu.x = Math.max(4, Math.min(root.width - tabContextMenu.width - 6, targetX));
            tabContextMenu.y = Math.max(4, Math.min(root.height + 250, targetY + 12));
            tabContextMenu.open();
        }

        contentItem: ColumnLayout {
            spacing: 2

            // 1. Close
            Rectangle {
                Layout.fillWidth: true
                height: 24
                radius: 2
                color: closeMnuMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    Text {
                        text: "Close"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                    Text {
                        text: "Ctrl+W"
                        color: theme ? theme.textMuted : "#656565"
                        font.pixelSize: 11
                    }
                }
                MouseArea {
                    id: closeMnuMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        tabContextMenu.close();
                        root.tabClosed(tabContextMenu.targetIndex);
                    }
                }
            }

            // 2. Close Others
            Rectangle {
                Layout.fillWidth: true
                height: 24
                radius: 2
                enabled: root.tabModel && root.tabModel.count > 1
                opacity: enabled ? 1.0 : 0.5
                color: closeOthMa.containsMouse && enabled ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    Text {
                        text: "Close Others"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                }
                MouseArea {
                    id: closeOthMa
                    anchors.fill: parent
                    hoverEnabled: parent.enabled
                    cursorShape: parent.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        tabContextMenu.close();
                        root.closeOtherTabsRequested(tabContextMenu.targetIndex);
                    }
                }
            }

            // 3. Close Tabs to the Right
            Rectangle {
                Layout.fillWidth: true
                height: 24
                radius: 2
                enabled: root.tabModel && tabContextMenu.targetIndex < root.tabModel.count - 1
                opacity: enabled ? 1.0 : 0.5
                color: closeRightMa.containsMouse && enabled ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    Text {
                        text: "Close Tabs to the Right"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                }
                MouseArea {
                    id: closeRightMa
                    anchors.fill: parent
                    hoverEnabled: parent.enabled
                    cursorShape: parent.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: {
                        tabContextMenu.close();
                        root.closeTabsToTheRightRequested(tabContextMenu.targetIndex);
                    }
                }
            }

            // 4. Close Saved
            Rectangle {
                Layout.fillWidth: true
                height: 24
                radius: 2
                color: closeSavedMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    Text {
                        text: "Close Saved"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                }
                MouseArea {
                    id: closeSavedMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        tabContextMenu.close();
                        root.closeSavedTabsRequested();
                    }
                }
            }

            // 5. Close All
            Rectangle {
                Layout.fillWidth: true
                height: 24
                radius: 2
                color: closeAllMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    Text {
                        text: "Close All"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                }
                MouseArea {
                    id: closeAllMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        tabContextMenu.close();
                        root.closeAllTabsRequested();
                    }
                }
            }

            // Separator
            Rectangle {
                Layout.fillWidth: true
                height: 1
                color: theme ? theme.borderNormal : "#3c3c3c"
                Layout.topMargin: 2
                Layout.bottomMargin: 2
                visible: tabContextMenu.targetPath !== ""
            }

            // 6. Copy Path
            Rectangle {
                Layout.fillWidth: true
                height: 24
                radius: 2
                visible: tabContextMenu.targetPath !== ""
                color: cpPathMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    Text {
                        text: "Copy Path"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                }
                MouseArea {
                    id: cpPathMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        tabContextMenu.close();
                        root.copyTabPathRequested(tabContextMenu.targetIndex);
                    }
                }
            }

            // 7. Reveal in File Explorer
            Rectangle {
                Layout.fillWidth: true
                height: 24
                radius: 2
                visible: tabContextMenu.targetPath !== ""
                color: revTabMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#2a2d2e") : "transparent"
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    Text {
                        text: "Reveal in File Explorer"
                        color: theme ? theme.textPrimary : "#cccccc"
                        font.pixelSize: 12
                        Layout.fillWidth: true
                    }
                }
                MouseArea {
                    id: revTabMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        tabContextMenu.close();
                        root.revealTabInExplorerRequested(tabContextMenu.targetIndex);
                    }
                }
            }
        }
    }
}
