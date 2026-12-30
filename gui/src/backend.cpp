#include "backend.h"

#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QStandardPaths>

namespace {

QStringList jsonArrayToStringList(const QJsonArray &arr) {
    QStringList out;
    out.reserve(arr.size());
    for (const QJsonValue &v : arr) {
        const QString s = v.toString().trimmed();
        if (!s.isEmpty())
            out << s;
    }
    return out;
}

QJsonArray stringListToJsonArray(const QStringList &list) {
    QJsonArray out;
    for (const QString &s : list) {
        const QString trimmed = s.trimmed();
        if (!trimmed.isEmpty())
            out.append(trimmed);
    }
    return out;
}

} // namespace

Backend::Backend(const QString &cliBinary,
                 const QString &configOverride,
                 bool autoLoad,
                 QObject *parent)
    : QObject(parent),
      m_cliBinary(cliBinary),
      m_configOverride(configOverride) {
    m_omarchyCapabilities = {
        QStringLiteral("omarchy:read"),
        QStringLiteral("omarchy:lock"),
        QStringLiteral("omarchy:notify"),
        QStringLiteral("omarchy:theme"),
        QStringLiteral("omarchy:controls"),
        QStringLiteral("omarchy:power"),
        QStringLiteral("tasks:list"),
        QStringLiteral("tasks:run"),
    };
    m_modcCapabilities = {
        QStringLiteral("modc:read"),
        QStringLiteral("modc:apps"),
        QStringLiteral("modc:vms"),
        QStringLiteral("modc:backups"),
        QStringLiteral("modc:theme"),
        QStringLiteral("modc:assistant"),
    };
    m_allCapabilities = m_omarchyCapabilities + m_modcCapabilities;
    if (autoLoad) {
        refreshAll();
    }
}

Backend::~Backend() {
    cancelPairing();
}

void Backend::setInitialTab(int tab) {
    if (m_initialTab == tab)
        return;
    m_initialTab = tab;
    emit initialTabChanged();
}

void Backend::setOpenPairOnStart(bool open) {
    if (m_openPairOnStart == open)
        return;
    m_openPairOnStart = open;
    emit initialTabChanged();
}

QString Backend::resolveCliBinary() const {
    if (!m_cliBinary.isEmpty())
        return m_cliBinary;
    const QString localBin = QDir::homePath() + QStringLiteral("/.local/bin/omarchy-mesh-bridge");
    if (QFileInfo::exists(localBin))
        return localBin;
    const QString found = QStandardPaths::findExecutable(QStringLiteral("omarchy-mesh-bridge"));
    if (!found.isEmpty())
        return found;
    return QStringLiteral("omarchy-mesh-bridge");
}

QStringList Backend::splitArgv(const QString &commandLine) {
    QStringList tokens;
    QString current;
    bool inSingle = false;
    bool inDouble = false;
    bool escaping = false;

    for (const QChar c : commandLine) {
        if (escaping) {
            current.append(c);
            escaping = false;
            continue;
        }
        if (c == '\\' && !inSingle) {
            escaping = true;
            continue;
        }
        if (c == '\'' && !inDouble) {
            inSingle = !inSingle;
            continue;
        }
        if (c == '"' && !inSingle) {
            inDouble = !inDouble;
            continue;
        }
        if (c.isSpace() && !inSingle && !inDouble) {
            if (!current.isEmpty()) {
                tokens.append(current);
                current.clear();
            }
            continue;
        }
        current.append(c);
    }
    if (!current.isEmpty())
        tokens.append(current);
    return tokens;
}

