import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

ApplicationWindow {
    id: win
    width: 1080
    height: 740
    minimumWidth: 820
    minimumHeight: 560
    visible: true
    title: "Mesh Bridge"
    color: theme.background

    Material.theme: theme.light ? Material.Light : Material.Dark
    Material.accent: theme.accent
    Material.background: theme.background
    Material.foreground: theme.foreground

    // Live tonal surface palette derived from Omarchy's active theme (works in dark & light themes).
    readonly property color fg: theme.foreground
    readonly property color bg: theme.background
    readonly property color surfaceRail: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.032 : 0.038))
    readonly property color surfaceCard: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.028 : 0.044))
    readonly property color surfaceElevated: Qt.tint(bg, Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.055 : 0.072))
    readonly property color hairline: Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.11 : 0.095)
    readonly property color hairlineSubtle: Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.075 : 0.065)
    readonly property color textSecondary: Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.64 : 0.62)
    readonly property color textTertiary: Qt.rgba(fg.r, fg.g, fg.b, theme.light ? 0.48 : 0.46)
    readonly property color colorOk: theme.colors.green || "#22c55e"
    readonly property color colorWarn: theme.colors.yellow || "#f59e0b"
    readonly property color colorDanger: theme.colors.red || "#ef4444"
    readonly property color modalScrim: Qt.rgba(0, 0, 0, theme.light ? 0.34 : 0.64)

    readonly property bool rightToLeft: Qt.application.layoutDirection === Qt.RightToLeft
    readonly property bool isPaused: backend.hostMode === "paused"
    readonly property bool isCapped: backend.hostMode.indexOf("profile:") === 0

    property int currentTab: backend.initialTab
    property int selectedProfileIndex: 0
    property string appFilter: ""

    // Profile editor working state
    property string editProfileId: ""
    property string editProfileLabel: ""
    property string editProfileDesc: ""
    property var editCaps: []
    property string editModcApps: ""
    property string editModcVms: ""
    property var editAllowedTasks: []
    property bool editAllTasksWildcard: false

    // Settings working toggle state (synced from backend when not typing)
    property bool setOmarchyEnabled: true
    property bool setOmarchyAllowLock: true
    property bool setOmarchyAllowNotify: true
    property bool setOmarchyAllowTheme: true
    property bool setOmarchyAllowControls: true
    property bool setOmarchyAllowPower: false
    property bool setModcEnabled: true
    property bool setRequirePki: false
    property bool setRequireTotpReads: true

    // Pairing dialog working state
    property bool pairRequirePki: true
    property string pairAuthMode: "pki-trusted"

    readonly property var authModeOptions: [
        { id: "pki-trusted", label: qsTr("PKI Trusted") },
        { id: "session", label: qsTr("Timed Session") },
        { id: "totp", label: qsTr("Every Command") }
    ]

    function authModeIndex(mode) {
        if (mode === "pki-trusted") return 0
        if (mode === "session") return 1
        return 2
    }

    function authModeLabel(mode) {
        if (mode === "pki-trusted") return qsTr("PKI Trusted")
        if (mode === "session") return qsTr("Timed Session")
        return qsTr("Every Command")
    }

    function authModeTone(mode) {
        if (mode === "pki-trusted") return "ok"
        if (mode === "session") return "accent"
        return "neutral"
    }

    function authModeDescription(mode) {
        if (mode === "pki-trusted")
            return qsTr("PKI-encrypted DMs run routine commands with zero OTP; high-privilege actions step up.")
        if (mode === "session")
            return qsTr("Unlock once with TOTP (auth <code>), then run routine commands until timeout or logout.")
        return qsTr("Require a fresh 6-digit TOTP code before every command.")
    }

    readonly property bool typing: pairDialog.opened
        || newProfileDialog.opened
        || newCmdDialog.opened
        || (activeFocusItem !== null && (activeFocusItem instanceof TextInput || activeFocusItem instanceof TextEdit))

    readonly property var navItems: [
        { glyph: "󰕮", title: qsTr("Overview"), hint: "1" },
        { glyph: "󰒃", title: qsTr("Profiles"), hint: "2" },
        { glyph: "󰀻", title: qsTr("Commands & Apps"), hint: "3" },
        { glyph: "󰐻", title: qsTr("Devices"), hint: "4" },
        { glyph: "󰒓", title: qsTr("Settings & Activity"), hint: "5" }
    ]

    function activeModeTone() {
        if (isPaused) return "danger"
        if (isCapped) return "warn"
        return "ok"
    }

    function activeModeLabel() {
        if (isPaused) return qsTr("Paused")
        if (isCapped) {
            const id = backend.hostMode.slice(8)
            const list = backend.profiles || []
            for (let i = 0; i < list.length; ++i) {
                if (list[i].id === id) return qsTr("Cap: %1").arg(list[i].label || id)
            }
            return qsTr("Cap: %1").arg(id)
        }
        return qsTr("Normal")
    }

    function activeModeDescription() {
        if (isPaused)
            return qsTr("All incoming LoRa actions are blocked until the bridge is resumed.")
        if (isCapped)
            return qsTr("Every paired radio is temporarily capped to the selected profile's permissions.")
        return qsTr("Each paired radio runs with its own assigned capability profile.")
    }

    function outcomeTone(outcome) {
        const s = String(outcome || "").toLowerCase()
        if (s === "ok" || s === "paired" || s === "allowed") return "ok"
        if (s.indexOf("deny") >= 0 || s.indexOf("reject") >= 0 || s.indexOf("block") >= 0 || s.indexOf("paused") >= 0) return "warn"
        if (s.indexOf("err") >= 0 || s.indexOf("fail") >= 0) return "danger"
        return "neutral"
    }

    function isDesktopAppAllowed(desktopId) {
        const tasks = backend.tasks || []
        for (let i = 0; i < tasks.length; ++i) {
            if (tasks[i].desktopId === desktopId) return true
        }
        return false
    }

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
        const clamped = Math.max(0, Math.min(idx, backend.profiles.length - 1))
        selectedProfileIndex = clamped
        const p = backend.profiles[clamped]
        editProfileId = p.id || ""
        editProfileLabel = p.label || ""
        editProfileDesc = p.description || ""
        editCaps = (p.capabilities || []).slice()
        editModcApps = (p.allowedModcApps || []).join(", ")
        editModcVms = (p.allowedModcVms || []).join(", ")
        const tasks = (p.allowedTasks || []).slice()
        editAllTasksWildcard = tasks.indexOf("*") >= 0
        editAllowedTasks = tasks.filter(function(t) { return t !== "*" })
        Qt.callLater(function() {
            if (profileLabelField) profileLabelField.cursorPosition = 0
            if (profileDescField) profileDescField.cursorPosition = 0
        })
    }

    function toggleCapability(cap) {
        const next = editCaps.slice()
        const idx = next.indexOf(cap)
        if (idx >= 0) next.splice(idx, 1)
        else next.push(cap)
        editCaps = next
    }

    function toggleAllowedTask(name) {
        const next = editAllowedTasks.slice()
        const idx = next.indexOf(name)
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
        const tasksOut = editAllTasksWildcard ? ["*"] : editAllowedTasks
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
        const s = (desktopId || "").toLowerCase()
        const parts = s.split(".")
        const base = parts[parts.length - 1]
        const cleaned = base.replace(/[^a-z0-9._-]/g, "-").replace(/^-+/, "")
        return cleaned.length > 0 ? cleaned.slice(0, 32) : "app"
    }

    function capabilityTitle(cap) {
        switch (cap) {
        case "omarchy:read": return qsTr("Session & Battery")
        case "omarchy:lock": return qsTr("Lock Screen")
        case "omarchy:notify": return qsTr("Notifications & Reminders")
        case "omarchy:theme": return qsTr("Theme Switching")
        case "omarchy:controls": return qsTr("Audio, Nightlight, DND & Power Profile")
        case "omarchy:power": return qsTr("Sleep, Reboot & Shutdown")
        case "tasks:list": return qsTr("List Tasks & Apps")
        case "tasks:run": return qsTr("Run Allowlisted Tasks & Apps")
        case "modc:read": return qsTr("MODC Telemetry")
        case "modc:apps": return qsTr("MODC Apps")
        case "modc:vms": return qsTr("MODC Virtual Machines")
        case "modc:backups": return qsTr("MODC Backups")
        case "modc:theme": return qsTr("MODC Theme Sync")
        case "modc:assistant": return qsTr("MODC Assistant")
        default: return cap
        }
    }

    function capabilitySubtitle(cap) {
        switch (cap) {
        case "omarchy:read": return qsTr("Read uptime, battery level, and desktop session state.")
        case "omarchy:lock": return qsTr("Lock the active Hyprland session remotely.")
        case "omarchy:notify": return qsTr("Send desktop notifications and timed reminders.")
        case "omarchy:theme": return qsTr("Switch the live Omarchy desktop theme.")
        case "omarchy:controls": return qsTr("Adjust volume, nightlight, Do Not Disturb, and power profile.")
        case "omarchy:power": return qsTr("Suspend, restart, or shut down the host machine.")
        case "tasks:list": return qsTr("Query which allowlisted apps and commands are available.")
        case "tasks:run": return qsTr("Launch allowlisted apps and execute registered commands.")
        case "modc:read": return qsTr("Read server status, storage health, and running services.")
        case "modc:apps": return qsTr("Start, stop, and restart scoped MODC applications.")
        case "modc:vms": return qsTr("Start, stop, and restart scoped virtual machines.")
        case "modc:backups": return qsTr("Trigger configured MODC backup jobs.")
        case "modc:theme": return qsTr("Sync theme changes across MODC services.")
        case "modc:assistant": return qsTr("Approve or reject pending MODC assistant actions.")
        default: return ""
        }
    }

    function syncSettingsFields() {
        radioUrlField.text = backend.radioUrl
        modcUrlField.text = backend.modcUrl
        pollField.text = String(backend.pollIntervalMs)
        sessionTimeoutField.text = String(Math.max(1, Math.round(backend.sessionTtlSec / 60)))
        setOmarchyEnabled = backend.omarchyEnabled
        setOmarchyAllowLock = backend.omarchyAllowLock
        setOmarchyAllowNotify = backend.omarchyAllowNotify
        setOmarchyAllowTheme = backend.omarchyAllowTheme
        setOmarchyAllowControls = backend.omarchyAllowControls
        setOmarchyAllowPower = backend.omarchyAllowPower
        setModcEnabled = backend.modcEnabled
        setRequirePki = backend.requirePki
        setRequireTotpReads = backend.requireTotpForReads
        Qt.callLater(function() {
            if (radioUrlField) radioUrlField.cursorPosition = 0
            if (modcUrlField) modcUrlField.cursorPosition = 0
        })
    }

    function commitSettings(clearPin) {
        backend.saveSettings(
            radioUrlField.text,
            modcUrlField.text,
            parseInt(pollField.text) || 1500,
            setModcEnabled,
            setOmarchyEnabled,
            setOmarchyAllowLock,
            setOmarchyAllowNotify,
            setOmarchyAllowTheme,
            setOmarchyAllowControls,
            setOmarchyAllowPower,
            setRequirePki,
            setRequireTotpReads,
            Math.max(60, (parseInt(sessionTimeoutField.text) || 30) * 60),
            clearPin ? "" : pinField.text,
            clearPin,
            clearPin ? "" : tokenField.text
        )
        if (!clearPin) {
            pinField.text = ""
            tokenField.text = ""
        }
    }

    function pairingStepNumber() {
        if (backend.pairingStage === "waiting") return 2
        if (backend.pairingStage === "matched" || backend.pairingStage === "paired") return 3
        return 1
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

            // LEFT NAVIGATION RAIL (Apple System Settings / M3 Navigation Rail)
            Rectangle {
                Layout.preferredWidth: 256
                Layout.fillHeight: true
                color: win.surfaceRail

                // Crisp 1px vertical hairline divider on trailing edge
                Rectangle {
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.right: parent.right
                    width: 1
                    color: win.hairline
                }

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12

                    // Brand lockup
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10

                        Rectangle {
                            implicitWidth: 34
                            implicitHeight: 34
                            radius: theme.radius
                            color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.16)
                            border.width: 1
                            border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)

                            Label {
                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: "󰐻"
                                font.pixelSize: 17
                                color: theme.accent
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 1

                            Label {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: "Mesh Bridge"
                                font.pixelSize: 15
                                font.weight: Font.DemiBold
                                color: theme.foreground
                                elide: Text.ElideRight
                            }

                            Label {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: backend.hostname
                                font.pixelSize: 11
                                font.family: "monospace"
                                color: win.textSecondary
                                elide: Text.ElideRight
                            }
                        }
                    }

                    // Subtle semantic live mode badge (replaces harsh solid rectangle)
                    Rectangle {
                        id: modeBadgeRect
                        Layout.fillWidth: true
                        implicitHeight: 34
                        radius: Math.min(4, theme.radius)
                        readonly property color toneCol: win.isPaused
                            ? win.colorDanger
                            : (win.isCapped ? win.colorWarn : win.colorOk)
                        color: Qt.rgba(toneCol.r, toneCol.g, toneCol.b, theme.light ? 0.12 : 0.14)
                        border.width: 1
                        border.color: Qt.rgba(toneCol.r, toneCol.g, toneCol.b, theme.light ? 0.26 : 0.28)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8

                            Rectangle {
                                implicitWidth: 7
                                implicitHeight: 7
                                radius: 3.5
                                color: modeBadgeRect.toneCol
                            }

                            Label {
                                objectName: "modeBadge"
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                elide: Text.ElideRight
                                font.pixelSize: 12
                                font.weight: Font.DemiBold
                                color: modeBadgeRect.toneCol
                                text: win.isPaused
                                    ? qsTr("Mode: Paused")
                                    : qsTr("Mode: %1").arg(win.activeModeLabel())
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: win.hairlineSubtle
                    }

                    // Navigation items
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 3

                        Repeater {
                            model: win.navItems
                            delegate: Rectangle {
                                id: navRow
                                required property int index
                                required property var modelData
                                readonly property bool selected: win.currentTab === index

                                Layout.fillWidth: true
                                implicitHeight: 38
                                radius: Math.min(4, theme.radius)
                                color: selected
                                    ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.15)
                                    : (navMouse.containsMouse
                                        ? Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.055 : 0.065)
                                        : "transparent")

                                Behavior on color { ColorAnimation { duration: 110 } }

                                // Subtle leading accent indicator bar
                                Rectangle {
                                    visible: navRow.selected
                                    anchors.left: parent.left
                                    anchors.leftMargin: 2
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 3
                                    height: 18
                                    radius: 1.5
                                    color: theme.accent
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 10
                                    spacing: 10

                                    Label {
                                        textFormat: Text.PlainText
                                        text: navRow.modelData.glyph
                                        font.pixelSize: 14
                                        color: navRow.selected ? theme.accent : win.textSecondary
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: navRow.modelData.title
                                        font.pixelSize: 13
                                        font.weight: navRow.selected ? Font.DemiBold : Font.Normal
                                        color: navRow.selected ? theme.foreground : Qt.rgba(win.fg.r, win.fg.g, win.fg.b, 0.84)
                                        elide: Text.ElideRight
                                    }

                                    Rectangle {
                                        implicitWidth: 20
                                        implicitHeight: 20
                                        radius: Math.min(4, theme.radius)
                                        color: Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.055 : 0.065)

                                        Label {
                                            anchors.centerIn: parent
                                            textFormat: Text.PlainText
                                            text: navRow.modelData.hint
                                            font.pixelSize: 10
                                            font.family: "monospace"
                                            color: win.textTertiary
                                        }
                                    }
                                }

                                MouseArea {
                                    id: navMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: win.currentTab = navRow.index
                                }
                            }
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // Primary & secondary quick actions
                    ActionButton {
                        id: pairNavBtn
                        objectName: "pairNavButton"
                        Layout.fillWidth: true
                        variant: "primary"
                        leadingGlyph: "󰐻"
                        text: qsTr("Pair Radio")
                        onClicked: { win.currentTab = 3; pairDialog.open() }
                    }

                    ActionButton {
                        Layout.fillWidth: true
                        variant: win.isPaused ? "subtle" : "secondary"
                        leadingGlyph: win.isPaused ? "󰐊" : "󰏤"
                        text: win.isPaused ? qsTr("Resume Bridge") : qsTr("Pause Bridge")
                        onClicked: backend.togglePause()
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: 1
                        color: win.hairlineSubtle
                    }

                    // Bottom daemon health & shortcuts trigger
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        Rectangle {
                            implicitWidth: 7
                            implicitHeight: 7
                            radius: 3.5
                            color: backend.daemonActive ? win.colorOk : win.textTertiary
                        }

                        Label {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            font.pixelSize: 11
                            color: win.textSecondary
                            elide: Text.ElideRight
                            text: backend.daemonActive ? qsTr("Service running") : qsTr("Service stopped")
                        }

                        ActionButton {
                            variant: "ghost"
                            compact: true
                            text: "?"
                            onClicked: helpPopup.opened ? helpPopup.close() : helpPopup.open()
                        }
                    }
                }
            }

            // RIGHT WORKSPACE STACK + ERROR BANNER
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 0

                // Subtle tinted inline error banner
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: backend.errorMessage.length > 0 ? 42 : 0
                    visible: backend.errorMessage.length > 0
                    color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, theme.light ? 0.14 : 0.18)

                    Rectangle {
                        anchors.bottom: parent.bottom
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 1
                        color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, 0.35)
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 20
                        anchors.rightMargin: 12
                        spacing: 10

                        Label {
                            textFormat: Text.PlainText
                            text: "󰀦"
                            font.pixelSize: 15
                            color: win.colorDanger
                        }

                        Label {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: backend.errorMessage
                            font.pixelSize: 12
                            font.weight: Font.Medium
                            color: theme.foreground
                            elide: Text.ElideRight
                        }

                        ActionButton {
                            variant: "ghost"
                            compact: true
                            text: "×"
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

                    // =========================================================================
                    // PAGE 0: OVERVIEW
                    // =========================================================================
                    Item {
                        ScrollView {
                            id: overviewScroll
                            anchors.fill: parent
                            contentWidth: availableWidth

                            Item {
                                width: overviewScroll.availableWidth
                                implicitHeight: overviewCol.implicitHeight + 48

                                ColumnLayout {
                                    id: overviewCol
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    anchors.leftMargin: 28
                                    anchors.rightMargin: 28
                                    anchors.topMargin: 24
                                    spacing: 20

                                // Header
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 12

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 3

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Bridge Overview")
                                            font.pixelSize: 22
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Monitor your LoRa bridge service, active security ceiling, and recent commands.")
                                            font.pixelSize: 12
                                            color: win.textSecondary
                                            wrapMode: Text.Wrap
                                        }
                                    }

                                    ActionButton {
                                        variant: "secondary"
                                        text: qsTr("Test Connections")
                                        onClicked: backend.probeConnectivity()
                                    }

                                    ActionButton {
                                        variant: "ghost"
                                        text: qsTr("Refresh")
                                        onClicked: backend.refreshAll()
                                    }
                                }

                                // Hero Card: Active Host Mode
                                SectionCard {
                                    Layout.fillWidth: true
                                    title: qsTr("Active Host Mode")
                                    subtitle: win.activeModeDescription()

                                    headerActions: [
                                        StatusPill {
                                            text: win.activeModeLabel()
                                            tone: win.activeModeTone()
                                            showDot: true
                                        }
                                    ]

                                    // Segmented mode bar (clean horizontal strip, wraps gracefully on narrow widths)
                                    Rectangle {
                                        Layout.fillWidth: true
                                        implicitHeight: modeFlow.implicitHeight + 8
                                        radius: theme.radius
                                        color: win.surfaceElevated
                                        border.width: 1
                                        border.color: win.hairlineSubtle

                                        Flow {
                                            id: modeFlow
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.margins: 4
                                            spacing: 4

                                            // Normal segment
                                            Rectangle {
                                                id: normSeg
                                                readonly property bool active: backend.hostMode === "normal"
                                                radius: Math.min(4, theme.radius)
                                                implicitWidth: normRow.implicitWidth + 20
                                                implicitHeight: 32
                                                color: active
                                                    ? Qt.rgba(win.colorOk.r, win.colorOk.g, win.colorOk.b, theme.light ? 0.16 : 0.20)
                                                    : (normMouse.containsMouse ? Qt.rgba(win.fg.r, win.fg.g, win.fg.b, 0.06) : "transparent")
                                                border.width: active ? 1 : 0
                                                border.color: Qt.rgba(win.colorOk.r, win.colorOk.g, win.colorOk.b, 0.36)
                                                Behavior on color { ColorAnimation { duration: 110 } }

                                                RowLayout {
                                                    id: normRow
                                                    anchors.centerIn: parent
                                                    spacing: 6
                                                    Rectangle {
                                                        visible: normSeg.active
                                                        implicitWidth: 6
                                                        implicitHeight: 6
                                                        radius: 3
                                                        color: win.colorOk
                                                    }
                                                    Label {
                                                        textFormat: Text.PlainText
                                                        text: qsTr("Normal")
                                                        font.pixelSize: 12
                                                        font.weight: normSeg.active ? Font.DemiBold : Font.Medium
                                                        color: normSeg.active ? win.colorOk : theme.foreground
                                                    }
                                                }

                                                MouseArea {
                                                    id: normMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: backend.setHostMode("normal")
                                                }
                                            }

                                            // Paused segment (semantic red/danger when active — never neon green!)
                                            Rectangle {
                                                id: pauseSeg
                                                readonly property bool active: win.isPaused
                                                radius: Math.min(4, theme.radius)
                                                implicitWidth: pauseRow.implicitWidth + 20
                                                implicitHeight: 32
                                                color: active
                                                    ? Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, theme.light ? 0.15 : 0.20)
                                                    : (pauseMouse.containsMouse ? Qt.rgba(win.fg.r, win.fg.g, win.fg.b, 0.06) : "transparent")
                                                border.width: active ? 1 : 0
                                                border.color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, 0.38)
                                                Behavior on color { ColorAnimation { duration: 110 } }

                                                RowLayout {
                                                    id: pauseRow
                                                    anchors.centerIn: parent
                                                    spacing: 6
                                                    Rectangle {
                                                        visible: pauseSeg.active
                                                        implicitWidth: 6
                                                        implicitHeight: 6
                                                        radius: 3
                                                        color: win.colorDanger
                                                    }
                                                    Label {
                                                        textFormat: Text.PlainText
                                                        text: qsTr("Paused")
                                                        font.pixelSize: 12
                                                        font.weight: pauseSeg.active ? Font.DemiBold : Font.Medium
                                                        color: pauseSeg.active ? win.colorDanger : theme.foreground
                                                    }
                                                }

                                                MouseArea {
                                                    id: pauseMouse
                                                    anchors.fill: parent
                                                    hoverEnabled: true
                                                    cursorShape: Qt.PointingHandCursor
                                                    onClicked: backend.setHostMode("paused")
                                                }
                                            }

                                            // Profile ceiling segments
                                            Repeater {
                                                model: backend.profiles
                                                delegate: Rectangle {
                                                    id: capSeg
                                                    required property var modelData
                                                    readonly property string modeVal: "profile:" + modelData.id
                                                    readonly property bool active: backend.hostMode === modeVal

                                                    radius: Math.min(4, theme.radius)
                                                    implicitWidth: capRow.implicitWidth + 20
                                                    implicitHeight: 32
                                                    color: active
                                                        ? Qt.rgba(win.colorWarn.r, win.colorWarn.g, win.colorWarn.b, theme.light ? 0.16 : 0.20)
                                                        : (capMouse.containsMouse ? Qt.rgba(win.fg.r, win.fg.g, win.fg.b, 0.06) : "transparent")
                                                    border.width: active ? 1 : 0
                                                    border.color: Qt.rgba(win.colorWarn.r, win.colorWarn.g, win.colorWarn.b, 0.38)
                                                    Behavior on color { ColorAnimation { duration: 110 } }

                                                    RowLayout {
                                                        id: capRow
                                                        anchors.centerIn: parent
                                                        spacing: 6
                                                        Label {
                                                            textFormat: Text.PlainText
                                                            text: "󰒃"
                                                            font.pixelSize: 11
                                                            color: capSeg.active ? win.colorWarn : win.textTertiary
                                                        }
                                                        Label {
                                                            textFormat: Text.PlainText
                                                            text: qsTr("Cap: %1").arg(capSeg.modelData.label)
                                                            font.pixelSize: 12
                                                            font.weight: capSeg.active ? Font.DemiBold : Font.Medium
                                                            color: capSeg.active ? win.colorWarn : theme.foreground
                                                        }
                                                    }

                                                    MouseArea {
                                                        id: capMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: backend.setHostMode(capSeg.modeVal)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                // Bento Summary Metric Cards (3 equal-height cards)
                                GridLayout {
                                    Layout.fillWidth: true
                                    columns: 3
                                    columnSpacing: 14
                                    rowSpacing: 14

                                    // Card 1: Bridge Service
                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        implicitHeight: 138
                                        radius: theme.radius
                                        color: win.surfaceCard
                                        border.width: 1
                                        border.color: win.hairline

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 16
                                            spacing: 8

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8
                                                Label {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    textFormat: Text.PlainText
                                                    text: qsTr("Bridge Service")
                                                    font.pixelSize: 12
                                                    font.weight: Font.Medium
                                                    color: win.textSecondary
                                                    elide: Text.ElideRight
                                                }
                                                StatusPill {
                                                    text: backend.daemonActive ? qsTr("Active") : qsTr("Stopped")
                                                    tone: backend.daemonActive ? "ok" : "neutral"
                                                    showDot: true
                                                }
                                            }

                                            Label {
                                                Layout.fillWidth: true
                                                textFormat: Text.PlainText
                                                text: backend.daemonActive ? qsTr("Running") : qsTr("Idle")
                                                font.pixelSize: 22
                                                font.weight: Font.DemiBold
                                                color: theme.foreground
                                            }

                                            Item { Layout.fillHeight: true }

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8
                                                ActionButton {
                                                    compact: true
                                                    variant: backend.daemonActive ? "secondary" : "subtle"
                                                    text: backend.daemonActive ? qsTr("Restart") : qsTr("Start")
                                                    onClicked: backend.controlDaemon(backend.daemonActive ? "restart" : "start")
                                                }
                                                ActionButton {
                                                    visible: backend.daemonActive
                                                    compact: true
                                                    variant: "danger"
                                                    text: qsTr("Stop")
                                                    onClicked: backend.controlDaemon("stop")
                                                }
                                            }
                                        }
                                    }

                                    // Card 2: Paired Radios
                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        implicitHeight: 138
                                        radius: theme.radius
                                        color: win.surfaceCard
                                        border.width: 1
                                        border.color: win.hairline

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 16
                                            spacing: 6

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8
                                                Label {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    textFormat: Text.PlainText
                                                    text: qsTr("Paired Radios")
                                                    font.pixelSize: 12
                                                    font.weight: Font.Medium
                                                    color: win.textSecondary
                                                    elide: Text.ElideRight
                                                }
                                                StatusPill {
                                                    visible: backend.liveRadioText.length > 0
                                                    text: backend.liveRadioOk ? qsTr("Online") : qsTr("Offline")
                                                    tone: backend.liveRadioOk ? "ok" : "danger"
                                                    showDot: true
                                                }
                                            }

                                            Label {
                                                textFormat: Text.PlainText
                                                text: String(backend.devices.length)
                                                font.pixelSize: 28
                                                font.weight: Font.Bold
                                                color: theme.foreground
                                            }

                                            Item { Layout.fillHeight: true }

                                            Label {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                font.pixelSize: 11
                                                font.family: "monospace"
                                                textFormat: Text.PlainText
                                                color: win.textSecondary
                                                text: backend.liveRadioText.length > 0 ? backend.liveRadioText : backend.radioUrl
                                            }
                                        }
                                    }

                                    // Card 3: Allowlisted Apps & Commands
                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.preferredWidth: 1
                                        implicitHeight: 138
                                        radius: theme.radius
                                        color: win.surfaceCard
                                        border.width: 1
                                        border.color: win.hairline

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 16
                                            spacing: 6

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 8
                                                Label {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    textFormat: Text.PlainText
                                                    text: qsTr("Apps & Commands")
                                                    font.pixelSize: 12
                                                    font.weight: Font.Medium
                                                    color: win.textSecondary
                                                    elide: Text.ElideRight
                                                }
                                                StatusPill {
                                                    text: backend.modcEnabled ? "+ MODC" : "Omarchy"
                                                    tone: "neutral"
                                                }
                                            }

                                            Label {
                                                textFormat: Text.PlainText
                                                text: String(backend.tasks.length)
                                                font.pixelSize: 28
                                                font.weight: Font.Bold
                                                color: theme.foreground
                                            }

                                            Item { Layout.fillHeight: true }

                                            Label {
                                                Layout.fillWidth: true
                                                elide: Text.ElideRight
                                                font.pixelSize: 11
                                                textFormat: Text.PlainText
                                                color: win.textSecondary
                                                text: backend.modcEnabled && backend.liveModcText.length > 0
                                                    ? backend.liveModcText
                                                    : qsTr("%1 profiles configured").arg(backend.profiles.length)
                                            }
                                        }
                                    }
                                }

                                // Recent Activity Card
                                SectionCard {
                                    Layout.fillWidth: true
                                    title: qsTr("Recent Activity")
                                    subtitle: qsTr("Latest authenticated and blocked commands received over LoRa.")
                                    contentSpacing: 6

                                    headerActions: [
                                        ActionButton {
                                            variant: "ghost"
                                            compact: true
                                            text: qsTr("Full Log")
                                            onClicked: win.currentTab = 4
                                        }
                                    ]

                                    Label {
                                        Layout.fillWidth: true
                                        Layout.topMargin: 6
                                        Layout.bottomMargin: 6
                                        visible: backend.auditEntries.length === 0
                                        textFormat: Text.PlainText
                                        text: qsTr("No LoRa commands recorded yet. Commands from paired radios appear here in real time.")
                                        font.pixelSize: 12
                                        color: win.textSecondary
                                        wrapMode: Text.Wrap
                                    }

                                    Repeater {
                                        model: backend.auditEntries.slice(0, 6)
                                        delegate: Item {
                                            required property int index
                                            required property var modelData
                                            Layout.fillWidth: true
                                            implicitHeight: 38

                                            Rectangle {
                                                visible: index > 0
                                                anchors.top: parent.top
                                                anchors.left: parent.left
                                                anchors.right: parent.right
                                                height: 1
                                                color: win.hairlineSubtle
                                            }

                                            RowLayout {
                                                anchors.fill: parent
                                                spacing: 12

                                                StatusPill {
                                                    text: modelData.outcome || "-"
                                                    tone: win.outcomeTone(modelData.outcome)
                                                    showDot: true
                                                }

                                                Label {
                                                    textFormat: Text.PlainText
                                                    text: modelData.peer || "-"
                                                    font.pixelSize: 12
                                                    font.family: "monospace"
                                                    color: win.textSecondary
                                                    Layout.preferredWidth: 96
                                                    elide: Text.ElideRight
                                                }

                                                Label {
                                                    Layout.fillWidth: true
                                                    textFormat: Text.PlainText
                                                    text: modelData.detail || ""
                                                    font.pixelSize: 12
                                                    color: theme.foreground
                                                    elide: Text.ElideRight
                                                }

                                                Label {
                                                    textFormat: Text.PlainText
                                                    text: (modelData.ts || "").slice(11, 19)
                                                    font.pixelSize: 11
                                                    font.family: "monospace"
                                                    color: win.textTertiary
                                                }
                                            }
                                        }
                                    }
                                }
                                }
                            }
                        }
                    }

                    // =========================================================================
                    // PAGE 1: PROFILES (SKILL & CAPABILITY SETS)
                    // =========================================================================
                    Item {
                        RowLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Left Profile Master List
                            Rectangle {
                                Layout.preferredWidth: 248
                                Layout.fillHeight: true
                                color: Qt.tint(win.bg, Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.015 : 0.02))

                                Rectangle {
                                    anchors.top: parent.top
                                    anchors.bottom: parent.bottom
                                    anchors.right: parent.right
                                    width: 1
                                    color: win.hairline
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 18
                                    spacing: 12

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Profiles")
                                            font.pixelSize: 16
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                        }
                                        ActionButton {
                                            variant: "subtle"
                                            compact: true
                                            text: qsTr("New")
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
                                            id: profItem
                                            required property int index
                                            required property var modelData
                                            readonly property bool selected: win.selectedProfileIndex === index
                                            readonly property int capCount: (modelData.capabilities || []).length

                                            width: ListView.view.width
                                            height: 60
                                            radius: Math.min(4, theme.radius)
                                            color: selected
                                                ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.15)
                                                : (profMouse.containsMouse ? Qt.rgba(win.fg.r, win.fg.g, win.fg.b, 0.055) : "transparent")
                                            Behavior on color { ColorAnimation { duration: 110 } }

                                            Rectangle {
                                                visible: profItem.selected
                                                anchors.left: parent.left
                                                anchors.leftMargin: 2
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 3
                                                height: 24
                                                radius: 1.5
                                                color: theme.accent
                                            }

                                            ColumnLayout {
                                                anchors.fill: parent
                                                anchors.leftMargin: 12
                                                anchors.rightMargin: 10
                                                anchors.topMargin: 8
                                                anchors.bottomMargin: 8
                                                spacing: 2

                                                Label {
                                                    Layout.fillWidth: true
                                                    textFormat: Text.PlainText
                                                    text: profItem.modelData.label || profItem.modelData.id
                                                    font.pixelSize: 13
                                                    font.weight: profItem.selected ? Font.DemiBold : Font.Medium
                                                    color: theme.foreground
                                                    elide: Text.ElideRight
                                                }

                                                Label {
                                                    Layout.fillWidth: true
                                                    textFormat: Text.PlainText
                                                    text: qsTr("%1 · %2 skills").arg(profItem.modelData.id).arg(profItem.capCount)
                                                    font.pixelSize: 11
                                                    color: win.textSecondary
                                                    elide: Text.ElideRight
                                                }
                                            }

                                            MouseArea {
                                                id: profMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: win.loadProfileIntoEditor(profItem.index)
                                            }
                                        }
                                    }
                                }
                            }

                            // Right Profile Detail Editor (sticky header + scrollable cards)
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 0

                                // Sticky header bar
                                Item {
                                    Layout.fillWidth: true
                                    implicitHeight: 74

                                    Rectangle {
                                        anchors.bottom: parent.bottom
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        height: 1
                                        color: win.hairlineSubtle
                                    }

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 28
                                        anchors.rightMargin: 28
                                        spacing: 10

                                        Label {
                                            textFormat: Text.PlainText
                                            text: win.editProfileLabel.length > 0
                                                ? win.editProfileLabel
                                                : (win.editProfileId.length > 0 ? win.editProfileId : qsTr("Select a profile"))
                                            font.pixelSize: 20
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                            elide: Text.ElideRight
                                        }

                                        StatusPill {
                                            visible: win.editProfileId.length > 0
                                            text: win.editProfileId
                                            tone: "neutral"
                                            monospace: true
                                        }

                                        Item { Layout.fillWidth: true }

                                        ActionButton {
                                            visible: backend.profiles.length > 1 && win.editProfileId.length > 0
                                            variant: "danger"
                                            text: qsTr("Delete")
                                            onClicked: backend.deleteProfile(win.editProfileId)
                                        }

                                        ActionButton {
                                            variant: "primary"
                                            text: qsTr("Save Profile")
                                            onClicked: win.saveCurrentProfile()
                                        }
                                    }
                                }

                                ScrollView {
                                    id: profileScroll
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    contentWidth: availableWidth

                                    Item {
                                        width: profileScroll.availableWidth
                                        implicitHeight: profileCol.implicitHeight + 44

                                        ColumnLayout {
                                            id: profileCol
                                            anchors.left: parent.left
                                            anchors.right: parent.right
                                            anchors.top: parent.top
                                            anchors.leftMargin: 28
                                            anchors.rightMargin: 28
                                            anchors.topMargin: 20
                                            spacing: 16

                                        // Card 1: Identity
                                        SectionCard {
                                            Layout.fillWidth: true
                                            title: qsTr("Profile Identity")

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 14

                                                TextField {
                                                    id: profileLabelField
                                                    Layout.fillWidth: true
                                                    Layout.preferredWidth: 1
                                                    placeholderText: qsTr("Display Label")
                                                    text: win.editProfileLabel
                                                    onTextEdited: win.editProfileLabel = text
                                                    onTextChanged: if (!activeFocus) cursorPosition = 0
                                                    onWidthChanged: if (!activeFocus) cursorPosition = 0
                                                }

                                                TextField {
                                                    id: profileDescField
                                                    Layout.fillWidth: true
                                                    Layout.preferredWidth: 2
                                                    placeholderText: qsTr("Description")
                                                    text: win.editProfileDesc
                                                    onTextEdited: win.editProfileDesc = text
                                                    onTextChanged: if (!activeFocus) cursorPosition = 0
                                                    onWidthChanged: if (!activeFocus) cursorPosition = 0
                                                }
                                            }
                                        }

                                        // Card 2: Omarchy Desktop Skills
                                        SectionCard {
                                            Layout.fillWidth: true
                                            title: qsTr("Omarchy Desktop Skills")
                                            subtitle: qsTr("Choose which desktop capabilities radios using this profile are allowed to run.")
                                            contentSpacing: 0

                                            Repeater {
                                                model: backend.omarchyCapabilities
                                                delegate: ToggleRow {
                                                    required property int index
                                                    required property string modelData
                                                    Layout.fillWidth: true
                                                    showDivider: index > 0
                                                    title: win.capabilityTitle(modelData)
                                                    subtitle: win.capabilitySubtitle(modelData)
                                                    badgeText: modelData === "omarchy:power" ? qsTr("High privilege") : ""
                                                    badgeTone: "warn"
                                                    checked: win.editCaps.indexOf(modelData) >= 0
                                                    onToggled: win.toggleCapability(modelData)
                                                }
                                            }
                                        }

                                        // Card 3: Allowed Commands & Desktop Apps
                                        SectionCard {
                                            Layout.fillWidth: true
                                            title: qsTr("Allowed Commands & Desktop Apps")
                                            subtitle: qsTr("Restrict which entries from your allowlist this profile can invoke.")
                                            contentSpacing: 8

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                title: qsTr("Allow all registered tasks & apps (*)")
                                                subtitle: qsTr("Automatically permits any app or command in your allowlist.")
                                                checked: win.editAllTasksWildcard
                                                onToggled: function(next) { win.editAllTasksWildcard = next }
                                            }

                                            Flow {
                                                Layout.fillWidth: true
                                                visible: !win.editAllTasksWildcard
                                                spacing: 8

                                                Repeater {
                                                    model: backend.tasks
                                                    delegate: Rectangle {
                                                        id: taskChip
                                                        required property var modelData
                                                        readonly property bool picked: win.editAllowedTasks.indexOf(modelData.name) >= 0
                                                        radius: Math.min(4, theme.radius)
                                                        implicitWidth: chipRow.implicitWidth + 20
                                                        implicitHeight: 30
                                                        color: picked
                                                            ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.14 : 0.18)
                                                            : win.surfaceElevated
                                                        border.width: 1
                                                        border.color: picked
                                                            ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.36)
                                                            : win.hairline
                                                        Behavior on color { ColorAnimation { duration: 110 } }

                                                        RowLayout {
                                                            id: chipRow
                                                            anchors.centerIn: parent
                                                            spacing: 6
                                                            Label {
                                                                visible: taskChip.picked
                                                                textFormat: Text.PlainText
                                                                text: "✓"
                                                                font.pixelSize: 11
                                                                font.bold: true
                                                                color: theme.accent
                                                            }
                                                            Label {
                                                                textFormat: Text.PlainText
                                                                text: taskChip.modelData.name
                                                                font.pixelSize: 12
                                                                font.weight: taskChip.picked ? Font.DemiBold : Font.Normal
                                                                color: taskChip.picked ? theme.accent : theme.foreground
                                                            }
                                                        }

                                                        MouseArea {
                                                            anchors.fill: parent
                                                            cursorShape: Qt.PointingHandCursor
                                                            onClicked: win.toggleAllowedTask(taskChip.modelData.name)
                                                        }
                                                    }
                                                }
                                            }
                                        }

                                        // Card 4: MODC Server Skills (only when MODC enabled)
                                        SectionCard {
                                            Layout.fillWidth: true
                                            visible: backend.modcEnabled
                                            title: qsTr("MODC Server Skills")
                                            subtitle: qsTr("Permissions and scoped targets for My Own Data Center services.")
                                            contentSpacing: 0

                                            Repeater {
                                                model: backend.modcCapabilities
                                                delegate: ToggleRow {
                                                    required property int index
                                                    required property string modelData
                                                    Layout.fillWidth: true
                                                    showDivider: index > 0
                                                    title: win.capabilityTitle(modelData)
                                                    subtitle: win.capabilitySubtitle(modelData)
                                                    checked: win.editCaps.indexOf(modelData) >= 0
                                                    onToggled: win.toggleCapability(modelData)
                                                }
                                            }

                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.topMargin: 8
                                                Layout.bottomMargin: 8
                                                implicitHeight: 1
                                                color: win.hairlineSubtle
                                            }

                                            GridLayout {
                                                Layout.fillWidth: true
                                                columns: 2
                                                columnSpacing: 14
                                                rowSpacing: 8

                                                TextField {
                                                    Layout.fillWidth: true
                                                    placeholderText: qsTr("Allowed MODC Apps (* or comma-separated)")
                                                    text: win.editModcApps
                                                    onTextEdited: win.editModcApps = text
                                                }

                                                TextField {
                                                    Layout.fillWidth: true
                                                    placeholderText: qsTr("Allowed MODC VMs (* or comma-separated)")
                                                    text: win.editModcVms
                                                    onTextEdited: win.editModcVms = text
                                                }
                                            }
                                        }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // =========================================================================
                    // PAGE 2: COMMANDS & INSTALLED APPS
                    // =========================================================================
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 28
                            spacing: 18

                            // Page Header
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 12

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    Label {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: qsTr("Commands & Apps")
                                        font.pixelSize: 22
                                        font.weight: Font.DemiBold
                                        color: theme.foreground
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: qsTr("Invoke allowlisted items over LoRa using open <app>, run <task>, or <name>.")
                                        font.pixelSize: 12
                                        color: win.textSecondary
                                        wrapMode: Text.Wrap
                                    }
                                }

                                ActionButton {
                                    variant: "primary"
                                    text: qsTr("Custom Command")
                                    leadingGlyph: "+"
                                    onClicked: newCmdDialog.open()
                                }
                            }

                            // Two perfectly baseline-aligned columns
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 20

                                // Left Column: Allowed on LoRa
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.preferredWidth: 1
                                    spacing: 10

                                    RowLayout {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        spacing: 8

                                        Label {
                                            textFormat: Text.PlainText
                                            text: qsTr("Allowed on LoRa")
                                            font.pixelSize: 14
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                        }

                                        StatusPill {
                                            text: String(backend.tasks.length)
                                            tone: "accent"
                                        }

                                        Item { Layout.fillWidth: true }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: theme.radius
                                        color: win.surfaceCard
                                        border.width: 1
                                        border.color: win.hairline

                                        ListView {
                                            anchors.fill: parent
                                            anchors.margins: 8
                                            clip: true
                                            spacing: 6
                                            model: backend.tasks
                                            delegate: Rectangle {
                                                required property var modelData
                                                readonly property bool isApp: modelData.kind === "desktop-app"

                                                width: ListView.view.width
                                                height: 64
                                                radius: Math.min(4, theme.radius)
                                                color: win.surfaceElevated
                                                border.width: 1
                                                border.color: win.hairlineSubtle

                                                RowLayout {
                                                    anchors.fill: parent
                                                    anchors.leftMargin: 12
                                                    anchors.rightMargin: 12
                                                    spacing: 10

                                                    // Kind glyph emblem
                                                    Rectangle {
                                                        implicitWidth: 34
                                                        implicitHeight: 34
                                                        radius: Math.min(4, theme.radius)
                                                        color: isApp
                                                            ? Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.16)
                                                            : Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.07 : 0.09)

                                                        Label {
                                                            anchors.centerIn: parent
                                                            textFormat: Text.PlainText
                                                            text: isApp ? "󰀻" : "󰆍"
                                                            font.pixelSize: 15
                                                            color: isApp ? theme.accent : win.textSecondary
                                                        }
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        spacing: 3

                                                        RowLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 6

                                                            Label {
                                                                Layout.fillWidth: true
                                                                Layout.minimumWidth: 0
                                                                textFormat: Text.PlainText
                                                                text: modelData.name
                                                                font.pixelSize: 13
                                                                font.weight: Font.DemiBold
                                                                color: theme.foreground
                                                                elide: Text.ElideRight
                                                            }

                                                            StatusPill {
                                                                text: isApp ? qsTr("App") : qsTr("Cmd")
                                                                tone: isApp ? "accent" : "neutral"
                                                            }

                                                            StatusPill {
                                                                text: modelData.tier === "read" ? qsTr("Read") : qsTr("Write")
                                                                tone: modelData.tier === "read" ? "ok" : "warn"
                                                            }
                                                        }

                                                        Label {
                                                            Layout.fillWidth: true
                                                            Layout.minimumWidth: 0
                                                            textFormat: Text.PlainText
                                                            text: modelData.execDisplay || modelData.description
                                                            font.pixelSize: 11
                                                            font.family: "monospace"
                                                            color: win.textSecondary
                                                            elide: Text.ElideRight
                                                        }
                                                    }

                                                    ActionButton {
                                                        variant: "danger"
                                                        compact: true
                                                        text: qsTr("Remove")
                                                        onClicked: backend.removeTask(modelData.name)
                                                    }
                                                }
                                            }
                                        }

                                        EmptyState {
                                            anchors.centerIn: parent
                                            width: parent.width - 32
                                            visible: backend.tasks.length === 0
                                            glyph: "󰆍"
                                            title: qsTr("No allowed commands yet")
                                            subtitle: qsTr("Add a desktop app from the right or create a custom command to run over LoRa.")
                                        }
                                    }
                                }

                                // Right Column: Installed Applications
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.preferredWidth: 1
                                    spacing: 10

                                    RowLayout {
                                        Layout.fillWidth: true
                                        implicitHeight: 32
                                        spacing: 8

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Installed Applications")
                                            font.pixelSize: 14
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                        }

                                        ActionButton {
                                            variant: "ghost"
                                            compact: true
                                            text: qsTr("Rescan")
                                            onClicked: backend.loadDesktopApps()
                                        }
                                    }

                                    Rectangle {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: theme.radius
                                        color: win.surfaceCard
                                        border.width: 1
                                        border.color: win.hairline

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 10
                                            spacing: 8

                                            RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 6

                                                TextField {
                                                    Layout.fillWidth: true
                                                    placeholderText: qsTr("Search installed apps...")
                                                    text: win.appFilter
                                                    onTextEdited: win.appFilter = text
                                                }

                                                ActionButton {
                                                    visible: win.appFilter.length > 0
                                                    variant: "ghost"
                                                    compact: true
                                                    text: "×"
                                                    onClicked: win.appFilter = ""
                                                }
                                            }

                                            ListView {
                                                Layout.fillWidth: true
                                                Layout.fillHeight: true
                                                clip: true
                                                spacing: 4
                                                model: win.filteredDesktopApps()
                                                delegate: Rectangle {
                                                    id: appRow
                                                    required property var modelData
                                                    readonly property bool alreadyAllowed: win.isDesktopAppAllowed(modelData.desktopId)
                                                    readonly property string initialLetter: (modelData.name && modelData.name.length > 0)
                                                        ? modelData.name.slice(0, 1).toUpperCase()
                                                        : "A"

                                                    width: ListView.view.width
                                                    height: 54
                                                    radius: Math.min(4, theme.radius)
                                                    color: appHover.hovered
                                                        ? win.surfaceElevated
                                                        : Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.025 : 0.03)
                                                    Behavior on color { ColorAnimation { duration: 100 } }

                                                    HoverHandler { id: appHover }

                                                    RowLayout {
                                                        anchors.fill: parent
                                                        anchors.leftMargin: 10
                                                        anchors.rightMargin: 10
                                                        spacing: 10

                                                        Rectangle {
                                                            implicitWidth: 32
                                                            implicitHeight: 32
                                                            radius: Math.min(4, theme.radius)
                                                            color: appRow.alreadyAllowed
                                                                ? Qt.rgba(win.colorOk.r, win.colorOk.g, win.colorOk.b, theme.light ? 0.13 : 0.16)
                                                                : Qt.rgba(win.fg.r, win.fg.g, win.fg.b, theme.light ? 0.07 : 0.09)

                                                            Label {
                                                                anchors.centerIn: parent
                                                                textFormat: Text.PlainText
                                                                text: appRow.initialLetter
                                                                font.pixelSize: 13
                                                                font.weight: Font.DemiBold
                                                                color: appRow.alreadyAllowed ? win.colorOk : theme.foreground
                                                            }
                                                        }

                                                        ColumnLayout {
                                                            Layout.fillWidth: true
                                                            spacing: 1

                                                            Label {
                                                                Layout.fillWidth: true
                                                                textFormat: Text.PlainText
                                                                text: appRow.modelData.name
                                                                font.pixelSize: 13
                                                                font.weight: Font.Medium
                                                                color: theme.foreground
                                                                elide: Text.ElideRight
                                                            }

                                                            Label {
                                                                Layout.fillWidth: true
                                                                textFormat: Text.PlainText
                                                                text: appRow.modelData.desktopId
                                                                font.pixelSize: 11
                                                                font.family: "monospace"
                                                                color: win.textSecondary
                                                                elide: Text.ElideRight
                                                            }
                                                        }

                                                        StatusPill {
                                                            visible: appRow.alreadyAllowed
                                                            text: qsTr("Allowed")
                                                            tone: "ok"
                                                            showDot: true
                                                        }

                                                        ActionButton {
                                                            visible: !appRow.alreadyAllowed
                                                            variant: "subtle"
                                                            compact: true
                                                            text: qsTr("Allow")
                                                            onClicked: backend.addDesktopAppTask(
                                                                win.slugifyAppAlias(appRow.modelData.desktopId),
                                                                appRow.modelData.desktopId,
                                                                appRow.modelData.name,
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
                        }
                    }

                    // =========================================================================
                    // PAGE 3: PAIRED DEVICES
                    // =========================================================================
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 28
                            spacing: 18

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 12

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 3

                                    RowLayout {
                                        spacing: 10
                                        Label {
                                            textFormat: Text.PlainText
                                            text: qsTr("Paired LoRa Devices")
                                            font.pixelSize: 22
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                        }
                                        StatusPill {
                                            text: String(backend.devices.length)
                                            tone: backend.devices.length > 0 ? "accent" : "neutral"
                                        }
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        textFormat: Text.PlainText
                                        text: qsTr("Trusted radios pinned by Meshtastic node ID with per-device TOTP authentication.")
                                        font.pixelSize: 12
                                        color: win.textSecondary
                                        wrapMode: Text.Wrap
                                    }
                                }

                                ActionButton {
                                    visible: backend.devices.length > 0
                                    variant: "primary"
                                    leadingGlyph: "󰐻"
                                    text: qsTr("Pair New Radio")
                                    onClicked: pairDialog.open()
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true

                                ListView {
                                    anchors.fill: parent
                                    visible: backend.devices.length > 0
                                    clip: true
                                    spacing: 10
                                    model: backend.devices
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: ListView.view.width
                                        height: 78
                                        radius: theme.radius
                                        color: win.surfaceCard
                                        border.width: 1
                                        border.color: win.hairline

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.leftMargin: 16
                                            anchors.rightMargin: 16
                                            spacing: 14

                                            Rectangle {
                                                implicitWidth: 40
                                                implicitHeight: 40
                                                radius: 20
                                                color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.16)
                                                border.width: 1
                                                border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.25)

                                                Label {
                                                    anchors.centerIn: parent
                                                    textFormat: Text.PlainText
                                                    text: "󰐻"
                                                    font.pixelSize: 18
                                                    color: theme.accent
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: 5

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 8

                                                    Label {
                                                        textFormat: Text.PlainText
                                                        text: modelData.label || modelData.nodeIdHex
                                                        font.pixelSize: 14
                                                        font.weight: Font.DemiBold
                                                        color: theme.foreground
                                                        elide: Text.ElideRight
                                                    }

                                                    StatusPill {
                                                        text: modelData.nodeIdHex
                                                        tone: "neutral"
                                                        monospace: true
                                                    }

                                                    Item { Layout.fillWidth: true }
                                                }

                                                RowLayout {
                                                    spacing: 6

                                                    StatusPill {
                                                        visible: Boolean(modelData.requirePki)
                                                        text: modelData.authMode === "pki-trusted" ? qsTr("PKI Trusted") : "PKI"
                                                        tone: modelData.authMode === "pki-trusted" ? "ok" : "accent"
                                                        showDot: modelData.authMode === "pki-trusted"
                                                    }

                                                    StatusPill {
                                                        text: modelData.hasPerDeviceTotp ? qsTr("Per-device TOTP") : qsTr("Global TOTP")
                                                        tone: "neutral"
                                                    }
                                                }
                                            }

                                            ComboBox {
                                                id: authCombo
                                                Layout.preferredWidth: 162
                                                font.pixelSize: 13
                                                Material.roundedScale: theme.radius
                                                model: win.authModeOptions
                                                textRole: "label"
                                                currentIndex: win.authModeIndex(modelData.authMode)
                                                onActivated: function(idx) {
                                                    backend.setDeviceAuthMode(modelData.nodeIdHex, win.authModeOptions[idx].id)
                                                }
                                            }

                                            ComboBox {
                                                id: profCombo
                                                Layout.preferredWidth: 158
                                                font.pixelSize: 13
                                                Material.roundedScale: theme.radius
                                                model: backend.profiles.map(function(p) { return p.id })
                                                currentIndex: Math.max(0, model.indexOf(modelData.profile))
                                                onActivated: function(idx) {
                                                    backend.assignDeviceProfile(modelData.nodeIdHex, model[idx])
                                                }
                                            }

                                            ActionButton {
                                                variant: "danger"
                                                compact: true
                                                text: qsTr("Revoke")
                                                onClicked: backend.revokeDevice(modelData.nodeIdHex)
                                            }
                                        }
                                    }
                                }

                                EmptyState {
                                    anchors.centerIn: parent
                                    width: parent.width
                                    visible: backend.devices.length === 0
                                    glyph: "󰐻"
                                    title: qsTr("No paired radios yet")
                                    subtitle: qsTr("Open a timed LoRa DM pairing window to verify and pin your T-Deck or Meshtastic phone.")
                                    actionText: qsTr("Pair New Radio")
                                    onActionClicked: pairDialog.open()
                                }
                            }
                        }
                    }

                    // =========================================================================
                    // PAGE 4: SETTINGS & ACTIVITY (Sticky Save Bar + Scrollable Cards)
                    // =========================================================================
                    Item {
                        ColumnLayout {
                            anchors.fill: parent
                            spacing: 0

                            // Sticky Header & Save Action Bar
                            Item {
                                Layout.fillWidth: true
                                implicitHeight: 82

                                Rectangle {
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: 1
                                    color: win.hairlineSubtle
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 28
                                    anchors.rightMargin: 28
                                    spacing: 12

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 2

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Settings & Activity")
                                            font.pixelSize: 22
                                            font.weight: Font.DemiBold
                                            color: theme.foreground
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            textFormat: Text.PlainText
                                            text: qsTr("Radio transport, desktop permissions, optional MODC link, and live audit trail.")
                                            font.pixelSize: 12
                                            color: win.textSecondary
                                            elide: Text.ElideRight
                                        }
                                    }

                                    ActionButton {
                                        visible: backend.pinConfigured
                                        variant: "danger"
                                        text: qsTr("Clear Fallback PIN")
                                        onClicked: win.commitSettings(true)
                                    }

                                    ActionButton {
                                        variant: "primary"
                                        text: qsTr("Save Settings")
                                        onClicked: win.commitSettings(false)
                                    }
                                }
                            }

                            ScrollView {
                                id: settingsScroll
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                contentWidth: availableWidth

                                Item {
                                    width: settingsScroll.availableWidth
                                    implicitHeight: settingsCol.implicitHeight + 48

                                    ColumnLayout {
                                        id: settingsCol
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.top: parent.top
                                        anchors.leftMargin: 28
                                        anchors.rightMargin: 28
                                        anchors.topMargin: 20
                                        spacing: 16

                                    // Section 1: Radio & Authentication
                                    SectionCard {
                                        Layout.fillWidth: true
                                        title: qsTr("Off-Grid OS Radio & Authentication")
                                        subtitle: qsTr("Connection to your local Off-Grid OS gateway radio and LoRa command verification rules.")
                                        contentSpacing: 10

                                        GridLayout {
                                            Layout.fillWidth: true
                                            columns: 2
                                            columnSpacing: 14
                                            rowSpacing: 8

                                            TextField {
                                                id: radioUrlField
                                                Layout.columnSpan: 2
                                                Layout.fillWidth: true
                                                placeholderText: qsTr("Home Off-Grid OS Radio URL")
                                            }

                                            TextField {
                                                id: pollField
                                                Layout.fillWidth: true
                                                placeholderText: qsTr("Poll Interval (ms)")
                                            }

                                            TextField {
                                                id: sessionTimeoutField
                                                Layout.fillWidth: true
                                                placeholderText: qsTr("Timed Session Timeout (min)")
                                            }

                                            TextField {
                                                id: pinField
                                                Layout.columnSpan: 2
                                                Layout.fillWidth: true
                                                echoMode: TextInput.Password
                                                placeholderText: qsTr("Set New Challenge PIN (leave blank to keep)")
                                            }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 0

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                title: qsTr("Require PKI when available")
                                                subtitle: qsTr("Reject unencrypted DMs from peers whose public key is known.")
                                                checked: win.setRequirePki
                                                onToggled: function(v) { win.setRequirePki = v }
                                            }

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                showDivider: true
                                                title: qsTr("Require TOTP for read commands")
                                                subtitle: qsTr("Require a 6-digit authenticator code even for status and list queries.")
                                                checked: win.setRequireTotpReads
                                                onToggled: function(v) { win.setRequireTotpReads = v }
                                            }
                                        }
                                    }

                                    // Section 2: Omarchy Desktop Controls
                                    SectionCard {
                                        Layout.fillWidth: true
                                        title: qsTr("Omarchy Desktop Integration")
                                        subtitle: qsTr("Global safety switches for desktop commands on this host. Profiles cannot exceed these limits.")
                                        contentSpacing: 0

                                        ToggleRow {
                                            Layout.fillWidth: true
                                            title: qsTr("Enable Omarchy Desktop Handler")
                                            subtitle: qsTr("Allow authenticated LoRa requests to control this Omarchy session.")
                                            checked: win.setOmarchyEnabled
                                            onToggled: function(v) { win.setOmarchyEnabled = v }
                                        }

                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            visible: win.setOmarchyEnabled
                                            spacing: 0

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                showDivider: true
                                                title: qsTr("Lock Screen")
                                                subtitle: qsTr("Allow triggering omarchy lock remotely.")
                                                checked: win.setOmarchyAllowLock
                                                onToggled: function(v) { win.setOmarchyAllowLock = v }
                                            }

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                showDivider: true
                                                title: qsTr("Notifications & Reminders")
                                                subtitle: qsTr("Allow sending desktop alerts and scheduled reminders.")
                                                checked: win.setOmarchyAllowNotify
                                                onToggled: function(v) { win.setOmarchyAllowNotify = v }
                                            }

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                showDivider: true
                                                title: qsTr("Theme Changes")
                                                subtitle: qsTr("Allow switching the active Omarchy theme.")
                                                checked: win.setOmarchyAllowTheme
                                                onToggled: function(v) { win.setOmarchyAllowTheme = v }
                                            }

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                showDivider: true
                                                title: qsTr("Audio, Nightlight, DND & Power Profile")
                                                subtitle: qsTr("Allow toggling audio mute/volume, nightlight, Do Not Disturb, and power modes.")
                                                checked: win.setOmarchyAllowControls
                                                onToggled: function(v) { win.setOmarchyAllowControls = v }
                                            }

                                            ToggleRow {
                                                Layout.fillWidth: true
                                                showDivider: true
                                                title: qsTr("Sleep, Reboot & Shutdown")
                                                subtitle: qsTr("Permit power-state commands that suspend or power off this machine.")
                                                badgeText: qsTr("High privilege")
                                                badgeTone: "warn"
                                                checked: win.setOmarchyAllowPower
                                                onToggled: function(v) { win.setOmarchyAllowPower = v }
                                            }
                                        }
                                    }

                                    // Section 3: My Own Data Center (Optional)
                                    SectionCard {
                                        Layout.fillWidth: true
                                        title: qsTr("My Own Data Center (Optional)")
                                        subtitle: qsTr("Connect to a local MODC omarchyd daemon to manage Apps, VMs, Storage, and Backups.")
                                        contentSpacing: 10

                                        ToggleRow {
                                            Layout.fillWidth: true
                                            title: qsTr("Enable MODC Server Integration")
                                            subtitle: qsTr("Turn off when running standalone on an Omarchy desktop without MODC.")
                                            checked: win.setModcEnabled
                                            onToggled: function(v) { win.setModcEnabled = v }
                                        }

                                        GridLayout {
                                            Layout.fillWidth: true
                                            visible: win.setModcEnabled
                                            columns: 2
                                            columnSpacing: 14
                                            rowSpacing: 8

                                            TextField {
                                                id: modcUrlField
                                                Layout.fillWidth: true
                                                placeholderText: qsTr("Local MODC omarchyd URL")
                                            }

                                            TextField {
                                                id: tokenField
                                                Layout.fillWidth: true
                                                echoMode: TextInput.Password
                                                placeholderText: qsTr("Update MODC Device Token (leave blank to keep)")
                                            }
                                        }
                                    }

                                    // Section 4: Audit Log
                                    SectionCard {
                                        Layout.fillWidth: true
                                        title: qsTr("Audit Log")
                                        subtitle: qsTr("Chronological log of all LoRa pairing and command events.")
                                        contentSpacing: 4

                                        headerActions: [
                                            StatusPill {
                                                text: String(backend.auditEntries.length)
                                                tone: "neutral"
                                            }
                                        ]

                                        Label {
                                            Layout.fillWidth: true
                                            Layout.topMargin: 6
                                            Layout.bottomMargin: 6
                                            visible: backend.auditEntries.length === 0
                                            textFormat: Text.PlainText
                                            text: qsTr("No audit entries recorded yet.")
                                            font.pixelSize: 12
                                            color: win.textSecondary
                                        }

                                        Repeater {
                                            model: backend.auditEntries
                                            delegate: Item {
                                                required property int index
                                                required property var modelData
                                                Layout.fillWidth: true
                                                implicitHeight: 36

                                                Rectangle {
                                                    visible: index > 0
                                                    anchors.top: parent.top
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    height: 1
                                                    color: win.hairlineSubtle
                                                }

                                                RowLayout {
                                                    anchors.fill: parent
                                                    spacing: 12

                                                    Label {
                                                        textFormat: Text.PlainText
                                                        font.pixelSize: 11
                                                        font.family: "monospace"
                                                        text: (modelData.ts || "").slice(0, 19)
                                                        Layout.preferredWidth: 138
                                                        color: win.textTertiary
                                                    }

                                                    StatusPill {
                                                        text: modelData.outcome || "-"
                                                        tone: win.outcomeTone(modelData.outcome)
                                                        showDot: true
                                                    }

                                                    Label {
                                                        textFormat: Text.PlainText
                                                        font.pixelSize: 12
                                                        font.family: "monospace"
                                                        text: modelData.peer || "-"
                                                        Layout.preferredWidth: 96
                                                        color: win.textSecondary
                                                        elide: Text.ElideRight
                                                    }

                                                    Label {
                                                        Layout.fillWidth: true
                                                        textFormat: Text.PlainText
                                                        font.pixelSize: 12
                                                        text: modelData.detail || ""
                                                        color: theme.foreground
                                                        elide: Text.ElideRight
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
                }
            }
        }
    }

    // =========================================================================
    // DIALOG: NEW PROFILE
    // =========================================================================
    Dialog {
        id: newProfileDialog
        anchors.centerIn: Overlay.overlay
        modal: true
        padding: 24
        header: Item { implicitHeight: 0 }
        footer: Item { implicitHeight: 0 }
        Material.roundedScale: theme.radius

        Overlay.modal: Rectangle {
            color: win.modalScrim
        }

        background: Rectangle {
            color: win.surfaceCard
            border.width: 1
            border.color: win.hairline
            radius: theme.radius
        }

        onOpened: {
            newProfId.text = ""
            newProfLabel.text = ""
            newProfId.forceActiveFocus()
        }

        ColumnLayout {
            implicitWidth: 400
            spacing: 14
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3
                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: qsTr("Create Capability Profile")
                    font.pixelSize: 17
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }
                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: qsTr("Starts with safe read-only permissions you can expand afterwards.")
                    font.pixelSize: 12
                    color: win.textSecondary
                    wrapMode: Text.Wrap
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: win.hairlineSubtle }

            TextField {
                id: newProfId
                Layout.fillWidth: true
                placeholderText: qsTr("Profile ID (e.g. media-remote)")
            }

            TextField {
                id: newProfLabel
                Layout.fillWidth: true
                placeholderText: qsTr("Display Label (e.g. Media Remote)")
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 4
                spacing: 8

                Item { Layout.fillWidth: true }

                ActionButton {
                    variant: "ghost"
                    text: qsTr("Cancel")
                    onClicked: newProfileDialog.reject()
                }

                ActionButton {
                    variant: "primary"
                    enabled: newProfId.text.trim().length > 0
                    text: qsTr("Create Profile")
                    onClicked: {
                        backend.saveProfile(
                            newProfId.text.trim().toLowerCase(),
                            newProfLabel.text.trim().length > 0 ? newProfLabel.text.trim() : newProfId.text.trim(),
                            "",
                            ["modc:read", "omarchy:read", "tasks:list"],
                            [],
                            [],
                            []
                        )
                        newProfileDialog.accept()
                    }
                }
            }
        }
    }

    // =========================================================================
    // DIALOG: ADD CUSTOM COMMAND TASK
    // =========================================================================
    Dialog {
        id: newCmdDialog
        anchors.centerIn: Overlay.overlay
        modal: true
        padding: 24
        header: Item { implicitHeight: 0 }
        footer: Item { implicitHeight: 0 }
        Material.roundedScale: theme.radius

        Overlay.modal: Rectangle {
            color: win.modalScrim
        }

        background: Rectangle {
            color: win.surfaceCard
            border.width: 1
            border.color: win.hairline
            radius: theme.radius
        }

        onOpened: {
            cmdNameField.text = ""
            cmdDescField.text = ""
            cmdArgvField.text = ""
            cmdNameField.forceActiveFocus()
        }

        ColumnLayout {
            implicitWidth: 440
            spacing: 14
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 3
                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: qsTr("Add Allowlisted Command")
                    font.pixelSize: 17
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }
                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: qsTr("Executed directly without a shell so arguments cannot be injected over LoRa.")
                    font.pixelSize: 12
                    color: win.textSecondary
                    wrapMode: Text.Wrap
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: win.hairlineSubtle }

            TextField {
                id: cmdNameField
                Layout.fillWidth: true
                placeholderText: qsTr("LoRa Task Name (e.g. restart-waybar)")
            }

            TextField {
                id: cmdDescField
                Layout.fillWidth: true
                placeholderText: qsTr("Short Description")
            }

            TextField {
                id: cmdArgvField
                Layout.fillWidth: true
                placeholderText: qsTr("Executable & Arguments (e.g. uptime -p)")
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 10
                Label {
                    textFormat: Text.PlainText
                    text: qsTr("Permission Tier")
                    font.pixelSize: 12
                    color: win.textSecondary
                }
                ComboBox {
                    id: cmdTierCombo
                    Layout.fillWidth: true
                    model: ["write", "read"]
                    Material.roundedScale: theme.radius
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 4
                spacing: 8

                Item { Layout.fillWidth: true }

                ActionButton {
                    variant: "ghost"
                    text: qsTr("Cancel")
                    onClicked: newCmdDialog.reject()
                }

                ActionButton {
                    variant: "primary"
                    enabled: cmdNameField.text.trim().length > 0 && cmdArgvField.text.trim().length > 0
                    text: qsTr("Add Command")
                    onClicked: {
                        backend.addCommandTask(
                            cmdNameField.text.trim(),
                            cmdDescField.text.trim(),
                            cmdTierCombo.currentText,
                            cmdArgvField.text.trim(),
                            10000
                        )
                        newCmdDialog.accept()
                    }
                }
            }
        }
    }

    // =========================================================================
    // DIALOG: LIVE LORA DM PAIRING CEREMONY
    // =========================================================================
    Dialog {
        id: pairDialog
        objectName: "pairDialog"
        anchors.centerIn: Overlay.overlay
        modal: true
        padding: 24
        header: Item { implicitHeight: 0 }
        footer: Item { implicitHeight: 0 }
        Material.roundedScale: theme.radius
        onClosed: backend.cancelPairing()

        Overlay.modal: Rectangle {
            color: win.modalScrim
        }

        background: Rectangle {
            color: win.surfaceCard
            border.width: 1
            border.color: win.hairline
            radius: theme.radius
        }

        ColumnLayout {
            implicitWidth: 480
            spacing: 16
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            // Header
            RowLayout {
                Layout.fillWidth: true
                spacing: 12

                Rectangle {
                    implicitWidth: 38
                    implicitHeight: 38
                    radius: 19
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.13 : 0.16)
                    border.width: 1
                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.28)
                    Label {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: "󰐻"
                        font.pixelSize: 18
                        color: theme.accent
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2
                    Label {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: qsTr("Pair Field Radio")
                        font.pixelSize: 17
                        font.weight: Font.DemiBold
                        color: theme.foreground
                    }
                    Label {
                        Layout.fillWidth: true
                        textFormat: Text.PlainText
                        text: qsTr("Verify your radio over a timed LoRa DM and issue a local TOTP key.")
                        font.pixelSize: 12
                        color: win.textSecondary
                        wrapMode: Text.Wrap
                    }
                }
            }

            // 3-step visual progress bar
            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                Repeater {
                    model: [
                        { step: 1, label: qsTr("1. Setup") },
                        { step: 2, label: qsTr("2. LoRa DM") },
                        { step: 3, label: qsTr("3. Verify") }
                    ]
                    delegate: ColumnLayout {
                        required property var modelData
                        readonly property bool reached: win.pairingStepNumber() >= modelData.step
                        Layout.fillWidth: true
                        spacing: 5

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 3
                            radius: 1.5
                            color: reached ? theme.accent : win.hairline
                            Behavior on color { ColorAnimation { duration: 150 } }
                        }

                        Label {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: modelData.label
                            font.pixelSize: 11
                            font.weight: reached ? Font.DemiBold : Font.Normal
                            color: reached ? theme.accent : win.textTertiary
                        }
                    }
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: win.hairlineSubtle }

            // STAGE 1: Setup (idle or error)
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "idle" || backend.pairingStage === "error"
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Label {
                        Layout.preferredWidth: 108
                        textFormat: Text.PlainText
                        text: qsTr("Assign Profile")
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        color: theme.foreground
                    }
                    ComboBox {
                        id: pairProfileCombo
                        Layout.fillWidth: true
                        Material.roundedScale: theme.radius
                        model: backend.profiles.map(function(p) { return p.id })
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12
                    Label {
                        Layout.preferredWidth: 108
                        textFormat: Text.PlainText
                        text: qsTr("Auth Mode")
                        font.pixelSize: 13
                        font.weight: Font.Medium
                        color: theme.foreground
                    }
                    ComboBox {
                        id: pairAuthCombo
                        Layout.fillWidth: true
                        Material.roundedScale: theme.radius
                        model: win.authModeOptions
                        textRole: "label"
                        currentIndex: win.authModeIndex(win.pairAuthMode)
                        onActivated: function(idx) {
                            win.pairAuthMode = win.authModeOptions[idx].id
                            if (win.pairAuthMode === "pki-trusted") win.pairRequirePki = true
                        }
                    }
                }

                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: win.authModeDescription(win.pairAuthMode)
                    font.pixelSize: 11
                    color: win.textSecondary
                    wrapMode: Text.Wrap
                }

                ToggleRow {
                    Layout.fillWidth: true
                    showDivider: true
                    title: qsTr("Require Meshtastic PKI encryption")
                    subtitle: qsTr("Only accept end-to-end PKI encrypted direct messages from this radio.")
                    checked: win.pairAuthMode === "pki-trusted" ? true : win.pairRequirePki
                    onToggled: function(v) {
                        win.pairRequirePki = win.pairAuthMode === "pki-trusted" ? true : v
                    }
                }

                ActionButton {
                    Layout.fillWidth: true
                    variant: "primary"
                    text: qsTr("Open 120s Pairing Window")
                    onClicked: backend.startPairing(pairProfileCombo.currentText, win.pairRequirePki, win.pairAuthMode)
                }
            }

            // STAGE 2: Waiting for PAIR XXXX-XXXX
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "waiting"
                spacing: 12

                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.pixelSize: 12
                    color: win.textSecondary
                    text: qsTr("Send this direct message from your T-Deck or Meshtastic phone to your home gateway:")
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 68
                    radius: theme.radius
                    color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, theme.light ? 0.10 : 0.13)
                    border.width: 1
                    border.color: Qt.rgba(theme.accent.r, theme.accent.g, theme.accent.b, 0.30)

                    Label {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: backend.pairingCode.length > 0 ? ("PAIR " + backend.pairingCode) : qsTr("Opening window...")
                        font.pixelSize: 24
                        font.family: "monospace"
                        font.bold: true
                        color: theme.accent
                    }
                }

                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.pixelSize: 12
                    color: win.textSecondary
                    text: backend.pairingMessage
                }
            }

            // STAGE 3: Matched incoming DM — host verification
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "matched"
                spacing: 12

                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: qsTr("Incoming radio matched. Verify RF signal and approve:")
                    font.pixelSize: 13
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: candCol.implicitHeight + 20
                    radius: theme.radius
                    color: win.surfaceElevated
                    border.width: 1
                    border.color: win.hairline

                    ColumnLayout {
                        id: candCol
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 6

                        RowLayout {
                            spacing: 8
                            StatusPill {
                                text: backend.pairingCandidate.nodeIdHex || "-"
                                tone: "accent"
                                monospace: true
                            }
                            Label {
                                Layout.fillWidth: true
                                textFormat: Text.PlainText
                                text: backend.pairingCandidate.sender || "?"
                                font.pixelSize: 13
                                font.weight: Font.Medium
                                color: theme.foreground
                                elide: Text.ElideRight
                            }
                        }

                        Flow {
                            Layout.fillWidth: true
                            spacing: 6
                            StatusPill {
                                text: "RSSI " + (backend.pairingCandidate.rssi || 0) + " dBm"
                                tone: "neutral"
                                monospace: true
                            }
                            StatusPill {
                                text: "SNR " + (backend.pairingCandidate.snr || 0) + " dB"
                                tone: "neutral"
                                monospace: true
                            }
                            StatusPill {
                                text: qsTr("Hops: %1").arg(backend.pairingCandidate.hops || 0)
                                tone: "neutral"
                                monospace: true
                            }
                        }
                    }
                }

                TextField {
                    id: pairLabelField
                    Layout.fillWidth: true
                    placeholderText: qsTr("Device Label (e.g. My T-Deck Plus)")
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    ActionButton {
                        Layout.fillWidth: true
                        variant: "primary"
                        text: qsTr("Approve & Pin Device")
                        onClicked: backend.approvePairing(pairLabelField.text)
                    }
                    ActionButton {
                        variant: "danger"
                        text: qsTr("Reject")
                        onClicked: backend.rejectPairing()
                    }
                }
            }

            // STAGE 4: Paired — local TOTP QR
            ColumnLayout {
                Layout.fillWidth: true
                visible: backend.pairingStage === "paired"
                spacing: 10

                StatusPill {
                    text: qsTr("Device paired locally")
                    tone: "ok"
                    showDot: true
                }

                Label {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.pixelSize: 12
                    color: win.textSecondary
                    text: qsTr("Scan this TOTP secret in your authenticator app (never transmitted over LoRa):")
                }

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
                    font.family: "monospace"
                }
            }

            // Error callout
            Rectangle {
                Layout.fillWidth: true
                visible: backend.pairingStage === "error" && backend.pairingMessage.length > 0
                implicitHeight: pairErrLbl.implicitHeight + 16
                radius: Math.min(4, theme.radius)
                color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, 0.14)
                border.width: 1
                border.color: Qt.rgba(win.colorDanger.r, win.colorDanger.g, win.colorDanger.b, 0.30)

                Label {
                    id: pairErrLbl
                    anchors.fill: parent
                    anchors.margins: 8
                    wrapMode: Text.Wrap
                    textFormat: Text.PlainText
                    font.pixelSize: 12
                    color: win.colorDanger
                    text: backend.pairingMessage
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: win.hairlineSubtle }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                ActionButton {
                    variant: "secondary"
                    compact: true
                    text: qsTr("Close")
                    onClicked: pairDialog.close()
                }
            }
        }
    }

    // =========================================================================
    // KEYBOARD SHORTCUTS HELP POPUP
    // =========================================================================
    Popup {
        id: helpPopup
        objectName: "help"
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 24

        Overlay.modal: Rectangle {
            color: win.modalScrim
        }

        background: Rectangle {
            color: win.surfaceCard
            border.width: 1
            border.color: win.hairline
            radius: theme.radius
        }

        ColumnLayout {
            implicitWidth: 340
            spacing: 12
            LayoutMirroring.enabled: win.rightToLeft
            LayoutMirroring.childrenInherit: true

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2
                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: qsTr("Keyboard Shortcuts")
                    font.pixelSize: 16
                    font.weight: Font.DemiBold
                    color: theme.foreground
                }
                Label {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    text: qsTr("Available whenever no text field is focused.")
                    font.pixelSize: 11
                    color: win.textSecondary
                }
            }

            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: win.hairlineSubtle }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 8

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
                        Layout.fillWidth: true
                        spacing: 14

                        Label {
                            Layout.fillWidth: true
                            textFormat: Text.PlainText
                            text: modelData.action
                            font.pixelSize: 13
                            color: theme.foreground
                        }

                        Rectangle {
                            implicitWidth: Math.max(52, keyLbl.implicitWidth + 14)
                            implicitHeight: 24
                            radius: Math.min(4, theme.radius)
                            color: win.surfaceElevated
                            border.width: 1
                            border.color: win.hairline

                            Label {
                                id: keyLbl
                                anchors.centerIn: parent
                                textFormat: Text.PlainText
                                text: modelData.keys
                                font.pixelSize: 11
                                font.family: "monospace"
                                font.weight: Font.DemiBold
                                color: theme.accent
                            }
                        }
                    }
                }
            }
        }
    }
}
