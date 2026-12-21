import QtQuick 2.15
import QtQuick.Controls 2.15
import QtQuick.Layouts 1.15
import QtQuick.Dialogs
import QtQuick.Shapes
import QtCore
import "."

Rectangle {
    id: root

    // Tools: "hand", "pen", "box", "todo", "connect", "eraser"
    property string activeTool: "pen"
    property string activeColor: "#0078d4"
    property real strokeWidth: 2.5
    property real textFontSize: 16
    property bool selectedNodeIsText: false

    function adjustActiveSize(delta) {
        if (root.activeTool === "text" || root.selectedNodeIsText) {
            var nextFont = Math.max(8, Math.min(72, Math.round(root.textFontSize + (delta * 2))));
            root.textFontSize = nextFont;
            if (root.selectedNodeId) {
                for (var ni = 0; ni < nodeModel.count; ni++) {
                    if (nodeModel.get(ni).nodeId === root.selectedNodeId) {
                        nodeModel.setProperty(ni, "fontSize", nextFont);
                        break;
                    }
                }
            }
        } else {
            root.strokeWidth = Math.max(1.0, Math.min(24.0, Math.round((root.strokeWidth + delta) * 10) / 10));
        }
    }
    property var freehandPaths: [] // Array of { color: string, width: real, points: [{x, y}] }
    property var currentPathPoints: []
    property var connections: [] // Array of { fromId: string, toId: string, color: string }
    property string connectSourceId: ""
    property var undoStack: []

    function makeNodeId() {
        return "n_" + Date.now() + "_" + Math.floor(Math.random() * 100000);
    }

    function removeNodeAt(idx) {
        if (idx < 0 || idx >= nodeModel.count) return;
        var n = nodeModel.get(idx);
        var nid = n ? (n.nodeId || "") : "";
        nodeModel.remove(idx);
        if (nid && root.connections && root.connections.length > 0) {
            root.connections = root.connections.filter(function(c) {
                return c.fromId !== nid && c.toId !== nid;
            });
        }
        if (root.connectSourceId === nid) root.connectSourceId = "";
        drawCanvas.requestPaint();
    }

    Timer {
        id: modifiedDebounceTimer
        interval: 350
        repeat: false
        onTriggered: root.modified()
    }

    function pushUndoSnapshot(debounceModified) {
        var nodesCopy = [];
        for (var i = 0; i < nodeModel.count; i++) {
            var n = nodeModel.get(i);
            nodesCopy.push({
                nodeId: n.nodeId || root.makeNodeId(),
                type: n.type || n.nodeType || "box",
                nodeType: n.nodeType || n.type || "box",
                title: n.title, bodyText: n.bodyText,
                nodeX: n.nodeX, nodeY: n.nodeY, nodeW: n.nodeW, nodeH: n.nodeH,
                borderColor: n.borderColor, bgColor: n.bgColor,
                fontSize: n.fontSize || 16
            });
        }
        var snap = {
            paths: (root.freehandPaths || []).slice(),
            nodes: nodesCopy,
            connections: (root.connections || []).slice()
        };
        var st = root.undoStack.slice();
        st.push(snap);
        if (st.length > 25) st.shift();
        root.undoStack = st;
        if (debounceModified === true) {
            modifiedDebounceTimer.restart();
        } else {
            root.modified();
        }
    }

    function undo() {
        if (!root.undoStack || root.undoStack.length === 0) return;
        var st = root.undoStack.slice();
        var snap = st.pop();
        root.undoStack = st;
        root.freehandPaths = snap.paths || [];
        root.connections = snap.connections || [];
        root.currentPathPoints = [];
        nodeModel.clear();
        var nodes = snap.nodes || [];
        for (var i = 0; i < nodes.length; i++) {
            nodeModel.append(nodes[i]);
        }
        drawCanvas.requestPaint();
    }

    function serializeDrwx() {
        var nodesCopy = [];
        for (var i = 0; i < nodeModel.count; i++) {
            var n = nodeModel.get(i);
            nodesCopy.push({
                nodeId: n.nodeId || root.makeNodeId(),
                type: n.type || n.nodeType || "box",
                nodeType: n.nodeType || n.type || "box",
                title: n.title, bodyText: n.bodyText,
                nodeX: n.nodeX, nodeY: n.nodeY, nodeW: n.nodeW, nodeH: n.nodeH,
                borderColor: n.borderColor, bgColor: n.bgColor,
                fontSize: n.fontSize || 16
            });
        }
        var cleanPaths = [];
        var rawPaths = root.freehandPaths || [];
        for (var pi = 0; pi < rawPaths.length; pi++) {
            var rp = rawPaths[pi];
            if (!rp) continue;
            cleanPaths.push({
                color: rp.color || "#0078d4",
                width: rp.width || 2.5,
                points: rp.points || []
            });
        }
        return JSON.stringify({
            format: "dgx-drwx",
            version: 1,
            panX: root.panX,
            panY: root.panY,
            zoomScale: root.zoomScale,
            strokeWidth: root.strokeWidth,
            activeColor: root.activeColor,
            freehandPaths: cleanPaths,
            connections: root.connections || [],
            nodes: nodesCopy
        });
    }

    function loadDrwxJson(rawJson, preserveUndo) {
        try {
            var d = JSON.parse(rawJson);
            if (!d) return;
            if (preserveUndo === true) {
                root.pushUndoSnapshot();
            } else {
                root.undoStack = [];
            }
            root.freehandPaths = d.freehandPaths || [];
            root.connections = d.connections || [];
            root.currentPathPoints = [];
            root.panX = (d.panX !== undefined) ? d.panX : 0.0;
            root.panY = (d.panY !== undefined) ? d.panY : 0.0;
            root.zoomScale = (d.zoomScale !== undefined) ? d.zoomScale : 1.0;
            root.strokeWidth = (d.strokeWidth !== undefined) ? d.strokeWidth : 2.5;
            if (d.activeColor) root.activeColor = d.activeColor;
            nodeModel.clear();
            var nodes = d.nodes || [];
            for (var i = 0; i < nodes.length; i++) {
                var nd = nodes[i];
                if (!nd.nodeId) nd.nodeId = root.makeNodeId();
                if (!nd.type && nd.nodeType) nd.type = nd.nodeType;
                nodeModel.append(nd);
            }
            bgCanvas.requestPaint();
            drawCanvas.requestPaint();
        } catch (e) {
            console.log("[Whiteboard] Error loading .drwx:", e);
        }
    }

    function resetBlank() {
        root.undoStack = [];
        root.freehandPaths = [];
        root.connections = [];
        root.currentPathPoints = [];
        root.connectSourceId = "";
        root.panX = 0.0;
        root.panY = 0.0;
        root.zoomScale = 1.0;
        nodeModel.clear();
        bgCanvas.requestPaint();
        drawCanvas.requestPaint();
    }

    focus: visible
    onVisibleChanged: {
        if (visible) root.forceActiveFocus();
    }
    Keys.onPressed: function(event) {
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Z) {
            root.undo();
            event.accepted = true;
            return;
        }
        if (!event.modifiers && (event.key === Qt.Key_E)) {
            root.activeTool = "eraser";
            event.accepted = true;
            return;
        }
        if (!event.modifiers && (event.key === Qt.Key_P || event.key === Qt.Key_B)) {
            root.activeTool = "pen";
            event.accepted = true;
            return;
        }
        if (!event.modifiers && (event.key === Qt.Key_H)) {
            root.activeTool = "hand";
            event.accepted = true;
            return;
        }
        if (!event.modifiers && (event.key === Qt.Key_T)) {
            root.activeTool = "text";
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_BracketRight || event.key === Qt.Key_Plus || event.key === Qt.Key_Equal) {
            root.adjustActiveSize(1);
            event.accepted = true;
            return;
        }
        if (event.key === Qt.Key_BracketLeft || event.key === Qt.Key_Minus) {
            root.adjustActiveSize(-1);
            event.accepted = true;
            return;
        }
    }

    // Pan and Zoom Transformation (Infinite Canvas)
    property real panX: 0.0
    property real panY: 0.0
    property real zoomScale: 1.0

    // Drag tracking for panning
    property real lastMouseX: 0.0
    property real lastMouseY: 0.0
    property bool isPanning: false

    // Eraser cursor position
    property real eraserScreenX: -100
    property real eraserScreenY: -100
    property real eraserRadius: 18

    property string currentFilePath: ""

    signal closeRequested()
    signal fileSaved(string filePath)
    signal saveCancelled()
    signal directSaveRequested()
    signal modified()

    function openSaveDialog() {
        saveDrwxDialog.open();
    }

    color: theme ? theme.bgEditor : "#1e1e1e"
    clip: true

    // Photoshop-like Fit / Center View (Ctrl+0)
    function centerAndFitView() {
        var minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity;
        var hasContent = false;

        // Check freehand strokes
        for (var i = 0; i < root.freehandPaths.length; i++) {
            var pts = root.freehandPaths[i].points;
            if (!pts) continue;
            for (var j = 0; j < pts.length; j++) {
                minX = Math.min(minX, pts[j].x);
                minY = Math.min(minY, pts[j].y);
                maxX = Math.max(maxX, pts[j].x);
                maxY = Math.max(maxY, pts[j].y);
                hasContent = true;
            }
        }

        // Check architecture blocks & sticky notes
        for (var k = 0; k < nodeModel.count; k++) {
            var node = nodeModel.get(k);
            minX = Math.min(minX, node.nodeX);
            minY = Math.min(minY, node.nodeY);
            maxX = Math.max(maxX, node.nodeX + (node.nodeW || 180));
            maxY = Math.max(maxY, node.nodeY + (node.nodeH || 90));
            hasContent = true;
        }

        if (!hasContent) {
            root.panX = 0;
            root.panY = 0;
            root.zoomScale = 1.0;
        } else {
            var contentW = Math.max(120, maxX - minX);
            var contentH = Math.max(120, maxY - minY);
            var midX = (minX + maxX) / 2;
            var midY = (minY + maxY) / 2;

            var padding = 90;
            var viewW = Math.max(200, root.width - padding * 2);
            var viewH = Math.max(200, root.height - padding * 2);

            var scaleX = viewW / contentW;
            var scaleY = viewH / contentH;
            var targetZoom = Math.max(0.35, Math.min(1.4, Math.min(scaleX, scaleY)));

            root.zoomScale = targetZoom;
            root.panX = (root.width / 2) - (midX * targetZoom);
            root.panY = (root.height / 2) - (midY * targetZoom);
        }

        bgCanvas.requestPaint();
        drawCanvas.requestPaint();
    }

    // Photoshop Ctrl+0 Shortcut
    Shortcut {
        sequence: "Ctrl+0"
        onActivated: root.centerAndFitView()
    }
    Shortcut {
        sequence: "Ctrl+NumPad0"
        onActivated: root.centerAndFitView()
    }

    // Convert Screen coordinates to World Canvas coordinates
    function screenToWorld(sx, sy) {
        return {
            x: (sx - root.panX) / root.zoomScale,
            y: (sy - root.panY) / root.zoomScale
        };
    }

    // Convert World Canvas coordinates to Screen coordinates
    function worldToScreen(wx, wy) {
        return {
            x: (wx * root.zoomScale) + root.panX,
            y: (wy * root.zoomScale) + root.panY
        };
    }

    // Erase freehand strokes & nodes near world position (wx, wy)
    function eraseAt(wx, wy) {
        var radiusInWorld = (root.eraserRadius + 6) / root.zoomScale;
        var r2 = radiusInWorld * radiusInWorld;
        var hitPathIndices = [];
        var hitNodeIndices = [];

        // 1. Identify hit freehand strokes
        for (var i = root.freehandPaths.length - 1; i >= 0; i--) {
            var path = root.freehandPaths[i];
            if (!path.points) continue;

            var hit = false;
            for (var j = 0; j < path.points.length; j++) {
                var dx = path.points[j].x - wx;
                var dy = path.points[j].y - wy;
                if ((dx * dx + dy * dy) <= r2) {
                    hit = true;
                    break;
                }
            }
            if (hit) hitPathIndices.push(i);
        }

        // 2. Identify hit architecture blocks & sticky notes
        for (var k = nodeModel.count - 1; k >= 0; k--) {
            var n = nodeModel.get(k);
            var nx1 = n.nodeX - radiusInWorld;
            var nx2 = n.nodeX + (n.nodeW || 180) + radiusInWorld;
            var ny1 = n.nodeY - radiusInWorld;
            var ny2 = n.nodeY + (n.nodeH || 90) + radiusInWorld;

            if (wx >= nx1 && wx <= nx2 && wy >= ny1 && wy <= ny2) {
                hitNodeIndices.push(k);
            }
        }

        if (hitPathIndices.length === 0 && hitNodeIndices.length === 0) return;

        // Snapshot once before mutating so Ctrl+Z cleanly restores erased items
        root.pushUndoSnapshot(true);

        for (var pi = 0; pi < hitPathIndices.length; pi++) {
            root.freehandPaths.splice(hitPathIndices[pi], 1);
        }
        for (var ni = 0; ni < hitNodeIndices.length; ni++) {
            root.removeNodeAt(hitNodeIndices[ni]);
        }

        drawCanvas.requestPaint();
    }

    // 1. Infinite Blueprint Dot Grid Background (GPU-tiled SVG — zero Canvas resize leak: WB-001)
    Item {
        id: bgCanvas
        anchors.fill: parent
        clip: true
        function requestPaint() {}

        readonly property real rawStep: 24 * root.zoomScale
        readonly property real step: Math.max(18, rawStep)
        readonly property real offsetX: ((root.panX % step) + step) % step
        readonly property real offsetY: ((root.panY % step) + step) % step
        readonly property real dotRadius: Math.max(0.8, 1.2 * Math.min(1.5, root.zoomScale))
        readonly property string dotColor: (theme ? theme.borderSubtle : "#282828").toString().replace("#", "%23")
        readonly property int tilePx: Math.max(18, Math.round(step))
        readonly property string tileSvg: "data:image/svg+xml;utf8,<svg xmlns='http://www.w3.org/2000/svg' width='" + tilePx + "' height='" + tilePx + "' viewBox='0 0 " + tilePx + " " + tilePx + "'><circle cx='" + (dotRadius + 0.5).toFixed(2) + "' cy='" + (dotRadius + 0.5).toFixed(2) + "' r='" + dotRadius.toFixed(2) + "' fill='" + dotColor + "'/></svg>"

        Image {
            x: bgCanvas.offsetX - bgCanvas.step
            y: bgCanvas.offsetY - bgCanvas.step
            width: bgCanvas.width + bgCanvas.step * 2
            height: bgCanvas.height + bgCanvas.step * 2
            fillMode: Image.Tile
            source: bgCanvas.tileSvg
            cache: true
            smooth: false
        }
    }

    // 2. Freehand Drawing & Connections Layer (QtQuick.Shapes vector geometry — zero Canvas leak: WB-001)
    Item {
        id: drawCanvas
        anchors.fill: parent
        z: 2
        clip: true

        property var renderedConnections: []
        property var _shapeMap: ({})
        property int _nextSid: 1

        function _toQPoints(pts) {
            var out = [];
            if (!pts) return out;
            for (var i = 0; i < pts.length; i++) {
                out.push(Qt.point(pts[i].x, pts[i].y));
            }
            return out;
        }

        function _edgePoint(box, targetX, targetY) {
            var cx = box.nodeX + box.nodeW * 0.5;
            var cy = box.nodeY + box.nodeH * 0.5;
            var dx = targetX - cx;
            var dy = targetY - cy;
            if (dx === 0 && dy === 0) return { x: cx, y: cy };
            var hw = box.nodeW * 0.5;
            var hh = box.nodeH * 0.5;
            var sx = dx !== 0 ? hw / Math.abs(dx) : 1e9;
            var sy = dy !== 0 ? hh / Math.abs(dy) : 1e9;
            var t = Math.min(sx, sy);
            return { x: cx + dx * t, y: cy + dy * t };
        }

        function _clearAllShapes() {
            var sm = drawCanvas._shapeMap;
            for (var k in sm) {
                if (sm[k]) sm[k].destroy();
            }
            drawCanvas._shapeMap = ({});
        }

        function _rebuildGeometry() {
            // Incremental diff by path _sid: O(1) per added/erased/undone stroke (no O(N^2) rebuild)
            var fp = root.freehandPaths || [];
            var sm = drawCanvas._shapeMap;
            var alive = {};
            for (var i = 0; i < fp.length; i++) {
                var p = fp[i];
                if (!p || !p.points || p.points.length < 2) continue;
                if (!p._sid) {
                    p._sid = "s_" + (drawCanvas._nextSid++);
                }
                var sid = p._sid;
                alive[sid] = true;
                if (!sm[sid]) {
                    if (!p._qpoints || p._qpoints.length !== p.points.length) {
                        p._qpoints = _toQPoints(p.points);
                    }
                    var item = strokeShapeComp.createObject(strokeLayer, {
                        sColor: "" + (p.color || "#0078d4"),
                        sWidth: p.width || 2.5,
                        sPts: p._qpoints
                    });
                    if (item) sm[sid] = item;
                }
            }
            for (var oldSid in sm) {
                if (!alive[oldSid]) {
                    if (sm[oldSid]) sm[oldSid].destroy();
                    delete sm[oldSid];
                }
            }

            var connsOut = [];
            var conns = root.connections || [];
            if (conns.length > 0 && nodeModel.count > 0) {
                var nodeMap = {};
                for (var ni = 0; ni < nodeModel.count; ni++) {
                    var nd = nodeModel.get(ni);
                    if (nd && nd.nodeId) nodeMap[nd.nodeId] = nd;
                }
                for (var ci = 0; ci < conns.length; ci++) {
                    var conn = conns[ci];
                    var src = nodeMap[conn.fromId];
                    var dst = nodeMap[conn.toId];
                    if (!src || !dst) continue;
                    var p1 = _edgePoint(src, dst.nodeX + dst.nodeW * 0.5, dst.nodeY + dst.nodeH * 0.5);
                    var p2 = _edgePoint(dst, src.nodeX + src.nodeW * 0.5, src.nodeY + src.nodeH * 0.5);
                    connsOut.push({
                        x1: p1.x, y1: p1.y,
                        x2: p2.x, y2: p2.y,
                        color: "" + (conn.color || "#38bdf8")
                    });
                }
            }
            drawCanvas.renderedConnections = connsOut;
        }

        function requestPaint() {
            drawCanvas._rebuildGeometry();
        }

        Component.onDestruction: drawCanvas._clearAllShapes()

        Component {
            id: strokeShapeComp
            Shape {
                id: sRoot
                property color sColor: "#0078d4"
                property real sWidth: 2.5
                property var sPts: []
                preferredRendererType: Shape.GeometryRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: sRoot.sColor
                    strokeWidth: sRoot.sWidth
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    PathPolyline { path: sRoot.sPts }
                }
            }
        }

        Item {
            id: drawWorld
            x: root.panX
            y: root.panY
            scale: root.zoomScale
            transformOrigin: Item.TopLeft

            Item {
                id: strokeLayer
            }

            Repeater {
                model: drawCanvas.renderedConnections
                delegate: Shape {
                    preferredRendererType: Shape.GeometryRenderer
                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: modelData.color
                        strokeWidth: 2.2
                        capStyle: ShapePath.RoundCap
                        startX: modelData.x1
                        startY: modelData.y1
                        PathLine { x: modelData.x2; y: modelData.y2 }
                    }
                }
            }
        }
    }

    // 2b. Lightweight Active Stroke Overlay (QtQuick.Shapes — O(1) pan/zoom & zero leak)
    Item {
        id: activeStrokeCanvas
        anchors.fill: parent
        z: 3
        clip: true

        property var activeQPoints: []

        function requestPaint() {
            var pts = root.currentPathPoints;
            if (!pts || pts.length < 2) {
                activeStrokeCanvas.activeQPoints = [];
                return;
            }
            var qpts = [];
            for (var k = 0; k < pts.length; k++) {
                qpts.push(Qt.point(pts[k].x, pts[k].y));
            }
            activeStrokeCanvas.activeQPoints = qpts;
        }

        Item {
            x: root.panX
            y: root.panY
            scale: root.zoomScale
            transformOrigin: Item.TopLeft

            Shape {
                visible: activeStrokeCanvas.activeQPoints.length >= 2
                preferredRendererType: Shape.GeometryRenderer
                ShapePath {
                    fillColor: "transparent"
                    strokeColor: "" + root.activeColor
                    strokeWidth: root.strokeWidth
                    capStyle: ShapePath.RoundCap
                    joinStyle: ShapePath.RoundJoin
                    PathPolyline { path: activeStrokeCanvas.activeQPoints }
                }
            }
        }
    }

    property string pendingFocusNodeId: ""
    property string selectedNodeId: ""
    property var activeTextEdit: null
    property var whiteboardTools: [
        { id: "hand", icon: "hand", tip: "Hand / Pan Tool (H)" },
        { id: "pen", icon: "pencil", tip: "Freehand Pen (P)" },
        { id: "text", icon: "text", tip: "Text (T)" },
        { id: "box", icon: "code", tip: "Architecture Block" },
        { id: "todo", icon: "todo", tip: "To-Do Box" },
        { id: "connect", icon: "connect", tip: "Connect 2 Nodes" },
        { id: "eraser", icon: "eraser", tip: "Eraser (E)" }
    ]

    // Model for Architecture Boxes and Sticky Notes
    ListModel {
        id: nodeModel
    }

    // 3. World Canvas Item for Pan & Scaled Architecture Nodes (High z-index for full interactivity)
    Item {
        id: nodeContainer
        x: root.panX
        y: root.panY
        scale: root.zoomScale
        transformOrigin: Item.TopLeft
        z: 20

        Repeater {
            model: nodeModel

            delegate: Item {
                id: nodeItem
                readonly property int nodeIdx: index
                x: model.nodeX
                y: model.nodeY
                width: model.nodeW
                height: model.nodeH
                z: 25
                visible: ((x + width) * root.zoomScale + root.panX >= -40) && (x * root.zoomScale + root.panX <= root.width + 40) && ((y + height) * root.zoomScale + root.panY >= -40) && (y * root.zoomScale + root.panY <= root.height + 40)
                readonly property bool isTodoNode: (model.type === "todo" || model.nodeType === "todo" || (typeof model.bodyText === "string" && (model.bodyText.trim() === "[]" || /^\[\s*\{\s*"text"\s*:/.test(model.bodyText.trim()))))
                readonly property bool isTextNode: (model.type === "text" || model.nodeType === "text")

                HoverHandler { id: nodeHoverHandler }

                Rectangle {
                    anchors.fill: parent
                    radius: 6
                    color: nodeItem.isTextNode ? "transparent" : (theme ? theme.bgSurface : "#252526")
                    border.color: (root.activeTool === "connect" && root.connectSourceId === model.nodeId)
                                  ? "#ffffff"
                                  : (nodeItem.isTextNode ? (theme ? theme.borderNormal : "#555555") : model.borderColor)
                    border.width: (root.activeTool === "connect" && root.connectSourceId === model.nodeId)
                                  ? 3
                                  : (nodeItem.isTextNode ? ((nodeHoverHandler.hovered || bodyInput.activeFocus) ? 1 : 0) : 2)

                    // Full-card background drag area (grab anywhere on border, padding, or empty space)
                    MouseArea {
                        anchors.fill: parent
                        drag.target: nodeItem
                        drag.axis: Drag.XAndYAxis
                        cursorShape: Qt.SizeAllCursor
                        acceptedButtons: Qt.LeftButton
                        z: 0
                        onPositionChanged: function(mouse) {
                            if (drag.active) {
                                nodeModel.setProperty(index, "nodeX", nodeItem.x);
                                nodeModel.setProperty(index, "nodeY", nodeItem.y);
                                drawCanvas.requestPaint();
                            }
                        }
                    }

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 4
                        z: 1

                        // Dedicated Top Grab Handle Bar (hidden for clean floating text nodes)
                        Rectangle {
                            Layout.fillWidth: true
                            height: 14
                            color: "transparent"
                            visible: !nodeItem.isTextNode

                            Rectangle {
                                anchors.centerIn: parent
                                width: 36
                                height: 4
                                radius: 2
                                color: theme ? theme.borderNormal : "#555555"
                            }

                            MouseArea {
                                anchors.fill: parent
                                drag.target: nodeItem
                                drag.axis: Drag.XAndYAxis
                                cursorShape: Qt.SizeAllCursor
                                acceptedButtons: Qt.LeftButton
                                onPositionChanged: function(mouse) {
                                    if (drag.active) {
                                        nodeModel.setProperty(index, "nodeX", nodeItem.x);
                                        nodeModel.setProperty(index, "nodeY", nodeItem.y);
                                        drawCanvas.requestPaint();
                                    }
                                }
                            }
                        }

                        // Node Title Header & Move Grip
                        Rectangle {
                            Layout.fillWidth: true
                            height: 24
                            color: "transparent"
                            visible: !nodeItem.isTextNode

                            RowLayout {
                                anchors.fill: parent
                                spacing: 6

                                Rectangle {
                                    width: 8
                                    height: 8
                                    radius: 4
                                    color: model.borderColor
                                    visible: model.type !== "sticky"
                                }

                                TextInput {
                                    id: titleInput
                                    text: model.title
                                    color: theme ? theme.textBright : "#ffffff"
                                    font.pixelSize: 12
                                    font.bold: true
                                    Layout.fillWidth: true
                                    selectByMouse: true
                                    cursorVisible: activeFocus
                                    HoverHandler { cursorShape: Qt.IBeamCursor }
                                    onTextChanged: nodeModel.setProperty(index, "title", text)
                                    onAccepted: {
                                        if (nodeItem.isTodoNode) {
                                            if (todoListView.count === 0) {
                                                todoListView.pendingFocusIndex = 0;
                                                todoContainer.saveTodoItems([{ text: "", done: false }]);
                                            } else {
                                                todoListView.positionViewAtIndex(0, ListView.Contain);
                                                var firstRow = todoListView.itemAtIndex(0);
                                                if (firstRow && firstRow.focusTaskInput) {
                                                    firstRow.focusTaskInput();
                                                } else if (firstRow && firstRow.children.length > 1) {
                                                    firstRow.children[1].forceActiveFocus();
                                                }
                                            }
                                        } else if (bodyInput) {
                                            bodyInput.forceActiveFocus();
                                        }
                                    }
                                }

                                // Delete / Close Node Button
                                Rectangle {
                                    width: 20
                                    height: 20
                                    radius: 3
                                    z: 30
                                    color: nodeCloseMa.containsMouse ? "#ff000040" : "transparent"

                                    VectorIcon {
                                        anchors.centerIn: parent
                                        name: "close"
                                        size: 9
                                        color: model.type === "sticky" ? "#444444" : (theme ? theme.textMuted : "#858585")
                                    }

                                    MouseArea {
                                        id: nodeCloseMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.removeNodeAt(index)
                                    }
                                }
                            }

                            // Header Drag Grip
                            MouseArea {
                                anchors.fill: parent
                                anchors.rightMargin: 24
                                drag.target: nodeItem
                                drag.axis: Drag.XAndYAxis
                                cursorShape: Qt.SizeAllCursor
                                acceptedButtons: Qt.LeftButton
                                z: -1

                                onPositionChanged: function(mouse) {
                                    if (drag.active) {
                                        nodeModel.setProperty(index, "nodeX", nodeItem.x);
                                        nodeModel.setProperty(index, "nodeY", nodeItem.y);
                                        drawCanvas.requestPaint();
                                    }
                                }
                            }
                        }

                        // Body Content: Interactive To-Do Checklist for "todo" nodes, Code/Notes for "box"
                        Item {
                            id: todoContainer
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            visible: nodeItem.isTodoNode

                            property bool _ignoreBodyUpdate: false
                            property var todoItems: []

                            function parseTodoItems(rawBody) {
                                try {
                                    var parsed = JSON.parse(rawBody || "[]");
                                    if (Array.isArray(parsed)) {
                                        return parsed.map(function(it) {
                                            return {
                                                text: String((it && it.text !== undefined) ? it.text : ""),
                                                done: !!(it && (it.done === true || it.done === "true" || it.done === 1))
                                            };
                                        });
                                    }
                                } catch (e) {}
                                var lines = (rawBody || "").split(/\r?\n/).filter(function(l) { return l.trim().length > 0; });
                                return lines.map(function(l) {
                                    var trimmed = l.trim();
                                    var isCheckedLine = /^(?:[•\-\*]\s*)?\[x\]/i.test(trimmed);
                                    var clean = l.replace(/^(?:[•\-\*]\s*)?(?:\[[ xX]\]\s*)?/, "").trim();
                                    return { text: clean || l, done: isCheckedLine };
                                });
                            }

                            function syncTodoItemsFromModel() {
                                if (todoContainer._ignoreBodyUpdate) return;
                                todoContainer.todoItems = parseTodoItems(model.bodyText);
                            }

                            Component.onCompleted: syncTodoItemsFromModel()

                            Connections {
                                target: nodeItem
                                function onIsTodoNodeChanged() {
                                    if (nodeItem.isTodoNode) todoContainer.syncTodoItemsFromModel();
                                }
                            }

                            property string _watchedBodyText: model.bodyText || ""
                            on_WatchedBodyTextChanged: syncTodoItemsFromModel()

                            function saveTodoItems(arr, recordUndo) {
                                if (recordUndo !== false) {
                                    root.pushUndoSnapshot();
                                }
                                todoContainer._ignoreBodyUpdate = true;
                                nodeModel.setProperty(nodeItem.nodeIdx, "type", "todo");
                                nodeModel.setProperty(nodeItem.nodeIdx, "nodeType", "todo");
                                nodeModel.setProperty(nodeItem.nodeIdx, "bodyText", JSON.stringify(arr));
                                todoContainer._ignoreBodyUpdate = false;
                                todoContainer.todoItems = arr;
                            }

                            ColumnLayout {
                                anchors.fill: parent
                                spacing: 4

                                ListView {
                                    id: todoListView
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    clip: true
                                    spacing: 4
                                    model: todoContainer.todoItems
                                    property int pendingFocusIndex: -1

                                    delegate: RowLayout {
                                        id: todoRow
                                        width: ListView.view.width
                                        spacing: 6
                                        readonly property int rowIdx: index
                                        readonly property bool isDone: (modelData !== undefined && modelData !== null && (modelData.done === true || modelData.done === "true" || modelData.done === 1))
                                        property bool _deleted: false

                                        // Drag handle to reorder task up/down
                                        Text {
                                            text: "⋮⋮"
                                            color: taskDragMa.containsMouse ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textMuted : "#666666")
                                            font.pixelSize: 10
                                            Layout.alignment: Qt.AlignVCenter
                                            MouseArea {
                                                id: taskDragMa
                                                anchors.fill: parent
                                                anchors.margins: -3
                                                hoverEnabled: true
                                                preventStealing: true
                                                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.SizeVerCursor
                                                property real dragStartY: 0
                                                property bool undoRecorded: false
                                                onPressed: function(mouse) {
                                                    taskDragMa.forceActiveFocus();
                                                    dragStartY = mapToItem(todoListView, 0, mouse.y).y;
                                                    undoRecorded = false;
                                                    mouse.accepted = true;
                                                }
                                                onPositionChanged: function(mouse) {
                                                    if (!pressed) return;
                                                    var curY = mapToItem(todoListView, 0, mouse.y).y;
                                                    var dy = curY - dragStartY;
                                                    var arr = todoContainer.todoItems ? JSON.parse(JSON.stringify(todoContainer.todoItems)) : [];
                                                    var idx = todoRow.rowIdx;
                                                    if (taskInput && arr[idx]) {
                                                        arr[idx].text = taskInput.text;
                                                    }
                                                    if (dy > 14 && idx < arr.length - 1) {
                                                        if (!undoRecorded) { root.pushUndoSnapshot(); undoRecorded = true; }
                                                        var tmpDown = arr[idx];
                                                        arr[idx] = arr[idx + 1];
                                                        arr[idx + 1] = tmpDown;
                                                        dragStartY = curY;
                                                        todoRow._deleted = true;
                                                        todoContainer.saveTodoItems(arr, false);
                                                    } else if (dy < -14 && idx > 0) {
                                                        if (!undoRecorded) { root.pushUndoSnapshot(); undoRecorded = true; }
                                                        var tmpUp = arr[idx];
                                                        arr[idx] = arr[idx - 1];
                                                        arr[idx - 1] = tmpUp;
                                                        dragStartY = curY;
                                                        todoRow._deleted = true;
                                                        todoContainer.saveTodoItems(arr, false);
                                                    }
                                                }
                                            }
                                        }

                                        Rectangle {
                                            width: 14
                                            height: 14
                                            radius: 3
                                            color: todoRow.isDone ? (theme ? theme.accent : "#0078d4") : "transparent"
                                            border.color: todoRow.isDone ? (theme ? theme.accent : "#0078d4") : (theme ? theme.borderNormal : "#666666")
                                            border.width: 1.5

                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: "check"
                                                size: 9
                                                color: "#ffffff"
                                                visible: todoRow.isDone
                                            }

                                            MouseArea {
                                                anchors.fill: parent
                                                anchors.margins: -3
                                                preventStealing: true
                                                cursorShape: Qt.PointingHandCursor
                                                onPressed: function(mouse) { mouse.accepted = true; }
                                                onClicked: {
                                                    var arr = JSON.parse(JSON.stringify(todoContainer.todoItems));
                                                    if (!arr[todoRow.rowIdx]) return;
                                                    if (taskInput) {
                                                        arr[todoRow.rowIdx].text = taskInput.text;
                                                    }
                                                    todoRow._deleted = true;
                                                    arr[todoRow.rowIdx].done = !todoRow.isDone;
                                                    todoContainer.saveTodoItems(arr);
                                                }
                                            }
                                        }

                                        TextInput {
                                            id: taskInput
                                            Layout.fillWidth: true
                                            text: modelData.text || ""
                                            color: todoRow.isDone ? (theme ? theme.textMuted : "#858585") : (theme ? theme.textPrimary : "#e0e0e0")
                                            font.pixelSize: 11
                                            font.strikeout: todoRow.isDone
                                            selectByMouse: true
                                            HoverHandler { cursorShape: Qt.IBeamCursor }
                                            onTextEdited: {
                                                var arr = todoContainer.todoItems;
                                                if (arr && todoRow.rowIdx >= 0 && todoRow.rowIdx < arr.length) {
                                                    arr[todoRow.rowIdx].text = text;
                                                    todoContainer._ignoreBodyUpdate = true;
                                                    nodeModel.setProperty(nodeItem.nodeIdx, "type", "todo");
                                                    nodeModel.setProperty(nodeItem.nodeIdx, "nodeType", "todo");
                                                    nodeModel.setProperty(nodeItem.nodeIdx, "bodyText", JSON.stringify(arr));
                                                    todoContainer._ignoreBodyUpdate = false;
                                                    root.modified();
                                                }
                                            }
                                            Keys.onPressed: function(event) {
                                                if (event.key === Qt.Key_Backspace && taskInput.text.length === 0) {
                                                    var arr = JSON.parse(JSON.stringify(todoContainer.todoItems));
                                                    if (arr.length > 0 && todoRow.rowIdx >= 0 && todoRow.rowIdx < arr.length) {
                                                        todoRow._deleted = true;
                                                        arr.splice(todoRow.rowIdx, 1);
                                                        todoListView.pendingFocusIndex = Math.max(0, todoRow.rowIdx - 1);
                                                        todoContainer.saveTodoItems(arr);
                                                        event.accepted = true;
                                                    }
                                                }
                                            }
                                            Component.onCompleted: {
                                                if (todoRow.rowIdx === todoListView.pendingFocusIndex) {
                                                    todoListView.pendingFocusIndex = -1;
                                                    Qt.callLater(function() {
                                                        todoListView.positionViewAtIndex(todoRow.rowIdx, ListView.Contain);
                                                        taskInput.forceActiveFocus();
                                                    });
                                                }
                                            }
                                            onAccepted: {
                                                var arr = JSON.parse(JSON.stringify(todoContainer.todoItems));
                                                if (arr[todoRow.rowIdx]) arr[todoRow.rowIdx].text = text;
                                                arr.splice(todoRow.rowIdx + 1, 0, { text: "", done: false });
                                                todoRow._deleted = true;
                                                todoListView.pendingFocusIndex = todoRow.rowIdx + 1;
                                                todoContainer.saveTodoItems(arr);
                                            }
                                            onEditingFinished: {
                                                if (todoRow._deleted) return;
                                                var arr = JSON.parse(JSON.stringify(todoContainer.todoItems));
                                                if (arr[todoRow.rowIdx] && arr[todoRow.rowIdx].text !== text) {
                                                    arr[todoRow.rowIdx].text = text;
                                                    todoContainer.saveTodoItems(arr);
                                                }
                                            }
                                        }

                                        Rectangle {
                                            width: 14
                                            height: 14
                                            radius: 2
                                            color: delTaskMa.containsMouse ? "#ff000033" : "transparent"
                                            VectorIcon {
                                                anchors.centerIn: parent
                                                name: "close"
                                                size: 8
                                                color: theme ? theme.textMuted : "#858585"
                                            }
                                            MouseArea {
                                                id: delTaskMa
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                preventStealing: true
                                                cursorShape: Qt.PointingHandCursor
                                                onPressed: function(mouse) { mouse.accepted = true; }
                                                onClicked: {
                                                    todoRow._deleted = true;
                                                    var arr = JSON.parse(JSON.stringify(todoContainer.todoItems));
                                                    arr.splice(todoRow.rowIdx, 1);
                                                    todoContainer.saveTodoItems(arr);
                                                }
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    height: 20
                                    radius: 3
                                    color: addTaskMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#333333") : "transparent"
                                    Text {
                                        anchors.centerIn: parent
                                        text: "+ Add Task"
                                        color: theme ? theme.accent : "#38bdf8"
                                        font.pixelSize: 10
                                        font.bold: true
                                    }
                                    MouseArea {
                                        id: addTaskMa
                                        anchors.fill: parent
                                        hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            var arr = JSON.parse(JSON.stringify(todoContainer.todoItems));
                                            todoListView.pendingFocusIndex = arr.length;
                                            arr.push({ text: "", done: false });
                                            todoContainer.saveTodoItems(arr);
                                        }
                                    }
                                }
                            }
                        }

                        ScrollView {
                            id: boxBodyScroll
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            visible: !nodeItem.isTodoNode

                            TextEdit {
                                id: bodyInput
                                width: parent.width
                                textFormat: nodeItem.isTextNode ? TextEdit.RichText : TextEdit.PlainText
                                color: nodeItem.isTextNode ? (theme ? theme.textBright : "#ffffff") : (theme ? theme.textPrimary : "#cccccc")
                                font.pixelSize: nodeItem.isTextNode ? ((model.fontSize && model.fontSize > 0) ? model.fontSize : root.textFontSize) : 11
                                font.family: nodeItem.isTextNode ? (theme ? theme.fontFamilyUi : "sans-serif") : (theme ? theme.fontFamilyMono : "monospace")
                                wrapMode: TextEdit.Wrap
                                selectByMouse: true
                                cursorVisible: activeFocus
                                HoverHandler { cursorShape: Qt.IBeamCursor }
                                property int prevLen: 0
                                property int prevCursor: 0
                                property bool isApplyingColor: false
                                onCursorPositionChanged: {
                                    if (!isApplyingColor) {
                                        prevCursor = cursorPosition;
                                    }
                                }
                                onActiveFocusChanged: {
                                    if (activeFocus && model.nodeId) {
                                        root.selectedNodeId = model.nodeId;
                                        root.selectedNodeIsText = nodeItem.isTextNode;
                                        root.activeTextEdit = nodeItem.isTextNode ? bodyInput : null;
                                        if (nodeItem.isTextNode && model.fontSize && model.fontSize > 0) {
                                            root.textFontSize = model.fontSize;
                                        }
                                    }
                                }
                                Component.onCompleted: {
                                    if (!nodeItem.isTodoNode) {
                                        text = model.bodyText || "";
                                    }
                                    prevLen = length;
                                    prevCursor = cursorPosition;
                                    if (nodeItem.isTextNode && root.pendingFocusNodeId === model.nodeId) {
                                        root.pendingFocusNodeId = "";
                                        Qt.callLater(function() { bodyInput.forceActiveFocus(); });
                                    }
                                }
                                onTextChanged: {
                                    if (nodeItem.isTodoNode) return;
                                    if (nodeItem.isTextNode && !isApplyingColor && length > prevLen && ("" + root.activeColor).toLowerCase() !== ("" + (model.borderColor || "#0078d4")).toLowerCase() && typeof backend !== "undefined" && backend && backend.apply_rich_text_color) {
                                        var insStart = Math.max(0, cursorPosition - (length - prevLen));
                                        var insEnd = cursorPosition;
                                        if (insEnd > insStart) {
                                            isApplyingColor = true;
                                            backend.apply_rich_text_color(bodyInput, "" + root.activeColor, insStart, insEnd);
                                            isApplyingColor = false;
                                        }
                                    }
                                    prevLen = length;
                                    prevCursor = cursorPosition;
                                    if (text !== model.bodyText) {
                                        nodeModel.setProperty(index, "bodyText", text);
                                    }
                                }

                                Text {
                                    anchors.left: parent.left
                                    anchors.top: parent.top
                                    text: "Type text..."
                                    color: theme ? theme.textMuted : "#777777"
                                    font: bodyInput.font
                                    visible: nodeItem.isTextNode && bodyInput.length === 0
                                }
                            }
                        }
                    }

                    // Resize Grip (Bottom-Right Corner)
                    Rectangle {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        width: 12
                        height: 12
                        color: "transparent"
                        z: 40

                        // Lightweight resize grip (replaces per-node Canvas: WB-001)
                        Item {
                            anchors.fill: parent
                            Rectangle {
                                x: 3; y: 7; width: 8; height: 1.2; rotation: -45
                                color: theme ? theme.textMuted : "#777777"
                                antialiasing: true
                            }
                            Rectangle {
                                x: 6; y: 8; width: 4.5; height: 1.2; rotation: -45
                                color: theme ? theme.textMuted : "#777777"
                                antialiasing: true
                            }
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.SizeFDiagCursor
                            acceptedButtons: Qt.LeftButton
                            property real startX: 0
                            property real startY: 0
                            property real startW: 0
                            property real startH: 0
                            onPressed: function(mouse) {
                                var p = mapToItem(nodeContainer, mouse.x, mouse.y);
                                startX = p.x;
                                startY = p.y;
                                startW = model.nodeW;
                                startH = model.nodeH;
                                mouse.accepted = true;
                            }
                            onPositionChanged: function(mouse) {
                                if (!pressed) return;
                                var p = mapToItem(nodeContainer, mouse.x, mouse.y);
                                nodeModel.setProperty(index, "nodeW", Math.max(nodeItem.isTextNode ? 80 : 150, startW + (p.x - startX)));
                                nodeModel.setProperty(index, "nodeH", Math.max(nodeItem.isTextNode ? 34 : 90, startH + (p.y - startY)));
                                drawCanvas.requestPaint();
                            }
                        }
                    }

                    // Connect Tool Hit Detector (Click source node, then target node to link)
                    MouseArea {
                        anchors.fill: parent
                        visible: root.activeTool === "connect"
                        z: 49
                        cursorShape: Qt.CrossCursor
                        acceptedButtons: Qt.LeftButton

                        onPressed: function(mouse) {
                            var nid = model.nodeId || "";
                            if (!nid) {
                                nid = root.makeNodeId();
                                nodeModel.setProperty(index, "nodeId", nid);
                            }
                            if (!root.connectSourceId) {
                                root.connectSourceId = nid;
                            } else if (root.connectSourceId !== nid) {
                                root.pushUndoSnapshot();
                                var conns = (root.connections || []).slice();
                                conns.push({
                                    fromId: root.connectSourceId,
                                    toId: nid,
                                    color: "" + root.activeColor
                                });
                                root.connections = conns;
                                root.connectSourceId = "";
                                drawCanvas.requestPaint();
                            } else {
                                root.connectSourceId = "";
                            }
                            mouse.accepted = true;
                        }
                    }

                    // Eraser Tool Hit Detector (When in Eraser mode, clicking anywhere deletes this node)
                    MouseArea {
                        anchors.fill: parent
                        visible: root.activeTool === "eraser"
                        z: 50
                        cursorShape: Qt.ForbiddenCursor
                        acceptedButtons: Qt.LeftButton

                        onPressed: function(mouse) {
                            root.pushUndoSnapshot();
                            root.removeNodeAt(index);
                            mouse.accepted = true;
                        }
                    }
                }
            }
        }
    }

    // 4. Main Canvas Interaction MouseArea (Drawing, Panning, Canvas Erasing)
    MouseArea {
        id: drawArea
        anchors.fill: parent
        z: 5
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton

        cursorShape: {
            if (root.activeTool === "hand" || root.isPanning) {
                return pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor;
            } else if (root.activeTool === "eraser") {
                return Qt.BlankCursor; // custom eraser circle rendered below
            } else if (root.activeTool === "pen") {
                return Qt.CrossCursor;
            } else {
                return Qt.ArrowCursor;
            }
        }

        onWheel: function(wheel) {
            var oldZoom = root.zoomScale;
            var newZoom = oldZoom;

            if (wheel.angleDelta.y > 0) {
                newZoom = Math.min(3.0, oldZoom + 0.1);
            } else {
                newZoom = Math.max(0.3, oldZoom - 0.1);
            }

            if (newZoom !== oldZoom) {
                var mouseWorldX = (wheel.x - root.panX) / oldZoom;
                var mouseWorldY = (wheel.y - root.panY) / oldZoom;

                root.panX = wheel.x - (mouseWorldX * newZoom);
                root.panY = wheel.y - (mouseWorldY * newZoom);
                root.zoomScale = newZoom;
            }
        }

        onPressed: function(mouse) {
            root.forceActiveFocus();
            root.lastMouseX = mouse.x;
            root.lastMouseY = mouse.y;

            if (mouse.button === Qt.MiddleButton || root.activeTool === "hand") {
                root.isPanning = true;
                return;
            }

            var wPos = root.screenToWorld(mouse.x, mouse.y);

            if (root.activeTool === "pen") {
                root.currentPathPoints = [{ x: wPos.x, y: wPos.y }];
                activeStrokeCanvas.requestPaint();
            } else if (root.activeTool === "eraser") {
                root.eraseAt(wPos.x, wPos.y);
            } else if (root.activeTool === "box") {
                root.pushUndoSnapshot();
                nodeModel.append({
                    nodeId: root.makeNodeId(),
                    type: "box",
                    nodeType: "box",
                    title: "Architecture Block",
                    bodyText: "// System component & APIs\n- API Gateway\n- Data Pipeline",
                    nodeX: wPos.x - 90,
                    nodeY: wPos.y - 45,
                    nodeW: 200,
                    nodeH: 110,
                    borderColor: "" + root.activeColor,
                    bgColor: "#252526"
                });
                root.activeTool = "pen";
            } else if (root.activeTool === "text") {
                root.pushUndoSnapshot();
                var newTextId = root.makeNodeId();
                root.pendingFocusNodeId = newTextId;
                root.selectedNodeId = newTextId;
                root.selectedNodeIsText = true;
                nodeModel.append({
                    nodeId: newTextId,
                    type: "text",
                    nodeType: "text",
                    title: "",
                    bodyText: "",
                    nodeX: wPos.x - 90,
                    nodeY: wPos.y - 24,
                    nodeW: 190,
                    nodeH: 58,
                    borderColor: "" + root.activeColor,
                    bgColor: "transparent",
                    fontSize: root.textFontSize
                });
                root.activeTool = "pen";
            } else if (root.activeTool === "todo") {
                root.pushUndoSnapshot();
                nodeModel.append({
                    nodeId: root.makeNodeId(),
                    type: "todo",
                    nodeType: "todo",
                    title: "To-Do List",
                    bodyText: JSON.stringify([
                        { text: "Design architecture", done: false },
                        { text: "Implement feature", done: false },
                        { text: "Verify & test", done: false }
                    ]),
                    nodeX: wPos.x - 100,
                    nodeY: wPos.y - 70,
                    nodeW: 220,
                    nodeH: 160,
                    borderColor: "" + root.activeColor,
                    bgColor: "#252526"
                });
                root.activeTool = "pen";
            }
        }

        onPositionChanged: function(mouse) {
            root.eraserScreenX = mouse.x;
            root.eraserScreenY = mouse.y;

            if (root.isPanning || (pressed && (mouse.buttons & Qt.MiddleButton || root.activeTool === "hand"))) {
                var dx = mouse.x - root.lastMouseX;
                var dy = mouse.y - root.lastMouseY;
                root.panX += dx;
                root.panY += dy;
                root.lastMouseX = mouse.x;
                root.lastMouseY = mouse.y;
                return;
            }

            if (pressed) {
                var wPos = root.screenToWorld(mouse.x, mouse.y);
                if (root.activeTool === "pen") {
                    var pts = root.currentPathPoints;
                    if (pts.length > 0) {
                        var lastPt = pts[pts.length - 1];
                        var dxp = wPos.x - lastPt.x;
                        var dyp = wPos.y - lastPt.y;
                        if ((dxp * dxp + dyp * dyp) < 2.25) return;
                    }
                    pts.push({ x: wPos.x, y: wPos.y });
                    activeStrokeCanvas.requestPaint();
                } else if (root.activeTool === "eraser") {
                    root.eraseAt(wPos.x, wPos.y);
                }
            }
        }

        onReleased: function(mouse) {
            root.isPanning = false;

            if (root.activeTool === "pen" && root.currentPathPoints.length > 1) {
                root.pushUndoSnapshot(true);
                var copyPoints = [];
                for (var i = 0; i < root.currentPathPoints.length; i++) {
                    copyPoints.push({ x: root.currentPathPoints[i].x, y: root.currentPathPoints[i].y });
                }
                // Save stroke with immutable string color
                root.freehandPaths.push({
                    color: "" + root.activeColor,
                    width: root.strokeWidth,
                    points: copyPoints
                });
                root.currentPathPoints = [];
                activeStrokeCanvas.requestPaint();
                drawCanvas.requestPaint();
            }
        }
    }

    // 5. Visual Eraser Circle Indicator
    Rectangle {
        id: eraserIndicator
        width: root.eraserRadius * 2
        height: root.eraserRadius * 2
        radius: root.eraserRadius
        x: root.eraserScreenX - root.eraserRadius
        y: root.eraserScreenY - root.eraserRadius
        color: "#f14c4c20"
        border.color: "#f14c4c"
        border.width: 1.5
        visible: root.activeTool === "eraser" && drawArea.containsMouse
        z: 40
    }

    // 6. Floating Glassmorphism Whiteboard Toolbar
    Rectangle {
        id: toolbar
        anchors.top: parent.top
        anchors.topMargin: 12
        anchors.horizontalCenter: parent.horizontalCenter
        width: toolbarLayout.implicitWidth + 24
        height: 42
        radius: 21
        z: 50
        color: theme ? theme.bgPopup : "#252526"
        border.color: theme ? theme.borderNormal : "#333333"
        border.width: 1

        RowLayout {
            id: toolbarLayout
            anchors.centerIn: parent
            spacing: 6

            Repeater {
                model: root.whiteboardTools
                delegate: ToolBtn {
                    iconName: modelData.icon
                    toolTip: modelData.tip
                    isSelected: root.activeTool === modelData.id
                    onClicked: {
                        root.activeTool = modelData.id;
                        if (modelData.id !== "text") {
                            root.selectedNodeIsText = false;
                        }
                        if (modelData.id === "connect") {
                            root.connectSourceId = "";
                        }
                    }
                }
            }

            // Pen Size or Font Size - / +
            Rectangle { width: 1; height: 18; color: theme ? theme.borderSubtle : "#333333" }
            ToolBtn {
                iconName: "minus"
                toolTip: (root.activeTool === "text" || root.selectedNodeIsText) ? "Decrease Font Size (-)" : "Decrease Pen Size (-)"
                onClicked: root.adjustActiveSize(-1)
            }
            Text {
                text: ((root.activeTool === "text" || root.selectedNodeIsText) ? Math.round(root.textFontSize) : Math.round(root.strokeWidth)) + "px"
                color: theme ? theme.textSecondary : "#cccccc"
                font.pixelSize: 10
                Layout.alignment: Qt.AlignVCenter
            }
            ToolBtn {
                iconName: "plus"
                toolTip: (root.activeTool === "text" || root.selectedNodeIsText) ? "Increase Font Size (+)" : "Increase Pen Size (+)"
                onClicked: root.adjustActiveSize(1)
            }

            // Undo
            ToolBtn {
                iconName: "undo"
                toolTip: "Undo (Ctrl+Z)"
                onClicked: root.undo()
            }

            // Export
            ToolBtn {
                iconName: "image"
                toolTip: (root.currentFilePath && (root.currentFilePath.toLowerCase().endsWith(".drwx") || root.currentFilePath.indexOf("whiteboard://") === 0)) ? "Export as PNG" : "Export"
                onClicked: exportPngDialog.open()
            }

            Rectangle { width: 1; height: 18; color: theme ? theme.borderSubtle : "#333333" }

            // Color Palette for Pen & Nodes
            Row {
                spacing: 5
                Repeater {
                    model: ["#0078d4", "#4ec9b0", "#cca700", "#f14c4c", "#a855f7", "#ffffff"]
                    delegate: Rectangle {
                        width: 18
                        height: 18
                        radius: 9
                        color: modelData
                        border.color: root.activeColor === modelData ? "#ffffff" : "transparent"
                        border.width: 2

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                root.activeColor = "" + modelData;
                                if (root.activeTextEdit && root.selectedNodeIsText) {
                                    var te = root.activeTextEdit;
                                    var sLo = Math.min(te.selectionStart, te.selectionEnd);
                                    var sHi = Math.max(te.selectionStart, te.selectionEnd);
                                    if (sHi > sLo && typeof backend !== "undefined" && backend && backend.apply_rich_text_color) {
                                        te.isApplyingColor = true;
                                        backend.apply_rich_text_color(te, "" + modelData, sLo, sHi);
                                        te.isApplyingColor = false;
                                    }
                                } else if (root.selectedNodeId) {
                                    for (var ni = 0; ni < nodeModel.count; ni++) {
                                        if (nodeModel.get(ni).nodeId === root.selectedNodeId) {
                                            nodeModel.setProperty(ni, "borderColor", "" + modelData);
                                            break;
                                        }
                                    }
                                }
                                if (root.activeTool === "eraser" || root.activeTool === "hand") {
                                    root.activeTool = "pen";
                                }
                            }
                        }
                    }
                }
            }

            Rectangle { width: 1; height: 18; color: theme ? theme.borderSubtle : "#333333" }

            // Photoshop-like Center / Fit View (Ctrl+0)
            ToolBtn {
                iconName: "focus"
                toolTip: "Fit / Center View (Ctrl+0)"
                onClicked: root.centerAndFitView()
            }

            // Clear Whiteboard Canvas
            ToolBtn {
                iconName: "trash"
                toolTip: "Clear Canvas"
                onClicked: {
                    root.pushUndoSnapshot();
                    root.freehandPaths = [];
                    root.connections = [];
                    root.connectSourceId = "";
                    root.currentPathPoints = [];
                    nodeModel.clear();
                    drawCanvas.requestPaint();
                }
            }

            Rectangle { width: 1; height: 18; color: theme ? theme.borderSubtle : "#333333" }

            // Close Tab
            ToolBtn {
                iconName: "close"
                toolTip: "Close Whiteboard Tab"
                onClicked: root.closeRequested()
            }
        }
    }

    FileDialog {
        id: saveDrwxDialog
        title: "Save Whiteboard Drawing (.drwx)"
        fileMode: FileDialog.SaveFile
        nameFilters: ["DGX Drawing (*.drwx)"]
        currentFolder: StandardPaths.writableLocation(StandardPaths.DocumentsLocation)
        onAccepted: {
            var p = selectedFile.toString().replace(/^file:\/\/\//, "");
            if (!p.toLowerCase().endsWith(".drwx")) p += ".drwx";
            if (typeof backend !== "undefined" && backend && backend.save_file) {
                backend.save_file(p, root.serializeDrwx());
                root.currentFilePath = p;
                root.fileSaved(p);
            }
        }
        onRejected: root.saveCancelled()
    }

    FileDialog {
        id: exportPngDialog
        title: "Export Whiteboard as PNG"
        fileMode: FileDialog.SaveFile
        nameFilters: ["PNG Image (*.png)"]
        currentFolder: StandardPaths.writableLocation(StandardPaths.PicturesLocation)
        onAccepted: {
            var p = selectedFile.toString().replace(/^file:\/\/\//, "");
            if (!p.toLowerCase().endsWith(".png")) p += ".png";
            root.grabToImage(function(result) {
                if (result) result.saveToFile(p);
            });
        }
    }

    // 7. Bottom-Right Navigation / Zoom Badge
    Rectangle {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 14
        height: 28
        width: 175
        radius: 14
        color: theme ? theme.bgPopup : "#252526"
        border.color: theme ? theme.borderSubtle : "#333333"
        border.width: 1
        z: 50

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            spacing: 4

            Text {
                text: Math.round(root.zoomScale * 100) + "%"
                color: theme ? theme.textSecondary : "#858585"
                font.pixelSize: 10
                font.family: theme ? theme.fontFamilyMono : "monospace"
                Layout.fillWidth: true
            }

            // Center / Reset View (Ctrl+0)
            Rectangle {
                width: 20
                height: 20
                radius: 10
                color: centerMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#37373d") : "transparent"

                VectorIcon {
                    anchors.centerIn: parent
                    name: "focus"
                    size: 10
                    color: theme ? theme.textPrimary : "#cccccc"
                }

                ToolTip.visible: centerMa.containsMouse
                ToolTip.text: "Center View (Ctrl+0)"

                MouseArea {
                    id: centerMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.centerAndFitView()
                }
            }

            // Zoom In (+)
            Rectangle {
                width: 18
                height: 18
                radius: 9
                color: zoomInMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#37373d") : "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "+"
                    color: theme ? theme.textBright : "#ffffff"
                    font.pixelSize: 12
                    font.bold: true
                }

                MouseArea {
                    id: zoomInMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.zoomScale = Math.min(3.0, root.zoomScale + 0.15);
                        bgCanvas.requestPaint();
                        drawCanvas.requestPaint();
                    }
                }
            }

            // Zoom Out (-)
            Rectangle {
                width: 18
                height: 18
                radius: 9
                color: zoomOutMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#37373d") : "transparent"

                Text {
                    anchors.centerIn: parent
                    text: "−"
                    color: theme ? theme.textBright : "#ffffff"
                    font.pixelSize: 12
                    font.bold: true
                }

                MouseArea {
                    id: zoomOutMa
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.zoomScale = Math.max(0.3, root.zoomScale - 0.15);
                        bgCanvas.requestPaint();
                        drawCanvas.requestPaint();
                    }
                }
            }
        }
    }

    // Helper Component for Toolbar Buttons
    component ToolBtn: Rectangle {
        property string iconName: ""
        property string toolTip: ""
        property bool isSelected: false
        signal clicked()

        width: 28
        height: 28
        radius: 14
        color: isSelected ? (theme ? theme.accent : "#0078d4") : (btnMa.containsMouse ? (theme ? theme.bgSurfaceHover : "#37373d") : "transparent")

        VectorIcon {
            anchors.centerIn: parent
            name: iconName
            size: 12
            color: isSelected ? "#ffffff" : (theme ? theme.textPrimary : "#cccccc")
        }

        ToolTip.visible: btnMa.containsMouse
        ToolTip.text: toolTip

        MouseArea {
            id: btnMa
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: parent.clicked()
        }
    }
}
