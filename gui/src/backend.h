#pragma once

#include <QObject>
#include <QProcess>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVariantMap>

class Backend : public QObject {
    Q_OBJECT

    Q_PROPERTY(bool busy READ busy NOTIFY stateChanged)
    Q_PROPERTY(QString errorMessage READ errorMessage NOTIFY stateChanged)
    Q_PROPERTY(QString statusBanner READ statusBanner NOTIFY stateChanged)
    Q_PROPERTY(int initialTab READ initialTab WRITE setInitialTab NOTIFY initialTabChanged)
    Q_PROPERTY(bool openPairOnStart READ openPairOnStart WRITE setOpenPairOnStart NOTIFY initialTabChanged)

    Q_PROPERTY(bool configExists READ configExists NOTIFY stateChanged)
    Q_PROPERTY(QString configPath READ configPath NOTIFY stateChanged)
    Q_PROPERTY(QString hostname READ hostname NOTIFY stateChanged)
    Q_PROPERTY(bool daemonActive READ daemonActive NOTIFY stateChanged)
    Q_PROPERTY(QString hostMode READ hostMode NOTIFY stateChanged)
    Q_PROPERTY(QString radioUrl READ radioUrl NOTIFY stateChanged)
    Q_PROPERTY(QString modcUrl READ modcUrl NOTIFY stateChanged)
    Q_PROPERTY(int pollIntervalMs READ pollIntervalMs NOTIFY stateChanged)
    Q_PROPERTY(bool modcEnabled READ modcEnabled NOTIFY stateChanged)
    Q_PROPERTY(bool omarchyEnabled READ omarchyEnabled NOTIFY stateChanged)
    Q_PROPERTY(bool omarchyAllowLock READ omarchyAllowLock NOTIFY stateChanged)
    Q_PROPERTY(bool omarchyAllowNotify READ omarchyAllowNotify NOTIFY stateChanged)
    Q_PROPERTY(bool omarchyAllowTheme READ omarchyAllowTheme NOTIFY stateChanged)
    Q_PROPERTY(bool omarchyAllowControls READ omarchyAllowControls NOTIFY stateChanged)
    Q_PROPERTY(bool omarchyAllowPower READ omarchyAllowPower NOTIFY stateChanged)
    Q_PROPERTY(bool requirePki READ requirePki NOTIFY stateChanged)
    Q_PROPERTY(bool requireTotpForReads READ requireTotpForReads NOTIFY stateChanged)
    Q_PROPERTY(int sessionTtlSec READ sessionTtlSec NOTIFY stateChanged)
    Q_PROPERTY(bool pinConfigured READ pinConfigured NOTIFY stateChanged)
    Q_PROPERTY(bool modcTokenConfigured READ modcTokenConfigured NOTIFY stateChanged)

    Q_PROPERTY(bool liveRadioOk READ liveRadioOk NOTIFY liveChanged)
    Q_PROPERTY(bool liveModcOk READ liveModcOk NOTIFY liveChanged)
    Q_PROPERTY(QString liveRadioText READ liveRadioText NOTIFY liveChanged)
    Q_PROPERTY(QString liveModcText READ liveModcText NOTIFY liveChanged)

    Q_PROPERTY(QVariantList profiles READ profiles NOTIFY stateChanged)
    Q_PROPERTY(QStringList allCapabilities READ allCapabilities NOTIFY stateChanged)
    Q_PROPERTY(QStringList omarchyCapabilities READ omarchyCapabilities NOTIFY stateChanged)
    Q_PROPERTY(QStringList modcCapabilities READ modcCapabilities NOTIFY stateChanged)
    Q_PROPERTY(QVariantList devices READ devices NOTIFY stateChanged)
    Q_PROPERTY(QVariantList tasks READ tasks NOTIFY stateChanged)
    Q_PROPERTY(QVariantList desktopApps READ desktopApps NOTIFY desktopAppsChanged)
    Q_PROPERTY(QVariantList auditEntries READ auditEntries NOTIFY stateChanged)

