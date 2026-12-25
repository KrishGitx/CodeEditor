import QtQuick 2.15
import QtQuick.Shapes

// Data-driven gradient layer (linear via native Gradient, radial via QtQuick.Shapes).
// Avoids Canvas allocations and resize leaks.
Item {
    id: root

    property var gradients: []
    property real globalOpacity: 1.0

    anchors.fill: parent
    enabled: false

    Repeater {
        model: root.gradients || []

        delegate: Item {
            id: gradSlot
            anchors.fill: parent
            readonly property var spec: modelData || ({})
            readonly property string gType: String(spec.type || "linear").toLowerCase()
            readonly property var stops: spec.stops || []
            opacity: (spec.opacity !== undefined ? Number(spec.opacity) : 1.0) * root.globalOpacity

            // Linear gradient (native GPU Rectangle + Gradient)
            Loader {
                anchors.fill: parent
                active: gradSlot.gType === "linear" && gradSlot.stops.length > 0
                sourceComponent: Rectangle {
                    anchors.fill: parent
                    color: "transparent"
                    gradient: Gradient {
                        id: linGrad
                        orientation: String(gradSlot.spec.orientation || "vertical").toLowerCase() === "horizontal"
                                     ? Gradient.Horizontal
                                     : Gradient.Vertical
                        Component.onCompleted: {
                            var out = [];
                            var list = gradSlot.stops;
                            for (var i = 0; i < list.length; i++) {
                                var st = list[i];
                                var obj = stopComp.createObject(linGrad, {
                                    position: st.position !== undefined ? Number(st.position) : (i / Math.max(1, list.length - 1)),
                                    color: st.color || "#00000000"
                                });
                                if (obj) out.push(obj);
                            }
                            linGrad.stops = out;
                        }
                    }
                }
            }

            // Radial gradient (GPU geometry via QtQuick.Shapes, zero Canvas memory)
            Loader {
                anchors.fill: parent
                active: gradSlot.gType === "radial" && gradSlot.stops.length > 0
                sourceComponent: Shape {
                    id: radialShape
                    anchors.fill: parent
                    preferredRendererType: Shape.GeometryRenderer

                    readonly property real cx: (gradSlot.spec.centerX !== undefined ? Number(gradSlot.spec.centerX) : 0.5) * width
                    readonly property real cy: (gradSlot.spec.centerY !== undefined ? Number(gradSlot.spec.centerY) : 0.5) * height
                    readonly property real rMax: Math.max(1, (gradSlot.spec.radius !== undefined ? Number(gradSlot.spec.radius) : Math.max(gradSlot.spec.radiusX || 0.5, gradSlot.spec.radiusY || 0.5)) * Math.max(width, height))

                    ShapePath {
                        strokeWidth: 0
                        strokeColor: "transparent"
                        fillGradient: RadialGradient {
                            id: radGrad
                            centerX: radialShape.cx
                            centerY: radialShape.cy
                            focalX: radialShape.cx
                            focalY: radialShape.cy
                            centerRadius: radialShape.rMax
                            stops: []
                            Component.onCompleted: {
                                var out = [];
                                var list = gradSlot.stops;
                                for (var i = 0; i < list.length; i++) {
                                    var st = list[i];
                                    var obj = stopComp.createObject(radGrad, {
                                        position: st.position !== undefined ? Number(st.position) : (i / Math.max(1, list.length - 1)),
                                        color: st.color || "#00000000"
                                    });
                                    if (obj) out.push(obj);
                                }
                                radGrad.stops = out;
                            }
                        }
                        startX: 0
                        startY: 0
                        PathLine { x: radialShape.width; y: 0 }
                        PathLine { x: radialShape.width; y: radialShape.height }
                        PathLine { x: 0; y: radialShape.height }
                        PathLine { x: 0; y: 0 }
                    }
                }
            }
        }
    }

    Component {
        id: stopComp
        GradientStop {}
    }
}
