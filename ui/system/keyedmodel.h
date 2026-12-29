#pragma once
#include <QAbstractListModel>
#include <QJSValue>
#include <QVariantList>
#include <QtQml/qqmlregistration.h>

// List model over a JavaScript array of objects. Assigning a new array changes only what differs, so delegates,
// focus and scroll position survive a refresh. Delegates read `modelData`.
//   ListView { model: KeyedModel { items: Tv.installed } }          objects are matched by `key`, "id" by default
class KeyedModel : public QAbstractListModel
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(QVariantList items READ items WRITE setItems NOTIFY itemsChanged)
    Q_PROPERTY(QString key MEMBER m_key)
    Q_PROPERTY(int count READ count NOTIFY itemsChanged)

public:
    using QAbstractListModel::QAbstractListModel;
    int rowCount(const QModelIndex &parent = {}) const override { return parent.isValid() ? 0 : int(m_items.size()); }
    int count() const { return int(m_items.size()); }
    QVariant data(const QModelIndex &index, int role) const override
    {
        return role == Qt::UserRole && index.row() >= 0 && index.row() < m_items.size() ? m_items.at(index.row()) : QVariant();
    }
    QHash<int, QByteArray> roleNames() const override { return {{Qt::UserRole, "modelData"}}; }
    QVariantList items() const { return m_items; }
    void setItems(const QVariantList &items);

signals:
    void itemsChanged();

private:
    QString idOf(const QVariant &item) const { return item.toMap().value(m_key).toString(); }
    QVariantList m_items;
    QString m_key = QStringLiteral("id");
};