    Q_PROPERTY(bool pairingActive READ pairingActive NOTIFY pairingChanged)
    Q_PROPERTY(QString pairingStage READ pairingStage NOTIFY pairingChanged)
    Q_PROPERTY(QString pairingCode READ pairingCode NOTIFY pairingChanged)
    Q_PROPERTY(QString pairingMessage READ pairingMessage NOTIFY pairingChanged)
    Q_PROPERTY(QVariantMap pairingCandidate READ pairingCandidate NOTIFY pairingChanged)
    Q_PROPERTY(QString pairedTotpSecret READ pairedTotpSecret NOTIFY pairingChanged)
    Q_PROPERTY(QString pairedOtpauthUri READ pairedOtpauthUri NOTIFY pairingChanged)
    Q_PROPERTY(QString pairedQr READ pairedQr NOTIFY pairingChanged)

public:
    explicit Backend(const QString &cliBinary = QString(),
                     const QString &configOverride = QString(),
                     bool autoLoad = true,
                     QObject *parent = nullptr);
    ~Backend() override;

    bool busy() const { return m_pendingOps > 0; }
    QString errorMessage() const { return m_errorMessage; }
    QString statusBanner() const { return m_statusBanner; }
    int initialTab() const { return m_initialTab; }
    void setInitialTab(int tab);
    bool openPairOnStart() const { return m_openPairOnStart; }
    void setOpenPairOnStart(bool open);

    bool configExists() const { return m_configExists; }
    QString configPath() const { return m_configPath; }
    QString hostname() const { return m_hostname; }
    bool daemonActive() const { return m_daemonActive; }
    QString hostMode() const { return m_hostMode; }
    QString radioUrl() const { return m_radioUrl; }
    QString modcUrl() const { return m_modcUrl; }
    int pollIntervalMs() const { return m_pollIntervalMs; }
    bool modcEnabled() const { return m_modcEnabled; }
    bool omarchyEnabled() const { return m_omarchyEnabled; }
    bool omarchyAllowLock() const { return m_omarchyAllowLock; }
    bool omarchyAllowNotify() const { return m_omarchyAllowNotify; }
    bool omarchyAllowTheme() const { return m_omarchyAllowTheme; }
    bool omarchyAllowControls() const { return m_omarchyAllowControls; }
    bool omarchyAllowPower() const { return m_omarchyAllowPower; }
    bool requirePki() const { return m_requirePki; }
    bool requireTotpForReads() const { return m_requireTotpForReads; }
    int sessionTtlSec() const { return m_sessionTtlSec; }
    bool pinConfigured() const { return m_pinConfigured; }
    bool modcTokenConfigured() const { return m_modcTokenConfigured; }

    bool liveRadioOk() const { return m_liveRadioOk; }
    bool liveModcOk() const { return m_liveModcOk; }
    QString liveRadioText() const { return m_liveRadioText; }
    QString liveModcText() const { return m_liveModcText; }

    QVariantList profiles() const { return m_profiles; }
    QStringList allCapabilities() const { return m_allCapabilities; }
    QStringList omarchyCapabilities() const { return m_omarchyCapabilities; }
    QStringList modcCapabilities() const { return m_modcCapabilities; }
    QVariantList devices() const { return m_devices; }
    QVariantList tasks() const { return m_tasks; }
    QVariantList desktopApps() const { return m_desktopApps; }
    QVariantList auditEntries() const { return m_auditEntries; }

    bool pairingActive() const { return m_pairProcess != nullptr; }
    QString pairingStage() const { return m_pairingStage; }
    QString pairingCode() const { return m_pairingCode; }
    QString pairingMessage() const { return m_pairingMessage; }
    QVariantMap pairingCandidate() const { return m_pairingCandidate; }
    QString pairedTotpSecret() const { return m_pairedTotpSecret; }
    QString pairedOtpauthUri() const { return m_pairedOtpauthUri; }
    QString pairedQr() const { return m_pairedQr; }

