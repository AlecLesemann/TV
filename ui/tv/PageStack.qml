import QtQuick

// Screens on top of each other. Each page is an Item or FocusScope and gets its last focus back when it returns.
//   stack.push(component or "Page.qml" URL, {properties})     Back pops; Back on the first page emits exitRequested().
FocusScope {
    id: root
    property Component initial
    property var pages: []
    readonly property int depth: pages.length
    readonly property Item current: depth ? pages[depth - 1] : null
    signal exitRequested()

    Component.onCompleted: if (initial) push(initial)
    function push(page, properties) {
        const component = typeof page.createObject === "function" ? page : Qt.createComponent(page)
        if (component.status === Component.Error) { console.warn(component.errorString()); return null }
        const holder = frame.createObject(root)
        const item = component.createObject(holder, properties || {})
        if (!item) { console.warn(component.errorString()); holder.destroy(); return null }
        item.width = Qt.binding(() => holder.width)
        item.height = Qt.binding(() => holder.height)
        item.focus = true
        holder.page = item
        if (current) current.shown = false
        pages = pages.concat([holder])
        holder.shown = true
        _focus()
        return item
    }
    function pop() {
        if (depth < 2) { exitRequested(); return }
        const old = current
        pages = pages.slice(0, -1)
        old.leaving = true
        old.shown = false
        current.shown = true
        _focus()
    }
    function popToFirst() { while (depth > 1) pop() }
    function _focus() {
        for (const p of pages) p.focus = p === current
        if (activeFocus || !Window.window || !Window.window.activeFocusItem) current.forceActiveFocus()
    }
    Keys.onBackPressed: event => { if (!event.isAutoRepeat) pop() }

    Component {
        id: frame
        FocusScope {
            id: self
            property Item page
            property bool shown: false
            property bool leaving: false
            width: root.width
            height: root.height
            enabled: shown
            opacity: shown ? 1 : 0
            visible: shown || opacity > 0   // at once: key navigation skips invisible items
            transform: Translate { x: self.shown ? 0 : self.leaving ? 60 : -40; Behavior on x { NumberAnimation { duration: Theme.normal; easing.type: Theme.easing } } }
            Behavior on opacity { NumberAnimation { duration: Theme.normal; easing.type: Theme.easing } }
            onVisibleChanged: if (!visible && leaving) destroy()
        }
    }
}
