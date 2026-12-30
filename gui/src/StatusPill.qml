import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// High-contrast borderless soft-tinted badge pill with optional circular indicator dot.
// Tones: "ok", "warn", "danger", "accent", "neutral".
Rectangle {
    id: pill

    property string text: ""
    property string tone: "neutral"
    property bool showDot: false
    property bool monospace: false

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))
    readonly property color rawTone: {
        if (tone === "ok") return theme.colors.green || "#22c55e"
        if (tone === "warn") return theme.colors.yellow || "#f59e0b"
        if (tone === "danger") return theme.colors.red || "#ef4444"
        if (tone === "accent") return theme.accent
        return brightFg
    }
    readonly property color toneText: theme.light
        ? Qt.darker(rawTone, 1.15)
        : Qt.tint(rawTone, Qt.rgba(1, 1, 1, 0.14))

    radius: Math.min(4, theme.radius)
    color: tone === "neutral"
        ? Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.08 : 0.11)
        : Qt.rgba(rawTone.r, rawTone.g, rawTone.b, theme.light ? 0.14 : 0.18)
    border.width: 0

    implicitWidth: row.implicitWidth + 14
    implicitHeight: 22

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 5

        Rectangle {
            visible: pill.showDot
            implicitWidth: 6
            implicitHeight: 6
            radius: 3
            color: pill.rawTone
        }

        Label {
            id: pillLabel
            textFormat: Text.PlainText
            text: pill.text
            font.pixelSize: 11
            font.weight: Font.DemiBold
            color: pill.tone === "neutral"
                ? Qt.rgba(pill.brightFg.r, pill.brightFg.g, pill.brightFg.b, theme.light ? 0.84 : 0.88)
                : pill.toneText

            Binding {
                target: pillLabel
                property: "font.family"
                value: "monospace"
                when: pill.monospace
            }
        }
    }
}
