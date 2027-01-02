pragma Singleton
import QtQuick

// Alarms, timers and reminders: {id, kind: "alarm|timer|reminder", name, at: ms, days: [0 Sunday to 6], on, length: ms of a timer}.
// The Tools app fills the list, the shell rings over whatever is on.
QtObject {
    readonly property var all: Settings.values["tools.rings"] || []
    function of(kind) { return all.filter(r => r.kind === kind).sort((a, b) => a.at - b.at) }
    function save(list) { Settings.set("tools.rings", list) }
    function put(ring) { save(all.filter(r => r.id !== ring.id).concat([ring])) }
    function remove(id) { save(all.filter(r => r.id !== id)) }
    function make(kind, name, at, days, length) {
        const ring = {id: Date.now().toString(36) + Math.floor(Math.random() * 1296).toString(36), kind: kind, name: name, at: at, days: days || [], on: true}
        if (length) ring.length = length
        return ring
    }
    function add(kind, name, at, days, length) { put(make(kind, name, at, days, length)) }
    // The next time it is h:m, on one of `days` when there are any. Built from the parts of the date, so that it stays right when the clocks change.
    function next(h, m, days, after) {
        const from = after || Date.now(), d = new Date(from)
        for (let i = 0; i < 9; i++) {
            const t = new Date(d.getFullYear(), d.getMonth(), d.getDate() + i, h, m)
            if (t.getTime() > from && (!days || !days.length || days.indexOf(t.getDay()) >= 0)) return t.getTime()
        }
        return from + 86400000
    }
    // What stays after it has rung, or was missed. `again`: another one in so many minutes; a repeating ring keeps its own time.
    function settle(ring, again) {
        const list = all.filter(r => r.id !== ring.id)
        if (ring.days.length) { const t = new Date(ring.at); list.push(Object.assign({}, ring, {at: next(t.getHours(), t.getMinutes(), ring.days)})) }
        else if (ring.kind === "alarm" && !again) list.push(Object.assign({}, ring, {on: false}))
        if (again) list.push(make(ring.kind, ring.name, Date.now() + again * 60000, [], ring.kind === "timer" ? again * 60000 : 0))
        save(list)
    }
}
