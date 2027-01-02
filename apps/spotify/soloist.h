#pragma once
#include <QObject>
#include <QProcess>
#include <QTimer>
#include <QVariant>
#include <QWebSocket>
#include <QtQml/qqmlregistration.h>

// Runs Soloist, Spotify's headless player, as a part of this app, and talks to it over its local WebSocket.
// https://developer.spotify.com/documentation/soloist. It is downloaded from Spotify, because it may not be passed on.
class Soloist : public QObject
{
    Q_OBJECT
    QML_ELEMENT
    Q_PROPERTY(bool connected MEMBER m_connected NOTIFY changed)
    Q_PROPERTY(int installing MEMBER m_percent NOTIFY changed)     // -1 when nothing is downloading
    Q_PROPERTY(QString problem MEMBER m_problem NOTIFY changed)
    Q_PROPERTY(bool refused MEMBER m_refused NOTIFY changed)       // Spotify does not accept the key

public:
    explicit Soloist(QObject *parent = nullptr);
    ~Soloist() override;
    // `folder` keeps the player's sign-in, `key` is the viewer's own Soloist key, `name` is what Spotify's apps show.
    Q_INVOKABLE void start(const QString &folder, const QString &key, const QString &name);
    Q_INVOKABLE void stop();
    Q_INVOKABLE void forget();                                     // stops, and removes its sign-in
    Q_INVOKABLE void send(const QVariantMap &command);

signals:
    void changed();
    void received(const QVariantMap &event);

private:
    void install(bool thenRun);
    void saveKey();
    void run();
    void look();
    void exited(int code, QProcess::ExitStatus status);
    void fail(const QString &why);
    void refuse();
    QString program() const;
    QString data() const { return m_folder + QStringLiteral("/player/soloist"); }

    QProcess m_daemon, m_setup, m_installer;
    QWebSocket m_socket;
    QTimer m_look, m_again;
    QString m_folder, m_key, m_name, m_problem;
    int m_percent = -1, m_crashes = 0;
    bool m_connected = false, m_wanted = false, m_renewed = false, m_refused = false;
};
