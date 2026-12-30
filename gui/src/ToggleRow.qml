import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// High-contrast Apple System Settings toggle row using SlimSwitch (38x22) and crisp hairlines.
Item {
    id: rowItem

    property string title: ""
    property string subtitle: ""
    property string badgeText: ""
    property string badgeTone: "warn"
    property bool checked: false
    property bool showDivider: false
    property bool interactive: true

    signal toggled(bool checked)

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))

    implicitHeight: Math.max(48, innerRow.implicitHeight + 18)

    Rectangle {
        visible: rowItem.showDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Qt.rgba(rowItem.brightFg.r, rowItem.brightFg.g, rowItem.brightFg.b, theme.light ? 0.10 : 0.10)
    }

    RowLayout {
        id: innerRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 16

        Item {
            Layout.fillWidth: true
            implicitHeight: textCol.implicitHeight

            ColumnLayout {
                id: textCol
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 3

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Label {
                        textFormat: Text.PlainText
                        text: rowItem.title
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        color: rowItem.brightFg
                        elide: Text.ElideRight
                    }

                    StatusPill {
                        visible: rowItem.badgeText.length > 0
                        text: rowItem.badgeText
                        tone: rowItem.badgeTone
                    }

                    Item { Layout.fillWidth: true }
                }

                Label {
                    Layout.fillWidth: true
                    visible: rowItem.subtitle.length > 0
                    textFormat: Text.PlainText
                    text: rowItem.subtitle
                    font.pixelSize: 12
                    color: Qt.rgba(rowItem.brightFg.r, rowItem.brightFg.g, rowItem.brightFg.b, theme.light ? 0.72 : 0.74)
                    wrapMode: Text.Wrap
                }
            }

            MouseArea {
                anchors.fill: parent
                enabled: rowItem.interactive
                cursorShape: Qt.PointingHandCursor
                onClicked: rowItem.toggled(!rowItem.checked)
            }
        }

        SlimSwitch {
            Layout.alignment: Qt.AlignVCenter
            checked: rowItem.checked
            interactive: rowItem.interactive
            onToggled: function(next) { rowItem.toggled(next) }
        }
    }
}
