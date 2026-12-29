import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 1060
    height: 720
    minimumWidth: 780
    minimumHeight: 540
    visible: true
    title: "Mesh Bridge"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    property int currentTab: backend.initialTab
    property int selectedProfileIndex: 0
    property string appFilter: ""

    // Profile editor working state (synced when a profile is selected)
    property string editProfileId: ""
    property string editProfileLabel: ""
    property string editProfileDesc: ""
    property var editCaps: []
    property string editModcApps: ""
    property string editModcVms: ""
    property var editAllowedTasks: []
    property bool editAllTasksWildcard: false

    readonly property bool typing: pairDialog.opened
        || newProfileDialog.opened
        || newCmdDialog.opened
        || (activeFocusItem !== null && (activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit))

    readonly property var navItems: [
        { title: qsTr("Overview"), hint: "1" },
        { title: qsTr("Profiles"), hint: "2" },
        { title: qsTr("Commands & Apps"), hint: "3" },
        { title: qsTr("Devices"), hint: "4" },
        { title: qsTr("Activity & Settings"), hint: "5" }
    ]

    function loadProfileIntoEditor(idx) {
        if (!backend.profiles || backend.profiles.length === 0) {
            editProfileId = ""
            editProfileLabel = ""
            editProfileDesc = ""
            editCaps = []
            editModcApps = ""
            editModcVms = ""
            editAllowedTasks = []
            editAllTasksWildcard = false
            return
        }
        var clamped = Math.max(0, Math.min(idx, backend.profiles.length - 1))
        selectedProfileIndex = clamped
        var p = backend.profiles[clamped]
        editProfileId = p.id || ""
        editProfileLabel = p.label || ""
        editProfileDesc = p.description || ""
        editCaps = (p.capabilities || []).slice()
        editModcApps = (p.allowedModcApps || []).join(", ")
        editModcVms = (p.allowedModcVms || []).join(", ")
        var tasks = (p.allowedTasks || []).slice()
        editAllTasksWildcard = tasks.indexOf("*") >= 0
        editAllowedTasks = tasks.filter(function(t) { return t !== "*" })
    }

    function toggleCapability(cap) {
        var next = editCaps.slice()
        var idx = next.indexOf(cap)
        if (idx >= 0) next.splice(idx, 1)
        else next.push(cap)
        editCaps = next
    }

    function toggleAllowedTask(name) {
        var next = editAllowedTasks.slice()
        var idx = next.indexOf(name)
        if (idx >= 0) next.splice(idx, 1)
        else next.push(name)
        editAllowedTasks = next
    }

    function splitCsv(text) {
        const out = []
        const parts = (text || "").split(",")
        for (let i = 0; i < parts.length; ++i) {
            const s = parts[i].trim()
            if (s.length > 0) out.push(s)
        }
        return out
    }

    function saveCurrentProfile() {
        if (editProfileId === "") return
        var tasksOut = editAllTasksWildcard ? ["*"] : editAllowedTasks
        backend.saveProfile(
            editProfileId,
            editProfileLabel,
            editProfileDesc,
            editCaps,
            splitCsv(editModcApps),
            splitCsv(editModcVms),
            tasksOut
        )
    }

    function filteredDesktopApps() {
        const list = backend.desktopApps || []
        const q = appFilter.trim().toLowerCase()
        if (q.length === 0) return list.slice(0, 80)
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const a = list[i]
            if ((a.name || "").toLowerCase().indexOf(q) >= 0
                || (a.desktopId || "").toLowerCase().indexOf(q) >= 0
                || (a.comment || "").toLowerCase().indexOf(q) >= 0) {
                out.push(a)
                if (out.length >= 80) break
            }
        }
        return out
    }

    function slugifyAppAlias(desktopId) {
        var s = (desktopId || "").toLowerCase()
        var parts = s.split(".")
        var base = parts[parts.length - 1]
        var cleaned = base.replace(/[^a-z0-9._-]/g, "-").replace(/^-+/, "")
        return cleaned.length > 0 ? cleaned.slice(0, 32) : "app"
    }

    function capabilityTitle(cap) {
        switch (cap) {
        case "omarchy:read": return qsTr("Session & Battery (read)")
        case "omarchy:lock": return qsTr("Lock Screen")
        case "omarchy:notify": return qsTr("Notify & Reminders")
        case "omarchy:theme": return qsTr("Change Omarchy Theme")
        case "omarchy:controls": return qsTr("Audio, Nightlight, DND & Power Profile")
        case "omarchy:power": return qsTr("Sleep, Reboot & Shutdown")
        case "tasks:list": return qsTr("List Tasks & Apps")
        case "tasks:run": return qsTr("Run Allowlisted Tasks & Apps")
        case "modc:read": return qsTr("MODC Telemetry (read)")
        case "modc:apps": return qsTr("MODC Apps (start/stop/restart)")
        case "modc:vms": return qsTr("MODC VMs (start/stop/restart)")
        case "modc:backups": return qsTr("MODC Backups (run)")
        case "modc:theme": return qsTr("MODC Theme Sync")
        case "modc:assistant": return qsTr("MODC Assistant (approve/reject)")
        default: return cap
        }
    }

    function syncSettingsFields() {
        radioUrlField.text = backend.radioUrl
        modcUrlField.text = backend.modcUrl
        pollField.text = String(backend.pollIntervalMs)
        omarchyEnabledCheck.checked = backend.omarchyEnabled
        omarchyAllowLockCheck.checked = backend.omarchyAllowLock
        omarchyAllowNotifyCheck.checked = backend.omarchyAllowNotify
        omarchyAllowThemeCheck.checked = backend.omarchyAllowTheme
        omarchyAllowControlsCheck.checked = backend.omarchyAllowControls
        omarchyAllowPowerCheck.checked = backend.omarchyAllowPower
        modcEnabledCheck.checked = backend.modcEnabled
        requirePkiCheck.checked = backend.requirePki
        requireTotpReadsCheck.checked = backend.requireTotpForReads
    }

    Component.onCompleted: {
        loadProfileIntoEditor(0)
        syncSettingsFields()
        if (backend.openPairOnStart) {
            currentTab = 3
            pairDialog.open()
        }
    }

    Connections {
        target: backend
        function onStateChanged() {
            if (editProfileId === "" && backend.profiles.length > 0) {
                loadProfileIntoEditor(0)
            } else if (backend.profiles.length > 0) {
                let found = -1
                for (let i = 0; i < backend.profiles.length; ++i) {
                    if (backend.profiles[i].id === editProfileId) { found = i; break }
                }
                loadProfileIntoEditor(found >= 0 ? found : 0)
            }
            if (!win.typing) syncSettingsFields()
        }
    }

    onCurrentTabChanged: {
        if (currentTab === 2 && backend.desktopApps.length === 0) {
            backend.loadDesktopApps()
        }
    }

    Shortcut { sequence: "1"; enabled: !win.typing; onActivated: win.currentTab = 0 }
    Shortcut { sequence: "2"; enabled: !win.typing; onActivated: win.currentTab = 1 }
    Shortcut { sequence: "3"; enabled: !win.typing; onActivated: win.currentTab = 2 }
    Shortcut { sequence: "4"; enabled: !win.typing; onActivated: win.currentTab = 3 }
    Shortcut { sequence: "5"; enabled: !win.typing; onActivated: win.currentTab = 4 }
    Shortcut { sequence: "R"; enabled: !win.typing; onActivated: backend.refreshAll() }
    Shortcut { sequence: "P"; enabled: !win.typing; onActivated: { win.currentTab = 3; pairDialog.open() } }
    Shortcut { sequence: "Space"; enabled: !win.typing; onActivated: backend.togglePause() }
    Shortcut { sequence: "?"; enabled: !win.typing; onActivated: helpPopup.opened ? helpPopup.close() : helpPopup.open() }
    Shortcut { sequence: "Q"; enabled: !win.typing; onActivated: Qt.quit() }

    Item {
        anchors.fill: parent
        LayoutMirroring.enabled: win.rightToLeft
        LayoutMirroring.childrenInherit: true

        RowLayout {
            anchors.fill: parent
            spacing: 0

            // Left navigation rail
            Rectangle {
                Layout.preferredWidth: 232
                Layout.fillHeight: true
                color: theme.colors.lighter_background || theme.background

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 14
                    spacing: 8

                    Label {
                        Layout.fillWidth: true
                        text: "Mesh Bridge"
                        font.pixelSize: 20
                        font.bold: true
                        elide: Text.ElideRight
                    }

                    // Live mode pill
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 34
                        radius: Math.min(4, theme.radius)
                        color: backend.hostMode === "paused"
                            ? (theme.colors.red || "#b91c1c")
                            : theme.colors.selection

                        Label {
                            objectName: "modeBadge"
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            textFormat: Text.PlainText
                            elide: Text.ElideRight
                            font.pixelSize: 12
                            font.bold: true
                            color: backend.hostMode === "paused" ? "white" : theme.foreground
                            text: backend.hostMode === "paused"
                                ? qsTr("Mode: Paused")
                                : qsTr("Mode: %1").arg(backend.hostMode)
                        }
                    }

                    Item { implicitHeight: 6 }

                    Repeater {
                        model: win.navItems
                        delegate: Rectangle {
                            required property int index
                            required property var modelData
                            Layout.fillWidth: true
                            implicitHeight: 40
                            radius: Math.min(4, theme.radius)
                            color: win.currentTab === index ? theme.colors.selection : "transparent"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 10
                                spacing: 8

                                Label {
                                    Layout.fillWidth: true
                                    text: modelData.title
                                    font.bold: win.currentTab === index
                                    elide: Text.ElideRight
                                }
                                Label {
                                    text: modelData.hint
                                    font.pixelSize: 11
                                    color: theme.colors.muted || theme.foreground
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: win.currentTab = index
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    Button {
                        id: pairNavBtn
                        objectName: "pairNavButton"
                        Layout.fillWidth: true
                        text: qsTr("Pair Radio")
                        highlighted: true
                        Material.roundedScale: theme.radius
                        focusPolicy: Qt.NoFocus
                        onClicked: { win.currentTab = 3; pairDialog.open() }
                        contentItem: Label {
                            text: pairNavBtn.text
                            font: pairNavBtn.font
                            color: theme.accentForeground
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }

                    Button {
                        Layout.fillWidth: true
                        text: backend.hostMode === "paused" ? qsTr("Resume Bridge") : qsTr("Pause Bridge")
                        Material.roundedScale: theme.radius
                        focusPolicy: Qt.NoFocus
                        onClicked: backend.togglePause()
                    }
                }
            }

            // Right content stack + error banner
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: backend.errorMessage.length > 0 ? 40 : 0
                    visible: backend.errorMessage.length > 0
                    color: theme.colors.red || "#991b1b"

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 16
                        anchors.rightMargin: 12
                        spacing: 8

                        Label {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: backend.errorMessage
                            color: "white"
                            elide: Text.ElideRight
                        }
                        ToolButton {
                            text: "×"
                            focusPolicy: Qt.NoFocus
                            onClicked: backend.clearError()
                        }
                    }
                }

                StackLayout {
                    id: pages
                    objectName: "pages"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    currentIndex: win.currentTab

                    // PAGE 0: OVERVIEW
                    Item {
                        ScrollView {
                            anchors.fill: parent
                            anchors.margins: 24
                            contentWidth: availableWidth

                            ColumnLayout {
                                width: parent.width
                                spacing: 18

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 12

                                    Label {
                                        Layout.fillWidth: true
                                        text: qsTr("Bridge Overview")
                                        font.pixelSize: 24
                                        font.bold: true
                                    }
                                    Button {
                                        text: qsTr("Test Connections")
                                        Material.roundedScale: theme.radius
                                        focusPolicy: Qt.NoFocus
                                        onClicked: backend.probeConnectivity()
                                    }
                                    Button {
                                        text: qsTr("Refresh")
                                        Material.roundedScale: theme.radius
                                        focusPolicy: Qt.NoFocus
                                        onClicked: backend.refreshAll()
                                    }
                                }

                                // Host Mode Selector Card
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: modeCol.implicitHeight + 28
                                    radius: theme.radius
                                    color: theme.colors.lighter_background || theme.background
                                    border.color: theme.colors.selection

                                    ColumnLayout {
                                        id: modeCol
                                        anchors.fill: parent
                                        anchors.margins: 14
                                        spacing: 10

                                        Label {
                                            text: qsTr("Active Host Mode")
                                            font.bold: true
                                            font.pixelSize: 15
                                        }
                                        Label {
                                            Layout.fillWidth: true
                                            wrapMode: Text.Wrap
                                            font.pixelSize: 12
                                            color: theme.colors.muted || theme.foreground
                                            text: qsTr("Normal applies each radio's assigned profile. Selecting a profile below caps all radios to that profile's permissions. Paused blocks all incoming LoRa actions.")
                                        }
                                        Flow {
                                            Layout.fillWidth: true
                                            spacing: 8

                                            Button {
                                                id: normalModeBtn
                                                text: qsTr("Normal")
                                                highlighted: backend.hostMode === "normal"
                                                Material.roundedScale: theme.radius
                                                focusPolicy: Qt.NoFocus
                                                onClicked: backend.setHostMode("normal")
                                                contentItem: Label {
                                                    text: normalModeBtn.text
                                                    font: normalModeBtn.font
                                                    color: normalModeBtn.highlighted ? theme.accentForeground : theme.foreground
                                                    horizontalAlignment: Text.AlignHCenter
                                                    verticalAlignment: Text.AlignVCenter
                                                }
                                            }
                                            Button {
                                                id: pausedModeBtn
                                                text: qsTr("Paused")
                                                highlighted: backend.hostMode === "paused"
                                                Material.roundedScale: theme.radius
                                                focusPolicy: Qt.NoFocus
                                                onClicked: backend.setHostMode("paused")
                                                contentItem: Label {
                                                    text: pausedModeBtn.text
                                                    font: pausedModeBtn.font
                                                    color: pausedModeBtn.highlighted ? theme.accentForeground : theme.foreground
                                                    horizontalAlignment: Text.AlignHCenter
                                                    verticalAlignment: Text.AlignVCenter
                                                }
                                            }
                                            Repeater {
                                                model: backend.profiles
                                                delegate: Button {
                                                    id: ceilingBtn
                                                    required property var modelData
                                                    readonly property string modeVal: "profile:" + modelData.id
                                                    text: qsTr("Cap: %1").arg(modelData.label)
                                                    highlighted: backend.hostMode === modeVal
                                                    Material.roundedScale: theme.radius
                                                    focusPolicy: Qt.NoFocus
                                                    onClicked: backend.setHostMode(modeVal)
                                                    contentItem: Label {
                                                        text: ceilingBtn.text
                                                        font: ceilingBtn.font
                                                        textFormat: Text.PlainText
                                                        color: ceilingBtn.highlighted ? theme.accentForeground : theme.foreground
                                                        horizontalAlignment: Text.AlignHCenter
                                                        verticalAlignment: Text.AlignVCenter
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Summary Cards Row
                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 3
                                    columnSpacing: 12
                                    rowSpacing: 12

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 122
                                        radius: theme.radius
                                        color: theme.colors.lighter_background || theme.background
                                        border.color: theme.colors.selection
                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 14
                                            spacing: 6
                                            Label { text: qsTr("Daemon Service"); font.pixelSize: 12; color: theme.colors.muted || theme.foreground }
                                            Label {
                                                text: backend.daemonActive ? qsTr("Active") : qsTr("Stopped")
                                                font.pixelSize: 20
                                                font.bold: true
                                            }
                                            RowLayout {
                                                spacing: 6
                                                Button {
                                                    text: backend.daemonActive ? qsTr("Restart") : qsTr("Start")
                                                    Material.roundedScale: theme.radius
                                                    focusPolicy: Qt.NoFocus
                                                    onClicked: backend.controlDaemon(backend.daemonActive ? "restart" : "start")
                                                }
                                                Button {
                                                    visible: backend.daemonActive
                                                    text: qsTr("Stop")
                                                    Material.roundedScale: theme.radius
                                                    focusPolicy: Qt.NoFocus
                                                    onClicked: backend.controlDaemon("stop")
                                                }
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 122
                                        radius: theme.radius
                                        color: theme.colors.lighter_background || theme.background
                                        border.color: theme.colors.selection
                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 14
                                            spacing: 6
                                            Label { text: qsTr("Paired Radios"); font.pixelSize: 12; color: theme.colors.muted || theme.foreground }
                                            Label { text: String(backend.devices.length); font.pixelSize: 24; font.bold: true }
                                            Item { Layout.fillHeight: true }
                                            Label {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                font.pixelSize: 12
                                                textFormat: Text.PlainText
                                                color: theme.colors.muted || theme.foreground
                                                text: backend.liveRadioText.length > 0 ? backend.liveRadioText : backend.radioUrl
                                            }
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: 122
                                        radius: theme.radius
                                        color: theme.colors.lighter_background || theme.background
                                        border.color: theme.colors.selection
                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 14
                                            spacing: 6
                                            Label { text: qsTr("Omarchy & Tasks"); font.pixelSize: 12; color: theme.colors.muted || theme.foreground }
                                            Label {
                                                text: "%1 / %2".arg(backend.profiles.length).arg(backend.tasks.length)
                                                font.pixelSize: 24
                                                font.bold: true
                                            }
                                            Item { Layout.fillHeight: true }
                                            Label {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                font.pixelSize: 12
                                                textFormat: Text.PlainText
                                                color: theme.colors.muted || theme.foreground
                                                text: backend.modcEnabled
                                                    ? (backend.liveModcText.length > 0 ? backend.liveModcText : ("MODC · " + backend.modcUrl))
                                                    : (backend.hostname + " · Omarchy")
                                            }
                                        }
                                    }
                                }

                                // Recent Activity Preview
                                Label {
                                    text: qsTr("Recent Activity")
                                    font.bold: true
                                    font.pixelSize: 15
                                }
                                Label {
                                    visible: backend.auditEntries.length === 0
                                    text: qsTr("No LoRa commands recorded yet.")
                                    color: theme.colors.muted || theme.foreground
                                }
                                Repeater {
                                    model: backend.auditEntries.slice(0, 6)
                                    delegate: Rectangle {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        implicitHeight: 34
                                        radius: Math.min(4, theme.radius)
                                        color: theme.colors.lighter_background || theme.background
                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 10
                                            Label { textFormat: Text.PlainText; text: modelData.outcome || "-"; font.bold: true; Layout.preferredWidth: 84 }
                                            Label { textFormat: Text.PlainText; text: modelData.peer || "-"; Layout.preferredWidth: 94 }
                                            Label { textFormat: Text.PlainText; text: modelData.detail || ""; Layout.fillWidth: true; elide: Text.ElideRight }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // PAGE 1: PROFILES (SKILL & CAPABILITY SETS)
                    Item {
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 20
                            spacing: 16

                            // Profile list
                            ColumnLayout {
                                Layout.preferredWidth: 220
                                Layout.fillHeight: true
                                spacing: 8

                                RowLayout {
                                    Layout.fillWidth: true
                                    Label { Layout.fillWidth: true; text: qsTr("Profiles"); font.pixelSize: 18; font.bold: true }
                                    Button {
                                        text: qsTr("New")
                                        Material.roundedScale: theme.radius
                                        focusPolicy: Qt.NoFocus
                                        onClicked: newProfileDialog.open()
                                    }
                                }

                                ListView {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    clip: true
                                    spacing: 4
                                    model: backend.profiles
                                    delegate: Rectangle {
                                        required property int index
                                        required property var modelData
                                        width: ListView.view.width
                                        height: 52
                                        radius: Math.min(4, theme.radius)
                                        color: win.selectedProfileIndex === index ? theme.colors.selection : "transparent"

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 8
                                            spacing: 2
                                            Label {
                                                Layout.fillWidth: true
                                                textFormat: Text.PlainText
                                                text: modelData.label || modelData.id
                                                font.bold: true
                                                elide: Text.ElideRight
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                textFormat: Text.PlainText
                                                text: modelData.id
                                                font.pixelSize: 11
                                                color: theme.colors.muted || theme.foreground
                                                elide: Text.ElideRight
                                            }
                                        }

                                        MouseArea {
                                            anchors.fill: parent
                                            onClicked: win.loadProfileIntoEditor(index)
                                        }
                                    }
                                }
                            }

                            // Profile detail editor
                            ScrollView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                contentWidth: availableWidth

                                ColumnLayout {
                                    width: parent.width
                                    spacing: 12

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: win.editProfileId.length > 0 ? win.editProfileId : qsTr("Select a profile")
                                            font.pixelSize: 20
                                            font.bold: true
                                        }
                                        Button {
                                            visible: backend.profiles.length > 1 && win.editProfileId.length > 0
                                            text: qsTr("Delete")
                                            Material.roundedScale: theme.radius
                                            focusPolicy: Qt.NoFocus
                                            onClicked: backend.deleteProfile(win.editProfileId)
                                        }
                                        Button {
                                            id: saveProfBtn
                                            text: qsTr("Save Profile")
                                            highlighted: true
                                            Material.roundedScale: theme.radius
                                            focusPolicy: Qt.NoFocus
                                            onClicked: win.saveCurrentProfile()
                                            contentItem: Label {
                                                text: saveProfBtn.text
                                                font: saveProfBtn.font
                                                color: theme.accentForeground
                                                horizontalAlignment: Text.AlignHCenter
                                                verticalAlignment: Text.AlignVCenter
                                            }
                                        }
                                    }

                                    TextField {
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Profile Display Label")
                                        text: win.editProfileLabel
                                        onTextEdited: win.editProfileLabel = text
                                    }
                                    TextField {
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Description")
                                        text: win.editProfileDesc
                                        onTextEdited: win.editProfileDesc = text
                                    }

                                    Label { text: qsTr("Omarchy Desktop Skills"); font.bold: true }
                                    GridLayout {
                                        Layout.fillWidth: true
                                        columns: 2
                                        columnSpacing: 12
                                        rowSpacing: 2

                                        Repeater {
                                            model: backend.omarchyCapabilities
                                            delegate: CheckBox {
                                                required property string modelData
                                                Layout.fillWidth: true
                                                text: win.capabilityTitle(modelData)
                                                checked: win.editCaps.indexOf(modelData) >= 0
                                                onToggled: win.toggleCapability(modelData)
                                            }
                                        }
                                    }

                                    Label { text: qsTr("Allowed Commands & Desktop Apps"); font.bold: true }
                                    CheckBox {
                                        text: qsTr("Allow all registered tasks & apps (*)")
                                        checked: win.editAllTasksWildcard
                                        onToggled: win.editAllTasksWildcard = checked
                                    }
                                    Flow {
                                        Layout.fillWidth: true
                                        visible: !win.editAllTasksWildcard
                                        spacing: 8

                                        Repeater {
                                            model: backend.tasks
                                            delegate: CheckBox {
                                                required property var modelData
                                                text: modelData.name
                                                checked: win.editAllowedTasks.indexOf(modelData.name) >= 0
                                                onToggled: win.toggleAllowedTask(modelData.name)
                                            }
                                        }
                                    }

                                    // MODC section only shown when MODC integration is enabled
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        visible: backend.modcEnabled
                                        spacing: 10

                                        Label { text: qsTr("MODC Server Skills"); font.bold: true }
                                        GridLayout {
                                            Layout.fillWidth: true
                                            columns: 2
                                            columnSpacing: 12
                                            rowSpacing: 2

                                            Repeater {
                                                model: backend.modcCapabilities
                                                delegate: CheckBox {
                                                    required property string modelData
                                                    Layout.fillWidth: true
                                                    text: win.capabilityTitle(modelData)
                                                    checked: win.editCaps.indexOf(modelData) >= 0
                                                    onToggled: win.toggleCapability(modelData)
                                                }
                                            }
                                        }

                                        Label { text: qsTr("Scoped MODC Targets (* for all, or comma-separated IDs)"); font.bold: true }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10
                                            TextField {
                                                Layout.fillWidth: true
                                                placeholderText: qsTr("Allowed MODC Apps (e.g. * or jellyfin, immich)")
                                                text: win.editModcApps
                                                onTextEdited: win.editModcApps = text
                                            }
                                            TextField {
                                                Layout.fillWidth: true
                                                placeholderText: qsTr("Allowed MODC VMs (e.g. * or dev-vm)")
                                                text: win.editModcVms
                                                onTextEdited: win.editModcVms = text
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // PAGE 2: COMMANDS & INSTALLED APPS
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 24
                            spacing: 14

                            RowLayout {
                                Layout.fillWidth: true
                                Label { Layout.fillWidth: true; text: qsTr("Allowlisted Commands & Desktop Apps"); font.pixelSize: 22; font.bold: true }
                                Button {
                                    id: addCmdBtn
                                    text: qsTr("Add Custom Command")
                                    highlighted: true
                                    Material.roundedScale: theme.radius
                                    focusPolicy: Qt.NoFocus
                                    onClicked: newCmdDialog.open()
                                    contentItem: Label {
                                        text: addCmdBtn.text
                                        font: addCmdBtn.font
                                        color: theme.accentForeground
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 20

                                // Registered tasks.json entries
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.preferredWidth: 1
                                    spacing: 8

                                    Label { text: qsTr("Registered Tasks (invoked via 'run <name>')"); font.bold: true }
                                    ListView {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        clip: true
                                        spacing: 6
                                        model: backend.tasks
                                        delegate: Rectangle {
                                            required property var modelData
                                            width: ListView.view.width
                                            height: 64
                                            radius: Math.min(4, theme.radius)
                                            color: theme.colors.lighter_background || theme.background
                                            border.color: theme.colors.selection

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.margins: 10
                                                spacing: 8

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 2
                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: modelData.name + "  [" + modelData.kind + " · " + modelData.tier + "]"
                                                        font.bold: true
                                                        elide: Text.ElideRight
                                                    }
                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: modelData.execDisplay || modelData.description
                                                        font.pixelSize: 12
                                                        color: theme.colors.muted || theme.foreground
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                Button {
                                                    text: qsTr("Remove")
                                                    Material.roundedScale: theme.radius
                                                    focusPolicy: Qt.NoFocus
                                                    onClicked: backend.removeTask(modelData.name)
                                                }
                                            }
                                        }
                                        Label {
                                            anchors.centerIn: parent
                                            visible: backend.tasks.length === 0
                                            text: qsTr("No tasks registered yet.")
                                            color: theme.colors.muted || theme.foreground
                                        }
                                    }
                                }

                                // Installed desktop apps picker
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.preferredWidth: 1
                                    spacing: 8

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Label { Layout.fillWidth: true; text: qsTr("Installed Applications"); font.bold: true }
                                        Button {
                                            text: qsTr("Rescan")
                                            Material.roundedScale: theme.radius
                                            focusPolicy: Qt.NoFocus
                                            onClicked: backend.loadDesktopApps()
                                        }
                                    }

                                    TextField {
                                        Layout.fillWidth: true
                                        placeholderText: qsTr("Filter installed apps by name or desktop ID")
                                        text: win.appFilter
                                        onTextEdited: win.appFilter = text
                                    }

                                    ListView {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        clip: true
                                        spacing: 4
                                        model: win.filteredDesktopApps()
                                        delegate: Rectangle {
                                            required property var modelData
                                            width: ListView.view.width
                                            height: 54
                                            radius: Math.min(4, theme.radius)
                                            color: theme.colors.lighter_background || theme.background

                                            RowLayout {
                                                anchors.fill: parent
                                                anchors.margins: 8
                                                spacing: 8

                                                ColumnLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 1
                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: modelData.name
                                                        font.bold: true
                                                        elide: Text.ElideRight
                                                    }
                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        text: modelData.desktopId
                                                        font.pixelSize: 11
                                                        color: theme.colors.muted || theme.foreground
                                                        elide: Text.ElideRight
                                                    }
                                                }

                                                Button {
                                                    text: qsTr("Allow App")
                                                    Material.roundedScale: theme.radius
                                                    focusPolicy: Qt.NoFocus
                                                    onClicked: backend.addDesktopAppTask(
                                                        win.slugifyAppAlias(modelData.desktopId),
                                                        modelData.desktopId,
                                                        modelData.name,
                                                        "write"
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // PAGE 3: PAIRED DEVICES
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 24
                            spacing: 14

                            RowLayout {
                                Layout.fillWidth: true
                                Label { Layout.fillWidth: true; text: qsTr("Paired LoRa Devices"); font.pixelSize: 22; font.bold: true }
                                Button {
                                    id: pairBtn2
                                    text: qsTr("Pair New Radio")
                                    highlighted: true
                                    Material.roundedScale: theme.radius
                                    focusPolicy: Qt.NoFocus
                                    onClicked: pairDialog.open()
                                    contentItem: Label {
                                        text: pairBtn2.text
                                        font: pairBtn2.font
                                        color: theme.accentForeground
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                    }
                                }
                            }

                            ListView {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                spacing: 8
                                model: backend.devices
                                delegate: Rectangle {
                                    required property var modelData
                                    width: ListView.view.width
                                    height: 70
                                    radius: theme.radius
                                    color: theme.colors.lighter_background || theme.background
                                    border.color: theme.colors.selection

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 12

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 2
                                            Label {
                                                textFormat: Text.PlainText
                                                text: (modelData.label || modelData.nodeIdHex) + "  (" + modelData.nodeIdHex + ")"
                                                font.bold: true
                                            }
                                            Label {
                                                textFormat: Text.PlainText
                                                font.pixelSize: 12
                                                color: theme.colors.muted || theme.foreground
                                                text: (modelData.hasPerDeviceTotp ? qsTr("Per-device TOTP") : qsTr("Global TOTP"))
                                                    + (modelData.requirePki ? " · PKI" : "")
                                            }
                                        }

                                        ComboBox {
                                            id: profCombo
                                            Layout.preferredWidth: 180
                                            Material.roundedScale: theme.radius
                                            model: backend.profiles.map(function(p) { return p.id })
                                            currentIndex: Math.max(0, model.indexOf(modelData.profile))
                                            onActivated: function(idx) {
                                                backend.assignDeviceProfile(modelData.nodeIdHex, model[idx])
                                            }
                                        }

                                        Button {
                                            text: qsTr("Revoke")
                                            Material.roundedScale: theme.radius
                                            focusPolicy: Qt.NoFocus
                                            onClicked: backend.revokeDevice(modelData.nodeIdHex)
                                        }
                                    }
                                }

                                Label {
                                    anchors.centerIn: parent
                                    visible: backend.devices.length === 0
                                    text: qsTr("No paired radios yet. Click Pair New Radio to start a timed LoRa DM pairing window.")
                                    color: theme.colors.muted || theme.foreground
                                }
                            }
                        }
                    }

                    // PAGE 4: ACTIVITY & SETTINGS
                    Item {
                        ScrollView {
                            anchors.fill: parent
                            anchors.margins: 24
                            contentWidth: availableWidth

                            ColumnLayout {
                                width: parent.width
                                spacing: 14

                                Label { text: qsTr("Connection & Security Settings"); font.pixelSize: 22; font.bold: true }

                                // Section 1: Off-Grid Radio & Auth
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: radioSecCol.implicitHeight + 28
                                    radius: theme.radius
                                    color: theme.colors.lighter_background || theme.background
                                    border.color: theme.colors.selection

                                    ColumnLayout {
                                        id: radioSecCol
                                        anchors.fill: parent
                                        anchors.margins: 14
                                        spacing: 10

                                        Label { text: qsTr("Off-Grid OS Radio & Authentication"); font.bold: true; font.pixelSize: 15 }
                                        GridLayout {
                                            Layout.fillWidth: true
                                            columns: 2
                                            columnSpacing: 12
                                            rowSpacing: 8

                                            TextField { id: radioUrlField; Layout.fillWidth: true; placeholderText: qsTr("Home Off-Grid OS Radio URL") }
                                            TextField { id: pollField; Layout.fillWidth: true; placeholderText: qsTr("Poll Interval (ms)") }
                                            TextField { id: pinField; Layout.columnSpan: 2; Layout.fillWidth: true; echoMode: TextInput.Password; placeholderText: qsTr("Set New Challenge PIN (leave blank to keep)") }
                                        }
                                        Flow {
                                            Layout.fillWidth: true
                                            spacing: 12
                                            CheckBox { id: requirePkiCheck; text: qsTr("Require PKI when available") }
                                            CheckBox { id: requireTotpReadsCheck; text: qsTr("Require TOTP for read commands") }
                                        }
                                    }
                                }

                                // Section 2: Omarchy Desktop Controls (First-class)
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: omarchySecCol.implicitHeight + 28
                                    radius: theme.radius
                                    color: theme.colors.lighter_background || theme.background
                                    border.color: theme.colors.selection

                                    ColumnLayout {
                                        id: omarchySecCol
                                        anchors.fill: parent
                                        anchors.margins: 14
                                        spacing: 8

                                        Label { text: qsTr("Omarchy Desktop Integration"); font.bold: true; font.pixelSize: 15 }
                                        CheckBox { id: omarchyEnabledCheck; text: qsTr("Enable Omarchy Desktop Handler") }
                                        GridLayout {
                                            Layout.fillWidth: true
                                            visible: omarchyEnabledCheck.checked
                                            columns: 2
                                            columnSpacing: 12
                                            rowSpacing: 2

                                            CheckBox { id: omarchyAllowLockCheck; Layout.fillWidth: true; text: qsTr("Allow Lock Screen (omarchy lock)") }
                                            CheckBox { id: omarchyAllowNotifyCheck; Layout.fillWidth: true; text: qsTr("Allow Notifications & Reminders") }
                                            CheckBox { id: omarchyAllowThemeCheck; Layout.fillWidth: true; text: qsTr("Allow Theme Changes (omarchy theme)") }
                                            CheckBox { id: omarchyAllowControlsCheck; Layout.fillWidth: true; text: qsTr("Allow Audio, Nightlight, DND & Power Profile") }
                                            CheckBox { id: omarchyAllowPowerCheck; Layout.columnSpan: 2; Layout.fillWidth: true; text: qsTr("Allow Sleep, Reboot & Shutdown (high privilege)") }
                                        }
                                    }
                                }

                                // Section 3: My Own Data Center (Optional)
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: modcSecCol.implicitHeight + 28
                                    radius: theme.radius
                                    color: theme.colors.lighter_background || theme.background
                                    border.color: theme.colors.selection

                                    ColumnLayout {
                                        id: modcSecCol
                                        anchors.fill: parent
                                        anchors.margins: 14
                                        spacing: 8

                                        Label { text: qsTr("My Own Data Center (Optional)"); font.bold: true; font.pixelSize: 15 }
                                        CheckBox { id: modcEnabledCheck; text: qsTr("Enable MODC Server Integration (Apps, VMs, Storage, Backups)") }
                                        GridLayout {
                                            Layout.fillWidth: true
                                            visible: modcEnabledCheck.checked
                                            columns: 2
                                            columnSpacing: 12
                                            rowSpacing: 8

                                            TextField { id: modcUrlField; Layout.fillWidth: true; placeholderText: qsTr("Local MODC omarchyd URL") }
                                            TextField { id: tokenField; Layout.fillWidth: true; echoMode: TextInput.Password; placeholderText: qsTr("Update MODC Device Token (leave blank to keep)") }
                                        }
                                    }
                                }

                                RowLayout {
                                    spacing: 10
                                    Button {
                                        id: saveSettingsBtn
                                        text: qsTr("Save Settings")
                                        highlighted: true
                                        Material.roundedScale: theme.radius
                                        focusPolicy: Qt.NoFocus
                                        onClicked: {
                                            backend.saveSettings(
                                                radioUrlField.text,
                                                modcUrlField.text,
                                                parseInt(pollField.text) || 1500,
                                                modcEnabledCheck.checked,
                                                omarchyEnabledCheck.checked,
                                                omarchyAllowLockCheck.checked,
                                                omarchyAllowNotifyCheck.checked,
                                                omarchyAllowThemeCheck.checked,
                                                omarchyAllowControlsCheck.checked,
                                                omarchyAllowPowerCheck.checked,
                                                requirePkiCheck.checked,
                                                requireTotpReadsCheck.checked,
                                                pinField.text,
                                                false,
                                                tokenField.text
                                            )
                                            pinField.text = ""
                                            tokenField.text = ""
                                        }
                                        contentItem: Label {
                                            text: saveSettingsBtn.text
                                            font: saveSettingsBtn.font
                                            color: theme.accentForeground
                                            horizontalAlignment: Text.AlignHCenter
                                            verticalAlignment: Text.AlignVCenter
                                        }
                                    }
                                    Button {
                                        visible: backend.pinConfigured
                                        text: qsTr("Clear Fallback PIN")
                                        Material.roundedScale: theme.radius
                                        focusPolicy: Qt.NoFocus
                                        onClicked: backend.saveSettings(
                                            radioUrlField.text,
                                            modcUrlField.text,
                                            parseInt(pollField.text) || 1500,
                                            modcEnabledCheck.checked,
                                            omarchyEnabledCheck.checked,
                                            omarchyAllowLockCheck.checked,
                                            omarchyAllowNotifyCheck.checked,
                                            omarchyAllowThemeCheck.checked,
                                            omarchyAllowControlsCheck.checked,
                                            omarchyAllowPowerCheck.checked,
                                            requirePkiCheck.checked,
                                            requireTotpReadsCheck.checked,
                                            "",
                                            true,
                                            ""
                                        )
                                    }
                                }

                                Label { text: qsTr("Audit Log"); font.pixelSize: 18; font.bold: true }
                                Repeater {
                                    model: backend.auditEntries
                                    delegate: Rectangle {
                                        required property var modelData
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        radius: Math.min(4, theme.radius)
                                        color: theme.colors.lighter_background || theme.background
                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 10
                                            anchors.rightMargin: 10
                                            spacing: 10
                                            Label { textFormat: Text.PlainText; font.pixelSize: 11; text: (modelData.ts || "").slice(0, 19); Layout.preferredWidth: 135; color: theme.colors.muted || theme.foreground }
                                            Label { textFormat: Text.PlainText; font.bold: true; text: modelData.outcome || "-"; Layout.preferredWidth: 84 }
                                            Label { textFormat: Text.PlainText; text: modelData.peer || "-"; Layout.preferredWidth: 94 }
                                            Label { textFormat: Text.PlainText; text: modelData.detail || ""; Layout.fillWidth: true; elide: Text.ElideRight }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // DIALOG: NEW PROFILE
    Dialog {
        id: newProfileDialog
        anchors.centerIn: Overlay.overlay
        modal: true
        title: qsTr("Create Capability Profile")
        Material.roundedScale: theme.radius
        background: Rectangle { color: theme.background; border.color: theme.colors.selection; radius: theme.radius }
        standardButtons: Dialog.Ok | Dialog.Cancel
        onOpened: { newProfId.text = ""; newProfLabel.text = ""; newProfId.forceActiveFocus() }
        onAccepted: {
            if (newProfId.text.trim().length > 0) {
                backend.saveProfile(
                    newProfId.text.trim().toLowerCase(),
                    newProfLabel.text.trim().length > 0 ? newProfLabel.text.trim() : newProfId.text.trim(),
                    "",
                    ["modc:read", "omarchy:read", "tasks:list"],
                    [],
                    [],
                    []
                )
            }
        }

        ColumnLayout {
            implicitWidth: 360
            spacing: 10
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true
            TextField { id: newProfId; Layout.fillWidth: true; placeholderText: qsTr("Profile ID (e.g. media-remote)") }
            TextField { id: newProfLabel; Layout.fillWidth: true; placeholderText: qsTr("Display Label (e.g. Media Remote)") }
        }
    }

    // DIALOG: ADD CUSTOM COMMAND TASK
    Dialog {
        id: newCmdDialog
        anchors.centerIn: Overlay.overlay
        modal: true
        title: qsTr("Add Allowlisted Command")
        Material.roundedScale: theme.radius
        background: Rectangle { color: theme.background; border.color: theme.colors.selection; radius: theme.radius }
        standardButtons: Dialog.Ok | Dialog.Cancel
        onOpened: { cmdNameField.text = ""; cmdDescField.text = ""; cmdArgvField.text = ""; cmdNameField.forceActiveFocus() }
        onAccepted: {
            if (cmdNameField.text.trim().length > 0 && cmdArgvField.text.trim().length > 0) {
                backend.addCommandTask(
                    cmdNameField.text.trim(),
                    cmdDescField.text.trim(),
                    cmdTierCombo.currentText,
                    cmdArgvField.text.trim(),
                    10000
                )
            }
        }

        ColumnLayout {
            implicitWidth: 420
            spacing: 10
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true
            TextField { id: cmdNameField; Layout.fillWidth: true; placeholderText: qsTr("LoRa Task Name (e.g. restart-waybar)") }
            TextField { id: cmdDescField; Layout.fillWidth: true; placeholderText: qsTr("Short Description") }
            TextField { id: cmdArgvField; Layout.fillWidth: true; placeholderText: qsTr("Executable & Arguments (no shell, e.g. uptime -p)") }
            ComboBox { id: cmdTierCombo; Layout.fillWidth: true; model: ["write", "read"]; Material.roundedScale: theme.radius }
        }
    }

    // DIALOG: LIVE LORA DM PAIRING CEREMONY
    Dialog {
        id: pairDialog
        objectName: "pairDialog"
        anchors.centerIn: Overlay.overlay
        modal: true
        title: qsTr("Pair Field Radio Over LoRa DM")
        Material.roundedScale: theme.radius
        background: Rectangle { color: theme.background; border.color: theme.colors.selection; radius: theme.radius }
        onClosed: backend.cancelPairing()

        ColumnLayout {
            implicitWidth: 460
            spacing: 12
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            RowLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "idle" || backend.pairingStage === "error"
                spacing: 8
                Label { text: qsTr("Assign Profile:") }
                ComboBox {
                    id: pairProfileCombo
                    Layout.fillWidth: true
                    Material.roundedScale: theme.radius
                    model: backend.profiles.map(function(p) { return p.id })
                }
            }
            CheckBox {
                id: pairPkiCheck
                visible: backend.pairingStage === "idle" || backend.pairingStage === "error"
                text: qsTr("Require Meshtastic PKI encryption for this device")
            }
            Button {
                id: startPairBtn
                visible: backend.pairingStage === "idle" || backend.pairingStage === "error"
                Layout.fillWidth: true
                text: qsTr("Open 120s Pairing Window")
                highlighted: true
                Material.roundedScale: theme.radius
                onClicked: backend.startPairing(pairProfileCombo.currentText, pairPkiCheck.checked)
                contentItem: Label {
                    text: startPairBtn.text
                    font: startPairBtn.font
                    color: theme.accentForeground
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                }
            }

            // Waiting for PAIR XXXX-XXXX
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "waiting"
                spacing: 8
                Label { Layout.fillWidth: true; wrapMode: Text.Wrap; text: qsTr("Send this direct message from your T-Deck or phone to your home gateway:") }
                Label {
                    Layout.alignment: Qt.AlignHCenter
                    textFormat: Text.PlainText
                    text: backend.pairingCode.length > 0 ? ("PAIR " + backend.pairingCode) : qsTr("Opening window...")
                    font.pixelSize: 24
                    font.bold: true
                    color: theme.accent
                }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.pixelSize: 12
                    color: theme.colors.muted || theme.foreground
                    text: backend.pairingMessage
                }
            }

            // Matched incoming DM — host approval
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "matched"
                spacing: 8
                Label { text: qsTr("Verify incoming radio signal and approve:"); font.bold: true }
                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    text: "Node: " + (backend.pairingCandidate.nodeIdHex || "")
                        + "  ·  Sender: " + (backend.pairingCandidate.sender || "?")
                        + "\nRSSI: " + (backend.pairingCandidate.rssi || 0)
                        + " dBm  ·  SNR: " + (backend.pairingCandidate.snr || 0)
                        + " dB  ·  Hops: " + (backend.pairingCandidate.hops || 0)
                }
                TextField { id: pairLabelField; Layout.fillWidth: true; placeholderText: qsTr("Device Label (e.g. My T-Deck Plus)") }
                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Button {
                        id: approveBtn
                        Layout.fillWidth: true
                        text: qsTr("Approve & Pin Device")
                        highlighted: true
                        Material.roundedScale: theme.radius
                        onClicked: backend.approvePairing(pairLabelField.text)
                        contentItem: Label {
                            text: approveBtn.text
                            font: approveBtn.font
                            color: theme.accentForeground
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                    Button {
                        text: qsTr("Reject")
                        Material.roundedScale: theme.radius
                        onClicked: backend.rejectPairing()
                    }
                }
            }

            // Paired — display TOTP QR locally (never sent over LoRa)
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "paired"
                spacing: 8
                Label { text: qsTr("Device paired! Scan this TOTP secret locally:"); font.bold: true }
                TextArea {
                    Layout.fillWidth: true
                    readOnly: true
                    text: backend.pairedQr
                    font.family: "monospace"
                    font.pixelSize: 10
                }
                TextField {
                    Layout.fillWidth: true
                    readOnly: true
                    text: backend.pairedTotpSecret
                }
            }

            Label {
                Layout.fillWidth: true
                visible: backend.pairingStage === "error"
                wrapMode: Text.Wrap
                textFormat: Text.PlainText
                color: theme.colors.red || "#ef4444"
                text: backend.pairingMessage
            }

            Button {
                Layout.alignment: Qt.AlignRight
                text: qsTr("Close")
                Material.roundedScale: theme.radius
                onClicked: pairDialog.close()
            }
        }
    }

    // KEYBOARD SHORTCUTS HELP POPUP
    Popup {
        id: helpPopup
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 24
        background: Rectangle {
            color: theme.background
            border.color: theme.colors.selection
            radius: theme.radius
        }

        ColumnLayout {
            spacing: 8
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            Repeater {
                model: [
                    { keys: "1 – 5", action: qsTr("Switch section") },
                    { keys: "Space", action: qsTr("Pause or resume bridge") },
                    { keys: "P", action: qsTr("Open radio pairing window") },
                    { keys: "R", action: qsTr("Refresh status and logs") },
                    { keys: "?", action: qsTr("Show or hide the shortcuts") },
                    { keys: "Q", action: qsTr("Quit") }
                ]
                delegate: RowLayout {
                    required property var modelData
                    spacing: 24
                    Label { Layout.preferredWidth: 72; text: modelData.keys; color: theme.accent; font.bold: true }
                    Label { text: modelData.action }
                }
            }
        }
    }
}
