#include "keyedmodel.h"

#include <QSet>

void KeyedModel::setItems(const QVariantList &items)
{
    // Repeated keys would confuse the matching; keep the first.
    QVariantList next;
    QSet<QString> wanted;
    for (const QVariant &raw : items) {
        const QVariant item = raw.metaType() == QMetaType::fromType<QJSValue>() ? raw.value<QJSValue>().toVariant() : raw;
        const QString id = idOf(item);
        if (!wanted.contains(id)) {
            wanted.insert(id);
            next.append(item);
        }
    }
    if (next == m_items)
        return;
    for (qsizetype i = m_items.size() - 1; i >= 0; --i) {
        if (!wanted.contains(idOf(m_items.at(i)))) {
            beginRemoveRows({}, int(i), int(i));
            m_items.removeAt(i);
            endRemoveRows();
        }
    }
    for (qsizetype i = 0; i < next.size(); ++i) {
        const QString id = idOf(next.at(i));
        qsizetype at = i;
        while (at < m_items.size() && idOf(m_items.at(at)) != id)
            ++at;
        if (at == m_items.size()) {
            beginInsertRows({}, int(i), int(i));
            m_items.insert(i, next.at(i));
            endInsertRows();
            continue;
        }
        if (at != i) {
            beginMoveRows({}, int(at), int(at), {}, int(i));
            m_items.move(at, i);
            endMoveRows();
        }
        if (m_items.at(i) != next.at(i)) {
            m_items[i] = next.at(i);
            emit dataChanged(index(int(i)), index(int(i)));
        }
    }
    emit itemsChanged();
}
