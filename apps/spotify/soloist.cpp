#include "soloist.h"

#include <QDateTime>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonDocument>
#include <QJsonObject>

static constexpr int Expired = 10;         // builds stop working 90 days after they were made

static QString env(const char *name, const char *otherwise) { return qEnvironmentVariable(name, QString::fromLatin1(otherwise)); }

Soloist::Soloist(QObject *parent) : QObject(parent)
{
    m_look.setInterval(250);
    m_again.setSingleShot(true);
    connect(&m_look, &QTimer::timeout, this, &Soloist::look);
    connect(&m_again, &QTimer::timeout, this, &Soloist::run);
    connect(&m_daemon, &QProcess::finished, this, &Soloist::exited);
    connect(&m_daemon, &QProcess::errorOccurred, this, [this](QProcess::ProcessError e) { if (e == QProcess::FailedToStart) fail(tr("Spotify's player could not be started.")); });
    m_daemon.setProcessChannelMode(QProcess::MergedChannels);
    connect(&m_daemon, &QProcess::readyRead, this, [this] {
        bool refused = false;
        while (m_daemon.canReadLine()) {
            const QByteArray line = m_daemon.readLine().trimmed();
            qInfo("soloist: %s", line.constData());
            // "login failed: make sure the API key is valid". It keeps running after that, stays in the list of devices and
            // never connects.
            const QByteArray l = line.toLower();
            refused |= l.contains("login failed") && l.contains("key");
        }
        if (refused && m_wanted) refuse();
    });
    connect(&m_setup, &QProcess::finished, this, [this](int code, QProcess::ExitStatus s) {
        if (!m_wanted) return;
        if (s == QProcess::NormalExit && code == 0) run();
        else if (code == Expired && !m_renewed) { m_renewed = true; install(true); }
        else refuse();
    });
    connect(&m_installer, &QProcess::readyReadStandardOutput, this, [this] {
        while (m_installer.canReadLine()) if (m_percent >= 0) { m_percent = m_installer.readLine().split(' ').first().toInt(); emit changed(); } else m_installer.readLine();
    });
    connect(&m_socket, &QWebSocket::connected, this, [this] { m_look.stop(); m_crashes = 0; m_connected = true; m_problem.clear(); emit changed(); });
    connect(&m_socket, &QWebSocket::disconnected, this, [this] {
        if (m_connected) { m_connected = false; emit changed(); }
        if (m_daemon.state() == QProcess::Running) m_look.start();
    });
    connect(&m_socket, &QWebSocket::textMessageReceived, this, [this](const QString &t) { emit received(QJsonDocument::fromJson(t.toUtf8()).object().toVariantMap()); });
}

Soloist::~Soloist()
{
    for (QProcess *p : {&m_daemon, &m_setup, &m_installer}) p->disconnect(this);
    m_socket.disconnect(this);
    if (m_daemon.state() != QProcess::NotRunning) { m_daemon.terminate(); if (!m_daemon.waitForFinished(1500)) m_daemon.kill(); }
}

QString Soloist::program() const
{
    const QString runtimes = env("TVOS_RUNTIMES", qUtf8Printable(env("TVOS_STATE_DIR", "/var/lib/tvos") + QStringLiteral("/runtimes")));
    return runtimes + QStringLiteral("/soloist/soloist");
}

void Soloist::start(const QString &folder, const QString &key, const QString &name)
{
    stop();
    m_folder = folder; m_key = key; m_name = name;
    m_wanted = true; m_renewed = false; m_crashes = 0;
    m_problem.clear(); m_refused = false;
    emit changed();
    if (QFile::exists(program())) saveKey(); else install(true);
}

void Soloist::stop()
{
    m_wanted = false;
    m_look.stop(); m_again.stop();
    m_socket.abort();
    for (QProcess *p : {&m_setup, &m_daemon})
        if (p->state() != QProcess::NotRunning) { p->terminate(); if (!p->waitForFinished(3000)) { p->kill(); p->waitForFinished(1000); } }
}

void Soloist::forget()
{
    stop();
    if (!m_folder.isEmpty()) QDir(m_folder + QStringLiteral("/player")).removeRecursively();
}

