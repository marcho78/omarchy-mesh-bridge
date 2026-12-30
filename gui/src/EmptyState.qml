import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Centered Apple / Material 3 empty state with tinted circular glyph medallion and optional CTA.
Item {
    id: empty

    property string glyph: "󰐻"
    property string title: ""
    property string subtitle: ""
    property string actionText: ""

    signal actionClicked()

    readonly property color fg: theme.foreground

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
            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.12 : 0.15)
            border.width: 1
            border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.26)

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
            color: theme.foreground
        }

        Label {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: empty.subtitle
            font.pixelSize: 12
            color: Qt.rgba(empty.fg.r, empty.fg.g, empty.fg.b, 0.62)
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