void Backend::runCli(const QStringList &args,
                     std::function<void(bool, const QByteArray &, const QString &)> onDone) {
    auto *proc = new QProcess(this);
    QStringList fullArgs;
    if (!m_configOverride.isEmpty()) {
        fullArgs << QStringLiteral("--config") << m_configOverride;
    }
    fullArgs.append(args);

    ++m_pendingOps;
    emit stateChanged();

    connect(proc, &QProcess::errorOccurred, this, [this, proc, onDone](QProcess::ProcessError) {
        if (proc->property("handled").toBool())
            return;
        proc->setProperty("handled", true);
        --m_pendingOps;
        const QString err = proc->errorString();
        proc->deleteLater();
        onDone(false, QByteArray(), err);
        emit stateChanged();
    });

    connect(proc, qOverload<int, QProcess::ExitStatus>(&QProcess::finished), this,
            [this, proc, onDone](int code, QProcess::ExitStatus status) {
                if (proc->property("handled").toBool())
                    return;
                proc->setProperty("handled", true);
                --m_pendingOps;
                const QByteArray out = proc->readAllStandardOutput();
                const QString err = QString::fromUtf8(proc->readAllStandardError()).trimmed();
                const bool ok = (status == QProcess::NormalExit && code == 0);
                proc->deleteLater();
                onDone(ok, out, err);
                emit stateChanged();
            });

    proc->start(resolveCliBinary(), fullArgs);
}

void Backend::clearError() {
    if (m_errorMessage.isEmpty() && m_statusBanner.isEmpty())
        return;
    m_errorMessage.clear();
    m_statusBanner.clear();
    emit stateChanged();
}

