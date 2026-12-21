import QtQuick 2.15
import QtQuick.Layouts 1.15
import QtQuick.Controls 2.15
import QtQuick.Effects

Item {
    id: root

    property var blurTargetItem: null
    property var appTheme: null
    property string activeCategory: "theme" // "plain", "gradients", "theme"
    property var allThemes: []

    signal closeRequested()
    signal themeSelected(string themeId)

    function refreshThemes() {
        if (typeof settingsBackend !== "undefined" && settingsBackend && settingsBackend.get_available_themes) {
            var list = settingsBackend.get_available_themes();
            root.allThemes = list || [];
        } else if (appTheme && appTheme.availableThemes) {
            root.allThemes = appTheme.availableThemes;
        }
    }

    readonly property var filteredThemes: {
        var list = root.allThemes || [];
        var cat = root.activeCategory;
        var out = [];
        for (var i = 0; i < list.length; i++) {
            var t = list[i];
            var tCat = (t.category || "theme").toLowerCase();
            if (tCat === cat) {
                out.push(t);
            }
        }
        return out.length > 0 ? out : list;
    }

    readonly property int cardWidth: 170
    readonly property int cardSpacing: 24
    readonly property int visibleMaxCards: 4
    readonly property int stepWidth: cardWidth + cardSpacing

    function slideBy(deltaCards) {
        var maxX = Math.max(0, themeListView.contentWidth - themeListView.width);
        var nextX = Math.max(0, Math.min(maxX, themeListView.contentX + deltaCards * stepWidth));
        slideAnim.to = nextX;
        slideAnim.restart();
    }

    Component.onCompleted: {
        refreshThemes();
        var curId = appTheme ? appTheme.currentTheme : "";
        for (var i = 0; i < allThemes.length; i++) {
            if (allThemes[i].id === curId && allThemes[i].category) {
                activeCategory = allThemes[i].category;
                break;
            }
        }
        bgCapture.scheduleUpdate();
    }

    onWidthChanged: bgCapture.scheduleUpdate()
    onHeightChanged: bgCapture.scheduleUpdate()

    Connections {
        target: (typeof settingsBackend !== "undefined" && settingsBackend) ? settingsBackend : null
        ignoreUnknownSignals: true
        function onAvailableThemesChanged(newList) {
            if (newList && newList.length > 0) {
                root.allThemes = newList;
            } else {
                root.refreshThemes();
            }
        }
    }

    Connections {
        target: root.appTheme
        ignoreUnknownSignals: true
        function onCurrentThemeChanged() {
            bgUpdateTimer.restart();
        }
    }

    Timer {
        id: bgUpdateTimer
        interval: 60
        repeat: false
        onTriggered: bgCapture.scheduleUpdate()
    }

    anchors.fill: parent
    z: 225

    // 1. Full-Screen Pure Transparent Gaussian Blur (0 tint, downsampled 35% capture for instant 0-lag open)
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

    MouseArea {
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.AllButtons
        preventStealing: true
        onPressed: function(mouse) { mouse.accepted = true; }
        onReleased: function(mouse) { mouse.accepted = true; }
        onClicked: function(mouse) { mouse.accepted = true; }
        onDoubleClicked: function(mouse) { mouse.accepted = true; }
        onWheel: function(wheel) { wheel.accepted = true; }
    }

    // Full-Screen Layout
    ColumnLayout {
        anchors.fill: parent
        anchors.margins: 32
        spacing: 24

        // Top Navigation Bar: Plain | Gradients | Theme + Close (×)
        Item {
            Layout.fillWidth: true
            height: 40

            Row {
                anchors.centerIn: parent
                spacing: 6

                Repeater {
                    model: [
                        { id: "plain", label: "Plain" },
                        { id: "gradients", label: "Gradients" },
                        { id: "theme", label: "Theme" }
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
                                color: root.activeCategory === modelData.id
                                       ? "#ffffff"
                                       : (tabMa.containsMouse ? "#e2e8f0" : "#94a3b8")
                                font.pixelSize: 14
                                font.weight: root.activeCategory === modelData.id ? Font.DemiBold : Font.Normal
                                font.family: appTheme ? appTheme.fontFamilyUi : "Segoe UI"
                                Behavior on color { ColorAnimation { duration: 140 } }
                            }

                            Rectangle {
                                anchors.bottom: parent.bottom
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.bottomMargin: 2
                                width: root.activeCategory === modelData.id ? 20 : 0
                                height: 2
                                radius: 1
                                color: appTheme ? appTheme.accent : "#38bdf8"
                                Behavior on width { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                            }

                            MouseArea {
                                id: tabMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.activeCategory = modelData.id;
                                    themeListView.contentX = 0;
                                }
                            }
                        }
                    }
                }
            }

            // Close Button ('×') top-right (no fill)
            Item {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 34
                height: 34

                Text {
                    anchors.centerIn: parent
                    text: "×"
                    color: closeBtnMa.containsMouse ? "#ffffff" : "#cbd5e1"
                    font.pixelSize: 22
                    font.weight: Font.Light
                    Behavior on color { ColorAnimation { duration: 140 } }
                }

                MouseArea {
                    id: closeBtnMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.closeRequested()
                }
            }
        }

        // Dead-Centered 4-Card Max Horizontal Beaker Carousel with Edge Arrows
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            // Leftmost Slide Arrow (no circle outline)
            Item {
                id: leftArrowBtn
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                width: 44
                height: 64
                readonly property bool canScrollLeft: themeListView.contentX > 2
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
                readonly property int displayCount: Math.min(root.visibleMaxCards, Math.max(1, root.filteredThemes.length))
                readonly property int maxViewportW: root.visibleMaxCards * root.cardWidth + (root.visibleMaxCards - 1) * root.cardSpacing
                width: Math.max(root.cardWidth, Math.min(root.width - 200, displayCount * root.cardWidth + Math.max(0, displayCount - 1) * root.cardSpacing, maxViewportW))
                height: 230
                clip: true

                ListView {
                    id: themeListView
                    anchors.fill: parent
                    orientation: ListView.Horizontal
                    spacing: root.cardSpacing
                    interactive: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.filteredThemes

                    NumberAnimation {
                        id: slideAnim
                        target: themeListView
                        property: "contentX"
                        duration: 240
                        easing.type: Easing.OutCubic
                    }

                    delegate: LiquidThemeCard {
                        anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                        themeData: modelData
                        isSelected: (appTheme && appTheme.currentTheme === modelData.id)
                        onThemeClicked: function(themeId) {
                            if (appTheme && appTheme.setTheme) {
                                appTheme.setTheme(themeId);
                            }
                            root.themeSelected(themeId);
                        }
                    }
                }

                WheelHandler {
                    target: themeListView
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: function(event) {
                        var delta = (Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y))
                                    ? event.angleDelta.x
                                    : event.angleDelta.y;
                        var maxX = Math.max(0, themeListView.contentWidth - themeListView.width);
                        themeListView.contentX = Math.max(0, Math.min(maxX, themeListView.contentX - delta * 0.6));
                    }
                }
            }

            // Rightmost Slide Arrow (no circle outline)
            Item {
                id: rightArrowBtn
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                width: 44
                height: 64
                readonly property bool canScrollRight: themeListView.contentX < (themeListView.contentWidth - themeListView.width - 2)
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
    }
}
