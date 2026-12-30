import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// Sleek Apple / Material 3 button using tonal surface elevation from Omarchy's live palette.
// Variants: "primary", "secondary", "ghost", "danger", "subtle".
Button {
    id: control

    property string variant: "secondary"
    property bool compact: false
    property string leadingGlyph: ""

    readonly property color fg: theme.foreground
    readonly property color dangerCol: theme.colors.red || "#ef4444"
    readonly property color baseBg: {
        if (variant === "primary") return theme.accent
        if (variant === "danger") return Qt.rgba(dangerCol.r, dangerCol.g, dangerCol.b, theme.light ? 0.12 : 0.16)
        if (variant === "ghost") return "transparent"
        if (variant === "subtle") return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.12 : 0.15)
        return Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.065 : 0.085)
    }
    readonly property color hoverBg: {
        if (variant === "primary") return Qt.tint(theme.accent, Qt.rgba(theme.accentForeground.r, theme.accentForeground.g, theme.accentForeground.b, 0.10))
        if (variant === "danger") return Qt.rgba(dangerCol.r, dangerCol.g, dangerCol.b, theme.light ? 0.20 : 0.26)
        if (variant === "ghost") return Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.06 : 0.08)
        if (variant === "subtle") return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.20 : 0.24)
        return Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.115 : 0.145)
    }
    readonly property color borderCol: {
        if (variant === "primary") return "transparent"
        if (variant === "danger") return Qt.rgba(dangerCol.r, dangerCol.g, dangerCol.b, theme.light ? 0.28 : 0.34)
        if (variant === "ghost") return control.hovered ? Qt.rgba(fg.r, fg.g, fg.b, 0.12) : "transparent"
        if (variant === "subtle") return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.28 : 0.32)
        return Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.13 : 0.12)
    }
    readonly property color labelCol: {
        if (variant === "primary") return theme.accentForeground
        if (variant === "danger") return dangerCol
        if (variant === "subtle") return theme.accent
        return theme.foreground
    }

    highlighted: variant === "primary"
    focusPolicy: Qt.NoFocus
    hoverEnabled: true
    topInset: 0
    bottomInset: 0
    leftInset: 0
    rightInset: 0
    leftPadding: compact ? 12 : 16
    rightPadding: compact ? 12 : 16
    topPadding: compact ? 6 : 9
    bottomPadding: compact ? 6 : 9
    implicitHeight: compact ? 30 : 36
    font.pixelSize: compact ? 12 : 13
    font.weight: variant === "primary" ? Font.DemiBold : Font.Medium
    opacity: enabled ? (down ? 0.86 : 1.0) : 0.45

    Material.roundedScale: theme.radius

    background: Rectangle {
        radius: control.compact ? Math.min(4, theme.radius) : theme.radius
        color: control.hovered ? control.hoverBg : control.baseBg
        border.color: control.borderCol
        border.width: control.borderCol.a > 0 ? 1 : 0
        Behavior on color { ColorAnimation { duration: 110 } }
    }

    contentItem: Label {
        text: control.leadingGlyph.length > 0 ? (control.leadingGlyph + "  " + control.text) : control.text
        textFormat: Text.PlainText
        font: control.font
        color: control.labelCol
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }
}