void Backend::refreshAll() {
    runCli({QStringLiteral("status"), QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &err) {
               if (!ok) {
                   m_errorMessage = err.isEmpty() ? QStringLiteral("omarchy-mesh-bridge CLI not reachable") : err;
                   return;
               }
               const QJsonObject obj = QJsonDocument::fromJson(out).object();
               m_configExists = obj.value(QStringLiteral("configExists")).toBool();
               m_configPath = obj.value(QStringLiteral("configPath")).toString();
               m_hostname = obj.value(QStringLiteral("hostname")).toString(QStringLiteral("omarchy"));
               m_daemonActive = obj.value(QStringLiteral("daemonActive")).toBool();
               m_hostMode = obj.value(QStringLiteral("hostMode")).toString(QStringLiteral("normal"));
               m_radioUrl = obj.value(QStringLiteral("radioUrl")).toString();
               m_modcUrl = obj.value(QStringLiteral("modcUrl")).toString();
               m_modcEnabled = obj.value(QStringLiteral("modcEnabled")).toBool(true);
               m_omarchyEnabled = obj.value(QStringLiteral("omarchyEnabled")).toBool(true);
               m_pollIntervalMs = obj.value(QStringLiteral("pollIntervalMs")).toInt(1500);
           });

    runCli({QStringLiteral("settings"), QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &) {
               if (!ok)
                   return;
               const QJsonObject obj = QJsonDocument::fromJson(out).object();
               m_omarchyAllowLock = obj.value(QStringLiteral("omarchyAllowLock")).toBool(true);
               m_omarchyAllowNotify = obj.value(QStringLiteral("omarchyAllowNotify")).toBool(true);
               m_omarchyAllowTheme = obj.value(QStringLiteral("omarchyAllowTheme")).toBool(true);
               m_omarchyAllowControls = obj.value(QStringLiteral("omarchyAllowControls")).toBool(true);
               m_omarchyAllowPower = obj.value(QStringLiteral("omarchyAllowPower")).toBool(false);
               m_requirePki = obj.value(QStringLiteral("requirePkiWhenAvailable")).toBool(false);
               m_requireTotpForReads = obj.value(QStringLiteral("requireTotpForReads")).toBool(true);
               m_sessionTtlSec = obj.value(QStringLiteral("sessionTtlSec")).toInt(1800);
               m_pinConfigured = obj.value(QStringLiteral("pinConfigured")).toBool(false);
               m_modcTokenConfigured = obj.value(QStringLiteral("modcTokenConfigured")).toBool(false);
           });

    runCli({QStringLiteral("profiles"), QStringLiteral("list"), QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &) {
               if (!ok)
                   return;
               const QJsonObject obj = QJsonDocument::fromJson(out).object();
               const QStringList caps = jsonArrayToStringList(obj.value(QStringLiteral("allCapabilities")).toArray());
               if (!caps.isEmpty())
                   m_allCapabilities = caps;
               const QStringList omCaps = jsonArrayToStringList(obj.value(QStringLiteral("omarchyCapabilities")).toArray());
               if (!omCaps.isEmpty())
                   m_omarchyCapabilities = omCaps;
               const QStringList mcCaps = jsonArrayToStringList(obj.value(QStringLiteral("modcCapabilities")).toArray());
               if (!mcCaps.isEmpty())
                   m_modcCapabilities = mcCaps;
               const QJsonObject map = obj.value(QStringLiteral("profiles")).toObject();
               QVariantList list;
               for (auto it = map.begin(); it != map.end(); ++it) {
                   const QJsonObject p = it.value().toObject();
                   QVariantMap row;
                   row.insert(QStringLiteral("id"), it.key());
                   row.insert(QStringLiteral("label"), p.value(QStringLiteral("label")).toString(it.key()));
                   row.insert(QStringLiteral("description"), p.value(QStringLiteral("description")).toString());
                   row.insert(QStringLiteral("capabilities"), jsonArrayToStringList(p.value(QStringLiteral("capabilities")).toArray()));
                   row.insert(QStringLiteral("allowedModcApps"), jsonArrayToStringList(p.value(QStringLiteral("allowedModcApps")).toArray()));
                   row.insert(QStringLiteral("allowedModcVms"), jsonArrayToStringList(p.value(QStringLiteral("allowedModcVms")).toArray()));
                   row.insert(QStringLiteral("allowedTasks"), jsonArrayToStringList(p.value(QStringLiteral("allowedTasks")).toArray()));
                   list.append(row);
               }
               m_profiles = list;
           });

    runCli({QStringLiteral("devices"), QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &) {
               if (!ok)
                   return;
               const QJsonArray arr = QJsonDocument::fromJson(out).object().value(QStringLiteral("devices")).toArray();
               QVariantList list;
               for (const QJsonValue &v : arr) {
                   const QJsonObject d = v.toObject();
                   QVariantMap row;
                   row.insert(QStringLiteral("nodeId"), d.value(QStringLiteral("nodeId")).toVariant());
                   row.insert(QStringLiteral("nodeIdHex"), d.value(QStringLiteral("nodeIdHex")).toString());
                   row.insert(QStringLiteral("label"), d.value(QStringLiteral("label")).toString());
                   row.insert(QStringLiteral("role"), d.value(QStringLiteral("role")).toString());
                   row.insert(QStringLiteral("profile"), d.value(QStringLiteral("profile")).toString());
                   row.insert(QStringLiteral("requirePki"), d.value(QStringLiteral("requirePki")).toBool());
                   row.insert(QStringLiteral("authMode"), d.value(QStringLiteral("authMode")).toString(QStringLiteral("totp")));
                   row.insert(QStringLiteral("hasPerDeviceTotp"), d.value(QStringLiteral("hasPerDeviceTotp")).toBool());
                   row.insert(QStringLiteral("pairedAt"), d.value(QStringLiteral("pairedAt")).toString());
                   list.append(row);
               }
               m_devices = list;
           });

    runCli({QStringLiteral("tasks"), QStringLiteral("list"), QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &) {
               if (!ok)
                   return;
               const QJsonObject map = QJsonDocument::fromJson(out).object().value(QStringLiteral("tasks")).toObject();
               QVariantList list;
               for (auto it = map.begin(); it != map.end(); ++it) {
                   const QJsonObject t = it.value().toObject();
                   const QString kind = t.value(QStringLiteral("kind")).toString(QStringLiteral("exec"));
                   const QStringList exec = jsonArrayToStringList(t.value(QStringLiteral("exec")).toArray());
                   const QString desktopId = t.value(QStringLiteral("desktopId")).toString();
                   QVariantMap row;
                   row.insert(QStringLiteral("name"), it.key());
                   row.insert(QStringLiteral("description"), t.value(QStringLiteral("description")).toString());
                   row.insert(QStringLiteral("kind"), kind);
                   row.insert(QStringLiteral("tier"), t.value(QStringLiteral("tier")).toString(QStringLiteral("write")));
                   row.insert(QStringLiteral("exec"), exec);
                   row.insert(QStringLiteral("desktopId"), desktopId);
                   row.insert(QStringLiteral("execDisplay"),
                              kind == QStringLiteral("desktop-app") ? desktopId : exec.join(QChar(' ')));
                   row.insert(QStringLiteral("timeoutMs"), t.value(QStringLiteral("timeoutMs")).toInt(10000));
                   list.append(row);
               }
               m_tasks = list;
           });

    runCli({QStringLiteral("audit"), QStringLiteral("--limit"), QStringLiteral("40"), QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &) {
               if (!ok)
                   return;
               const QJsonArray arr = QJsonDocument::fromJson(out).object().value(QStringLiteral("entries")).toArray();
               QVariantList list;
               for (const QJsonValue &v : arr) {
                   const QJsonObject e = v.toObject();
                   QString detail = e.value(QStringLiteral("summary")).toString();
                   if (detail.isEmpty())
                       detail = e.value(QStringLiteral("reason")).toString();
                   if (detail.isEmpty())
                       detail = e.value(QStringLiteral("error")).toString();
                   QVariantMap row;
                   row.insert(QStringLiteral("ts"), e.value(QStringLiteral("ts")).toString());
                   row.insert(QStringLiteral("outcome"), e.value(QStringLiteral("outcome")).toString());
                   row.insert(QStringLiteral("peer"), e.value(QStringLiteral("peer")).toString());
                   row.insert(QStringLiteral("detail"), detail);
                   list.append(row);
               }
               m_auditEntries = list;
           });
}