void Soloist::install(bool thenRun)
{
    if (m_installer.state() != QProcess::NotRunning) {
        // A quiet renewal is under way: wait for that one instead.
        if (thenRun) { m_percent = 0; emit changed(); }
        return;
    }
    m_percent = thenRun ? 0 : -1;
    emit changed();
    connect(&m_installer, &QProcess::finished, this, [this](int code, QProcess::ExitStatus s) {
        const bool waiting = m_percent >= 0;
        m_percent = -1;
        emit changed();
        const QByteArray why = m_installer.readAllStandardError().trimmed();
        if (!why.isEmpty()) qWarning("%s", why.constData());
        if (!waiting || !m_wanted) return;
        if (s == QProcess::NormalExit && code == 0) saveKey();
        else fail(tr("Spotify's player could not be installed: %1.").arg(QString::fromUtf8(why.split('\n').last()).remove(QStringLiteral("soloist-install: "))));
    }, Qt::SingleShotConnection);
    m_installer.start(env("TVOS_LIBEXEC", "/usr/libexec/tvos") + QStringLiteral("/soloist-install"), QStringList());
}

// The key goes in through stdin: arguments can be read by other programs.
void Soloist::saveKey()
{
    QDir().mkpath(data());
    QFile::setPermissions(m_folder + QStringLiteral("/player"), QFile::ReadOwner | QFile::WriteOwner | QFile::ExeOwner);
    QProcessEnvironment e = QProcessEnvironment::systemEnvironment();
    for (const auto *n : {"STATE_DIRECTORY", "CACHE_DIRECTORY"}) e.remove(QLatin1String(n));
    e.insert(QStringLiteral("XDG_DATA_HOME"), m_folder + QStringLiteral("/player"));
    e.insert(QStringLiteral("XDG_CACHE_HOME"), m_folder + QStringLiteral("/player/cache"));
    m_setup.setProcessEnvironment(e);
    m_daemon.setProcessEnvironment(e);
    m_setup.start(program(), {QStringLiteral("setup-api-key")});
    m_setup.write(m_key.toUtf8() + '\n');
    m_setup.closeWriteChannel();
}

void Soloist::run()
{
    if (!m_wanted || m_daemon.state() != QProcess::NotRunning) return;
    for (const auto *n : {"ws.port", "ws.addr"}) QFile::remove(data() + u'/' + QLatin1String(n)); // left over from a crash
    // The TV has its own volume, so the player starts at full.
    m_daemon.start(program(), {QStringLiteral("--device-name"), m_name, QStringLiteral("--ws"), QStringLiteral("127.0.0.1:0"), QStringLiteral("--initial-volume"), QStringLiteral("100"),
                               QStringLiteral("--cache-size"), QStringLiteral("500")});
    m_look.start();
    if (QFileInfo(program()).lastModified().daysTo(QDateTime::currentDateTime()) > 30) install(false); // for the next start
}

void Soloist::look()
{
    if (m_socket.state() != QAbstractSocket::UnconnectedState) return;
    QFile f(data() + QStringLiteral("/ws.port"));
    if (!f.open(QIODevice::ReadOnly)) return;
    if (const int port = f.readAll().trimmed().toInt(); port > 0) m_socket.open(QUrl(QStringLiteral("ws://127.0.0.1:%1").arg(port)));
}

void Soloist::exited(int code, QProcess::ExitStatus status)
{
    m_look.stop();
    m_socket.abort();
    if (!m_wanted) return;
    if (status == QProcess::NormalExit && code == Expired && !m_renewed) { m_renewed = true; install(true); return; }
    if (code == Expired) { fail(tr("This version of Spotify's player has expired, and there is no newer one yet.")); return; }
    if (++m_crashes > 3) { fail(tr("Spotify's player keeps stopping.")); return; }
    m_again.start(1000 * m_crashes);
}

void Soloist::refuse()
{
    stop();
    m_refused = true;
    fail(tr("Spotify refused the key of its player, so this TV can't connect. It must be the key from Spotify's Soloist page. The client secret of your app does not work here."));
}

void Soloist::fail(const QString &why) { m_problem = why; emit changed(); }

void Soloist::send(const QVariantMap &command)
{
    QJsonObject o = QJsonObject::fromVariantMap(command);
    o.insert(QStringLiteral("type"), QStringLiteral("command"));
    if (m_connected) m_socket.sendTextMessage(QString::fromUtf8(QJsonDocument(o).toJson(QJsonDocument::Compact)));
}
