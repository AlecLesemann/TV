import QtQuick

// Follows a JavaScript array without rebuilding lines that stay, so the focus survives updates.
// Delegates declare `required property string entry` and use JSON.parse(entry).
ListModel {
    function sync(list, key) {
        for (let i = 0; i < list.length; i++) {
            const k = String(list[i][key]), e = JSON.stringify(list[i])
            let at = -1
            for (let j = i; j < count; j++)
                if (get(j).key === k) { at = j; break }
            if (at < 0) insert(i, {key: k, entry: e})
            else {
                if (at !== i) move(at, i, 1)
                if (get(i).entry !== e) setProperty(i, "entry", e)
            }
        }
        if (count > list.length) remove(list.length, count - list.length)
    }
}
