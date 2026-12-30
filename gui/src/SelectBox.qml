import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// High-contrast 34px desktop dropdown selector aligned cleanly with ActionButton and InputField.
ComboBox {
    id: control

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))
    readonly property color cardBase: theme.light
        ? "#ffffff"
        : (theme.colors.lighter_background || Qt.tint(theme.background, Qt.rgba(1, 1, 1, 0.075)))

    implicitHeight: 34
    topInset: 0
    bottomInset: 0
    leftInset: 0
    rightInset: 0
    leftPadding: 11
    rightPadding: 28
    font.pixelSize: 13
    font.weight: Font.Medium
    focusPolicy: Qt.NoFocus
    hoverEnabled: true
    Material.roundedScale: theme.radius

    background: Rectangle {
        radius: Math.min(4, theme.radius)
        color: control.hovered || control.popup.visible
            ? (theme.light ? Qt.tint("#ffffff", Qt.rgba(0, 0, 0, 0.04)) : Qt.tint(control.cardBase, Qt.rgba(1, 1, 1, 0.08)))
            : (theme.light ? "#ffffff" : Qt.tint(control.cardBase, Qt.rgba(1, 1, 1, 0.03)))
        border.width: 1
        border.color: control.popup.visible
            ? theme.accent
            : Qt.rgba(control.brightFg.r, control.brightFg.g, control.brightFg.b, theme.light ? 0.20 : 0.22)
        Behavior on color { ColorAnimation { duration: 110 } }
        Behavior on border.color { ColorAnimation { duration: 110 } }
    }

    contentItem: Label {
        leftPadding: 0
        rightPadding: 0
        text: control.displayText
        textFormat: Text.PlainText
        font: control.font
        color: control.brightFg
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    indicator: Label {
        anchors.right: parent.right
        anchors.rightMargin: 10
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: "󰅀"
        font.pixelSize: 13
        color: Qt.rgba(control.brightFg.r, control.brightFg.g, control.brightFg.b, 0.78)
    }

    delegate: ItemDelegate {
        id: optDelegate
        required property int index
        required property var modelData
        width: ListView.view ? ListView.view.width : control.width
        implicitHeight: 34
        highlighted: control.highlightedIndex === index

        background: Rectangle {
            radius: Math.min(4, theme.radius)
            color: optDelegate.highlighted
                ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.16 : 0.22)
                : (optDelegate.hovered ? Qt.rgba(control.brightFg.r, control.brightFg.g, control.brightFg.b, 0.09) : "transparent")
        }

        contentItem: Label {
            textFormat: Text.PlainText
            text: control.textRole.length > 0 ? optDelegate.modelData[control.textRole] : String(optDelegate.modelData)
            font.pixelSize: 13
            font.weight: control.currentIndex === optDelegate.index ? Font.DemiBold : Font.Normal
            color: control.currentIndex === optDelegate.index ? theme.accent : control.brightFg
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
        }
    }

    popup: Popup {
        y: control.height + 4
        width: control.width
        implicitHeight: Math.min(contentItem.implicitHeight + 8, 260)
        padding: 4

        background: Rectangle {
            radius: theme.radius
            color: theme.light ? "#ffffff" : Qt.tint(control.cardBase, Qt.rgba(1, 1, 1, 0.04))
            border.width: 1
            border.color: Qt.rgba(control.brightFg.r, control.brightFg.g, control.brightFg.b, theme.light ? 0.20 : 0.24)
        }

        contentItem: ListView {
            clip: true
            implicitHeight: contentHeight
            model: control.popup.visible ? control.delegateModel : null
            currentIndex: control.highlightedIndex
            spacing: 2
        }
    }
}
