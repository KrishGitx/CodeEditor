import QtQuick 2.15
import QtQuick.Layouts 1.15

Item {
    id: cardRoot

    property var themeData: ({})
    property bool isSelected: false
    property real liquidFillRatio: 0.60

    signal themeClicked(string themeId)

    readonly property string themeId: themeData.id || ""
    readonly property string themeName: themeData.name || "Theme"
    readonly property string baseColor: themeData.bgEditor || themeData.color || "#18181c"
    readonly property string accentColor: themeData.accent || "#38bdf8"
    readonly property var liquidPalette: (themeData.palette && themeData.palette.length > 0)
                                         ? themeData.palette
                                         : [baseColor, accentColor, baseColor]
    readonly property bool isHovered: cardMa.containsMouse
    readonly property url noiseUrl: Qt.resolvedUrl("../noise.png")

    // Mouse-driven slosh & tilt state
    property real targetMouseX: 0.5
    property real mouseSlosh: 0.0
    property real smoothTilt: 0.0

    Behavior on smoothTilt {
        SpringAnimation { spring: 2.5; damping: 0.25 }
    }
    Behavior on mouseSlosh {
        NumberAnimation { duration: 220; easing.type: Easing.OutQuad }
    }

    width: 170
    height: 210

    scale: isHovered ? 1.04 : (isSelected ? 1.02 : 1.0)
    Behavior on scale {
        NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
    }

    // Chemistry Beaker Container (Outline only — no glass fill)
    Item {
        id: beakerContainer
        anchors.top: parent.top
        anchors.horizontalCenter: parent.horizontalCenter
        width: 152
        height: 162

        property real phase: 0.0
        NumberAnimation on phase {
            from: 0.0
            to: Math.PI * 2.0
            duration: 5200
            loops: Animation.Infinite
            running: cardRoot.visible && (cardRoot.isHovered || cardRoot.isSelected) && Qt.application.state === Qt.ApplicationActive
        }
        onPhaseChanged: {
            if (cardRoot.visible) beakerCanvas.requestPaint();
        }
        onWidthChanged: beakerCanvas.requestPaint()
        onHeightChanged: beakerCanvas.requestPaint()

        Connections {
            target: cardRoot
            function onSmoothTiltChanged() { beakerCanvas.requestPaint(); }
            function onMouseSloshChanged() { beakerCanvas.requestPaint(); }
            function onIsSelectedChanged() { beakerCanvas.requestPaint(); }
            function onIsHoveredChanged() { beakerCanvas.requestPaint(); }
        }

        Canvas {
            id: beakerCanvas
            anchors.fill: parent
            renderStrategy: Canvas.Cooperative

            property var noisePattern: null

            Component.onCompleted: {
                loadImage(cardRoot.noiseUrl.toString());
            }
            onImageLoaded: {
                var u = cardRoot.noiseUrl.toString();
                if (isImageLoaded(u)) {
                    var ctx = getContext("2d");
                    if (ctx) {
                        noisePattern = ctx.createPattern(u, "repeat");
                    }
                    requestPaint();
                }
            }

            onPaint: {
                var ctx = getContext("2d");
                var w = width;
                var h = height;
                if (w <= 0 || h <= 0) return;

                ctx.clearRect(0, 0, w, h);

                var lipOut = 10;
                var lipDrop = 10;
                var bodyLeft = lipOut + 4;
                var bodyRight = w - lipOut - 4;
                var bodyTop = 10;
                var bodyBottom = h - 8;
                var cornerR = 16;

                function traceBeakerPath(c) {
                    c.beginPath();
                    c.moveTo(bodyLeft - lipOut, bodyTop);
                    c.quadraticCurveTo(bodyLeft - 1, bodyTop + 1, bodyLeft, bodyTop + lipDrop);
                    c.lineTo(bodyLeft, bodyBottom - cornerR);
                    c.quadraticCurveTo(bodyLeft, bodyBottom, bodyLeft + cornerR, bodyBottom);
                    c.lineTo(bodyRight - cornerR, bodyBottom);
                    c.quadraticCurveTo(bodyRight, bodyBottom, bodyRight, bodyBottom - cornerR);
                    c.lineTo(bodyRight, bodyTop + lipDrop);
                    c.quadraticCurveTo(bodyRight + 1, bodyTop + 1, bodyRight + lipOut, bodyTop);
                }

                // 1. Clip to beaker interior WITHOUT any glass background fill
                ctx.save();
                traceBeakerPath(ctx);
                ctx.closePath();
                ctx.clip();

                // 2. Single-layer 2D animated liquid matching the theme's colors
                var pal = cardRoot.liquidPalette;
                var c0 = pal[0] || "#1e1e1e";
                var c1 = pal[1] || c0;
                var c2 = pal[2] || c1;

                var p = beakerContainer.phase;
                var baseLineY = bodyTop + (bodyBottom - bodyTop) * (1.0 - cardRoot.liquidFillRatio);
                var amp = 5.0 + cardRoot.mouseSlosh * 7.0;
                var tilt = cardRoot.smoothTilt * 16.0;

                var grad = ctx.createLinearGradient(bodyLeft, baseLineY - 10, bodyRight, bodyBottom);
                grad.addColorStop(0.0, c0);
                grad.addColorStop(0.55, c1);
                grad.addColorStop(1.0, c2);

                ctx.globalAlpha = 0.92;
                ctx.fillStyle = grad;

                ctx.beginPath();
                var steps = 16;
                var spanW = bodyRight - bodyLeft;
                var stepX = spanW / steps;

                function waveY(nx) {
                    var tiltOffset = (nx - 0.5) * tilt;
                    var ripple = Math.sin(nx * 5.0 + p + cardRoot.targetMouseX * 4.0) * amp
                               + Math.cos(nx * 3.2 - p * 1.4) * (amp * 0.4);
                    return baseLineY + tiltOffset + ripple;
                }

                ctx.moveTo(bodyLeft, waveY(0));
                for (var i = 1; i <= steps; i++) {
                    var nx = i / steps;
                    var prevNx = (i - 1) / steps;
                    var x = bodyLeft + i * stepX;
                    var prevX = bodyLeft + (i - 1) * stepX;
                    var y = waveY(nx);
                    var prevY = waveY(prevNx);
                    ctx.quadraticCurveTo(prevX, prevY, (prevX + x) * 0.5, (prevY + y) * 0.5);
                }
                ctx.lineTo(bodyRight, bodyBottom + 2);
                ctx.lineTo(bodyLeft, bodyBottom + 2);
                ctx.closePath();
                ctx.fill();

                // 3. Grain / Noise texture clipped strictly inside the liquid (no white stroke!)
                var u = cardRoot.noiseUrl.toString();
                if (!noisePattern && isImageLoaded(u)) {
                    noisePattern = ctx.createPattern(u, "repeat");
                }
                if (noisePattern) {
                    ctx.globalAlpha = 0.36;
                    ctx.fillStyle = noisePattern;
                    ctx.fill();
                }

                // 4. Rising & popping bubbles for the currently active theme
                if (cardRoot.isSelected) {
                    var normT = p / (Math.PI * 2.0);
                    var bubbleSeeds = [
                        { nx: 0.22, offset: 0.00, r: 3.2, speed: 1.0 },
                        { nx: 0.44, offset: 0.27, r: 4.4, speed: 1.0 },
                        { nx: 0.68, offset: 0.53, r: 2.8, speed: 2.0 },
                        { nx: 0.35, offset: 0.72, r: 3.8, speed: 1.0 },
                        { nx: 0.56, offset: 0.14, r: 2.5, speed: 2.0 },
                        { nx: 0.78, offset: 0.41, r: 3.6, speed: 1.0 },
                        { nx: 0.16, offset: 0.85, r: 2.6, speed: 2.0 }
                    ];
                    for (var b = 0; b < bubbleSeeds.length; b++) {
                        var bs = bubbleSeeds[b];
                        var prog = (normT * bs.speed + bs.offset) % 1.0;
                        var surfY = waveY(bs.nx);
                        var bx = bodyLeft + bs.nx * spanW + Math.sin(prog * Math.PI * 4.0 + b) * 4.5;
                        var travelH = Math.max(12, (bodyBottom - 4) - surfY);
                        var by = (bodyBottom - 4) - prog * travelH;

                        if (prog < 0.86) {
                            // Rising bubble
                            ctx.globalAlpha = 0.38 * (1.0 - prog * 0.25);
                            ctx.fillStyle = "rgba(255, 255, 255, 0.30)";
                            ctx.strokeStyle = "rgba(255, 255, 255, 0.65)";
                            ctx.lineWidth = 1.0;
                            ctx.beginPath();
                            ctx.arc(bx, by, bs.r, 0, Math.PI * 2);
                            ctx.fill();
                            ctx.stroke();
                        } else {
                            // Popping burst ring near the surface
                            var popP = (prog - 0.86) / 0.14;
                            var popR = bs.r * (1.0 + popP * 1.4);
                            ctx.globalAlpha = 0.55 * (1.0 - popP);
                            ctx.strokeStyle = "rgba(255, 255, 255, 0.85)";
                            ctx.lineWidth = 1.1;
                            ctx.beginPath();
                            ctx.arc(bx, surfY + 1, popR, 0, Math.PI * 2);
                            ctx.stroke();
                        }
                    }
                }

                ctx.restore();

                // 5. Crisp outer chemistry beaker outline only (no fills)
                ctx.save();
                traceBeakerPath(ctx);
                ctx.strokeStyle = cardRoot.isSelected
                                  ? cardRoot.accentColor
                                  : (cardRoot.isHovered ? "rgba(255,255,255,0.80)" : "rgba(255,255,255,0.42)");
                ctx.lineWidth = cardRoot.isSelected ? 2.2 : 1.5;
                ctx.lineCap = "round";
                ctx.lineJoin = "round";
                ctx.stroke();

                // Subtle graduation tick marks on the beaker outline
                ctx.strokeStyle = "rgba(255,255,255,0.28)";
                ctx.lineWidth = 1.0;
                for (var tick = 1; tick <= 3; tick++) {
                    var ty = bodyTop + lipDrop + tick * ((bodyBottom - bodyTop - lipDrop - 18) / 4);
                    var tickLen = (tick === 2) ? 10 : 6;
                    ctx.beginPath();
                    ctx.moveTo(bodyLeft + 4, ty);
                    ctx.lineTo(bodyLeft + 4 + tickLen, ty);
                    ctx.stroke();
                }
                ctx.restore();
            }
        }

        // Active indicator dot
        Rectangle {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 16
            anchors.rightMargin: 20
            width: 8
            height: 8
            radius: 4
            color: cardRoot.accentColor
            visible: cardRoot.isSelected
        }
    }

    // Theme Label below beaker
    Text {
        anchors.top: beakerContainer.bottom
        anchors.topMargin: 10
        anchors.left: parent.left
        anchors.right: parent.right
        text: cardRoot.themeName
        color: cardRoot.isSelected ? "#ffffff" : (cardRoot.isHovered ? "#e2e8f0" : "#cbd5e1")
        font.pixelSize: 13
        font.weight: cardRoot.isSelected ? Font.DemiBold : Font.Normal
        font.family: (typeof theme !== "undefined" && theme) ? theme.fontFamilyUi : "Segoe UI"
        horizontalAlignment: Text.AlignHCenter
        elide: Text.ElideRight

        Behavior on color { ColorAnimation { duration: 150 } }
    }

    MouseArea {
        id: cardMa
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onPositionChanged: function(mouse) {
            var nx = Math.max(0.0, Math.min(1.0, mouse.x / Math.max(1, width)));
            cardRoot.targetMouseX = nx;
            cardRoot.smoothTilt = (nx - 0.5) * 2.0;
            cardRoot.mouseSlosh = 1.0;
            sloshDecayTimer.restart();
        }
        onExited: {
            cardRoot.smoothTilt = 0.0;
            cardRoot.mouseSlosh = 0.0;
        }
        onClicked: cardRoot.themeClicked(cardRoot.themeId)
    }

    Timer {
        id: sloshDecayTimer
        interval: 260
        repeat: false
        onTriggered: cardRoot.mouseSlosh = 0.0
    }
}
