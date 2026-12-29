.pragma library
// Remembers where the focus was, with its surroundings, because a list may replace the item in the meantime.
function remember(item) {
    const chain = []
    for (let i = item; i; i = i.parent)
        if (i === item || i.currentItem !== undefined || i.pages !== undefined)
            chain.push(i)
    return chain
}
function restore(chain) {
    for (const i of chain || []) {
        try {
            if (i && i.parent && i.visible && i.enabled) {
                i.forceActiveFocus()
                if (i.activeFocus) return true
            }
        } catch (e) { /* deleted */ }
    }
    return false
}
