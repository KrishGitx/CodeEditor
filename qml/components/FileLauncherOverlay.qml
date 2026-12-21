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

    function open() {
        activeTab = "actions";
        actionListView.contentX = 0;
        reloadRecentProjects();
        visible = true;
        bgCapture.scheduleUpdate();
        focusScope.forceActiveFocus();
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

    visible: false
    anchors.fill: parent
    z: 230

    onWidthChanged: if (visible) bgCapture.scheduleUpdate()
    onHeightChanged: if (visible) bgCapture.scheduleUpdate()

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

    // 1. Full-Screen Pure Transparent Gaussian Blur (matching ThemeSettingsModal)
    ShaderEffectSource {
        id: bgCapture
        anchors.fill: parent
        sourceItem: root.blurTargetItem
        sourceRect: Qt.rect(0, 0, root.width, root.height)
        textureSize: Qt.size(Math.max(1, Math.round(root.width * 0.35)), Math.max(1, Math.round(root.height * 0.35)))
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

    // Subtle tinted backdrop over blur (or darker fallback if blurTargetItem is unavailable)
    Rectangle {
        anchors.fill: parent
        color: root.blurTargetItem !== null ? Qt.rgba(0, 0, 0, 0.38) : Qt.rgba(0, 0, 0, 0.55)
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
                            color: "#45ffffff"
                        }

                        Item {
                            width: tabLabel.implicitWidth + 24
                            height: 36

                            Text {
                                id: tabLabel
                                anchors.centerIn: parent
                                text: modelData.label
                                color: root.activeTab === modelData.id
                                       ? "#ffffff"
                                       : (tabMa.containsMouse ? "#e5e5e5" : "#a3a3a3")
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
                                color: "#ffffff"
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
                    color: closeBtnMa.containsMouse ? "#ffffff" : "#d4d4d4"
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
                    color: "#ffffff"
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
                            color: cardMa.containsMouse
                                   ? Qt.rgba(0.15, 0.15, 0.15, 0.78)
                                   : Qt.rgba(0.08, 0.08, 0.08, 0.62)
                            border.color: cardMa.containsMouse
                                          ? "#78ffffff"
                                          : "#26ffffff"
                            border.width: cardMa.containsMouse ? 1.5 : 1
                            scale: cardMa.pressed ? 0.96 : (cardMa.containsMouse ? 1.03 : 1.0)

                            Behavior on scale { NumberAnimation { duration: 130; easing.type: Easing.OutCubic } }
                            Behavior on color { ColorAnimation { duration: 130 } }

                            // Subtle grain inside each card
                            Image {
                                anchors.fill: parent
                                source: Qt.resolvedUrl("../noise.png")
                                fillMode: Image.Tile
                                opacity: cardMa.containsMouse ? 0.09 : 0.06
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
                                    color: cardMa.containsMouse ? "#24ffffff" : "#12ffffff"
                                    border.color: cardMa.containsMouse ? "#55ffffff" : "#22ffffff"
                                    border.width: 1

                                    VectorIcon {
                                        anchors.centerIn: parent
                                        name: modelData.icon
                                        size: 28
                                        color: cardMa.containsMouse ? "#ffffff" : "#d4d4d8"
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: modelData.title
                                        color: "#ffffff"
                                        font.pixelSize: 13
                                        font.weight: Font.DemiBold
                                        font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                        elide: Text.ElideRight
                                    }

                                    Text {
                                        Layout.alignment: Qt.AlignHCenter
                                        text: modelData.subtitle
                                        color: cardMa.containsMouse ? "#d4d4d4" : "#a3a3a3"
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
                    color: "#ffffff"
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
                    color: "#d4d4d4"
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
                        width: ListView.view.width
                        height: 52
                        radius: 10
                        clip: true
                        color: recMa.containsMouse
                               ? Qt.rgba(0.15, 0.15, 0.15, 0.78)
                               : Qt.rgba(0.08, 0.08, 0.08, 0.62)
                        border.color: recMa.containsMouse ? "#78ffffff" : "#26ffffff"
                        border.width: recMa.containsMouse ? 1.5 : 1

                        Image {
                            anchors.fill: parent
                            source: Qt.resolvedUrl("../noise.png")
                            fillMode: Image.Tile
                            opacity: recMa.containsMouse ? 0.08 : 0.05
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
                                color: recMa.containsMouse ? "#ffffff" : "#d4d4d4"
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
                                    color: "#ffffff"
                                    font.pixelSize: 13
                                    font.weight: Font.DemiBold
                                    font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                    elide: Text.ElideRight
                                }

                                Text {
                                    Layout.fillWidth: true
                                    text: (modelData && typeof modelData === "object" && modelData.path) ? String(modelData.path) : String(modelData || "")
                                    color: "#a3a3a3"
                                    font.pixelSize: 11
                                    font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                    elide: Text.ElideMiddle
                                }
                            }

                            VectorIcon {
                                name: "chevron-right"
                                size: 14
                                color: recMa.containsMouse ? "#ffffff" : "#a3a3a3"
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
