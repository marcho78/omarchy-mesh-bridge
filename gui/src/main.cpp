// mesh-bridge — Native Omarchy Manager GUI for omarchy-mesh-bridge.

#include <QCommandLineParser>
#include <QGuiApplication>
#include <QIcon>
#include <QKeySequence>
#include <QQmlApplicationEngine>
#include <QQmlContext>
#include <QQuickStyle>
#include <QQuickWindow>
#include <QTimer>
#include <QUrl>

#include "backend.h"
#include "theme.h"
#include "translator.h"

int main(int argc, char *argv[]) {
    QGuiApplication app(argc, argv);
    app.setApplicationName("mesh-bridge");
    app.setApplicationVersion("0.1.0");
    app.setDesktopFileName("mesh-bridge");
    app.setWindowIcon(QIcon::fromTheme("mesh-bridge", QIcon(":/mesh-bridge.svg")));

    QCommandLineParser parser;
    parser.setApplicationDescription("Manage Off-Grid LoRa profiles, devices, and allowed apps");
    parser.addHelpOption();
    parser.addVersionOption();
    QCommandLineOption pairOpt(QStringLiteral("pair"), QStringLiteral("Open directly to the radio pairing dialog"));
    QCommandLineOption tabOpt(QStringLiteral("tab"), QStringLiteral("Initial tab index (0-4)"), QStringLiteral("index"));
    QCommandLineOption configOpt(QStringLiteral("bridge-config"), QStringLiteral("Custom bridge config.json path"), QStringLiteral("path"));
    parser.addOption(pairOpt);
    parser.addOption(tabOpt);
    parser.addOption(configOpt);
    parser.process(app);

    QQuickStyle::setStyle("Material");

    Translator translator;
    app.installTranslator(&translator);

    Theme theme;
    Backend backend(QString(), parser.value(configOpt), true);
    if (parser.isSet(pairOpt)) {
        backend.setInitialTab(3);
        backend.setOpenPairOnStart(true);
    } else if (parser.isSet(tabOpt)) {
        backend.setInitialTab(qBound(0, parser.value(tabOpt).toInt(), 4));
    }

    QQmlApplicationEngine engine;
    QObject::connect(&translator, &Translator::changed, &engine, &QQmlEngine::retranslate);
    engine.rootContext()->setContextProperty("translator", &translator);
    engine.rootContext()->setContextProperty("theme", &theme);
    engine.rootContext()->setContextProperty("backend", &backend);
    engine.load(QUrl("qrc:/Main.qml"));
    if (engine.rootObjects().isEmpty())
        return 1;

    if (const QString shot = qEnvironmentVariable("OMARCHY_LOOK_SCREENSHOT"); !shot.isEmpty()) {
        const QStringList size = qEnvironmentVariable("OMARCHY_LOOK_SIZE").split('x');
        if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst()); window && size.size() == 2)
            window->resize(size[0].toInt(), size[1].toInt());
        const QStringList keys = qEnvironmentVariable("OMARCHY_LOOK_KEYS").split(' ', Qt::SkipEmptyParts);
        for (int i = 0; i < keys.size(); ++i) {
            QTimer::singleShot(800 + i * 300, &app, [&engine, key = QKeySequence(keys[i])] {
                for (QObject *shortcut : engine.rootObjects().constFirst()->findChildren<QObject *>()) {
                    if (qstrcmp(shortcut->metaObject()->className(), "QQuickShortcut") == 0
                        && shortcut->property("enabled").toBool()
                        && QKeySequence(shortcut->property("sequence").toString()) == key) {
                        QMetaObject::invokeMethod(shortcut, "activated");
                        break;
                    }
                }
            });
        }
        const int delay = qEnvironmentVariableIsSet("OMARCHY_LOOK_DELAY_MS") ? qEnvironmentVariableIntValue("OMARCHY_LOOK_DELAY_MS") : 1500;
        QTimer::singleShot(800 + keys.size() * 300 + delay, &app, [&engine, shot] {
            if (auto *window = qobject_cast<QQuickWindow *>(engine.rootObjects().constFirst()))
                window->grabWindow().save(shot);
            QCoreApplication::quit();
        });
    }

    return app.exec();
}
