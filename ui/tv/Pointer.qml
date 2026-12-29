pragma Singleton
import QtQuick

// Tells real mouse movement from content scrolling under a resting pointer.
QtObject {
    property point last: Qt.point(-1, -1)
    property bool active: false      // the mouse was used more recently than the remote
    function moved(p) {
        const far = Math.abs(p.x - last.x) + Math.abs(p.y - last.y) > 3
        const first = last.x < 0
        if (far)
            last = p
        if (far && !first)
            active = true
        return far && !first
    }
}
