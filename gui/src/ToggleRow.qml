import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

// Apple System Settings style toggle row with crisp title, optional subtitle, badge, and Switch.
Item {
    id: rowItem

    property string title: ""
    property string subtitle: ""
    property string badgeText: ""
    property string badgeTone: "warn"
    property bool checked: false
    property bool showDivider: false

    signal toggled(bool checked)

    readonly property color fg: theme.foreground

    implicitHeight: innerRow.implicitHeight + 16

    Rectangle {
        visible: rowItem.showDivider
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: 1
        color: Qt.rgba(rowItem.fg.r, rowItem.fg.g, rowItem.fg.b, theme.light ? 0.08 : 0.075)
    }

    RowLayout {
        id: innerRow
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 12

        Item {
            Layout.fillWidth: true
            implicitHeight: textCol.implicitHeight

            ColumnLayout {
                id: textCol
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    Label {
                        textFormat: Text.PlainText
                        text: rowItem.title
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        color: theme.foreground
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
                    font.pixelSize: 11
                    color: Qt.rgba(rowItem.fg.r, rowItem.fg.g, rowItem.fg.b, 0.58)
                    wrapMode: Text.Wrap
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: rowItem.toggled(!rowItem.checked)
            }
        }

        Switch {
            id: sw
            checked: rowItem.checked
            focusPolicy: Qt.NoFocus
            Material.accent: theme.accent
            onToggled: {
                const next = sw.checked
                sw.checked = Qt.binding(function() { return rowItem.checked })
                rowItem.toggled(next)
            }
        }
    }
}