void Backend::probeConnectivity() {
    runCli({QStringLiteral("status"), QStringLiteral("--json"), QStringLiteral("--live")},
           [this](bool ok, const QByteArray &out, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               const QJsonObject obj = QJsonDocument::fromJson(out).object();
               const QJsonObject live = obj.value(QStringLiteral("live")).toObject();
               const QJsonObject radio = live.value(QStringLiteral("radio")).toObject();
               const QJsonObject modc = live.value(QStringLiteral("modc")).toObject();
               m_liveRadioOk = radio.value(QStringLiteral("ok")).toBool();
               if (m_liveRadioOk) {
                   m_liveRadioText = QStringLiteral("OK · %1 peers · %2 msgs")
                                         .arg(radio.value(QStringLiteral("peers")).toInt())
                                         .arg(radio.value(QStringLiteral("messages")).toInt());
               } else {
                   m_liveRadioText = radio.value(QStringLiteral("error")).toString(QStringLiteral("Unreachable"));
               }
               m_liveModcOk = modc.value(QStringLiteral("ok")).toBool();
               if (m_liveModcOk) {
                   m_liveModcText = QStringLiteral("OK · %1").arg(modc.value(QStringLiteral("name")).toString());
               } else if (modc.value(QStringLiteral("disabled")).toBool()) {
                   m_liveModcText = QStringLiteral("Disabled");
               } else {
                   m_liveModcText = modc.value(QStringLiteral("error")).toString(QStringLiteral("Offline"));
               }
               emit liveChanged();
           });
}

void Backend::loadDesktopApps() {
    runCli({QStringLiteral("desktop-apps"), QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               const QJsonArray arr = QJsonDocument::fromJson(out).object().value(QStringLiteral("apps")).toArray();
               QVariantList list;
               for (const QJsonValue &v : arr) {
                   const QJsonObject a = v.toObject();
                   QVariantMap row;
                   row.insert(QStringLiteral("desktopId"), a.value(QStringLiteral("desktopId")).toString());
                   row.insert(QStringLiteral("name"), a.value(QStringLiteral("name")).toString());
                   row.insert(QStringLiteral("comment"), a.value(QStringLiteral("comment")).toString());
                   row.insert(QStringLiteral("icon"), a.value(QStringLiteral("icon")).toString());
                   row.insert(QStringLiteral("terminal"), a.value(QStringLiteral("terminal")).toBool());
                   list.append(row);
               }
               m_desktopApps = list;
               emit desktopAppsChanged();
           });
}

