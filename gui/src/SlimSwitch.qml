import QtQuick

// Sleek Apple / Linear 36x20 high-contrast pill toggle switch.
Item {
    id: toggle

    property bool checked: false
    property bool interactive: true

    signal toggled(bool checked)

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))

    implicitWidth: 38
    implicitHeight: 22
    opacity: interactive ? 1.0 : 0.78

    Rectangle {
        anchors.fill: parent
        radius: 11
        color: toggle.checked
            ? theme.accent
            : Qt.rgba(toggle.brightFg.r, toggle.brightFg.g, toggle.brightFg.b, theme.light ? 0.22 : 0.22)
        border.width: toggle.checked ? 0 : 1
        border.color: Qt.rgba(toggle.brightFg.r, toggle.brightFg.g, toggle.brightFg.b, theme.light ? 0.24 : 0.28)

        Behavior on color { ColorAnimation { duration: 140 } }

        Rectangle {
            id: thumb
            width: 16
            height: 16
            radius: 8
            anchors.verticalCenter: parent.verticalCenter
            x: toggle.checked ? (parent.width - width - 3) : 3
            color: toggle.checked ? theme.accentForeground : "#ffffff"

            Behavior on x { NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
        }
    }

    MouseArea {
        anchors.fill: parent
        enabled: toggle.interactive
        cursorShape: Qt.PointingHandCursor
        onClicked: toggle.toggled(!toggle.checked)
    }
}
