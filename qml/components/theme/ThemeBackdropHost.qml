import QtQuick 2.15
import QtQuick.Effects

// Reusable, data-driven atmospheric backdrop mounted behind IDE panels.
// Uses Loader gated on theme visual definitions so themes without layered
// visuals (e.g., Glass) allocate zero extra items, textures, or animations.
Item {
    id: root

    property var appTheme: null
    readonly property var visuals: (appTheme && appTheme.themeVisuals) ? appTheme.themeVisuals : ({})
    readonly property bool hasVisuals: Boolean(
        visuals && (
            (visuals.baseGradients && visuals.baseGradients.length > 0) ||
            (visuals.layers && visuals.layers.length > 0) ||
            (visuals.particles && visuals.particles.enabled === true)
        )
    )
    readonly property bool transparencyOn: appTheme ? appTheme.enableTransparency : true
    readonly property bool animationsOn: appTheme ? appTheme.enableAnimations : true

    anchors.fill: parent
    enabled: false
    clip: true
    visible: hasVisuals

    Loader {
        id: hostLoader
        anchors.fill: parent
        active: root.hasVisuals

        sourceComponent: Item {
            id: sceneRoot
            anchors.fill: parent

            readonly property var baseGradients: (root.visuals && root.visuals.baseGradients) ? root.visuals.baseGradients : []
            readonly property var layers: (root.visuals && root.visuals.layers) ? root.visuals.layers : []
            readonly property var particlesCfg: (root.visuals && root.visuals.particles) ? root.visuals.particles : null
            readonly property var effectsCfg: (root.visuals && root.visuals.effects) ? root.visuals.effects : ({})
            readonly property bool useBlur: Boolean(effectsCfg && effectsCfg.blur && effectsCfg.blur.enabled === true && Number(effectsCfg.blur.amount || 0) > 0)
            readonly property color fallbackBg: (root.visuals && root.visuals.fallbackColor) ? root.visuals.fallbackColor : "#090b0f"

            // Optional opaque backing when user disables window transparency
            Rectangle {
                anchors.fill: parent
                color: sceneRoot.fallbackBg
                visible: !root.transparencyOn
            }

            // Layer container (optionally blurred ONLY if theme explicitly enables it)
            Item {
                id: artStack
                anchors.fill: parent
                visible: !sceneRoot.useBlur

                // Layer 1: Atmospheric base gradients
                ThemeGradientLayer {
                    anchors.fill: parent
                    gradients: sceneRoot.baseGradients
                }

                // Distant particles behind mid/foreground layers
                ThemeParticleLayer {
                    anchors.fill: parent
                    z: Boolean(sceneRoot.particlesCfg && sceneRoot.particlesCfg.behindLayers === true) ? 1.5 : 0
                    appTheme: root.appTheme
                    config: sceneRoot.particlesCfg
                    targetPlane: Boolean(sceneRoot.particlesCfg && sceneRoot.particlesCfg.behindLayers === true) ? "all" : "far"
                    animationsEnabled: root.animationsOn
                    visible: Boolean(sceneRoot.particlesCfg && sceneRoot.particlesCfg.enabled === true)
                }

                // Layer 2 & 3: Custom SVG silhouettes, ink rock formations, snow ridges, fog
                Repeater {
                    model: sceneRoot.layers

                    delegate: Image {
                        id: artLayer
                        readonly property var spec: modelData || ({})
                        readonly property string anchorMode: String(spec.anchor || "fill").toLowerCase()
                        readonly property real wRatio: spec.widthRatio !== undefined ? Number(spec.widthRatio) : 1.0
                        readonly property real hRatio: spec.heightRatio !== undefined ? Number(spec.heightRatio) : 1.0
                        readonly property real xOff: (spec.xOffsetRatio !== undefined ? Number(spec.xOffsetRatio) : 0.0) * artStack.width
                        readonly property real yOff: (spec.yOffsetRatio !== undefined ? Number(spec.yOffsetRatio) : 0.0) * artStack.height
                        readonly property real targetW: artStack.width * wRatio
                        readonly property real targetH: artStack.height * hRatio
                        readonly property string srcPath: spec.source ? String(spec.source) : ""
                        readonly property string fm: String(spec.fillMode || "preserve-fit").toLowerCase()
                        readonly property real layerBlur: spec.blur !== undefined ? Math.max(0.0, Math.min(1.0, Number(spec.blur))) : 0.0
                        readonly property var motion: (spec.motion && typeof spec.motion === "object") ? spec.motion : null
                        readonly property bool hasDrift: Boolean(motion && (Number(motion.driftXRatio || 0) !== 0 || Number(motion.driftYRatio || 0) !== 0))
                        readonly property bool hasPulse: Boolean(motion && motion.opacityMin !== undefined && motion.opacityMax !== undefined)
                        readonly property bool hasOrbit: Boolean(motion && (Number(motion.orbitAngleDeg || 0) !== 0 || motion.orbitContinuous === true))
                        readonly property bool orbitCont: Boolean(motion && motion.orbitContinuous === true)
                        readonly property real orbitAngle: motion ? Number(motion.orbitAngleDeg || 0) : 0
                        readonly property real orbitDir: (motion && motion.orbitReverse === true) ? -1.0 : 1.0
                        readonly property real orbitPx: motion && motion.orbitPivotX !== undefined ? Number(motion.orbitPivotX) : 0.5
                        readonly property real orbitPy: motion && motion.orbitPivotY !== undefined ? Number(motion.orbitPivotY) : 0.5
                        readonly property int orbitDur: motion ? Math.max(4000, Math.round(Number(motion.orbitDurationMs || 24000))) : 24000
                        readonly property bool motionActive: Boolean(
                            motion && root.visible && root.animationsOn && Qt.application.state === Qt.ApplicationActive && artStack.width > 0
                        )
                        readonly property real baseOpacity: spec.opacity !== undefined ? Number(spec.opacity) : 1.0
                        z: spec.z !== undefined ? Number(spec.z) : 1
                        readonly property real driftDx: motion ? (Number(motion.driftXRatio || 0) * artStack.width) : 0
                        readonly property real driftDy: motion ? (Number(motion.driftYRatio || 0) * artStack.height) : 0
                        readonly property int driftDur: motion ? Math.max(4000, Math.round(Number(motion.durationMs || 24000))) : 24000
                        readonly property int pulseDur: motion ? Math.max(4000, Math.round(Number(motion.pulseDurationMs || 16000))) : 16000

                        cache: true
                        smooth: true
                        asynchronous: false
                        opacity: artLayer.baseOpacity
                        layer.enabled: artLayer.layerBlur > 0
                        layer.effect: MultiEffect {
                            blurEnabled: true
                            blur: artLayer.layerBlur
                            blurMax: 24
                            autoPaddingEnabled: true
                        }
                        source: (root.appTheme && srcPath && root.appTheme.themeAssetUrl)
                                ? root.appTheme.themeAssetUrl(srcPath)
                                : ""
                        fillMode: fm === "stretch" ? Image.Stretch
                                : (fm === "preserve-crop" ? Image.PreserveAspectCrop
                                : (fm === "tile" ? Image.Tile : Image.PreserveAspectFit))

                        // Cap decoded SVG/raster dimensions gracefully to prevent RAM spikes on resize
                        readonly property bool isSvg: srcPath.toLowerCase().endsWith(".svg")
                        sourceSize: isSvg
                                    ? Qt.size(Math.max(128, Math.min(1920, Math.round(targetW))),
                                              Math.max(128, Math.min(1080, Math.round(targetH))))
                                    : Qt.size(0, 0)

                        width: (anchorMode === "fill" || anchorMode === "bottom-fill" || anchorMode === "top-fill")
                               ? artStack.width
                               : Math.round(targetW)
                        height: anchorMode === "fill"
                                ? artStack.height
                                : Math.round(targetH)

                        x: {
                            if (anchorMode === "top-right" || anchorMode === "bottom-right" || anchorMode === "right") {
                                return artStack.width - width + xOff;
                            }
                            if (anchorMode === "top-center" || anchorMode === "bottom-center" || anchorMode === "center") {
                                return (artStack.width - width) * 0.5 + xOff;
                            }
                            return xOff;
                        }
                        y: {
                            if (anchorMode === "bottom-left" || anchorMode === "bottom-right" || anchorMode === "bottom-center" || anchorMode === "bottom-fill") {
                                return artStack.height - height + yOff;
                            }
                            if (anchorMode === "center" || anchorMode === "left" || anchorMode === "right") {
                                return (artStack.height - height) * 0.5 + yOff;
                            }
                            return yOff;
                        }

                        // Subtle horizontal alignment for preserve-fit anchored to corners
                        horizontalAlignment: (anchorMode.indexOf("right") >= 0) ? Image.AlignRight
                                           : ((anchorMode.indexOf("left") >= 0) ? Image.AlignLeft : Image.AlignHCenter)
                        verticalAlignment: (anchorMode.indexOf("bottom") >= 0) ? Image.AlignBottom
                                         : ((anchorMode.indexOf("top") >= 0) ? Image.AlignTop : Image.AlignVCenter)

                        // GPU compositor transform for subtle drifting fog & orbital arc rotation (zero layout churn / zero timers)
                        transform: [
                            Translate {
                                id: layerDrift
                                objectName: "layerDrift"
                                x: 0
                                y: 0
                            },
                            Rotation {
                                id: layerOrbit
                                objectName: "layerOrbit"
                                origin.x: artLayer.width * artLayer.orbitPx
                                origin.y: artLayer.height * artLayer.orbitPy
                                angle: 0
                            }
                        ]

                        SequentialAnimation {
                            loops: Animation.Infinite
                            running: artLayer.hasOrbit && !artLayer.orbitCont && artLayer.motionActive
                            NumberAnimation { target: layerOrbit; property: "angle"; from: -artLayer.orbitAngle * artLayer.orbitDir; to: artLayer.orbitAngle * artLayer.orbitDir; duration: artLayer.orbitDur; easing.type: Easing.InOutSine }
                            NumberAnimation { target: layerOrbit; property: "angle"; from: artLayer.orbitAngle * artLayer.orbitDir; to: -artLayer.orbitAngle * artLayer.orbitDir; duration: artLayer.orbitDur; easing.type: Easing.InOutSine }
                        }

                        NumberAnimation {
                            target: layerOrbit
                            property: "angle"
                            from: artLayer.orbitDir > 0 ? 0 : 360
                            to: artLayer.orbitDir > 0 ? 360 : 0
                            duration: artLayer.orbitDur
                            loops: Animation.Infinite
                            running: artLayer.hasOrbit && artLayer.orbitCont && artLayer.motionActive
                        }

                        SequentialAnimation {
                            loops: Animation.Infinite
                            running: artLayer.hasDrift && artLayer.motionActive && artLayer.driftDx !== 0
                            NumberAnimation { target: layerDrift; property: "x"; from: -artLayer.driftDx; to: artLayer.driftDx; duration: artLayer.driftDur; easing.type: Easing.InOutSine }
                            NumberAnimation { target: layerDrift; property: "x"; from: artLayer.driftDx; to: -artLayer.driftDx; duration: artLayer.driftDur; easing.type: Easing.InOutSine }
                        }

                        SequentialAnimation {
                            loops: Animation.Infinite
                            running: artLayer.hasDrift && artLayer.motionActive && artLayer.driftDy !== 0
                            NumberAnimation { target: layerDrift; property: "y"; from: -artLayer.driftDy; to: artLayer.driftDy; duration: Math.round(artLayer.driftDur * 0.78); easing.type: Easing.InOutSine }
                            NumberAnimation { target: layerDrift; property: "y"; from: artLayer.driftDy; to: -artLayer.driftDy; duration: Math.round(artLayer.driftDur * 0.78); easing.type: Easing.InOutSine }
                        }

                        SequentialAnimation {
                            loops: Animation.Infinite
                            running: artLayer.hasPulse && artLayer.motionActive
                            NumberAnimation {
                                target: artLayer; property: "opacity"
                                from: (artLayer.motion && artLayer.motion.opacityMin !== undefined) ? Number(artLayer.motion.opacityMin) : artLayer.baseOpacity
                                to: (artLayer.motion && artLayer.motion.opacityMax !== undefined) ? Number(artLayer.motion.opacityMax) : artLayer.baseOpacity
                                duration: artLayer.pulseDur; easing.type: Easing.InOutSine
                            }
                            NumberAnimation {
                                target: artLayer; property: "opacity"
                                from: (artLayer.motion && artLayer.motion.opacityMax !== undefined) ? Number(artLayer.motion.opacityMax) : artLayer.baseOpacity
                                to: (artLayer.motion && artLayer.motion.opacityMin !== undefined) ? Number(artLayer.motion.opacityMin) : artLayer.baseOpacity
                                duration: artLayer.pulseDur; easing.type: Easing.InOutSine
                            }
                        }
                    }
                }

                // Mid & near particles gliding softly in front of backdrop formations (still behind IDE text!)
                ThemeParticleLayer {
                    anchors.fill: parent
                    appTheme: root.appTheme
                    config: sceneRoot.particlesCfg
                    targetPlane: "mid"
                    animationsEnabled: root.animationsOn
                    visible: Boolean(sceneRoot.particlesCfg && sceneRoot.particlesCfg.enabled === true && sceneRoot.particlesCfg.behindLayers !== true)
                }
                ThemeParticleLayer {
                    anchors.fill: parent
                    appTheme: root.appTheme
                    config: sceneRoot.particlesCfg
                    targetPlane: "near"
                    animationsEnabled: root.animationsOn
                    visible: Boolean(sceneRoot.particlesCfg && sceneRoot.particlesCfg.enabled === true && sceneRoot.particlesCfg.behindLayers !== true)
                }
            }

            // Optional opt-in blur pass (inactive for Alpine by default for peak performance)
            Loader {
                anchors.fill: parent
                active: sceneRoot.useBlur
                sourceComponent: MultiEffect {
                    anchors.fill: parent
                    source: artStack
                    blurEnabled: true
                    blur: Number(sceneRoot.effectsCfg.blur.amount || 0.2)
                    blurMax: 24
                }
            }
        }
    }
}