void Backend::setHostMode(const QString &mode) {
    m_errorMessage.clear();
    runCli({QStringLiteral("mode"), mode, QStringLiteral("--json")},
           [this](bool ok, const QByteArray &out, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               m_hostMode = QJsonDocument::fromJson(out).object().value(QStringLiteral("hostMode")).toString();
               m_statusBanner = m_hostMode;
               refreshAll();
           });
}

void Backend::togglePause() {
    setHostMode(m_hostMode == QStringLiteral("paused") ? QStringLiteral("normal") : QStringLiteral("paused"));
}

void Backend::controlDaemon(const QString &action) {
    if (action != QStringLiteral("start") && action != QStringLiteral("stop") && action != QStringLiteral("restart"))
        return;
    auto *proc = new QProcess(this);
    connect(proc, qOverload<int, QProcess::ExitStatus>(&QProcess::finished), this,
            [this, proc](int code, QProcess::ExitStatus) {
                if (code != 0) {
                    m_errorMessage = QString::fromUtf8(proc->readAllStandardError()).trimmed();
                }
                proc->deleteLater();
                refreshAll();
            });
    proc->start(QStringLiteral("systemctl"), {QStringLiteral("--user"), action, QStringLiteral("omarchy-mesh-bridge.service")});
}

void Backend::saveProfile(const QString &id,
                          const QString &label,
                          const QString &description,
                          const QStringList &capabilities,
                          const QStringList &modcApps,
                          const QStringList &modcVms,
                          const QStringList &allowedTasks) {
    m_errorMessage.clear();
    QJsonObject payload;
    payload.insert(QStringLiteral("label"), label.trimmed());
    payload.insert(QStringLiteral("description"), description.trimmed());
    payload.insert(QStringLiteral("capabilities"), stringListToJsonArray(capabilities));
    payload.insert(QStringLiteral("allowedModcApps"), stringListToJsonArray(modcApps));
    payload.insert(QStringLiteral("allowedModcVms"), stringListToJsonArray(modcVms));
    payload.insert(QStringLiteral("allowedTasks"), stringListToJsonArray(allowedTasks));
    const QString compact = QString::fromUtf8(QJsonDocument(payload).toJson(QJsonDocument::Compact));

    runCli({QStringLiteral("profiles"), QStringLiteral("upsert"), QStringLiteral("--id"), id.trimmed(),
            QStringLiteral("--payload"), compact, QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::deleteProfile(const QString &id) {
    m_errorMessage.clear();
    runCli({QStringLiteral("profiles"), QStringLiteral("delete"), id, QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::assignDeviceProfile(const QString &nodeIdHex, const QString &profileId) {
    m_errorMessage.clear();
    runCli({QStringLiteral("device-profile"), nodeIdHex, profileId, QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::setDeviceAuthMode(const QString &nodeIdHex, const QString &authMode) {
    m_errorMessage.clear();
    runCli({QStringLiteral("device-auth"), nodeIdHex, authMode, QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::revokeDevice(const QString &nodeIdHex) {
    m_errorMessage.clear();
    runCli({QStringLiteral("revoke"), nodeIdHex, QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::addCommandTask(const QString &name,
                             const QString &description,
                             const QString &tier,
                             const QString &argvLine,
                             int timeoutMs) {
    m_errorMessage.clear();
    const QStringList argv = splitArgv(argvLine);
    const QString execJson = QString::fromUtf8(
        QJsonDocument(stringListToJsonArray(argv)).toJson(QJsonDocument::Compact));

    runCli({QStringLiteral("tasks"), QStringLiteral("add-command"),
            QStringLiteral("--name"), name.trimmed(),
            QStringLiteral("--description"), description.trimmed(),
            QStringLiteral("--tier"), tier,
            QStringLiteral("--timeout-ms"), QString::number(qBound(1000, timeoutMs, 30000)),
            QStringLiteral("--exec-json"), execJson,
            QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::addDesktopAppTask(const QString &aliasName,
                                const QString &desktopId,
                                const QString &description,
                                const QString &tier) {
    m_errorMessage.clear();
    runCli({QStringLiteral("tasks"), QStringLiteral("add-app"),
            QStringLiteral("--name"), aliasName.trimmed(),
            QStringLiteral("--desktop-id"), desktopId.trimmed(),
            QStringLiteral("--description"), description.trimmed(),
            QStringLiteral("--tier"), tier,
            QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::removeTask(const QString &name) {
    m_errorMessage.clear();
    runCli({QStringLiteral("tasks"), QStringLiteral("remove"), name, QStringLiteral("--json")},
           [this](bool ok, const QByteArray &, const QString &err) {
               if (!ok) {
                   m_errorMessage = err;
                   return;
               }
               refreshAll();
           });
}

void Backend::saveSettings(const QString &radioUrl,
                           const QString &modcUrl,
                           int pollMs,
                           bool modcEnabled,
                           bool omarchyEnabled,
                           bool omarchyAllowLock,
                           bool omarchyAllowNotify,
                           bool omarchyAllowTheme,
                           bool omarchyAllowControls,
                           bool omarchyAllowPower,
                           bool requirePki,
                           bool requireTotpForReads,
                           int sessionTtlSec,
                           const QString &newPin,
                           bool clearPin,
                           const QString &newDeviceToken) {
    m_errorMessage.clear();
    QStringList args = {
        QStringLiteral("settings"),
        QStringLiteral("--json"),
        QStringLiteral("--radio-url"), radioUrl.trimmed(),
        QStringLiteral("--modc-url"), modcUrl.trimmed(),
        QStringLiteral("--poll-ms"), QString::number(qMax(500, pollMs)),
        QStringLiteral("--modc-enabled"), modcEnabled ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--omarchy-enabled"), omarchyEnabled ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--omarchy-allow-lock"), omarchyAllowLock ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--omarchy-allow-notify"), omarchyAllowNotify ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--omarchy-allow-theme"), omarchyAllowTheme ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--omarchy-allow-controls"), omarchyAllowControls ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--omarchy-allow-power"), omarchyAllowPower ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--require-pki"), requirePki ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--require-totp-for-reads"), requireTotpForReads ? QStringLiteral("true") : QStringLiteral("false"),
        QStringLiteral("--session-ttl-sec"), QString::number(qBound(60, sessionTtlSec, 86400)),
    };
    if (clearPin) {
        args << QStringLiteral("--clear-pin");
    } else if (!newPin.trimmed().isEmpty()) {
        args << QStringLiteral("--pin") << newPin.trimmed();
    }
    if (!newDeviceToken.trimmed().isEmpty()) {
        args << QStringLiteral("--device-token") << newDeviceToken.trimmed();
    }
    runCli(args, [this](bool ok, const QByteArray &, const QString &err) {
        if (!ok) {
            m_errorMessage = err;
            return;
        }
        refreshAll();
    });
}

void Backend::startPairing(const QString &profileId, bool requirePki, const QString &authMode) {
    cancelPairing();
    m_pairingStage = QStringLiteral("waiting");
    m_pairingCode.clear();
    m_pairingMessage.clear();
    m_pairingCandidate.clear();
    m_pairedTotpSecret.clear();
    m_pairedOtpauthUri.clear();
    m_pairedQr.clear();
    m_pairBuffer.clear();

    m_pairProcess = new QProcess(this);
    QStringList args;
    if (!m_configOverride.isEmpty())
        args << QStringLiteral("--config") << m_configOverride;
    args << QStringLiteral("pair") << QStringLiteral("--json-stream");
    if (!profileId.trimmed().isEmpty())
        args << QStringLiteral("--profile") << profileId.trimmed();
    if (!authMode.trimmed().isEmpty())
        args << QStringLiteral("--auth-mode") << authMode.trimmed();
    if (requirePki || authMode.trimmed() == QStringLiteral("pki-trusted"))
        args << QStringLiteral("--require-pki");

    connect(m_pairProcess, &QProcess::readyReadStandardOutput, this, [this] {
        if (!m_pairProcess)
            return;
        m_pairBuffer.append(m_pairProcess->readAllStandardOutput());
        while (true) {
            const int nl = m_pairBuffer.indexOf('\n');
            if (nl < 0)
                break;
            const QByteArray line = m_pairBuffer.left(nl).trimmed();
            m_pairBuffer.remove(0, nl + 1);
            if (!line.isEmpty())
                handlePairOutputLine(line);
        }
    });

    connect(m_pairProcess, qOverload<int, QProcess::ExitStatus>(&QProcess::finished), this,
            [this](int code, QProcess::ExitStatus) {
                if (!m_pairProcess)
                    return;
                const QString err = QString::fromUtf8(m_pairProcess->readAllStandardError()).trimmed();
                m_pairProcess->deleteLater();
                m_pairProcess = nullptr;
                if (code != 0 && m_pairingStage != QStringLiteral("paired")) {
                    m_pairingStage = QStringLiteral("error");
                    if (m_pairingMessage.isEmpty())
                        m_pairingMessage = err.isEmpty() ? QStringLiteral("Pairing ended unexpectedly") : err;
                }
                emit pairingChanged();
            });

    m_pairProcess->start(resolveCliBinary(), args);
    emit pairingChanged();
}

void Backend::handlePairOutputLine(const QByteArray &line) {
    const QJsonObject obj = QJsonDocument::fromJson(line).object();
    const QString ev = obj.value(QStringLiteral("event")).toString();
    if (ev == QStringLiteral("started")) {
        m_pairingStage = QStringLiteral("waiting");
        m_pairingCode = obj.value(QStringLiteral("code")).toString();
        m_pairingMessage = QStringLiteral("Send PAIR %1 as a direct message").arg(m_pairingCode);
    } else if (ev == QStringLiteral("bad_code")) {
        m_pairingMessage = QStringLiteral("Rejected bad code from %1 (%2/%3)")
                               .arg(obj.value(QStringLiteral("peer")).toString())
                               .arg(obj.value(QStringLiteral("wrong")).toInt())
                               .arg(obj.value(QStringLiteral("max")).toInt());
    } else if (ev == QStringLiteral("matched")) {
        m_pairingStage = QStringLiteral("matched");
        m_pairingCandidate = obj.value(QStringLiteral("candidate")).toObject().toVariantMap();
        m_pairingMessage = m_pairingCandidate.value(QStringLiteral("nodeIdHex")).toString();
    } else if (ev == QStringLiteral("paired")) {
        m_pairingStage = QStringLiteral("paired");
        m_pairedTotpSecret = obj.value(QStringLiteral("totpSecret")).toString();
        m_pairedOtpauthUri = obj.value(QStringLiteral("otpauthUri")).toString();
        m_pairedQr = obj.value(QStringLiteral("qr")).toString();
        m_pairingMessage = obj.value(QStringLiteral("nodeIdHex")).toString();
        refreshAll();
    } else if (ev == QStringLiteral("aborted") || ev == QStringLiteral("expired") || ev == QStringLiteral("rejected")) {
        m_pairingStage = QStringLiteral("error");
        m_pairingMessage = obj.value(QStringLiteral("reason")).toString(ev);
    } else if (ev == QStringLiteral("poll_warning")) {
        m_pairingMessage = obj.value(QStringLiteral("error")).toString();
    }
    emit pairingChanged();
}

void Backend::approvePairing(const QString &label) {
    if (!m_pairProcess)
        return;
    const QString line = QStringLiteral("approve ") + label.trimmed() + QChar('\n');
    m_pairProcess->write(line.toUtf8());
}

void Backend::rejectPairing() {
    if (!m_pairProcess)
        return;
    m_pairProcess->write("reject\n");
}

void Backend::cancelPairing() {
    if (m_pairProcess) {
        m_pairProcess->disconnect(this);
        m_pairProcess->kill();
        m_pairProcess->deleteLater();
        m_pairProcess = nullptr;
    }
    m_pairingStage = QStringLiteral("idle");
    m_pairingCode.clear();
    m_pairingMessage.clear();
    m_pairingCandidate.clear();
    emit pairingChanged();
}
