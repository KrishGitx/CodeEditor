import QtQuick 2.15

// Reusable top-level atmospheric overlay (grain, ink-hatch texture, subtle edge vignette).
// Mouse-transparent and gated via Loader so themes without overlays (e.g., Glass) incur zero cost.
Item {
    id: root

    property var appTheme: null
    readonly property var visuals: (appTheme && appTheme.themeVisuals) ? appTheme.themeVisuals : ({})
    readonly property var overlays: (visuals && visuals.overlays) ? visuals.overlays : null
    readonly property bool hasOverlays: Boolean(
        overlays && (
            (overlays.grain && overlays.grain.enabled === true) ||
            (overlays.hatch && overlays.hatch.enabled === true) ||
            (overlays.vignette && overlays.vignette.enabled === true)
        )
    )

    anchors.fill: parent
    enabled: false
    clip: true
    visible: hasOverlays

    Loader {
        anchors.fill: parent
        active: root.hasOverlays

        sourceComponent: Item {
            anchors.fill: parent

            readonly property var grainCfg: (root.overlays && root.overlays.grain) ? root.overlays.grain : null
            readonly property var hatchCfg: (root.overlays && root.overlays.hatch) ? root.overlays.hatch : null
            readonly property var vigCfg: (root.overlays && root.overlays.vignette) ? root.overlays.vignette : null

            // Subtle monochrome paper/ink grain tile
            Image {
                anchors.fill: parent
                visible: Boolean(grainCfg && grainCfg.enabled === true && grainCfg.source)
                source: (root.appTheme && grainCfg && grainCfg.source && root.appTheme.themeAssetUrl)
                        ? root.appTheme.themeAssetUrl(String(grainCfg.source))
                        : ""
                fillMode: (grainCfg && grainCfg.tile === false) ? Image.Stretch : Image.Tile
                opacity: (grainCfg && grainCfg.opacity !== undefined) ? Number(grainCfg.opacity) : 0.05
                cache: true
                asynchronous: false
                enabled: false
            }

            // Ultra-delicate ink cross-hatch texture tile
            Image {
                anchors.fill: parent
                visible: Boolean(hatchCfg && hatchCfg.enabled === true && hatchCfg.source)
                source: (root.appTheme && hatchCfg && hatchCfg.source && root.appTheme.themeAssetUrl)
                        ? root.appTheme.themeAssetUrl(String(hatchCfg.source))
                        : ""
                fillMode: (hatchCfg && hatchCfg.tile === false) ? Image.Stretch : Image.Tile
                opacity: (hatchCfg && hatchCfg.opacity !== undefined) ? Number(hatchCfg.opacity) : 0.04
                cache: true
                asynchronous: false
                enabled: false
            }

            // Lightweight GPU edge vignette (4 linear fades, zero Canvas/shader overhead)
            Item {
                id: vigBox
                anchors.fill: parent
                visible: Boolean(vigCfg && vigCfg.enabled === true)
                readonly property color vc: (vigCfg && vigCfg.color) ? vigCfg.color : "#05070a"
                readonly property real vo: (vigCfg && vigCfg.opacity !== undefined) ? Number(vigCfg.opacity) : 0.35
                opacity: vo

                // Top edge feather
                Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: Math.round(parent.height * 0.14)
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: vigBox.vc }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }
                // Bottom edge feather
                Rectangle {
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.right: parent.right
                    height: Math.round(parent.height * 0.22)
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 1.0; color: vigBox.vc }
                    }
                }
                // Left edge feather
                Rectangle {
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    width: Math.round(parent.width * 0.12)
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: vigBox.vc }
                        GradientStop { position: 1.0; color: "transparent" }
                    }
                }
                // Right edge feather
                Rectangle {
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    width: Math.round(parent.width * 0.12)
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 1.0; color: vigBox.vc }
                    }
                }
            }
        }
    }
}
