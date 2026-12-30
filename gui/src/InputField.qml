import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// High-contrast modern desktop text field with crisp top label, clear surface contrast,
// clean focus ring, optional leading glyph, and optional clear button.
ColumnLayout {
    id: field

    property string label: ""
    property alias text: input.text
    property alias placeholderText: input.placeholderText
    property alias echoMode: input.echoMode
    property alias readOnly: input.readOnly
    property string leadingGlyph: ""
    property bool clearable: false
    property bool monospace: false

    signal textEdited(string text)
    signal accepted()

    readonly property color fg: theme.foreground
    readonly property color brightFg: theme.light
        ? Qt.darker(fg, 1.15)
        : Qt.tint(theme.colors.bright_foreground || fg, Qt.rgba(1, 1, 1, 0.35))
    readonly property color cardBase: theme.light
        ? "#ffffff"
        : (theme.colors.lighter_background || Qt.tint(theme.background, Qt.rgba(1, 1, 1, 0.075)))
    readonly property bool focused: input.activeFocus

    function forceInputFocus() {
        input.forceActiveFocus()
    }

    function resetCursor() {
        if (!input.activeFocus) input.cursorPosition = 0
    }

    spacing: 6

    Label {
        Layout.fillWidth: true
        visible: field.label.length > 0
        textFormat: Text.PlainText
        text: field.label
        font.pixelSize: 12
        font.weight: Font.Medium
        color: Qt.rgba(field.brightFg.r, field.brightFg.g, field.brightFg.b, theme.light ? 0.78 : 0.84)
        elide: Text.ElideRight
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: 36
        radius: Math.min(4, theme.radius)
        color: field.focused
            ? (theme.light ? "#ffffff" : Qt.tint(field.cardBase, Qt.rgba(0, 0, 0, 0.16)))
            : (theme.light ? Qt.tint("#ffffff", Qt.rgba(0, 0, 0, 0.03)) : Qt.tint(field.cardBase, Qt.rgba(0, 0, 0, 0.28)))
        border.width: 1
        border.color: field.focused
            ? theme.accent
            : Qt.rgba(field.brightFg.r, field.brightFg.g, field.brightFg.b, theme.light ? 0.20 : 0.22)

        Behavior on border.color { ColorAnimation { duration: 120 } }
        Behavior on color { ColorAnimation { duration: 120 } }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: field.clearable && input.text.length > 0 ? 6 : 12
            spacing: 8

            Label {
                visible: field.leadingGlyph.length > 0
                textFormat: Text.PlainText
                text: field.leadingGlyph
                font.pixelSize: 13
                color: field.focused
                    ? theme.accent
                    : Qt.rgba(field.brightFg.r, field.brightFg.g, field.brightFg.b, 0.68)
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                Label {
                    id: placeholderLabel
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: input.text.length === 0 && input.placeholderText.length > 0
                    textFormat: Text.PlainText
                    text: input.placeholderText
                    font.pixelSize: 13
                    color: Qt.rgba(field.brightFg.r, field.brightFg.g, field.brightFg.b, theme.light ? 0.52 : 0.56)
                    elide: Text.ElideRight

                    Binding {
                        target: placeholderLabel
                        property: "font.family"
                        value: "monospace"
                        when: field.monospace
                    }
                }

                TextInput {
                    id: input
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    color: field.brightFg
                    selectionColor: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.34)
                    selectedTextColor: field.brightFg
                    font.pixelSize: 13
                    font.family: placeholderLabel.font.family
                    selectByMouse: true
                    clip: true

                    property string placeholderText: ""

                    onTextEdited: field.textEdited(input.text)
                    onAccepted: field.accepted()
                    onTextChanged: if (!activeFocus) cursorPosition = 0
                    onWidthChanged: if (!activeFocus) cursorPosition = 0
                }
            }

            Rectangle {
                visible: field.clearable && input.text.length > 0
                implicitWidth: 22
                implicitHeight: 22
                radius: 11
                color: clearHover.hovered ? Qt.rgba(field.brightFg.r, field.brightFg.g, field.brightFg.b, 0.14) : "transparent"

                HoverHandler { id: clearHover }

                Label {
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: "×"
                    font.pixelSize: 13
                    color: Qt.rgba(field.brightFg.r, field.brightFg.g, field.brightFg.b, 0.78)
                }

                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        input.text = ""
                        field.textEdited("")
                    }
                }
            }
        }
    }
}
