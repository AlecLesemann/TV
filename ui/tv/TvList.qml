import QtQuick

// ListView set up for the remote. Use this instead of ListView: with Qt's defaults, a list whose rows differ in height
// redraws for ever while nothing moves.
ListView {
    keyNavigationEnabled: true
    boundsBehavior: Flickable.StopAtBounds
    highlightMoveDuration: Theme.fast
    highlightMoveVelocity: -1
    highlightResizeDuration: 0
    highlightResizeVelocity: -1
}
