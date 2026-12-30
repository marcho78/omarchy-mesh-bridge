import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Elevated inset surface container matching Apple System Settings & Material 3 tonal cards.
Rectangle {
    id: card

    property string title: ""
    property string subtitle: ""
    property int cardPadding: 18
    property int contentSpacing: 12
    default property alias content: bodyCol.data
    property alias headerActions: actionsSlot.data

    readonly property color fg: theme.foreground

    radius: theme.radius
    color: Qt.tint(theme.background, Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.028 : 0.042))
    border.width: 1
    border.color: Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.11 : 0.095)
    implicitHeight: outerCol.implicitHeight + cardPadding * 2

    ColumnLayout {
        id: outerCol
        anchors.fill: parent
        anchors.margins: card.cardPadding
        spacing: card.contentSpacing

        RowLayout {
            Layout.fillWidth: true
            visible: card.title.length > 0 || actionsSlot.children.length > 0
            spacing: 12

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3

                Label {
                    Layout.fillWidth: true
                    visible: card.title.length > 0
                    textFormat: Text.PlainText
                    text: card.title
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                    color: theme.foreground
                    elide: Text.ElideRight
                }

                Label {
                    Layout.fillWidth: true
                    visible: card.subtitle.length > 0
                    textFormat: Text.PlainText
                    text: card.subtitle
                    font.pixelSize: 12
                    color: Qt.rgba(card.fg.r, card.fg.g, card.fg.b, 0.62)
                    wrapMode: Text.Wrap
                }
            }

            RowLayout {
                id: actionsSlot
                spacing: 8
            }
        }

        ColumnLayout {
            id: bodyCol
            Layout.fillWidth: true
            spacing: card.contentSpacing
        }
    }
}
