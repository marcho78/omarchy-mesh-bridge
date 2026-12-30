import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Compact semantic status badge with an optional circular live status dot.
// Tones: "ok", "warn", "danger", "accent", "neutral".
Rectangle {
    id: pill

    property string text: ""
    property string tone: "neutral"
    property bool showDot: false
    property bool monospace: false

    readonly property color fg: theme.foreground
    readonly property color toneColor: {
        if (tone === "ok") return theme.colors.green || "#22c55e"
        if (tone === "warn") return theme.colors.yellow || "#f59e0b"
        if (tone === "danger") return theme.colors.red || "#ef4444"
        if (tone === "accent") return theme.accent
        return fg
    }

    radius: Math.min(4, theme.radius)
    color: tone === "neutral"
        ? Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.065 : 0.085)
        : Qt.rgba(toneColor.r, toneColor.g, toneColor.b, theme.light ? 0.13 : 0.16)
    border.width: 1
    border.color: tone === "neutral"
        ? Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.10 : 0.10)
        : Qt.rgba(toneColor.r, toneColor.g, toneColor.b, theme.light ? 0.28 : 0.30)

    implicitWidth: row.implicitWidth + 12
    implicitHeight: 22

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 6

        Rectangle {
            visible: pill.showDot
            implicitWidth: 7
            implicitHeight: 7
            radius: 3.5
            color: pill.toneColor
        }

        Label {
            textFormat: Text.PlainText
            text: pill.text
            font.pixelSize: 11
            font.weight: Font.DemiBold
            font.family: pill.monospace ? "monospace" : ""
            color: pill.tone === "neutral"
                ? Qt.rgba(pill.fg.r, pill.fg.g, pill.fg.b, 0.78)
                : pill.toneColor
        }
    }
}
