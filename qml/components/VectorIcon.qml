import QtQuick 2.15
import "VectorIconCache.js" as IconCache

// Lightweight memoized SVG VectorIcon (replaces Canvas.Image + Canvas.Cooperative: MEM-001)
Image {
    id: root

    property string name: "file"
    property color color: "#94a3b8"
    property real size: 16
    property real strokeWidth: -1

    width: size
    height: size
    smooth: true
    fillMode: Image.PreserveAspectFit
    cache: true
    sourceSize: Qt.size(Math.max(16, Math.ceil(size * 2)), Math.max(16, Math.ceil(size * 2)))
    source: IconCache.getIconUri(name, color, size, strokeWidth)
}
