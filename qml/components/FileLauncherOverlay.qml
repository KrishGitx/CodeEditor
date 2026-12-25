import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import QtQuick.Effects
import "."

Item {
    id: root

    property var blurTargetItem: null
    property var appTheme: (typeof appTheme !== "undefined" && appTheme) ? appTheme : null
    property string activeTab: "actions" // "actions" | "recents"
    property var recentProjectsList: []

    signal newFileRequested()
    signal openFileRequested()
    signal openFolderRequested()
    signal openRecentRequested(string folderPath)
    signal saveRequested()
    signal saveAsRequested()
    signal closeTabRequested()
    signal toggleWhiteboardRequested()

    readonly property int cardWidth: 170
    readonly property int cardSpacing: 24
    readonly property int visibleMaxCards: 4
    readonly property int stepWidth: cardWidth + cardSpacing

    readonly property var actionItems: [
        { id: "newFile",    title: "New File",     subtitle: "Ctrl+N",       icon: "new-file" },
        { id: "openFile",   title: "Open File",    subtitle: "Ctrl+O",       icon: "file" },
        { id: "openFolder", title: "Open Project", subtitle: "Ctrl+Shift+O", icon: "folder-open" },
        { id: "recents",    title: "Recents",      subtitle: "Workspaces",   icon: "files" },
        { id: "save",       title: "Save",         subtitle: "Ctrl+S",       icon: "save" },
        { id: "saveAs",     title: "Save As",      subtitle: "Ctrl+Shift+S", icon: "save" },
        { id: "whiteboard", title: "Whiteboard",   subtitle: "Ctrl+Alt+W",   icon: "board" },
        { id: "closeTab",   title: "Close Tab",    subtitle: "Ctrl+W",       icon: "close" }
    ]

    function _refreshBackdrop() {
        if (!root.blurTargetItem) return;
        bgCapture.scheduleUpdate();
        bgUpdateTimer.restart();
    }

    function open() {
        activeTab = "actions";
        actionListView.contentX = 0;
        reloadRecentProjects();
        visible = true;
        Qt.callLater(root._refreshBackdrop);
        focusScope.forceActiveFocus();
    }

    Component.onCompleted: {
        if (visible) Qt.callLater(root._refreshBackdrop);
    }

    function close() {
        visible = false;
        activeTab = "actions";
    }

    function reloadRecentProjects() {
        if (typeof settingsBackend !== "undefined" && settingsBackend && settingsBackend.get_recent_projects) {
            root.recentProjectsList = settingsBackend.get_recent_projects() || [];
        }
    }

    function slideBy(deltaCards) {
        var maxX = Math.max(0, actionListView.contentWidth - actionListView.width);
        var nextX = Math.max(0, Math.min(maxX, actionListView.contentX + deltaCards * stepWidth));
        slideAnim.to = nextX;
        slideAnim.restart();
    }

    function triggerAction(actionId) {
        if (actionId === "recents") {
            reloadRecentProjects();
            activeTab = "recents";
            return;
        }
        if (actionId === "newFile") root.newFileRequested();
        else if (actionId === "openFile") root.openFileRequested();
        else if (actionId === "openFolder") root.openFolderRequested();
        else if (actionId === "save") root.saveRequested();
        else if (actionId === "saveAs") root.saveAsRequested();
        else if (actionId === "whiteboard") root.toggleWhiteboardRequested();
        else if (actionId === "closeTab") root.closeTabRequested();
        close();
    }

    // Theme-adaptive translucent glass helpers (matching TopMenuPopover)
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
    z: 230

    onWidthChanged: if (visible && width > 0 && height > 0) bgCapture.scheduleUpdate()
    onHeightChanged: if (visible && width > 0 && height > 0) bgCapture.scheduleUpdate()
    onVisibleChanged: if (visible) Qt.callLater(root._refreshBackdrop)
    onBlurTargetItemChanged: if (visible && blurTargetItem) Qt.callLater(root._refreshBackdrop)

    Connections {
        target: typeof settingsBackend !== "undefined" ? settingsBackend : null
        ignoreUnknownSignals: true
        function onRecentProjectsChanged(list) {
            root.recentProjectsList = list || [];
        }
    }

    Connections {
        target: root.appTheme
        ignoreUnknownSignals: true
        function onCurrentThemeChanged() {
            if (root.visible) bgUpdateTimer.restart();
        }
    }

    Timer {
        id: bgUpdateTimer
        interval: 60
        repeat: false
        onTriggered: bgCapture.scheduleUpdate()
    }

    // 1. Full-Screen Frosted Gaussian Blur Backdrop (matching ThemeSettingsModal)
    ShaderEffectSource {
        id: bgCapture
        anchors.fill: parent
        sourceItem: root.blurTargetItem
        sourceRect: Qt.rect(0, 0, Math.max(1, root.blurTargetItem ? root.blurTargetItem.width : root.width),
                                  Math.max(1, root.blurTargetItem ? root.blurTargetItem.height : root.height))
        textureSize: Qt.size(Math.max(1, Math.round(Math.max(1, root.width) * 0.35)),
                             Math.max(1, Math.round(Math.max(1, root.height) * 0.35)))
        live: false
        hideSource: false
        visible: root.blurTargetItem !== null
    }

    MultiEffect {
        anchors.fill: parent
        source: bgCapture
        blurEnabled: true
        blur: 0.45
        blurMax: 16
        blurMultiplier: 0.8
        saturation: 0.0
        colorization: 0.0
        visible: root.blurTargetItem !== null
    }

    // Subtle theme-tinted backdrop over blur (or darker fallback if blurTargetItem is unavailable)
    Rectangle {
        anchors.fill: parent
        color: root.blurTargetItem !== null
               ? root.withAlpha(root.tBase, 0.34)
               : root.withAlpha(root.tBase, 0.58)
    }

    // Soft inner shadow around viewport edges (~12% opacity, zero shader/Canvas overhead)
    Item {
        id: innerShadowLayer
        anchors.fill: parent
        enabled: false
        readonly property color shadowColor: Qt.rgba(0, 0, 0, 0.12)

        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 48
            gradient: Gradient {
                GradientStop { position: 0.0; color: innerShadowLayer.shadowColor }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 56
            gradient: Gradient {
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: innerShadowLayer.shadowColor }
            }
        }
        Rectangle {
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            width: 48
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: innerShadowLayer.shadowColor }
                GradientStop { position: 1.0; color: "transparent" }
            }
        }
        Rectangle {
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            width: 48
            gradient: Gradient {
                orientation: Gradient.Horizontal
                GradientStop { position: 0.0; color: "transparent" }
                GradientStop { position: 1.0; color: innerShadowLayer.shadowColor }
            }
        }
    }

    // Subtle frosted grain texture using existing noise.png
    Image {
        anchors.fill: parent
        source: Qt.resolvedUrl("../noise.png")
        fillMode: Image.Tile
        opacity: 0.055
        enabled: false
    }

    // Block clicks/scrolls from passing through to the editor behind
    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.AllButtons
        preventStealing: true
        onPressed: function(mouse) { mouse.accepted = true; }
        onReleased: function(mouse) { mouse.accepted = true; }
        onClicked: function(mouse) { root.close(); }
        onDoubleClicked: function(mouse) { mouse.accepted = true; }
        onWheel: function(wheel) { wheel.accepted = true; }
    }

    FocusScope {
        id: focusScope
        anchors.fill: parent
        focus: root.visible

        Keys.onEscapePressed: function(event) {
            if (root.activeTab === "recents") {
                root.activeTab = "actions";
            } else {
                root.close();
            }
            event.accepted = true;
        }
        Keys.onLeftPressed: function(event) {
            if (root.activeTab === "actions") {
                root.slideBy(-1);
                event.accepted = true;
            }
        }
        Keys.onRightPressed: function(event) {
            if (root.activeTab === "actions") {
                root.slideBy(1);
                event.accepted = true;
            }
        }
    }

    // Full-Screen Layout (matching ThemeSettingsModal)
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 32
        spacing: 24

        // Top Navigation Bar: Create & Open | Recents + Close (×)
        Item {
            Layout.fillWidth: true
            height: 40

            Row {
                anchors.centerIn: parent
                spacing: 6

                Repeater {
                    model: [
                        { id: "actions", label: "Create & Open" },
                        { id: "recents", label: "Recents" }
                    ]

                    delegate: Row {
                        spacing: 6

                        Rectangle {
                            visible: index > 0
                            width: 1
                            height: 16
                            anchors.verticalCenter: parent.verticalCenter
                            color: root.tBorderNormal
                        }

                        Item {
                            width: tabLabel.implicitWidth + 24
                            height: 36

                            Text {
                                id: tabLabel
                                anchors.centerIn: parent
                                text: modelData.label
                                color: root.activeTab === modelData.id
                                       ? root.tBright
                                       : (tabMa.containsMouse ? root.tPrimary : root.tMuted)
                                font.pixelSize: 14
                                font.weight: root.activeTab === modelData.id ? Font.DemiBold : Font.Normal
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                Behavior on color { ColorAnimation { duration: 140 } }
                            }

                            Rectangle {
                                anchors.bottom: parent.bottom
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottomMargin: 2
                                width: root.activeTab === modelData.id ? 20 : 0
                                height: 2
                                radius: 1
                                color: root.tAccent
                                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            }

                            MouseArea {
                                id: tabMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (modelData.id === "recents") root.reloadRecentProjects();
                                    root.activeTab = modelData.id;
                                    actionListView.contentX = 0;
                                }
                            }
                        }
                    }
                }
            }

            // Close Button ('×') top-right (no fill, matching ThemeSettingsModal)
            Item {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 34

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closeBtnMa.containsMouse ? root.tBright : root.tSecondary
                    font.pixelSize: 22
                    font.weight: Font.Light
                    Behavior on color { ColorAnimation { duration: 140 } }
                }

                MouseArea {
                    id: closeBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.close()
                }
            }
        }

        // =====================================================================
        // VIEW 1: DEAD-CENTERED 4-CARD MAX HORIZONTAL CAROUSEL WITH EDGE ARROWS
        // =====================================================================
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.activeTab === "actions"

            // Leftmost Slide Arrow (no circle outline, matching ThemeSettingsModal)
            Item {
                id: leftArrowBtn
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 44
                height: 64
                readonly property bool canScrollLeft: actionListView.contentX > 2
                opacity: canScrollLeft ? (leftMa.containsMouse ? 1.0 : 0.72) : 0.22
                scale: (canScrollLeft && leftMa.containsMouse) ? 1.12 : 1.0
                Behavior on opacity { NumberAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                Text {
                    anchors.centerIn: parent
                    text: "‹"
                    color: root.tBright
                    font.pixelSize: 34
                    font.weight: Font.Light
                }

                MouseArea {
                    id: leftMa
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: leftArrowBtn.canScrollLeft
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.slideBy(-1)
                }
            }

            // Viewport strictly clamped to max 4 cards wide and dead-centered
            Item {
                id: carouselViewport
                anchors.centerIn: parent
                readonly property int displayCount: Math.min(root.visibleMaxCards, Math.max(1, root.actionItems.length))
                readonly property int maxViewportW: root.visibleMaxCards * root.cardWidth + (root.visibleMaxCards - 1) * root.cardSpacing
                width: Math.max(root.cardWidth, Math.min(root.width - 200, displayCount * root.cardWidth + Math.max(0, displayCount - 1) * root.cardSpacing, maxViewportW))
                height: 230
                clip: true

                ListView {
                    id: actionListView
                    anchors.fill: parent
                    orientation: ListView.Horizontal
                    spacing: root.cardSpacing
                    interactive: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.actionItems

                    NumberAnimation {
                        id: slideAnim
                        target: actionListView
                        property: "contentX"
                        duration: 240
                        easing.type: Easing.OutCubic
                    }

                    delegate: Item {
                        width: root.cardWidth
                        height: 224

                        Rectangle {
                            id: actionCard
                            width: root.cardWidth - 8
                            height: 204
                            anchors.centerIn: parent
                            radius: 14
                            clip: true
                            color: "transparent"
                            border.color: cardMa.containsMouse
                                          ? root.tBorderFocus
                                          : root.tBorderSubtle
                            border.width: cardMa.containsMouse ? 1.5 : 1
                            scale: cardMa.pressed ? 0.96 : (cardMa.containsMouse ? 1.03 : 1.0)

                            Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                            Behavior on border.color { ColorAnimation { duration: 130 } }

                            // Theme-adaptive translucent vertical glass gradient
                            Rectangle {
                                anchors.fill: parent
                                radius: actionCard.radius
                                gradient: Gradient {
                                    GradientStop { position: 0.0; color: root.withAlpha(root.tSurface, cardMa.containsMouse ? 0.80 : 0.66) }
                                    GradientStop { position: 0.55; color: root.withAlpha(root.tBase, cardMa.containsMouse ? 0.72 : 0.58) }
                                    GradientStop { position: 1.0; color: root.withAlpha(root.tBase, cardMa.containsMouse ? 0.86 : 0.72) }
                                }
                            }

                            // Subtle horizontal accent sheen
                            Rectangle {
                                anchors.fill: parent
                                radius: actionCard.radius
                                gradient: Gradient {
                                    orientation: Gradient.Horizontal
                                    GradientStop { position: 0.0; color: root.withAlpha(root.tAccent, cardMa.containsMouse ? 0.14 : 0.04) }
                                    GradientStop { position: 0.5; color: "transparent" }
                                    GradientStop { position: 1.0; color: root.withAlpha(root.tAccent, cardMa.containsMouse ? 0.10 : 0.03) }
                                }
                            }

                            // Top specular rim highlight
                            Rectangle {
                                anchors.top: parent.top
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                anchors.topMargin: 1
                                height: 1
                                color: root.withAlpha(root.tBright, cardMa.containsMouse ? 0.24 : 0.12)
                            }

                            // Subtle grain inside each card
                            Image {
                                anchors.fill: parent
                                source: Qt.resolvedUrl("../noise.png")
                                fillMode: Image.Tile
                                opacity: cardMa.containsMouse ? 0.07 : 0.048
                                enabled: false
                            }

                            ColumnLayout {
                                anchors.centerIn: parent
                                width: parent.width - 24
                                spacing: 14

                                // Centered Icon Badge
                                Rectangle {
                                    Layout.alignment: Qt.AlignHCenter
                                    width: 64
                                    height: 64
                                    radius: 16
                                    color: cardMa.containsMouse
                                           ? root.withAlpha(root.tAccent, 0.20)
                                           : root.withAlpha(root.tBright, 0.08)
                                    border.color: cardMa.containsMouse
                                                  ? root.tBorderFocus
                                                  : root.tBorderSubtle
                                    border.width: 1

                                    Behavior on color { ColorAnimation { duration: 130 } }

                                    VectorIcon {
                                        anchors.centerIn: parent
                                        name: modelData.icon
                                        size: 28
                                        color: cardMa.containsMouse ? root.tBright : root.tPrimary
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: modelData.title
                                        color: cardMa.containsMouse ? root.tBright : root.tPrimary
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                        font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: modelData.subtitle
                                        color: cardMa.containsMouse ? root.tSecondary : root.tMuted
                                        font.pixelSize: 11
                                        font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                    }
                                }
                            }

                            MouseArea {
                                id: cardMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: function(mouse) {
                                    mouse.accepted = true;
                                    root.triggerAction(modelData.id);
                                }
                            }
                        }
                    }
                }

                WheelHandler {
                    target: actionListView
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: function(event) {
                        var delta = (Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y))
                                    ? event.angleDelta.x
                                    : event.angleDelta.y;
                        var maxX = Math.max(0, actionListView.contentWidth - actionListView.width);
                        actionListView.contentX = Math.max(0, Math.min(maxX, actionListView.contentX - delta * 0.6));
                    }
                }
            }

            // Rightmost Slide Arrow (no circle outline, matching ThemeSettingsModal)
            Item {
                id: rightArrowBtn
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 44
                height: 64
                readonly property bool canScrollRight: actionListView.contentX < (actionListView.contentWidth - actionListView.width - 2)
                opacity: canScrollRight ? (rightMa.containsMouse ? 1.0 : 0.72) : 0.22
                scale: (canScrollRight && rightMa.containsMouse) ? 1.12 : 1.0
                Behavior on opacity { NumberAnimation { duration: 140 } }
                Behavior on scale { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }

                Text {
                    anchors.centerIn: parent
                    text: "›"
                    color: root.tBright
                    font.pixelSize: 34
                    font.weight: Font.Light
                }

                MouseArea {
                    id: rightMa
                    anchors.fill: parent
                    hoverEnabled: true
                    enabled: rightArrowBtn.canScrollRight
                    cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: root.slideBy(1)
                }
            }
        }

        // =====================================================================
        // VIEW 2: CENTERED RECENTS LIST (GLASSMORPHIC OVER BLUR)
        // =====================================================================
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.activeTab === "recents"

            Item {
                anchors.centerIn: parent
                width: Math.min(parent.width - 80, 620)
                height: Math.min(parent.height - 20, 320)

                Text {
                    anchors.centerIn: parent
                    visible: root.recentProjectsList.length === 0
                    text: "No recent projects found."
                    color: root.tSecondary
                    font.pixelSize: 13
                    font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                }

                ListView {
                    anchors.fill: parent
                    clip: true
                    spacing: 8
                    visible: root.recentProjectsList.length > 0
                    model: root.recentProjectsList

                    ScrollBar.vertical: ScrollBar {
                        policy: ScrollBar.AsNeeded
                    }

                    delegate: Rectangle {
                        id: recCard
                        width: ListView.view.width
                        height: 52
                        radius: 10
                        clip: true
                        color: "transparent"
                        border.color: recMa.containsMouse ? root.tBorderFocus : root.tBorderSubtle
                        border.width: recMa.containsMouse ? 1.5 : 1

                        Behavior on border.color { ColorAnimation { duration: 130 } }

                        Rectangle {
                            anchors.fill: parent
                            radius: recCard.radius
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: root.withAlpha(root.tSurface, recMa.containsMouse ? 0.80 : 0.66) }
                                GradientStop { position: 1.0; color: root.withAlpha(root.tBase, recMa.containsMouse ? 0.86 : 0.72) }
                            }
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: recCard.radius
                            color: root.withAlpha(root.tAccent, recMa.containsMouse ? 0.12 : 0.0)
                            Behavior on color { ColorAnimation { duration: 130 } }
                        }

                        Image {
                            anchors.fill: parent
                            source: Qt.resolvedUrl("../noise.png")
                            fillMode: Image.Tile
                            opacity: recMa.containsMouse ? 0.07 : 0.048
                            enabled: false
                        }

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            spacing: 12

                            VectorIcon {
                                name: "folder"
                                size: 18
                                color: recMa.containsMouse ? root.tBright : root.tSecondary
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Text {
                                    Layout.fillWidth: true
                                    text: {
                                        if (modelData && typeof modelData === "object") {
                                            if (modelData.name) return modelData.name;
                                            if (modelData.path) {
                                                var pObj = String(modelData.path).replace(/\\/g, "/");
                                                var objParts = pObj.split("/");
                                                return objParts[objParts.length - 1] || pObj;
                                            }
                                        }
                                        var p = String(modelData || "").replace(/\\/g, "/");
                                        var parts = p.split("/");
                                        return parts[parts.length - 1] || p;
                                    }
                                    color: recMa.containsMouse ? root.tBright : root.tPrimary
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (modelData && typeof modelData === "object" && modelData.path) ? String(modelData.path) : String(modelData || "")
                                    color: recMa.containsMouse ? root.tSecondary : root.tMuted
                                    font.pixelSize: 11
                                    font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                    elide: Text.ElideMiddle
                                }
                            }

                            VectorIcon {
                                name: "chevron-right"
                                size: 14
                                color: recMa.containsMouse ? root.tBright : root.tMuted
                            }
                        }

                        MouseArea {
                            id: recMa
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: function(mouse) {
                                mouse.accepted = true;
                                var targetPath = (modelData && typeof modelData === "object" && modelData.path) ? modelData.path : String(modelData || "");
                                root.openRecentRequested(targetPath);
                                root.close();
                            }
                        }
                    }
                }
            }
        }
    }
}