    Q_INVOKABLE void refreshAll();
    Q_INVOKABLE void probeConnectivity();
    Q_INVOKABLE void loadDesktopApps();
    Q_INVOKABLE void setHostMode(const QString &mode);
    Q_INVOKABLE void togglePause();
    Q_INVOKABLE void controlDaemon(const QString &action);
    Q_INVOKABLE void saveProfile(const QString &id,
                                 const QString &label,
                                 const QString &description,
                                 const QStringList &capabilities,
                                 const QStringList &modcApps,
                                 const QStringList &modcVms,
                                 const QStringList &allowedTasks);
    Q_INVOKABLE void deleteProfile(const QString &id);
    Q_INVOKABLE void assignDeviceProfile(const QString &nodeIdHex, const QString &profileId);
    Q_INVOKABLE void setDeviceAuthMode(const QString &nodeIdHex, const QString &authMode);
    Q_INVOKABLE void revokeDevice(const QString &nodeIdHex);
    Q_INVOKABLE void addCommandTask(const QString &name,
                                    const QString &description,
                                    const QString &tier,
                                    const QString &argvLine,
                                    int timeoutMs);
    Q_INVOKABLE void addDesktopAppTask(const QString &aliasName,
                                       const QString &desktopId,
                                       const QString &description,
                                       const QString &tier);
    Q_INVOKABLE void removeTask(const QString &name);
    Q_INVOKABLE void saveSettings(const QString &radioUrl,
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
                                  const QString &newDeviceToken);
    Q_INVOKABLE void startPairing(const QString &profileId, bool requirePki, const QString &authMode = QStringLiteral("pki-trusted"));
    Q_INVOKABLE void approvePairing(const QString &label);
    Q_INVOKABLE void rejectPairing();
    Q_INVOKABLE void cancelPairing();
    Q_INVOKABLE void clearError();

    static QStringList splitArgv(const QString &commandLine);

signals:
    void stateChanged();
    void liveChanged();
    void desktopAppsChanged();
    void pairingChanged();
    void initialTabChanged();

private:
    QString resolveCliBinary() const;
    void runCli(const QStringList &args,
                std::function<void(bool ok, const QByteArray &stdoutData, const QString &stderrText)> onDone);
    void handlePairOutputLine(const QByteArray &line);

    QString m_cliBinary;
    QString m_configOverride;
    int m_pendingOps = 0;
    QString m_errorMessage;
    QString m_statusBanner;
    int m_initialTab = 0;
    bool m_openPairOnStart = false;

    bool m_configExists = false;
    QString m_configPath;
    QString m_hostname = QStringLiteral("omarchy");
    bool m_daemonActive = false;
    QString m_hostMode = QStringLiteral("normal");
    QString m_radioUrl = QStringLiteral("http://192.168.1.154");
    QString m_modcUrl = QStringLiteral("http://127.0.0.1:2021");
    int m_pollIntervalMs = 1500;
    bool m_modcEnabled = true;
    bool m_omarchyEnabled = true;
    bool m_omarchyAllowLock = true;
    bool m_omarchyAllowNotify = true;
    bool m_omarchyAllowTheme = true;
    bool m_omarchyAllowControls = true;
    bool m_omarchyAllowPower = false;
    bool m_requirePki = false;
    bool m_requireTotpForReads = true;
    int m_sessionTtlSec = 1800;
    bool m_pinConfigured = false;
    bool m_modcTokenConfigured = false;

    bool m_liveRadioOk = false;
    bool m_liveModcOk = false;
    QString m_liveRadioText;
    QString m_liveModcText;

    QVariantList m_profiles;
    QStringList m_allCapabilities;
    QStringList m_omarchyCapabilities;
    QStringList m_modcCapabilities;
    QVariantList m_devices;
    QVariantList m_tasks;
    QVariantList m_desktopApps;
    QVariantList m_auditEntries;

    QProcess *m_pairProcess = nullptr;
    QByteArray m_pairBuffer;
    QString m_pairingStage = QStringLiteral("idle");
    QString m_pairingCode;
    QString m_pairingMessage;
    QVariantMap m_pairingCandidate;
    QString m_pairedTotpSecret;
    QString m_pairedOtpauthUri;
    QString m_pairedQr;
};
