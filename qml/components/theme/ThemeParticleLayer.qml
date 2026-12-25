import QtQuick 2.15

// Lightweight, zero-allocation, zero-timer ambient particle layer (e.g., subtle snowfall or drifting petals/sprites).
// Uses a fixed pool of GPU-rendered rounded Rectangles or cached Image/SVG sprites animated via native NumberAnimation.
Item {
    id: root

    property var appTheme: null
    property var config: null
    property bool animationsEnabled: true
    property string targetPlane: "all" // "all", "far", "mid", "near"

    readonly property bool isActive: Boolean(
        visible &&
        config &&
        config.enabled === true &&
        animationsEnabled &&
        Qt.application.state === Qt.ApplicationActive
    )

    readonly property string spriteSource: {
        var cfg = root.config;
        if (!cfg || !cfg.source || !root.appTheme || !root.appTheme.themeAssetUrl) return "";
        return root.appTheme.themeAssetUrl(String(cfg.source));
    }
    readonly property bool useSprite: root.spriteSource.length > 0

    readonly property var particleSeeds: {
        var cfg = root.config;
        if (!cfg || cfg.enabled !== true) return [];

        var total = Math.max(0, Math.min(48, Math.round(cfg.count !== undefined ? Number(cfg.count) : 28)));
        var minSz = cfg.minSize !== undefined ? Number(cfg.minSize) : 1.5;
        var maxSz = cfg.maxSize !== undefined ? Number(cfg.maxSize) : 3.8;
        var minOp = cfg.minOpacity !== undefined ? Number(cfg.minOpacity) : 0.14;
        var maxOp = cfg.maxOpacity !== undefined ? Number(cfg.maxOpacity) : 0.50;
        var minDur = Math.max(800, cfg.minDurationMs !== undefined ? Number(cfg.minDurationMs) : 12000);
        var maxDur = Math.max(minDur + 400, cfg.maxDurationMs !== undefined ? Number(cfg.maxDurationMs) : 24000);
        var swayBase = cfg.swayX !== undefined ? Number(cfg.swayX) : 14;
        var pColor = cfg.color || "#e6edf5";
        var enableRotate = Boolean(cfg.rotate === true);
        var minSpin = cfg.minSpinDeg !== undefined ? Number(cfg.minSpinDeg) : -45;
        var maxSpin = cfg.maxSpinDeg !== undefined ? Number(cfg.maxSpinDeg) : 45;
        var swayRot = cfg.swayRotDeg !== undefined ? Number(cfg.swayRotDeg) : 0;
        var allowHalo = cfg.halo !== undefined ? Boolean(cfg.halo) : !root.useSprite;
        var gapRatio = cfg.offscreenGapRatio !== undefined ? Math.max(0.0, Math.min(2.0, Number(cfg.offscreenGapRatio))) : 0.0;
        var hasSpawnY = (cfg.spawnYMin !== undefined || cfg.spawnYMax !== undefined);
        var sxMin = cfg.spawnXMin !== undefined ? Number(cfg.spawnXMin) : 0.0;
        var sxMax = cfg.spawnXMax !== undefined ? Number(cfg.spawnXMax) : 1.0;
        var syMin = cfg.spawnYMin !== undefined ? Number(cfg.spawnYMin) : 0.0;
        var syMax = cfg.spawnYMax !== undefined ? Number(cfg.spawnYMax) : syMin;
        var hlEvery = cfg.highlightEvery !== undefined ? Math.max(0, Math.round(Number(cfg.highlightEvery))) : 0;
        var hlOp = cfg.highlightOpacity !== undefined ? Math.max(0.0, Math.min(1.0, Number(cfg.highlightOpacity))) : maxOp;

        // Deterministic PRNG so particles distribute evenly without layout flicker
        var seedVal = cfg.seed !== undefined ? Math.max(1, Math.round(Number(cfg.seed))) : 13379;
        function rand() {
            seedVal = (seedVal * 16807) % 2147483647;
            return (seedVal - 1) / 2147483646;
        }

        var items = [];
        for (var i = 0; i < total; i++) {
            var depthRoll = rand();
            var plane = depthRoll < 0.45 ? "far" : (depthRoll < 0.82 ? "mid" : "near");
            var depthFactor = plane === "far" ? 0.25 : (plane === "mid" ? 0.60 : 1.0);

            if (root.targetPlane !== "all" && plane !== root.targetPlane) {
                rand(); rand(); rand(); rand(); rand(); rand(); rand(); rand();
                continue;
            }

            var sizeJitter = rand();
            var sz = minSz + (maxSz - minSz) * (depthFactor * 0.72 + sizeJitter * 0.28);
            var isHighlight = hlEvery > 0 && (i % hlEvery === 0);
            var op = isHighlight ? hlOp : (minOp + (maxOp - minOp) * (depthFactor * 0.75 + rand() * 0.25));
            if (isHighlight) rand();
            // Distant particles fall slower, near particles fall slightly faster
            var dur = maxDur - (maxDur - minDur) * (depthFactor * 0.7 + rand() * 0.3);
            var rotBase = enableRotate ? (rand() * 360.0) : 0.0;
            var spinDeg = enableRotate ? (minSpin + (maxSpin - minSpin) * rand()) : 0.0;

            items.push({
                xRatio: sxMin + rand() * Math.max(0.0, sxMax - sxMin),
                yStartRatio: hasSpawnY ? (syMin + rand() * Math.max(0.0, syMax - syMin)) : -1.0,
                phase: rand(),
                size: sz,
                opacity: op,
                duration: Math.round(dur),
                swayAmp: swayBase * (0.45 + depthFactor * 0.75) * (0.65 + rand() * 0.7),
                swayFreq: 1.0 + Math.floor(rand() * 2.0),
                halo: allowHalo && (plane === "near"),
                color: pColor,
                rotBase: rotBase,
                spinDeg: spinDeg,
                swayRot: enableRotate ? swayRot : 0.0,
                gapRatio: gapRatio,
                depthFactor: depthFactor
            });
        }
        return items;
    }

    anchors.fill: parent
    enabled: false
    clip: true

    Repeater {
        model: root.particleSeeds

        delegate: Item {
            id: flake
            readonly property var s: modelData
            readonly property real driftSpan: (root.config && root.config.driftX !== undefined) ? Number(root.config.driftX) : 36
            readonly property real pNorm: t - Math.floor(t)
            readonly property real activeSpan: 1.0 / (1.0 + s.gapRatio)
            readonly property real travelNorm: Math.min(1.0, pNorm / Math.max(0.05, activeSpan))
            readonly property bool inCycle: pNorm <= activeSpan
            readonly property real padY: root.useSprite ? (s.size + 18) : 14

            property real t: s.phase

            width: s.halo ? (s.size * 2.4) : s.size
            height: width
            visible: inCycle
            opacity: inCycle
                ? (s.opacity * (
                    travelNorm < 0.08 ? (travelNorm / 0.08) :
                    (travelNorm > 0.88 ? ((1.0 - travelNorm) / 0.12) : 1.0)
                ))
                : 0.0
            x: (s.xRatio * Math.max(1, root.width))
               + Math.sin(t * 6.283185 * s.swayFreq + s.phase * 6.283185) * s.swayAmp
               + (s.yStartRatio >= 0 ? (travelNorm * driftSpan) : ((travelNorm - 0.5) * driftSpan))
               - width * 0.5
            y: s.yStartRatio >= 0
               ? ((s.yStartRatio * Math.max(1, root.height)) + travelNorm * (Math.max(1, root.height) * (1.0 - s.yStartRatio) + padY) - height * 0.5)
               : ((travelNorm * (Math.max(1, root.height) + padY * 2.0)) - padY - height * 0.5)
            rotation: root.useSprite
                ? (s.rotBase + travelNorm * s.spinDeg + Math.sin(t * 6.283185 * s.swayFreq + s.phase * 6.283185) * s.swayRot)
                : 0.0

            NumberAnimation on t {
                from: flake.s.phase
                to: flake.s.phase + 1.0
                duration: flake.s.duration
                loops: Animation.Infinite
                running: root.isActive && root.width > 0 && root.height > 0
            }

            // Whisper-faint soft halo for near-plane dot particles (zero shaders/blur)
            Rectangle {
                anchors.centerIn: parent
                width: parent.width
                height: parent.height
                radius: width * 0.5
                color: flake.s.color
                opacity: 0.16
                visible: !root.useSprite && flake.s.halo
            }

            Rectangle {
                anchors.centerIn: parent
                width: flake.s.size
                height: flake.s.size
                radius: width * 0.5
                color: flake.s.color
                visible: !root.useSprite
            }

            // Optional cached SVG/image sprite particle (e.g., drifting petals/blooms)
            Image {
                anchors.fill: parent
                visible: root.useSprite
                source: root.spriteSource
                fillMode: Image.PreserveAspectFit
                smooth: true
                cache: true
                asynchronous: false
                sourceSize: Qt.size(
                    Math.max(24, Math.min(192, Math.round(flake.s.size * 2))),
                    Math.max(24, Math.min(192, Math.round(flake.s.size * 2)))
                )
            }
        }
    }
}
