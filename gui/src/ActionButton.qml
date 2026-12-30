import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material

// High-contrast desktop action button with unified 34px standard / 30px compact heights.
// Variants: "primary", "secondary", "ghost", "danger", "subtle".
Button {
    id: control

    property string variant: "secondary"
    property bool compact: false
    property string leadingGlyph: ""

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))
    readonly property color dangerBase: theme.colors.red || "#ef4444"
    readonly property color dangerCol: theme.light ? Qt.darker(dangerBase, 1.15) : Qt.tint(dangerBase, Qt.rgba(1, 1, 1, 0.16))
    readonly property color accentLabel: theme.light ? Qt.darker(theme.accent, 1.12) : Qt.tint(theme.accent, Qt.rgba(1, 1, 1, 0.12))

    readonly property color baseBg: {
        if (variant === "primary") return theme.accent
        if (variant === "danger") return Qt.rgba(dangerBase.r, dangerBase.g, dangerBase.b, theme.light ? 0.11 : 0.16)
        if (variant === "ghost") return "transparent"
        if (variant === "subtle") return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.12 : 0.17)
        return Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.065 : 0.10)
    }
    readonly property color hoverBg: {
        if (variant === "primary") return Qt.tint(theme.accent, Qt.rgba(theme.accentForeground.r, theme.accentForeground.g, theme.accentForeground.b, 0.10))
        if (variant === "danger") return Qt.rgba(dangerBase.r, dangerBase.g, dangerBase.b, theme.light ? 0.20 : 0.26)
        if (variant === "ghost") return Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.08 : 0.12)
        if (variant === "subtle") return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.20 : 0.26)
        return Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.12 : 0.16)
    }
    readonly property color borderCol: {
        if (variant === "primary") return "transparent"
        if (variant === "danger") return Qt.rgba(dangerBase.r, dangerBase.g, dangerBase.b, theme.light ? 0.30 : 0.38)
        if (variant === "ghost") return "transparent"
        if (variant === "subtle") return Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.30 : 0.36)
        return Qt.rgba(brightFg.r, brightFg.g, brightFg.b, theme.light ? 0.18 : 0.20)
    }
    readonly property color labelCol: {
        if (variant === "primary") return theme.accentForeground
        if (variant === "danger") return dangerCol
        if (variant === "subtle") return accentLabel
        return brightFg
    }

    highlighted: variant === "primary"
    focusPolicy: Qt.NoFocus
    hoverEnabled: true
    topInset: 0
    bottomInset: 0
    leftInset: 0
    rightInset: 0
    leftPadding: compact ? 11 : 14
    rightPadding: compact ? 11 : 14
    topPadding: 0
    bottomPadding: 0
    implicitHeight: compact ? 30 : 34
    font.pixelSize: compact ? 12 : 13
    font.weight: variant === "primary" ? Font.DemiBold : Font.Medium
    opacity: enabled ? (down ? 0.85 : 1.0) : 0.45

    Material.roundedScale: theme.radius

    background: Rectangle {
        radius: Math.min(4, theme.radius)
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
