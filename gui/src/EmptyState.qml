import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Centered high-contrast empty state with tinted circular glyph medallion and optional CTA.
Item {
    id: empty

    property string glyph: "󰐻"
    property string title: ""
    property string subtitle: ""
    property string actionText: ""

    signal actionClicked()

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))

    implicitWidth: 380
    implicitHeight: col.implicitHeight + 40

    ColumnLayout {
        id: col
        anchors.centerIn: parent
        width: Math.max(220, Math.min(empty.width - 32, 380))
        spacing: 10

        Rectangle {
            Layout.alignment: Qt.AlignHCenter
            implicitWidth: 54
            implicitHeight: 54
            radius: 27
            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.18)
            border.width: 1
            border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.34)

            Label {
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: empty.glyph
                font.pixelSize: 22
                color: theme.accent
            }
        }

        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            textFormat: Text.PlainText
            text: empty.title
            font.pixelSize: 16
            font.weight: Font.DemiBold
            color: empty.brightFg
        }

        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: empty.subtitle
            font.pixelSize: 13
            color: Qt.rgba(empty.brightFg.r, empty.brightFg.g, empty.brightFg.b, theme.light ? 0.74 : 0.78)
        }

        ActionButton {
            visible: empty.actionText.length > 0
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: 6
            text: empty.actionText
            variant: "primary"
            onClicked: empty.actionClicked()
        }
    }
}
