import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Clear elevated surface container with crisp contrast on both dark and light themes.
Rectangle {
    id: card

    property string title: ""
    property string subtitle: ""
    property int cardPadding: 20
    property int contentSpacing: 14
    default property alias content: bodyCol.data
    property alias headerActions: actionsSlot.data

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))

    radius: theme.radius
    color: theme.light
        ? "#ffffff"
        : (theme.colors.lighter_background || Qt.tint(theme.background, Qt.rgba(1, 1, 1, 0.075)))
    border.width: 1
    border.color: Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.13 : 0.14)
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
                    color: card.brightFg
                    elide: Text.ElideRight
                }

                Label {
                    Layout.fillWidth: true
                    visible: card.subtitle.length > 0
                    textFormat: Text.PlainText
                    text: card.subtitle
                    font.pixelSize: 12
                    color: Qt.rgba(card.brightFg.r, card.brightFg.g, card.brightFg.b, theme.light ? 0.72 : 0.76)
                    wrapMode: Text.Wrap
                }
            }

            RowLayout {
                id: actionsSlot
                Layout.alignment: Qt.AlignVCenter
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
